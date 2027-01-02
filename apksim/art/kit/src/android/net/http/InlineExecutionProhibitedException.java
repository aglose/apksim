package android.net.http;

import java.util.concurrent.RejectedExecutionException;

/** The executor of a request ran a callback on the thread that gave it. */
public final class InlineExecutionProhibitedException extends RejectedExecutionException {
  public InlineExecutionProhibitedException() { super("Inline execution is prohibited for this request"); }
}
