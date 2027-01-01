package fixture;

import java.util.Arrays;

public final class Checks {
  public static String run() throws InterruptedException {
    String[] failure = {""};
    Thread worker = new Thread() {
      @Override public void run() {
        failure[0] = checkCurrentThread();
      }
    };
    worker.start();
    worker.join(5000);
    if (worker.isAlive()) return "stack trace worker did not finish";
    if (worker.getStackTrace().length != 0) return "terminated thread has a stack trace";
    return failure[0];
  }

  static String checkCurrentThread() {
    StackTraceElement[] trace = capture();
    if (trace.length < 5
        || !trace[0].getClassName().equals("dalvik.system.VMStack")
        || !trace[0].getMethodName().equals("getThreadStackTrace")
        || !trace[0].isNativeMethod()
        || !trace[1].getClassName().equals("java.lang.Thread")
        || !trace[1].getMethodName().equals("getStackTrace")
        || !trace[2].getMethodName().equals("capture")
        || !trace[3].getMethodName().equals("checkCurrentThread")
        || !trace[4].getMethodName().equals("run")) {
      return "unexpected current-thread stack: " + Arrays.toString(trace) + '\n';
    }
    return "";
  }

  private static StackTraceElement[] capture() {
    return Thread.currentThread().getStackTrace();
  }
}
