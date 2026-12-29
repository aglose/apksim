package dev.apksim.composeapp;

import androidx.test.services.storage.TestStorage;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import org.junit.runner.Description;
import org.junit.runner.Result;
import org.junit.runner.notification.Failure;
import org.junit.runner.notification.RunListener;

/** Opt in with -e listener to check what a JUnit reporter sees when the test handles HTTP 599. */
public final class ReplayListener extends RunListener {
  private final StringBuilder events = new StringBuilder();

  @Override public void testFailure(Failure failure) {
    events.append("failure ").append(failure.getDescription().getMethodName()).append(' ')
        .append(failure.getMessage()).append('\n');
  }

  @Override public void testFinished(Description test) {
    events.append("finished ").append(test.getMethodName()).append('\n');
  }

  @Override public void testRunFinished(Result result) throws IOException {
    events.append("run ").append(result.getRunCount()).append(" failed ").append(result.getFailureCount()).append('\n');
    try (OutputStream out = new TestStorage().openOutputFile("replay-listener.txt")) {
      out.write(events.toString().getBytes(StandardCharsets.UTF_8));
    }
  }
}
