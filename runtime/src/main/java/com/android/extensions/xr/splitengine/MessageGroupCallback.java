package com.android.extensions.xr.splitengine;

/** Hears that the system has read a group of the 3D renderer's messages. */
@FunctionalInterface
public interface MessageGroupCallback {
  void onMessageGroupComplete(int group);
}
