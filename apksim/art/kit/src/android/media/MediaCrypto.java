package android.media;

import java.util.UUID;

/** This device has no DRM scheme that could decrypt anything. */
public final class MediaCrypto {
  public MediaCrypto(UUID uuid, byte[] initData) throws MediaCryptoException { throw new MediaCryptoException("Failed to instantiate crypto object."); }
  public static boolean isCryptoSchemeSupported(UUID uuid) { return false; }
}
