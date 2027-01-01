package dev.apksim.wearapp

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.sp

/** The weather a watch face gets, asked for again at each update (scripts/wear-weather-check.sh). */
class WeatherActivity : ComponentActivity() {
  private val client = WeatherClient(this)
  private var lines by mutableStateOf(listOf("waiting"))
  private var updates by mutableIntStateOf(0)

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    WeatherReceiver.listener = {
      updates++
      load()
    }
    client.register(::load)
    setContent {
      Column(Modifier.fillMaxSize().background(Color.Black), Arrangement.Center, Alignment.CenterHorizontally) {
        (lines + "updates $updates").forEach { BasicText(it, style = TextStyle(color = Color.White, fontSize = 11.sp)) }
      }
    }
  }

  private fun load() = client.get { weather, error ->
    lines = if (weather == null) listOf("$error") else listOf("now ${weather.hour(0)}", "hour 3 ${weather.hour(3)}",
      "day 0 ${weather.day(0)}", "day 2 ${weather.day(2)}", "from ${weather.source()}, ${if (weather.isDay()) "by day" else "by night"}")
  }

  override fun onDestroy() {
    WeatherReceiver.listener = null
    client.unregister {}
    super.onDestroy()
  }
}
