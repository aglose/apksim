package dev.apksim.watchface

import android.annotation.SuppressLint
import android.os.Binder
import android.os.Parcel
import androidx.wear.watchface.control.IInteractiveWatchFace
import androidx.wear.watchface.control.IPendingInteractiveWatchFace
import androidx.wear.watchface.control.IWatchFaceInstanceServiceStub
import androidx.wear.watchface.control.WatchFaceControlService
import androidx.wear.watchface.control.data.CrashInfoParcel
import androidx.wear.watchface.control.data.WallpaperInteractiveWatchFaceInstanceParams
import java.io.File
import kotlinx.coroutines.MainScope

/**
 * The library's control service. While the file that the property watchface.late names is there, it says that a face is made only once the
 * file is gone, and prints when the caller asks to release that face.
 */
@SuppressLint("RestrictedApi")
class LateControl : WatchFaceControlService() {
  override fun createServiceStub() = object : IWatchFaceInstanceServiceStub(this@LateControl, MainScope()) {
    override fun getOrCreateInteractiveWatchFace(params: WallpaperInteractiveWatchFaceInstanceParams, callback: IPendingInteractiveWatchFace): IInteractiveWatchFace? {
      val late = System.getProperty("watchface.late")?.let(::File)
      return super.getOrCreateInteractiveWatchFace(params, if (late?.exists() == true) Late(late, callback) else callback)
    }
  }

  private class Late(private val file: File, private val callback: IPendingInteractiveWatchFace) : IPendingInteractiveWatchFace.Stub() {
    override fun getApiVersion() = IPendingInteractiveWatchFace.API_VERSION

    override fun onInteractiveWatchFaceCreated(made: IInteractiveWatchFace) {
      println("late face: made")
      val told = object : Binder() {
        override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
          if (code == RELEASE) println("late face: released")
          return made.asBinder().transact(code, data, reply, flags)
        }
      }
      Thread {
        while (file.exists()) Thread.sleep(50)
        callback.onInteractiveWatchFaceCreated(IInteractiveWatchFace.Stub.asInterface(told))
        println("late face: told")
      }.start()
    }

    override fun onInteractiveWatchFaceCrashed(crash: CrashInfoParcel) = callback.onInteractiveWatchFaceCrashed(crash)
  }

  private companion object {
    /** IInteractiveWatchFace.Stub.TRANSACTION_release, which only its package sees. */
    const val RELEASE = 12
  }
}
