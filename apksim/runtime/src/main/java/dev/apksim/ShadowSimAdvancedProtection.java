package dev.apksim;

import android.Manifest;
import android.security.advancedprotection.AdvancedProtectionManager;
import java.util.concurrent.Executor;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowAdvancedProtectionManager;

/**
 * Advanced Protection queries a device guards with QUERY_ADVANCED_PROTECTION_MODE. Robolectric's shadow answers
 * without the check (issue 955).
 */
@Implements(AdvancedProtectionManager.class)
public class ShadowSimAdvancedProtection extends ShadowAdvancedProtectionManager {
  @Implementation
  @Override
  protected boolean isAdvancedProtectionEnabled() {
    PermissionGuards.need(Manifest.permission.QUERY_ADVANCED_PROTECTION_MODE);
    return super.isAdvancedProtectionEnabled();
  }

  @Implementation
  @Override
  protected void registerAdvancedProtectionCallback(Executor executor, AdvancedProtectionManager.Callback callback) {
    PermissionGuards.need(Manifest.permission.QUERY_ADVANCED_PROTECTION_MODE);
    super.registerAdvancedProtectionCallback(executor, callback);
  }

  @Implementation
  @Override
  protected void unregisterAdvancedProtectionCallback(AdvancedProtectionManager.Callback callback) {
    PermissionGuards.need(Manifest.permission.QUERY_ADVANCED_PROTECTION_MODE);
    super.unregisterAdvancedProtectionCallback(callback);
  }
}
