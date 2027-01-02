package dev.apksim.composeapp

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.IntentSender
import android.os.Bundle
import android.os.Parcel
import android.os.UserHandle
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

/** An IntentSender crosses a Parcel, as in an Intent's extra or a service's answer, and is the same one after. */
@RunWith(AndroidJUnit4::class)
class IntentSenderParcelTest {
  private val context = ApplicationProvider.getApplicationContext<Context>()
  private val pending = PendingIntent.getActivity(
    context, 7, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE,
  )
  private val sender = pending.intentSender

  private fun <T> across(write: (Parcel) -> Unit, read: (Parcel) -> T): T {
    val parcel = Parcel.obtain()
    try {
      write(parcel)
      parcel.writeInt(42)
      parcel.setDataPosition(0)
      val there = read(parcel)
      assertEquals("what is written after it", 42, parcel.readInt())
      return there
    } finally {
      parcel.recycle()
    }
  }

  @Test fun byItself() = assertEquals(sender, across({ sender.writeToParcel(it, 0) }, IntentSender.CREATOR::createFromParcel))

  @Test fun inABundle() {
    val there = across({ it.writeBundle(Bundle().apply { putParcelable("sender", sender) }) }) {
      it.readBundle(IntentSender::class.java.classLoader)!!.getParcelable("sender", IntentSender::class.java)
    }
    assertEquals(sender, there)
    assertEquals(context.packageName, there!!.creatorPackage)
    assertEquals(pending.creatorUid, there.creatorUid)
    assertEquals(UserHandle.getUserHandleForUid(pending.creatorUid), there.creatorUserHandle)
  }

  @Test fun none() {
    assertNull(across({ IntentSender.writeIntentSenderOrNullToParcel(null, it) }, IntentSender::readIntentSenderOrNullFromParcel))
    assertEquals(sender, across({ IntentSender.writeIntentSenderOrNullToParcel(sender, it) }, IntentSender::readIntentSenderOrNullFromParcel))
  }
}
