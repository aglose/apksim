// In-process UIWindow/CALayer framebuffer capture for libapksim_ios_shim.dylib.
// Samples visible UIWindows on the main thread into a reusable BGRA buffer and feeds
// native/ios/common/ios_protocol (VideoToolbox H.264 / JPEG / PNG still) and `shot`.
#ifndef APKSIM_IOS_UIKITMAC_SHIM_CAPTURE_H
#define APKSIM_IOS_UIKITMAC_SHIM_CAPTURE_H

#import <Foundation/Foundation.h>
#include "../common/ios_protocol.h"

NS_ASSUME_NONNULL_BEGIN

/// Installs CAMetalLayer / MTLCommandBuffer capture hooks before main() runs.
void apksim_shim_capture_install_hooks(void);

/// Initializes the capture subsystem with the active ios_protocol server and optional max FPS cap.
void apksim_shim_capture_init(ApksimServer *server, int maxFps);

/// Enables or pauses periodic CADisplayLink capture (invoked by ios_protocol on_stream_active).
void apksim_shim_capture_set_streaming(BOOL active);

/// Triggers an immediate single frame capture on the main thread (used by `redraw` and new subscribers).
void apksim_shim_capture_request_redraw(void);

/// Updates capture frame rate cap (clamped to 1..120).
void apksim_shim_capture_set_max_fps(int maxFps);
int apksim_shim_capture_get_max_fps(void);

/// Synchronously captures the current screen on the main thread and writes a PNG atomically to path.
BOOL apksim_shim_capture_shot(NSString *path, NSError * _Nullable * _Nullable errorOut);

/// Captures one frame on the main thread (if windows exist) and returns YES if pixels changed
/// compared to the previously hashed frame. Used by `settle` to verify visual quiescence.
BOOL apksim_shim_capture_sample_changed(void);

/// Returns last known pixel width, height, and display scale factor.
void apksim_shim_capture_dimensions(int * _Nullable widthOut, int * _Nullable heightOut, double * _Nullable scaleOut);

/// Total frames captured since launch.
uint64_t apksim_shim_capture_frame_count(void);

/// Monotonic timestamp (nanoseconds, from apksim_mono_nanos()) of the most recent visual pixel change.
int64_t apksim_shim_capture_last_change_nanos(void);

/// Stops CADisplayLink and releases reusable pixel buffers on shutdown.
void apksim_shim_capture_shutdown(void);

NS_ASSUME_NONNULL_END

#endif  // APKSIM_IOS_UIKITMAC_SHIM_CAPTURE_H
