package dev.apksim.composeapp

import kotlinx.coroutines.delay

/**
 * A use case of the app's own code, for MockkTest: a final class whose suspend function suspends (a state machine).
 * The app has no kotlin-reflect and its test APK has (MockK brings it), so only the test side reads this class's
 * `@kotlin.Metadata`: MockK tells a suspend function from a Java method ending in a Continuation by it.
 */
class Greeter {
  suspend fun greet(name: String): String {
    delay(1)
    return "Hello, $name"
  }
}
