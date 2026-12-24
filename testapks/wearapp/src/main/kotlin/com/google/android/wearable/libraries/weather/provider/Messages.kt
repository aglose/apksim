package com.google.android.wearable.libraries.weather.provider

import android.os.Bundle
import android.os.Parcel
import android.os.Parcelable

/*
 * The classes a weather provider's answer names. The library that has them is Google's and not published, so these have its
 * names and the keys it reads, and nothing else of it.
 */
class WeatherState(val fields: Bundle) : Parcelable by fields {
  companion object {
    @JvmField val CREATOR = creator(::WeatherState)
  }
}

class WeatherDayState(val fields: Bundle) : Parcelable by fields {
  companion object {
    @JvmField val CREATOR = creator(::WeatherDayState)
  }
}

class WeatherAttribution(val fields: Bundle) : Parcelable by fields {
  companion object {
    @JvmField val CREATOR = creator(::WeatherAttribution)
  }
}

private inline fun <reified T> creator(crossinline make: (Bundle) -> T) = object : Parcelable.Creator<T> {
  override fun createFromParcel(source: Parcel): T = make(source.readBundle(WeatherState::class.java.classLoader)!!)
  override fun newArray(size: Int): Array<T?> = arrayOfNulls(size)
}
