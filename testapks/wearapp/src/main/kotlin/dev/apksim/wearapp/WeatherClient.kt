package dev.apksim.wearapp

import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Binder
import android.os.Bundle
import android.os.IBinder
import android.os.Parcel
import com.google.android.wearable.libraries.weather.provider.WeatherAttribution
import com.google.android.wearable.libraries.weather.provider.WeatherDayState
import com.google.android.wearable.libraries.weather.provider.WeatherState
import java.time.LocalTime
import java.time.ZonedDateTime

/** A client of the watch's weather provider, as the Watch Face Format's runtime is one: it binds, asks, and unbinds. */
class WeatherClient(private val context: Context) {
  private val receiver get() = Bundle().apply { putParcelable("clientComponentName", ComponentName(context, WeatherReceiver::class.java)) }

  fun get(answer: (Weather?, String?) -> Unit) = call(4, Bundle(), "IGetWeatherCallback") { data, error ->
    answer(data?.let(::Weather), error?.run { "error ${getInt("errorCode")} ${getString("errorMessage")}" })
  }

  fun register(done: () -> Unit) = call(3, receiver, "IRegisterForUpdatesCallback") { _, _ -> done() }

  fun unregister(done: () -> Unit) = call(5, receiver, "IUnregisterFromUpdatesCallback") { _, _ -> done() }

  private fun call(code: Int, message: Bundle, callback: String, answer: (Bundle?, Bundle?) -> Unit) {
    val service = ComponentName("com.google.android.wearable.dwf.weather", "com.google.android.wearable.dwf.weather.service.WeatherProviderService")
    val connection = object : ServiceConnection {
      override fun onServiceConnected(name: ComponentName, binder: IBinder) {
        val data = Parcel.obtain()
        data.writeInterfaceToken("$LIBRARY.IWeatherProviderService")
        data.writeInt(1)
        data.writeBundle(message)
        data.writeStrongBinder(object : Binder() {
          override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
            data.enforceInterface("$LIBRARY.$callback")
            val m = if (data.dataAvail() > 0 && data.readInt() != 0) data.readBundle(WeatherState::class.java.classLoader) else null
            context.unbindService(connection())
            if (code == 2) answer(m, null) else answer(null, m)
            return true
          }
        })
        binder.transact(code, data, null, IBinder.FLAG_ONEWAY)
        data.recycle()
      }

      override fun onServiceDisconnected(name: ComponentName) {}

      private fun connection() = this
    }
    if (!context.bindService(Intent().setComponent(service), Context.BIND_AUTO_CREATE, context.mainExecutor, connection)) {
      answer(null, Bundle().apply { putString("errorMessage", "no weather provider") })
    }
  }

  companion object {
    private const val LIBRARY = "com.google.android.wearable.libraries.weather.provider"
  }
}

/** An answer, read as the runtime reads it: an hour is the last to have begun, a day the last by its date, if not over. */
class Weather(private val data: Bundle) {
  private val hours = data.getParcelableArrayList("timeline", WeatherState::class.java)!!.map { it.fields }
  private val days = data.getParcelableArrayList("dayForecasts", WeatherDayState::class.java)!!.map { it.fields }
  private val unit = when (data.getInt("temperatureUnit")) { 1 -> "C"; 2 -> "F"; else -> "?" }

  fun hour(n: Long): String {
    val t = ZonedDateTime.now().plusHours(n)
    val h = hours.lastOrNull { !it.time("validityBegin").isAfter(t) }?.takeIf { !it.time("validityEnd").isBefore(t) } ?: return "none"
    return "${h.getInt("weatherCondition")} ${h.getString("weatherConditionName")} ${h.getInt("temperature")}$unit" +
      " precip ${h.getInt("chanceOfPrecipitation")} uv ${h.getInt("uvIndex")}"
  }

  fun isDay(): Boolean = hours[0].getBoolean("isDay")

  fun day(n: Long): String {
    val t = ZonedDateTime.now().plusDays(n)
    val d = days.lastOrNull { !it.time("date").isAfter(t) }?.takeIf { !it.time("date").with(LocalTime.MAX).isBefore(t) } ?: return "none"
    return "${d.getString("weatherConditionName")}, ${d.getString("weatherConditionNightName")} at night," +
      " ${d.getInt("temperatureHigh")} to ${d.getInt("temperatureLow")}$unit precip ${d.getInt("chanceOfPrecipitation")}"
  }

  fun source() = data.getParcelable("attribution", WeatherAttribution::class.java)!!.fields.getString("provider")

  private fun Bundle.time(key: String) = ZonedDateTime.parse(getString(key))
}

/** Told that the weather is another one: it comes without the weather. */
class WeatherReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    if (intent.action == "com.google.wear.weather.WEATHER_DATA_UPDATED") listener?.invoke()
  }

  companion object {
    var listener: (() -> Unit)? = null
  }
}
