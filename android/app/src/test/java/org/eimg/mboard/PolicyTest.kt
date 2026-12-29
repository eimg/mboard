package org.eimg.mboard

import org.eimg.mboard.editor.fieldRules
import android.text.InputType.*
import android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
import org.junit.Assert.*
import org.junit.Test
import org.eimg.mboard.pro.ProClient

class PolicyTest {
    @Test fun enrollmentProofBindsServerChallengeAndInstallation() {
        // Keep the wire format in sync with the server's Android attestation check.
        val token = "12".repeat(32)
        val point = ByteArray(65) { it.toByte() }
        val digest = ProClient.binding(token, point)
        assertEquals("d5d0a52d2eac208b2d3905f34d2fb5f0f59df2d44195c2daf16463c40948490e",
            digest.joinToString("") { "%02x".format(it) })
        assertFalse(digest.contentEquals(ProClient.binding("21".repeat(32), point)))
        point[1] = 0
        assertFalse(digest.contentEquals(ProClient.binding(token, point)))
    }

    @Test fun privateAndContactFieldsAllowOnlyLocalInputAndBundledSuggestions() {
        for (variation in listOf(TYPE_TEXT_VARIATION_PERSON_NAME, TYPE_TEXT_VARIATION_POSTAL_ADDRESS,
            TYPE_TEXT_VARIATION_EMAIL_ADDRESS, TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS, TYPE_TEXT_VARIATION_URI,
            TYPE_TEXT_FLAG_NO_SUGGESTIONS, TYPE_TEXT_FLAG_AUTO_COMPLETE)) {
            val rules = fieldRules(TYPE_CLASS_TEXT or variation, 0)
            assertFalse(rules.assist)
            assertEquals(rules.field == org.eimg.mboard.engine.Field.PROSE, rules.canSuggest)
            assertEquals(variation == TYPE_TEXT_FLAG_NO_SUGGESTIONS || variation == TYPE_TEXT_FLAG_AUTO_COMPLETE,
                rules.canUseTools)
            assertTrue(rules.canDictate)
            val privateText = fieldRules(TYPE_CLASS_TEXT or variation, IME_FLAG_NO_PERSONALIZED_LEARNING)
            assertTrue(privateText.canDictate)
            assertFalse(privateText.assist)
            assertEquals(rules.canSuggest, privateText.canSuggest)
            assertFalse(privateText.canUseTools)
            assertFalse(privateText.addressField)
            assertFalse(privateText.prose)
        }
        assertTrue(fieldRules(TYPE_CLASS_TEXT or TYPE_TEXT_VARIATION_SHORT_MESSAGE, 0).assist)
    }

    @Test fun sensitiveFieldsAreLiteral() {
        for (variation in listOf(TYPE_TEXT_VARIATION_PASSWORD, TYPE_TEXT_VARIATION_VISIBLE_PASSWORD,
            TYPE_TEXT_VARIATION_WEB_PASSWORD)) {
            val type = TYPE_CLASS_TEXT or variation or TYPE_TEXT_FLAG_MULTI_LINE
            for (flags in listOf(0, IME_FLAG_NO_PERSONALIZED_LEARNING)) {
                val rules = fieldRules(type, flags)
                assertTrue(rules.sensitive)
                assertFalse(rules.canSuggest)
                assertFalse(rules.canDictate)
            }
        }
        assertTrue(fieldRules(TYPE_CLASS_NUMBER or TYPE_NUMBER_VARIATION_PASSWORD, 0).sensitive)
        assertTrue(fieldRules(TYPE_CLASS_TEXT, IME_FLAG_NO_PERSONALIZED_LEARNING).sensitive)
        assertTrue(fieldRules(TYPE_NULL, 0).sensitive)
        assertFalse(fieldRules(TYPE_CLASS_TEXT or TYPE_TEXT_FLAG_MULTI_LINE, 0).sensitive)
    }
}
