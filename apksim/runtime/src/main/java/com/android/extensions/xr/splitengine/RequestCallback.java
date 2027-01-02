package com.android.extensions.xr.splitengine;

/** Hears the system's answer to a 3D renderer's request. */
@FunctionalInterface
public interface RequestCallback {
  void onResult(byte[] result);
}
