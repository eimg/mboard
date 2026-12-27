package org.eimg.mboard

import org.eimg.mboard.translation.ModelPack
import org.eimg.mboard.translation.ModelTransfer
import java.net.HttpURLConnection
import java.net.URL
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.CancellationException

class ModelPackTest {
    @get:Rule val temp = TemporaryFolder()
    private val files = linkedMapOf("tokenizer.model" to "small", "model.safetensors" to "verified")
    private val pack by lazy {
        ModelPack(temp.newFolder(), files.map { (name, s) ->
            val hash = MessageDigest.getInstance("SHA-256").digest(s.toByteArray())
            ModelPack.Part(name, s.length.toLong(), hash.joinToString("") { "%02x".format(it) })
        })
    }
    private class Response(val data: String, val code: Int = 200, val range: String? = null) :
        HttpURLConnection(URL("https://example.invalid/")) {
        override fun connect() = Unit
        override fun disconnect() = Unit
        override fun usingProxy() = false
        override fun getInputStream() = data.byteInputStream()
        override fun getResponseCode() = code
        override fun getHeaderField(name: String?) = if (name == "Content-Range") range else null
        override fun getContentLengthLong() = -1L
    }

    private fun partial() {
        val transfer = ModelTransfer { url ->
            assertTrue(url.startsWith(ModelPack.URL))
            if (url.endsWith("tokenizer.model")) Response("small") else Response("ver")
        }
        assertThrows(java.io.IOException::class.java) { pack.download(ModelPack.Work(pack.size), transfer) }
        assertEquals(8L, pack.savedBytes())
    }

    @Test fun releaseInstallAndOfflineVerification() {
        val release = File("../../releases/translation-v1")
        org.junit.Assume.assumeTrue(release.isDirectory)
        val root = temp.newFolder()
        val model = ModelPack(root)
        assertEquals(266_060_051L, model.downloadSize)
        assertEquals(424_023_615L, model.size)
        model.installRelease(release)
        val relaunched = ModelPack(root)
        assertTrue(relaunched.present())
        relaunched.verify()
        assertEquals(0L, relaunched.savedBytes())
        assertEquals(setOf("tokenizer.model", "model.safetensors"), relaunched.folder.list()!!.toSet())
    }

    @Test fun recoveryClearsPublishedDownloadButKeepsPausedRepairAndInstalledFiles() {
        val root = pack.folder.parentFile!!
        val cache = File(root, "download-${ModelPack.VERSION}")
        val obsolete = File(root, "download-${ModelPack.REVISION}")
        val staging = File(root, "unpacking")
        for (dir in listOf(cache, obsolete, staging, pack.folder)) {
            assertTrue(dir.mkdir())
            files.forEach { (name, content) -> File(dir, name).writeText(content) }
        }
        val weights = File(pack.folder, "model.safetensors")
        weights.writeText("tampered")
        pack.recover()
        assertFalse(obsolete.exists())
        assertFalse(staging.exists())
        assertEquals(pack.downloadSize, pack.savedBytes())
        weights.writeText("verified")
        pack.recover()
        assertFalse(cache.exists())
        pack.verify()
    }

    @Test fun acceptsOriginalDigestOnlyOnDiskAndRejectsOtherSameSizeFiles() {
        val original = pack.parts.last()
        val replacement = original.copy(hash = "0".repeat(64), compatibleHash = original.hash)
        val model = ModelPack(temp.newFolder(), listOf(replacement))
        assertTrue(model.folder.mkdir())
        val file = File(model.folder, original.name)
        file.writeText("verified")
        model.recover()
        model.verify()
        assertThrows(ModelTransfer.InvalidModel::class.java) {
            model.download(ModelPack.Work(model.downloadSize), ModelTransfer { Response("verified") })
        }
        assertEquals("verified", file.readText())
        file.writeText("tampered")
        assertThrows(IllegalArgumentException::class.java) { model.verify() }
    }

    @Test fun packedWeightsPreserveAllTenBitsAndRejectTrailingData() {
        val dir = temp.newFolder()
        val source = File(dir, "model.q10")
        val output = File(dir, "out")
        java.io.DataOutputStream(source.outputStream()).use { stream ->
            stream.writeBytes("MBQ1")
            stream.writeInt(-2)
            stream.write(byteArrayOf(17, 19))
            stream.writeInt(8)
            repeat(1024) { stream.writeByte(it); stream.writeByte(it shr 8) }
            stream.write(byteArrayOf(0, 1, 2, 3, 4, 5, 6, -1, -28, -28))
        }
        val work = ModelPack.Work(18)
        org.eimg.mboard.translation.TranslationWeights.expand(source, output, 18, work)
        assertArrayEquals(byteArrayOf(17,19,0,0,1,1,2,2,3,3,4,0,5,1,6,2,-1,3), output.readBytes())
        source.appendBytes(byteArrayOf(0))
        assertThrows(IllegalArgumentException::class.java) {
            org.eimg.mboard.translation.TranslationWeights.expand(source, output, 18, work)
        }
    }

    @Test fun resumableDownloadReusesOnlyVerifiedFilesAndValidRanges() {
        partial()
        assertFalse(pack.present())
        val wrong = Response("ified", 206, "bytes 2-7/8")
        assertThrows(java.io.IOException::class.java) {
            pack.download(ModelPack.Work(pack.size), ModelTransfer { wrong })
        }
        assertEquals(8L, pack.savedBytes())
        val resumed = Response("ified", 206, "bytes 3-7/8")
        val relaunched = ModelPack(pack.folder.parentFile!!, pack.parts)
        relaunched.download(ModelPack.Work(pack.size), ModelTransfer { url ->
            assertTrue(url.endsWith("model.safetensors"))
            resumed
        })
        assertEquals("bytes=3-", resumed.getRequestProperty("Range"))
        assertEquals("identity", resumed.getRequestProperty("Accept-Encoding"))
        assertEquals(0L, pack.savedBytes())
        pack.verify()
    }

    @Test fun ignoredRangeReplacesPrefixAndCorruptionNeverReplacesInstalledFiles() {
        partial()
        pack.download(ModelPack.Work(pack.size), ModelTransfer { Response("verified") })
        pack.verify()
        partial()
        assertThrows(ModelTransfer.InvalidModel::class.java) {
            pack.download(ModelPack.Work(pack.size), ModelTransfer { Response("tampered") })
        }
        assertEquals(5L, pack.savedBytes())
        pack.discardDownload()
        assertEquals(0L, pack.savedBytes())
        pack.verify()
    }

    @Test fun pauseAtCompletionStillRequiresWholeFileVerificationOnResume() {
        lateinit var work: ModelPack.Work
        work = ModelPack.Work(pack.size) { percent, _ -> if (percent == 100) work.cancelled = true }
        assertThrows(CancellationException::class.java) {
            pack.download(work, ModelTransfer { Response(files.getValue(it.substringAfterLast('/'))) })
        }
        assertFalse(pack.present())
        assertEquals(pack.size, pack.savedBytes())
        pack.download(ModelPack.Work(pack.size), ModelTransfer { error("Already downloaded") })
        pack.verify()
    }

    @Test fun interruptedSwapRecoversPreviousVersionAndChecksEveryByte() {
        pack.download(ModelPack.Work(pack.size), ModelTransfer { Response(files.getValue(it.substringAfterLast('/'))) })
        val old = File(pack.folder.parentFile, "previous")
        assertTrue(pack.folder.renameTo(old))
        pack.recover()
        pack.verify()
        File(pack.folder, "model.safetensors").writeText("replaced")
        assertThrows(IllegalArgumentException::class.java) { pack.verify() }
        pack.remove()
        assertFalse(pack.hasFiles())
    }

    @Test fun rejectedRangeClearsOnlyTheInvalidPrefix() {
        partial()
        assertThrows(java.io.IOException::class.java) {
            pack.download(ModelPack.Work(pack.size), ModelTransfer { Response("", 416) })
        }
        assertEquals(5L, pack.savedBytes())
        assertFalse(pack.present())
    }
}

// Exercise the production download and verification path without network access.
internal fun ModelPack.installRelease(release: File) {
    download(ModelPack.Work(downloadSize), ModelTransfer { url ->
        assertTrue(url.startsWith("https://github.com/eimg/mboard/releases/download/translation-v1/"))
        val file = File(release, url.substringAfterLast('/'))
        object : HttpURLConnection(URL(url)) {
            override fun connect() = Unit
            override fun disconnect() = Unit
            override fun usingProxy() = false
            override fun getInputStream() = file.inputStream()
            override fun getResponseCode() = 200
            override fun getContentLengthLong() = file.length()
        }
    })
}
