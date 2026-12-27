package org.eimg.mboard

import org.eimg.mboard.translation.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean

/** Opt in with -PmodelPack and -PnativeTestDir. See tools/build_translator.sh. */
class HostDecoderTest {
    @get:Rule val temp = TemporaryFolder()

    @Test fun installedReleaseAndJni() {
        val pack = ModelPack(temp.newFolder())
        val start = System.nanoTime()
        val file = File(requireNotNull(System.getProperty("modelPack")))
        if (file.isDirectory) pack.installRelease(file)
        else file.inputStream().use { pack.unpack(it, ModelPack.Work(pack.size)) }
        assertTrue(pack.present())
        pack.verify()
        println("Install and re-verify ms = ${(System.nanoTime() - start) / 1_000_000}")
        Decoder(pack.folder, AtomicBoolean()).use { decoder ->
            assertTrue(decoder.tokens("Thank you.") in 1..128)
            for (source in listOf("မင်္ဂလာပါ", "Hello", "Hello!", "Hello, how are you?", "Welcome",
                    "ကျေးဇူးတင်ပါတယ်။", "Thank you.", "I am going to school tomorrow.")) {
                val my = Passage.toBurmese(source)
                val result = Passage.translate(source, my, decoder)
                if (source == "Hello" || source == "Hello!") assertTrue(result.retried)
                if (source !in listOf("Hello, how are you?", "Welcome")) {
                    assertFalse(result.uncertain)
                    assertTrue(if (my) result.text.any { it in 'က'..'႟' } else result.text.any { it in 'a'..'z' })
                }
                if (result.text == source) assertTrue(result.uncertain)
                println("$source → ${result.text} retry=${result.retried} review=${result.uncertain}")
            }
            val reviewed = Passage.translate("\n  Thank you.\r\n\nThank you.\n", true, decoder)
            assertTrue(reviewed.text.startsWith("\n  ") && reviewed.text.endsWith("\n"))
            assertTrue(reviewed.text.contains("\r\n\n"))
        }
        Decoder(pack.folder, AtomicBoolean(true)).use { stopped ->
            assertThrows(java.util.concurrent.CancellationException::class.java) {
                stopped.infer("Thank you.", true)
            }
        }
        pack.remove()
        assertFalse(pack.present())
    }
}
