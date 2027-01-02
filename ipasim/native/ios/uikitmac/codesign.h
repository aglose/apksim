// Entitlement sanitization and ad-hoc code signing for iOS-on-Mac (UIKitForMac) bundles.
// Strips restricted entitlements that fail ad-hoc signing, adds task/dyld entitlements
// needed by libapksim_ios_shim.dylib, and signs nested code bottom-up via posix_spawn.
#ifndef APKSIM_IOS_UIKITMAC_CODESIGN_H
#define APKSIM_IOS_UIKITMAC_CODESIGN_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Extracts embedded entitlements from a Mach-O executable or .app bundle using Security.framework.
/// Returns an empty dictionary if the target is unsigned or has no embedded entitlements.
NSDictionary<NSString *, id> *apksim_codesign_read_entitlements(NSString *bundleOrBinaryPath);

/// Returns a sanitized entitlements dictionary safe for ad-hoc iOS-on-Mac execution with
/// DYLD_INSERT_LIBRARIES injection. Strips restricted provisioning-tied entitlements while
/// preserving safe capabilities, and adds get-task-allow, disable-library-validation,
/// allow-dyld-environment-variables, and loopback network entitlements.
NSDictionary<NSString *, id> *apksim_codesign_sanitize_entitlements(
    NSDictionary<NSString *, id> * _Nullable rawEntitlements,
    BOOL forAppExtension);

/// Removes embedded.mobileprovision files, signs all nested dylibs/frameworks/appex/xpc
/// bottom-up, and ad-hoc signs the main .app bundle with sanitized entitlements.
/// Never invokes a shell; uses posix_spawn with explicit argv arrays.
BOOL apksim_codesign_resign_app_bundle(NSString *appBundlePath, NSError * _Nullable * _Nullable errorOut);

/// Ensures a standalone dylib (such as libapksim_ios_shim.dylib) has a valid code signature.
/// If unsigned or invalid, ad-hoc signs it in place when writable.
BOOL apksim_codesign_ensure_dylib_signed(NSString *dylibPath, NSError * _Nullable * _Nullable errorOut);

NS_ASSUME_NONNULL_END

#endif  // APKSIM_IOS_UIKITMAC_CODESIGN_H
