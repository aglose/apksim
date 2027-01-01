// Control command dispatcher, device/window state management, Mach stats, settle,
// logcat tee, and container export/import for libapksim_ios_shim.dylib.
#ifndef APKSIM_IOS_UIKITMAC_SHIM_CONTROLS_H
#define APKSIM_IOS_UIKITMAC_SHIM_CONTROLS_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ApksimShimConfig : NSObject
@property (nonatomic, copy, nullable) NSString *dataDir;
@property (nonatomic, copy, nullable) NSString *bundleId;
@property (nonatomic, copy, nullable) NSString *appPath;
@property (nonatomic, copy, nullable) NSString *deviceName;
@property (nonatomic, copy, nullable) NSString *appearance;
@property (nonatomic, copy, nullable) NSString *locale;
@property (nonatomic, copy, nullable) NSString *timezone;
@property (nonatomic, copy, nullable) NSString *windowMode;
@property (nonatomic, copy, nullable) NSString *initialShotPath;
@property (nonatomic, copy, nullable) NSString *location;
@property (nonatomic, copy, nullable) NSString *permissions;
@property (nonatomic, copy, nullable) NSString *biometrics;
@property (nonatomic, assign) BOOL headless;
@property (nonatomic, assign) BOOL exitAfterFirstFrame;
@property (nonatomic, assign) int maxFps;
@end

/// Initializes control state from parsed APKSIM_IOS_* environment configuration.
void apksim_shim_controls_init(ApksimShimConfig * _Nullable cfg);

/// Applies --locale, before the app reads it. Without one, undoes what the --locale of an earlier run left in this data
/// slot, and only that: an app may keep a language of its own under the same key.
void apksim_shim_controls_apply_launch_locale(NSString * _Nullable tag);

/// Installs (or retries installing) runtime hooks for CoreLocation, LocalAuthentication,
/// CoreBluetooth, and UserNotifications if those frameworks are loaded in the process.
void apksim_shim_controls_install_service_hooks(void);

/// Applies initial appearance, device window geometry, and headless/window policy
/// once UIKit has created its window scene. Safe to call on main thread.
void apksim_shim_controls_apply_initial_window_state(void);

/// Installs the non-blocking stderr/NSLog tee so `logcat on|off` controls app log
/// output while always passing `[apksim]` lifecycle lines directly to original stderr.
void apksim_shim_controls_install_logcat(void);

/// Backend callback matching ApksimBackend.handle_command in native/ios/common/ios_protocol.h.
/// Returns 0 for normal reply, or 1 to send reply and trigger clean process shutdown.
int apksim_shim_controls_handle(void * _Nullable ctx,
                                const char *raw_line,
                                int argc,
                                char * _Nonnull * _Nonnull argv,
                                char *reply_buf,
                                size_t reply_cap,
                                char * _Nullable * _Nullable heap_reply);

/// Copies the recorded exit reason (e.g. "quit command" or custom `quit WHY...`) into buf.
void apksim_shim_controls_copy_quit_reason(char *buf, size_t cap);

/// Restores original stderr fd and flushes logcat tee on shutdown.
void apksim_shim_controls_shutdown(void);

NS_ASSUME_NONNULL_END

#endif  // APKSIM_IOS_UIKITMAC_SHIM_CONTROLS_H
