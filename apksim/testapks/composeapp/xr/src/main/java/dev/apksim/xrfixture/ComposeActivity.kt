package dev.apksim.xrfixture

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.Button
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.unit.dp
import androidx.xr.compose.platform.LocalSession
import androidx.xr.compose.platform.LocalSpatialCapabilities
import androidx.xr.compose.spatial.Orbiter
import androidx.xr.compose.spatial.OrbiterPosition
import androidx.xr.compose.spatial.Subspace
import androidx.xr.compose.subspace.SpatialPanel
import androidx.xr.compose.subspace.SpatialRow
import androidx.xr.compose.subspace.layout.SubspaceModifier
import androidx.xr.compose.subspace.layout.height
import androidx.xr.compose.subspace.layout.width
import androidx.xr.scenecore.scene

/** The same ideas with Compose for XR: two spatial panels in a row in Full Space, the second with an orbiter; plain UI in Home Space. */
open class ComposeActivity : ComponentActivity() {
  override fun onCreate(state: Bundle?) {
    super.onCreate(state)
    setContent {
      if (LocalSpatialCapabilities.current.isSpatialUiEnabled) {
        Subspace {
          SpatialRow {
            SpatialPanel(SubspaceModifier.width(420.dp).height(360.dp)) { Counter("First") }
            SpatialPanel(SubspaceModifier.width(420.dp).height(360.dp)) {
              Counter("Second")
              Orbiter(OrbiterPosition.BottomCenter()) { Surface { Text("Orbiter") } }
            }
          }
        }
      } else {
        val session = LocalSession.current
        Surface {
          Column {
            Text("Compose in Home Space")
            Button({ session?.scene?.requestFullSpaceMode() }) { Text("Expand") }
            Button({ startActivity(Intent(this@ComposeActivity, DeclaredActivity::class.java)) }) { Text("Declared") }
          }
        }
      }
    }
  }
}

/** The same, in Full Space from its start by its manifest entry. */
class DeclaredActivity : ComposeActivity()

@androidx.compose.runtime.Composable
private fun Counter(name: String) {
  var count by remember { mutableIntStateOf(0) }
  Surface {
    Column {
      Text("$name $count")
      Button({ count++ }) { Text("Add to $name") }
    }
  }
}
