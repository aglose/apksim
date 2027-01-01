package dev.apksim.composeapp

import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Build
import android.os.Looper
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.Collections
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The audio outputs AudioManager lists, and a call's way to them (AudioDevices.java, ShadowSimAudioManager): the
 * device probe reads what is there, these what happens when it changes.
 */
@RunWith(AndroidJUnit4::class)
class AudioDevicesTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext
  private val am = context.getSystemService(AudioManager::class.java)
  private val onApksim = Build.FINGERPRINT == "robolectric"

  private fun speaker() = am.availableCommunicationDevices.first { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }

  @After
  fun noCallDevice() = am.clearCommunicationDevice()

  /** Choosing the speaker for a call is speakerphone, and letting it go ends it. */
  @Suppress("DEPRECATION")
  @Test
  fun choosingTheSpeakerIsSpeakerphone() {
    assertFalse(am.isSpeakerphoneOn)
    assertTrue(am.setCommunicationDevice(speaker()))
    assertEquals(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, am.communicationDevice!!.type)
    assertTrue(am.isSpeakerphoneOn)
    am.clearCommunicationDevice()
    assertFalse(am.isSpeakerphoneOn)
  }

  /** A phone's call starts on the earpiece; the old speakerphone switch moves it, and listeners hear of each move. */
  @Suppress("DEPRECATION")
  @Test
  fun speakerphoneMovesTheCall() {
    assumeTrue("a phone's earpiece (the emulator has none)",
      am.availableCommunicationDevices.any { it.type == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE })
    val heard = mutableListOf<Int?>()
    val listener = AudioManager.OnCommunicationDeviceChangedListener { heard += it?.type }
    am.addOnCommunicationDeviceChangedListener({ it.run() }, listener)
    try {
      assertEquals(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE, am.communicationDevice!!.type)
      am.isSpeakerphoneOn = true
      assertEquals(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, am.communicationDevice!!.type)
      am.isSpeakerphoneOn = true
      am.isSpeakerphoneOn = false
      assertEquals(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE, am.communicationDevice!!.type)
      assertEquals(listOf<Int?>(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, AudioDeviceInfo.TYPE_BUILTIN_EARPIECE), heard)
    } finally {
      am.removeOnCommunicationDeviceChangedListener(listener)
    }
  }

  /** Turning speakerphone off ends the speaker's choice, not a headset's (AudioDeviceBroker keeps the app's request). */
  @Suppress("DEPRECATION")
  @Test
  fun speakerphoneOffKeepsAnotherDevice() {
    val other = am.availableCommunicationDevices.firstOrNull { it.type != AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
    assumeTrue("a call device beside the speaker (the emulator has none)", other != null)
    assertTrue(am.setCommunicationDevice(other!!))
    am.isSpeakerphoneOn = true
    assertTrue(am.setCommunicationDevice(other))
    am.isSpeakerphoneOn = false
    assertEquals(other, am.communicationDevice)
    // Let go, a call goes where the device sends it; a headset a test plugs in shows which of the two it is.
    if (!onApksim) return
    val own = context.createConfigurationContext(context.resources.configuration).getSystemService(AudioManager::class.java)
    val shadow = Class.forName("org.robolectric.shadow.api.Shadow").getMethod("extract", Any::class.java).invoke(null, own)!!
    shadow.javaClass.getMethod("setAvailableCommunicationDevices", List::class.java).invoke(shadow, listOf(other))
    assertTrue(own.setCommunicationDevice(other))
    own.isSpeakerphoneOn = false
    assertEquals(other, own.communicationDevice)
  }

  /** The devices there are come on the handler, after registerAudioDeviceCallback has returned. */
  @Test
  fun theFirstDeviceCallbackIsPosted() {
    val heard = Collections.synchronizedList(mutableListOf<Pair<Boolean, Int>>())
    val callback = object : AudioDeviceCallback() {
      override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) {
        heard += (Looper.myLooper() == Looper.getMainLooper()) to added.size
      }
    }
    InstrumentationRegistry.getInstrumentation().runOnMainSync {
      am.registerAudioDeviceCallback(callback, null)
      am.registerAudioDeviceCallback(callback, null)  // a second time is ignored
      assertEquals(emptyList<Pair<Boolean, Int>>(), heard.toList())
    }
    try {
      InstrumentationRegistry.getInstrumentation().waitForIdleSync()
      assertEquals(listOf(true to am.getDevices(AudioManager.GET_DEVICES_ALL).size), heard.toList())
    } finally {
      am.unregisterAudioDeviceCallback(callback)
    }
  }

  /** The same device each time it is listed, with an id of its own, and what plays media. */
  @Test
  fun devicesKeepTheirIdentity() {
    val outputs = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
    assertEquals(outputs.toList(), am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).toList())
    assertEquals(outputs.size, outputs.map { it.id }.toSet().size)
    val media = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).build()
    assertEquals(listOf(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER), am.getAudioDevicesForAttributes(media).map { it.type })
    assertEquals(am.getProperty(AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE).toInt(),
      AudioTrack.getNativeOutputSampleRate(AudioManager.STREAM_MUSIC))
  }

  /** An alarm cannot be silenced, media can. */
  @Test
  fun anAlarmKeepsItsMinimum() {
    val alarm = am.getStreamVolume(AudioManager.STREAM_ALARM)
    val music = am.getStreamVolume(AudioManager.STREAM_MUSIC)
    try {
      am.setStreamVolume(AudioManager.STREAM_ALARM, 0, 0)
      am.setStreamVolume(AudioManager.STREAM_MUSIC, 0, 0)
      assertEquals(1, am.getStreamVolume(AudioManager.STREAM_ALARM))
      assertEquals(0, am.getStreamVolume(AudioManager.STREAM_MUSIC))
    } finally {
      am.setStreamVolume(AudioManager.STREAM_ALARM, alarm, 0)
      am.setStreamVolume(AudioManager.STREAM_MUSIC, music, 0)
    }
  }

  /** What a test says through Robolectric's shadow stands, "none" too. */
  @Test
  fun devicesATestSetsWin() {
    assumeTrue("Robolectric's shadows", onApksim)
    val own = context.createConfigurationContext(context.resources.configuration).getSystemService(AudioManager::class.java)
    val shadow = Class.forName("org.robolectric.shadow.api.Shadow").getMethod("extract", Any::class.java).invoke(null, own)!!
    val one = own.getDevices(AudioManager.GET_DEVICES_OUTPUTS).takeLast(1)
    shadow.javaClass.getMethod("setOutputDevices", List::class.java).invoke(shadow, one)
    assertEquals(one, own.getDevices(AudioManager.GET_DEVICES_ALL).toList())
    shadow.javaClass.getMethod("setOutputDevices", List::class.java).invoke(shadow, emptyList<AudioDeviceInfo>())
    assertEquals(0, own.getDevices(AudioManager.GET_DEVICES_OUTPUTS).size)
    shadow.javaClass.getMethod("setAvailableCommunicationDevices", List::class.java).invoke(shadow, emptyList<AudioDeviceInfo>())
    assertEquals(emptyList<AudioDeviceInfo>(), own.availableCommunicationDevices)
  }
}
