package dev.apksim.composeapp

import android.hardware.input.InputManager
import android.view.InputDevice
import android.view.KeyCharacterMap
import android.view.MotionEvent
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class InputDeviceTest {
    @Test
    fun listsTouchScreenAndVirtualKeyboard() {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val im = ctx.getSystemService(InputManager::class.java)
        val ids = InputDevice.getDeviceIds()
        assertTrue("InputDevice.getDeviceIds() should not be empty", ids.isNotEmpty())
        assertArrayEquals("InputManager.getInputDeviceIds() should match", ids, im.inputDeviceIds)

        val devices = ids.toList().mapNotNull { InputDevice.getDevice(it) }
        val touch = devices.firstOrNull { (it.sources and InputDevice.SOURCE_TOUCHSCREEN) == InputDevice.SOURCE_TOUCHSCREEN }
        assertNotNull("should list a touchscreen device", touch)
        val xRange = touch!!.getMotionRange(MotionEvent.AXIS_X)
        val yRange = touch.getMotionRange(MotionEvent.AXIS_Y)
        assertNotNull("touchscreen should have AXIS_X range", xRange)
        assertNotNull("touchscreen should have AXIS_Y range", yRange)
        assertTrue("AXIS_X max should be positive", xRange!!.max > 0f)
        assertTrue("AXIS_Y max should be positive", yRange!!.max > 0f)

        val vkbd = InputDevice.getDevice(KeyCharacterMap.VIRTUAL_KEYBOARD)
        assertNotNull("should list virtual keyboard", vkbd)
        assertTrue("virtual keyboard should have SOURCE_KEYBOARD",
            (vkbd!!.sources and InputDevice.SOURCE_KEYBOARD) == InputDevice.SOURCE_KEYBOARD)
    }
}
