package android.app.job;

import android.app.Service;
import android.os.Binder;
import android.os.IBinder;

/** Lets a service that is no JobService run jobs, through the binder it gives from onBind. */
public abstract class JobServiceEngine {
  private final class Local extends Binder {
    boolean start(JobParameters params) { return onStartJob(params); }
    boolean stop(JobParameters params) { return onStopJob(params); }
  }
  private final Local binder = new Local();
  public JobServiceEngine(Service service) {
    if (service == null) throw new NullPointerException();
  }
  public final IBinder getBinder() { return binder; }
  public abstract boolean onStartJob(JobParameters params);
  public abstract boolean onStopJob(JobParameters params);
  public void jobFinished(JobParameters params, boolean again) {
    if (params == null) throw new NullPointerException("params");
    finished(params, again);
  }
  private static native void finished(JobParameters params, boolean again);
}
