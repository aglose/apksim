package dev.apksim.platformfixture;

import android.app.job.JobParameters;
import android.app.job.JobService;

public class Work extends JobService {
  @Override public boolean onStartJob(JobParameters params) { return false; }
  @Override public boolean onStopJob(JobParameters params) { return false; }
}
