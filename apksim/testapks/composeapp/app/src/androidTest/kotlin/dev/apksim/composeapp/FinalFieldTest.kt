package dev.apksim.composeapp

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.lang.reflect.Field
import java.lang.reflect.Modifier
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Final fields written by reflection, as Expo's dev client replaces ReactActivity's delegate (issue 1048): FINAL is
 * cleared in Field's private accessFlags, which only Android's runtime has. A static final field needs no more than
 * setAccessible while the app targets 36 or lower. The rules' corners are in the translator fixture (FinalFields).
 */
@RunWith(AndroidJUnit4::class)
class FinalFieldTest {
  /** ReactActivity's shape: a final delegate made by the constructor, which the wrapper replaces in onCreate. */
  open class DelegateHolder {
    private val mDelegate: Any = StringBuilder("old")

    fun delegate() = mDelegate.toString()
  }

  class Statics {
    companion object {
      @JvmStatic fun name() = NAME

      private val NAME = String(charArrayOf('o', 'l', 'd'))
    }
  }

  @Test
  fun aFinalDelegateIsReplacedThroughAccessFlags() {
    val activity = object : DelegateHolder() {}
    val newDelegate = StringBuilder("new")
    // ReactActivityDelegateWrapper.onCreate, call for call.
    val mDelegateField = DelegateHolder::class.java.getDeclaredField("mDelegate")
    mDelegateField.isAccessible = true
    val modifiers = Field::class.java.getDeclaredField("accessFlags")
    modifiers.isAccessible = true
    modifiers.setInt(mDelegateField, mDelegateField.modifiers and Modifier.FINAL.inv())
    mDelegateField.set(activity, newDelegate)
    assertEquals("new", activity.delegate())
    assertEquals(0, mDelegateField.modifiers and Modifier.FINAL)
  }

  @Test
  fun aStaticFinalFieldFollowsTheTargetSdk() {
    val field = Statics::class.java.getDeclaredField("NAME")
    field.isAccessible = true
    val target = InstrumentationRegistry.getInstrumentation().targetContext.applicationInfo.targetSdkVersion
    if (target <= 36) {
      field.set(null, "new")
      assertEquals("new", Statics.name())
    } else {
      assertThrows(IllegalAccessException::class.java) { field.set(null, "new") }
      assertEquals("old", Statics.name())
    }
  }

  /** What writes out an object field by field, as the Car App Library's Bundler does with a span, sees Android's fields alone. */
  @Test
  fun theFrameworksClassesListTheirOwnFields() {
    val names = android.text.style.ClickableSpan::class.java.declaredFields.map { it.name }
    assertEquals(names.filterNot { it.startsWith("__") }, names)
    val field = android.text.style.URLSpan::class.java.declaredFields.single { !Modifier.isStatic(it.modifiers) }
    assertEquals("mURL", field.name)
    val public = android.text.style.URLSpan::class.java.fields.map { it.name }
    assertEquals(public.filterNot { it.startsWith("__") }, public)
  }
}
