package dev.apksim.art;

/** An unmanaged user with no lock credential. The manager can outlive a permission grant. */
final class DevicePolicy {
  static final String TYPE = "Landroid/app/admin/DevicePolicyManager;";

  private DevicePolicy() {}

  private static void need(Vm vm, String permission) {
    if (vm.framework.context.permission(permission) != 0)
      throw new Vm.Thrown(new SecurityException("requires " + permission));
  }

  static Object call(Vm vm, String method) {
    return switch (method) {
      case "getPasswordComplexity()I" -> {
        need(vm, "android.permission.REQUEST_PASSWORD_COMPLEXITY");
        yield 0; // PASSWORD_COMPLEXITY_NONE, as KeyguardManager.isDeviceSecure() is false
      }
      case "getNearbyAppStreamingPolicy()I", "getNearbyNotificationStreamingPolicy()I" -> {
        need(vm, "android.permission.READ_NEARBY_STREAMING_POLICY");
        yield 0; // NEARBY_STREAMING_NOT_CONTROLLED_BY_POLICY
      }
      // Neither read permission confers administration rights. This device has no owner or active admin.
      case "setRequiredPasswordComplexity(I)V", "setNearbyAppStreamingPolicy(I)V",
           "setNearbyNotificationStreamingPolicy(I)V", "setUsbDataSignalingEnabled(Z)V",
           "setCameraDisabled(Landroid/content/ComponentName;Z)V", "setScreenCaptureDisabled(Landroid/content/ComponentName;Z)V",
           "setStatusBarDisabled(Landroid/content/ComponentName;Z)Z", "setMaximumTimeToLock(Landroid/content/ComponentName;J)V",
           "lockNow()V", "lockNow(I)V" -> throw new Vm.Thrown(new SecurityException("Caller is not a device administrator"));
      default -> Platform.MISSING; // fixed unmanaged-device answers remain in answers.txt
    };
  }
}
