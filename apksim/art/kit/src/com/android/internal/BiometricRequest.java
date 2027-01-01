package com.android.internal;

import android.os.CancellationSignal;

/** One authentication attempt. Keep the crypto object and callback dispatch in the guest. */
public abstract class BiometricRequest {
  public abstract void success(int type);
  public abstract void failure();
  public abstract void error(int code, String message);
  public native void start(String title, int authenticators, CancellationSignal cancel, Runnable negative, boolean legacy);
}
