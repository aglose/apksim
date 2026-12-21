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
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.foundation.AmbientMode
import androidx.wear.compose.foundation.lazy.TransformingLazyColumn
import androidx.wear.compose.foundation.lazy.rememberTransformingLazyColumnState
import androidx.wear.compose.foundation.rememberAmbientModeManager
import com.google.android.wearable.compat.WearableActivityController

class MainActivity : ComponentActivity() {
  private var ambient by mutableStateOf(false)
  private val controller by lazy {
    WearableActivityController("Crown", this, object : WearableActivityController.AmbientCallback() {
      override fun onEnterAmbient(details: Bundle) { ambient = true }
      override fun onExitAmbient() { ambient = false }
    })
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    controller.onCreate()
    controller.setAmbientEnabled()
    setContent { CrownList(ambient) }
  }

  override fun onResume() { super.onResume(); controller.onResume() }
  override fun onPause() { controller.onPause(); super.onPause() }
  override fun onStop() { controller.onStop(); super.onStop() }
  override fun onDestroy() { controller.onDestroy(); super.onDestroy() }
}

class ModernActivity : ComponentActivity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    setContent { CrownList(rememberAmbientModeManager().currentAmbientMode is AmbientMode.Ambient) }
  }
}

@Composable
private fun CrownList(ambient: Boolean) {
  val state = rememberTransformingLazyColumnState()
  val shape = if (LocalConfiguration.current.isScreenRound) "Round" else "Square"
  val style = TextStyle(color = Color.White, fontSize = 16.sp)
  Box(Modifier.fillMaxSize().background(if (ambient) Color.Black else Color(0xff154661)),
      contentAlignment = Alignment.Center) {
    if (ambient) {
      BasicText("Ambient ${state.anchorItemIndex}", style = style)
    } else {
      TransformingLazyColumn(
        modifier = Modifier.fillMaxSize(),
        state = state,
        contentPadding = PaddingValues(vertical = 88.dp),
      ) {
        items(50) { index ->
          BasicText("$shape row $index", Modifier.padding(vertical = 10.dp), style = style)
        }
      }
    }
  }
}
