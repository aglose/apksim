package dev.apksim;

/**
 * How a control command says that it did not do what it was asked: where it finds that out, it returns
 * {@code Answers.failed("no window")} instead of {@code "no window"}. The answer's text is what it was, for whoever
 * reads it; {@code checked COMMAND} (Control) also says that it failed. A command that throws has failed as well, and one
 * answered later, from Host's loop, calls {@link Control.Pending#fail}.
 *
 * <p>The mark is on the string object, not on its text: an app's own text that reads like a failure is none, and a
 * command that calls another and answers something else has not failed because that one did. So the command returns the
 * string it got here as it is: one that puts it into a longer answer marks that one.
 */
public final class Answers {
  /** The last failure on this thread. A command runs and is answered on one thread, and its answer is asked about at once. */
  private static final ThreadLocal<String> LAST = new ThreadLocal<>();

  private Answers() {}

  /** `answer`, marked as a failure. */
  public static String failed(String answer) {
    String marked = new String(answer);  // a string of its own: a literal is one object for everybody who writes it
    LAST.set(marked);
    return marked;
  }

  /** Whether `answer` is what {@link #failed} returned last on this thread. */
  static boolean isFailed(String answer) {
    return answer != null && answer == LAST.get();
  }
}
