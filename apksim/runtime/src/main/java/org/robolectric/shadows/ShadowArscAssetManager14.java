package org.robolectric.shadows;

// apksim's copy of Robolectric 4.18.1's ShadowArscAssetManager14, ahead of it on the class path. Two changes:
// nativeSetConfiguration stores the API 34+ grammaticalGender on the target CppAssetManager2 instead of dropping it,
// so AConfiguration_fromAssetManager (dev.apksim.NativeAssets / native/aconfig.c) reads the per-AssetManager gender
// for configuration contexts as well as the Application's own AssetManager. nativeContainsAllocatedTable checks
// the backing buffers of the resource tables when the framework parses a package.

import android.content.res.ApkAssets;
import android.content.res.AssetManager;
import javax.annotation.Nonnull;
import javax.annotation.Nullable;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.res.android.CppAssetManager2;

@Implements(
    value = AssetManager.class,
    minSdk = 34,
    shadowPicker = ShadowAssetManager.Picker.class)
public class ShadowArscAssetManager14 extends ShadowArscAssetManager10 {

  @Implementation
  protected static boolean nativeContainsAllocatedTable(long ptr) {
    var assets = AssetManagerFromLong(ptr).GetApkAssets();
    if (assets != null) for (var apk : assets) if (apk.hasAllocatedTable()) return true;
    return false;
  }

  @Implementation(minSdk = 34, maxSdk = 34)
  protected static void nativeSetConfiguration(
      long ptr,
      int mcc,
      int mnc,
      @Nullable String locale,
      int orientation,
      int touchscreen,
      int density,
      int keyboard,
      int keyboard_hidden,
      int navigation,
      int screen_width,
      int screen_height,
      int smallest_screen_width_dp,
      int screen_width_dp,
      int screen_height_dp,
      int screen_layout,
      int ui_mode,
      int color_mode,
      int grammaticalGender,
      int major_version) {
    ShadowArscAssetManager10.nativeSetConfiguration(
        ptr,
        mcc,
        mnc,
        locale,
        orientation,
        touchscreen,
        density,
        keyboard,
        keyboard_hidden,
        navigation,
        screen_width,
        screen_height,
        smallest_screen_width_dp,
        screen_width_dp,
        screen_height_dp,
        screen_layout,
        ui_mode,
        color_mode,
        major_version);
    CppAssetManager2 assetManager = AssetManagerFromLong(ptr);
    if (assetManager != null) {
      assetManager.SetGrammaticalGender(grammaticalGender);
    }
  }

  @Implementation(minSdk = 35, maxSdk = 36)
  protected static void nativeSetConfiguration(
      long ptr,
      int mcc,
      int mnc,
      @Nullable String defaultLocale,
      @Nonnull String[] locales,
      int orientation,
      int touchscreen,
      int density,
      int keyboard,
      int keyboardHidden,
      int navigation,
      int screenWidth,
      int screenHeight,
      int smallestScreenWidthDp,
      int screenWidthDp,
      int screenHeightDp,
      int screenLayout,
      int uiMode,
      int colorMode,
      int grammaticalGender,
      int majorVersion,
      boolean forceRefresh) {
    String localeToUse = (locales != null && locales.length != 0) ? locales[0] : defaultLocale;
    nativeSetConfiguration(
        ptr,
        mcc,
        mnc,
        localeToUse,
        orientation,
        touchscreen,
        density,
        keyboard,
        keyboardHidden,
        navigation,
        screenWidth,
        screenHeight,
        smallestScreenWidthDp,
        screenWidthDp,
        screenHeightDp,
        screenLayout,
        uiMode,
        colorMode,
        grammaticalGender,
        majorVersion);
  }

  @Implementation(minSdk = 37)
  protected static void nativeSetConfiguration(
      long ptr,
      int mcc,
      int mnc,
      @Nullable String defaultLocale,
      @Nonnull String[] locales,
      int orientation,
      int touchscreen,
      int density,
      int keyboard,
      int keyboardHidden,
      int navigation,
      int screenWidth,
      int screenHeight,
      int smallestScreenWidthDp,
      int screenWidthDp,
      int screenHeightDp,
      int screenLayout,
      int uiMode,
      int colorMode,
      int grammaticalGender,
      int majorVersion,
      int minorVersion,
      boolean forceRefresh) {
    nativeSetConfiguration(
        ptr,
        mcc,
        mnc,
        defaultLocale,
        locales,
        orientation,
        touchscreen,
        density,
        keyboard,
        keyboardHidden,
        navigation,
        screenWidth,
        screenHeight,
        smallestScreenWidthDp,
        screenWidthDp,
        screenHeightDp,
        screenLayout,
        uiMode,
        colorMode,
        grammaticalGender,
        majorVersion,
        forceRefresh);
  }

  @Implementation(minSdk = 35, maxSdk = 37)
  protected static void nativeSetApkAssets(
      long ptr, @Nonnull ApkAssets[] apkAssets, boolean invalidateCaches, boolean preset) {
    ShadowArscAssetManager10.nativeSetApkAssets(ptr, apkAssets, invalidateCaches);
  }

  @Implementation(minSdk = 10000, methodName = "nativeSetApkAssets")
  protected static int nativeSetApkAssetsPostCinnamonBun(
      long ptr, @Nonnull ApkAssets[] apkAssets, boolean invalidateCaches, boolean preset) {
    ShadowArscAssetManager10.nativeSetApkAssets(ptr, apkAssets, invalidateCaches);
    return 0;
  }
}
