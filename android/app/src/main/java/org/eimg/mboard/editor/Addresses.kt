package org.eimg.mboard.editor

import org.eimg.mboard.engine.*
import org.eimg.mboard.ui.Prefs

/** No contacts, browser history or general dictionary. A complete mailbox or DNS name is the only storage key. */
internal class Addresses(private val prefs: Prefs, private val field: Field) {
    private var typed = ""
    private val remember get() = field != Field.PROSE && prefs.addressSuggestions && prefs.rememberAddresses

    fun cancel() { typed = "" }

    fun inserted(before: Window, key: String, after: Window?) {
        if (!remember || !before.atEnd || !before.hasStart || before.left != typed ||
            typed.length + key.length > 262 || !before.afterInsertion(key).matches(after)) return cancel()
        if (field == Field.URL && key in listOf("/", "?", "#") &&
            typed.lowercase() !in listOf("http:", "https:", "http:/", "https:/")) return finish()
        typed += key
    }

    fun finish() {
        val value = if (field == Field.URL) host(typed).lowercase() else typed
        cancel()
        if ((field == Field.EMAIL) == ('@' in value)) record(value)
    }

    fun accepted(at: Window, pick: Candidate) {
        if (field == Field.URL || '@' in pick.title) {
            cancel()
            record(pick.title)
        } else if (at.hasStart && at.left == typed) {
            typed += pick.input
            finish()
        } else cancel()
    }

    private fun stored(): LinkedHashMap<String, Int> {
        val entries = linkedMapOf<String, Int>()
        for (line in prefs.text(KEY, null)?.lineSequence().orEmpty().take(128)) {
            val value = line.substringAfter(' ')
            val count = line.substringBefore(' ').toIntOrNull() ?: continue
            if (count in 1..10000 && valid(value)) entries[value] = count
        }
        return entries
    }

    private fun save(entries: Map<String, Int>) {
        val lines = entries.entries.take(128).joinToString("\n") { "${it.value} ${it.key}" }
        prefs.data.edit().putString(KEY, lines).apply()
    }

    fun forget(value: String) {
        cancel()
        save(stored().apply { remove(value) })
    }

    private fun record(value: String) {
        if (!remember || !valid(value)) return
        val entries = stored()
        val count = (entries.remove(value) ?: 0) + 1
        save(linkedMapOf(value to count.coerceAtMost(10000)).apply { putAll(entries) })
    }

    // null allows normal dictionary lookup. An empty list suppresses word completions inside an address.
    fun matches(at: Window): List<Candidate>? {
        val token = at.left.takeLastWhile { !it.isWhitespace() }
        val host = host(token)
        val web = host != token || host.startsWith("www.", true)
        val email = field == Field.EMAIL || field == Field.PROSE && !web && '@' in token
        if (field == Field.PROSE && !email && !web) return null
        if (!prefs.addressSuggestions || !at.collapsed || token.length !in 1..259 ||
            at.right.firstOrNull()?.isWhitespace() == false || !at.hasStart && token == at.left) return emptyList()
        val known = if (remember) stored().entries.sortedByDescending { it.value }.map { it.key } else emptyList()
        val prefix: String
        val choices: List<String>
        if (email) {
            if ('@' in token) {
                if (token.count { it == '@' } != 1 || !valid(token.substringBefore('@') + "@example.org")) return emptyList()
                prefix = token.substringAfter('@')
                choices = known.filter { '@' in it }.map { it.substringAfter('@') } + mail
            } else {
                if (token.length < 2) return emptyList()
                prefix = token
                choices = known.filter { '@' in it }
            }
        } else {
            prefix = host
            choices = known.filter { '@' !in it } + if (prefix.startsWith("www.", true)) sites.map { "www.$it" } else sites
        }
        return choices.asSequence().filter { it.length > prefix.length && it.startsWith(prefix, true) }
            .distinctBy { it.lowercase() }.take(3).map {
                // A domain offered after @ is not a saved website, even if the names match.
                val canForget = !email || '@' in it
                Candidate(it, it.drop(prefix.length), kind = Offer.ADDRESS, remembered = canForget && it in known)
            }.toList()
    }

    companion object {
        const val KEY = "addressHistory"
        private val mail = listOf("gmail.com", "outlook.com", "yahoo.com", "icloud.com", "hotmail.com",
            "googlemail.com", "proton.me", "live.com", "protonmail.com")
        private val sites = listOf("google.com", "youtube.com", "facebook.com", "github.com", "gitlab.com",
            "gmail.com", "wikipedia.org", "instagram.com", "linkedin.com", "reddit.com",
            "chatgpt.com", "x.com", "tiktok.com", "amazon.com", "apple.com", "microsoft.com")
        private val local = Regex("[A-Za-z0-9._+-]{1,64}")
        private val label = Regex("[A-Za-z0-9-]{1,63}")
        fun inAddress(left: String): Boolean {
            val token = left.takeLastWhile { !it.isWhitespace() }
            return '@' in token || token.startsWith("www.", true) || token.startsWith("https://", true) ||
                token.startsWith("http://", true)
        }
        private fun host(value: String) = when {
            value.startsWith("https://", true) -> value.drop(8)
            value.startsWith("http://", true) -> value.drop(7)
            else -> value
        }
        fun valid(value: String): Boolean {
            if (value.length !in 1..254) return false
            if ('@' in value) {
                val name = value.substringBefore('@')
                if (!local.matches(name) || name.startsWith('.') || name.endsWith('.') || ".." in name) return false
            }
            val parts = value.substringAfter('@').split('.')
            return parts.size >= 2 && parts.last().length >= 2 && parts.last().all(Char::isLetter) &&
                parts.all { label.matches(it) && !it.startsWith('-') && !it.endsWith('-') }
        }
    }
}
