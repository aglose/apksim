package dev.apksim.composeapp;

import androidx.test.platform.app.InstrumentationRegistry;
import androidx.test.services.storage.TestStorage;
import java.io.IOException;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import org.junit.runner.Description;
import org.junit.runner.Result;
import org.junit.runner.notification.Failure;
import org.junit.runner.notification.RunListener;

/** Opt in with -e listener to check what a JUnit reporter sees when the test handles HTTP 599. */
public final class ReplayListener extends RunListener {
  private final StringBuilder events = new StringBuilder();

  private void missIn(String callback) throws IOException {
    if (!callback.equals(InstrumentationRegistry.getArguments().getString("replayMissIn"))) return;
    HttpURLConnection connection = (HttpURLConnection) new URL("https://api.apksim.test/" + callback).openConnection();
    try {
      events.append(callback).append(' ').append(connection.getResponseCode()).append('\n');
    } finally {
      connection.disconnect();
    }
  }

  @Override public void testFailure(Failure failure) {
    events.append("failure ").append(failure.getDescription().getMethodName()).append(' ')
        .append(failure.getMessage()).append('\n');
  }

  @Override public void testFinished(Description test) throws IOException {
    if (events.length() == 0) missIn("testFinished");
    events.append("finished ").append(test.getMethodName()).append('\n');
  }

  @Override public void testRunFinished(Result result) throws IOException {
    missIn("testRunFinished");
    events.append("run ").append(result.getRunCount()).append(" failed ").append(result.getFailureCount()).append('\n');
    try (OutputStream out = new TestStorage().openOutputFile("replay-listener.txt")) {
      out.write(events.toString().getBytes(StandardCharsets.UTF_8));
    }
  }
}
