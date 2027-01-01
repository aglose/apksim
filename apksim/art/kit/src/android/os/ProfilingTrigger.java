package android.os;

/** An app's request for profiling when a system event occurs. This device has no profiler. */
public final class ProfilingTrigger {
  public static final int TRIGGER_TYPE_NONE = 0, TRIGGER_TYPE_APP_FULLY_DRAWN = 1, TRIGGER_TYPE_ANR = 2,
      TRIGGER_TYPE_APP_REQUEST_RUNNING_TRACE = 3, TRIGGER_TYPE_KILL_FORCE_STOP = 4, TRIGGER_TYPE_KILL_RECENTS = 5,
      TRIGGER_TYPE_KILL_TASK_MANAGER = 6, TRIGGER_TYPE_OOM = 7, TRIGGER_TYPE_ANOMALY = 8,
      TRIGGER_TYPE_KILL_EXCESSIVE_CPU_USAGE = 9, TRIGGER_TYPE_COLD_START = 10, TRIGGER_TYPE_APP_COMPAT = 11;

  private final int type, hours;
  private ProfilingTrigger(int type, int hours) { this.type = type; this.hours = hours; }
  public int getTriggerType() { return type; }
  public int getRateLimitingPeriodHours() { return hours; }

  public static final class Builder {
    private final int type;
    private int hours;
    public Builder(int type) {
      if (type <= TRIGGER_TYPE_NONE || type > TRIGGER_TYPE_APP_COMPAT) throw new IllegalArgumentException("Invalid trigger type");
      this.type = type;
    }
    public Builder setRateLimitingPeriodHours(int hours) {
      if (hours < 0) throw new IllegalArgumentException("Negative rate limiting period");
      this.hours = hours;
      return this;
    }
    public ProfilingTrigger build() { return new ProfilingTrigger(type, hours); }
  }
}
