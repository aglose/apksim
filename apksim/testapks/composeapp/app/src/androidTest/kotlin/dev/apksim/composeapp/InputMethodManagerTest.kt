package dev.apksim.composeapp

import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class InputMethodManagerTest {
    @Test
    fun listsDefaultKeyboardSubtypeAndShortcutMap() {
        val imm = InstrumentationRegistry.getInstrumentation().targetContext
            .getSystemService(InputMethodManager::class.java)

        val all = imm.inputMethodList
        val enabled = imm.enabledInputMethodList
        assertFalse("inputMethodList should not be empty", all.isEmpty())
        assertFalse("enabledInputMethodList should not be empty", enabled.isEmpty())
        assertEquals(all.first().id, enabled.first().id)

        val subtype = imm.currentInputMethodSubtype
        assertNotNull("currentInputMethodSubtype should not be null", subtype)
        assertEquals("keyboard", subtype!!.mode)
        assertEquals("en_US", subtype.locale)

        val subtypes = imm.getEnabledInputMethodSubtypeList(enabled.first(), true)
        assertFalse("enabled subtypes should not be empty", subtypes.isEmpty())

        val shortcuts = imm.shortcutInputMethodsAndSubtypes
        assertNotNull("shortcutInputMethodsAndSubtypes should return a map", shortcuts)
    }

    @Test
    fun isActiveIsTrueWhenAnActivityWindowHasFocus() {
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                val imm = activity.getSystemService(InputMethodManager::class.java)
                assertTrue("isActive() should be true when a window has focus", imm.isActive)
            }
        }
    }

    @Test
    fun aFocusedTextFieldIsTheCurrentFocusAndAcceptsText() {
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                val field = EditText(activity)
                val button = Button(activity).apply { isFocusableInTouchMode = true }
                activity.setContentView(LinearLayout(activity).apply { addView(field); addView(button) })

                assertTrue(field.requestFocus())
                assertSame(field, activity.currentFocus)
            }
            InstrumentationRegistry.getInstrumentation().waitForIdleSync()
            scenario.onActivity { activity ->
                val imm = activity.getSystemService(InputMethodManager::class.java)
                assertTrue("a focused text field accepts text", imm.isAcceptingText)
                val button = (activity.currentFocus!!.parent as LinearLayout).getChildAt(1)
                assertTrue(button.requestFocus())
                assertSame(button, activity.currentFocus)
            }
            InstrumentationRegistry.getInstrumentation().waitForIdleSync()
            scenario.onActivity { activity ->
                val imm = activity.getSystemService(InputMethodManager::class.java)
                assertFalse("a focused button does not accept text", imm.isAcceptingText)
            }
        }
    }
}
