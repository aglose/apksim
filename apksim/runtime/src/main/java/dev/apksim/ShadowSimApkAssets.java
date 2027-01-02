package dev.apksim;

import android.content.res.ApkAssets;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.res.android.Registries;
import org.robolectric.shadows.ShadowArscApkAssets9;

/** ParsingPackageUtils checks the base APK for overlayable declarations when reading its manifest. */
@Implements(value = ApkAssets.class, isInAndroidSdk = false)
public class ShadowSimApkAssets extends ShadowArscApkAssets9 {
  @Implementation
  protected static boolean nativeDefinesOverlayable(long ptr) {
    return Registries.NATIVE_APK_ASSETS_REGISTRY.getNativeObject(ptr).definesOverlayable();
  }
}
