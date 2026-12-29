package org.eimg.mboard

import android.view.View
import android.widget.ScrollView
import android.widget.TextView
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.semantics.*
import org.eimg.mboard.ui.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner

/** Use the merged semantics that expose the navigation label and action to TalkBack. */
internal fun View.materialAction(label: String): SemanticsNode {
    fun SemanticsNode.tree(): Sequence<SemanticsNode> = sequence {
        yield(this@tree)
        children.forEach { yieldAll(it.tree()) }
    }
    return descendants().filterIsInstance<RootForTest>().flatMap {
        it.semanticsOwner.rootSemanticsNode.tree()
    }.single { it.config.getOrNull(SemanticsProperties.Text)?.any { text -> text.text == label } == true &&
        SemanticsActions.OnClick in it.config }
}

internal fun View.clickMaterial(label: String) {
    val node = materialAction(label)
    assertFalse(SemanticsProperties.Disabled in node.config)
    assertTrue(node.config[SemanticsActions.OnClick].action!!.invoke())
}

@RunWith(RobolectricTestRunner::class)
class AppearanceTest {
    @Test fun homeAndDetailPagesKeepTheSameCenteredColumnAfterResize() {
        val pages = listOf(Practice::class.java, Preferences::class.java, ReadingVoicesActivity::class.java,
            Models::class.java, HandwritingSettings::class.java, Themes::class.java, Help::class.java,
            SavedTextActivity::class.java, RegionalLanguages::class.java)
        for (page in pages) {
            val controller = Robolectric.buildActivity(page)
            // Handwriting builds its column before onStart queries the device-only ML Kit runtime.
            if (page == HandwritingSettings::class.java) controller.create() else controller.setup()
            controller.use {
                val screen = it.get()
                val scroll = screen.window.decorView.descendants().filterIsInstance<ScrollView>().first()
                val column = scroll.getChildAt(0)
                for (width in listOf(840, 1280, 280)) {
                    scroll.measure(View.MeasureSpec.makeMeasureSpec(screen.dp(width), View.MeasureSpec.EXACTLY),
                        View.MeasureSpec.makeMeasureSpec(screen.dp(360), View.MeasureSpec.EXACTLY))
                    scroll.layout(0, 0, scroll.measuredWidth, scroll.measuredHeight)
                    val label = "${page.simpleName} at $width dp"
                    assertEquals(label, screen.dp(minOf(width, 640)), column.width)
                    assertEquals(label, (scroll.width - column.width) / 2, column.left)
                }
            }
        }
    }

    @org.robolectric.annotation.Config(sdk = [26])
    @Test fun existingKeyboardSelectionOffersProOnce() {
        val app = org.robolectric.RuntimeEnvironment.getApplication()
        android.provider.Settings.Secure.putString(app.contentResolver,
            android.provider.Settings.Secure.DEFAULT_INPUT_METHOD,
            android.content.ComponentName(app, Keyboard::class.java).flattenToShortString())
        Robolectric.buildActivity(Practice::class.java).setup().use {
            it.get().window.decorView.clickMaterial("Not Now")
            assertFalse(Prefs(app).proEnabled)
        }
        assertFalse(Prefs(app).shouldOfferPro())
    }

    @Test fun practiceReflectsChangesFromTheOpenKeyboard() {
        Robolectric.buildActivity(Practice::class.java).setup().use {
            val screen = it.get()
            val prefs = Prefs(screen)
            val row = screen.window.decorView.descendants().filterIsInstance<TextView>()
                .single { v -> v.text.toString().startsWith("Themes\n") }
            prefs.set("theme", BoardStyle.NATURAL_DARK)
            assertEquals("Themes\nNatural Dark", row.text.toString())
            prefs.set("theme", 6)
            assertEquals("Themes\nPhoto", row.text.toString())
            val pro = screen.window.decorView.descendants().single { v -> v.contentDescription == "MBoard Pro" }
            prefs.proEnabled = true
            assertEquals("On", androidx.core.view.ViewCompat.getStateDescription(pro))
            prefs.keyboardDictation = false
            assertEquals("Off", androidx.core.view.ViewCompat.getStateDescription(pro))
        }
    }

    @Test fun galleryChangesTheActualKeyboardWithoutChangingTheApp() {
        Robolectric.buildActivity(Themes::class.java).setup().use {
            val screen = it.get()
            val prefs = Prefs(screen)
            val appColors = screen.colors
            for (name in listOf("Natural Light", "Natural Dark")) {
                screen.window.decorView.clickMaterial(name)
                assertEquals(name, BoardStyle.names[prefs.theme])
                assertEquals(appColors, screen.colors)
                assertTrue(screen.window.decorView.descendants().any { v ->
                    v.contentDescription == "Keyboard preview, $name"
                })
            }
            screen.window.decorView.clickMaterial("Jade")
            assertEquals(1, prefs.theme)
            assertEquals(appColors, screen.colors)
            assertTrue(screen.window.decorView.descendants().any { v ->
                v.contentDescription == "Keyboard preview, Jade"
            })
            it.recreate()
            assertTrue(it.get().window.decorView.descendants().any { v ->
                v.contentDescription == "Keyboard preview, Jade"
            })
        }
    }

    @Test fun practiceTextSurvivesAppearanceRecreationWithoutSavedState() {
        Robolectric.buildActivity(Practice::class.java).setup().use {
            it.get().field.apply {
                setText("မင်္ဂလာပါ MBoard")
                setSelection(length(), length() - 6)
                assertEquals(length(), selectionStart)
            }
            Prefs(it.get()).set("appearance", 2)
            it.recreate()
            assertTrue(it.get().night)
            assertEquals("မင်္ဂလာပါ MBoard", it.get().field.text.toString())
            assertFalse(it.get().field.isSaveEnabled)
            assertEquals(it.get().field.length(), it.get().field.selectionStart)
            assertEquals(it.get().field.length() - 6, it.get().field.selectionEnd)
        }
    }
}
