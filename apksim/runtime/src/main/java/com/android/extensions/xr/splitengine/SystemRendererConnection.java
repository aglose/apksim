package com.android.extensions.xr.splitengine;

import android.graphics.SurfaceTexture;
import android.os.SharedMemory;
import android.view.Surface;

/** The 3D renderer's way to the system's compositor. Nothing is drawn: what it sends is dropped. */
public final class SystemRendererConnection {
  public BufferHandle registerBuffer(SharedMemory sharedMemory) {
    return new BufferHandle();
  }

  public void processRegion(BufferHandle bufferHandle, int offsetBytes, int regionLengthBytes) {}

  public Surface createExternalTextureSurface(long[] textureIds) {
    return new Surface(new SurfaceTexture(false));
  }

  public void setExternalTextureSurfaceSize(long textureId, int width, int height) {}

  public void sendRequest(byte[] data, RequestCallback callback) {}

  public void addMessageGroupCallback(MessageGroupCallback callback) {}
}
