// In-process UIKit touch and keyboard input synthesis for libapksim_ios_shim.dylib.
// All coordinates are in device pixels (matching framebuffer/stream dimensions).
#ifndef APKSIM_IOS_UIKITMAC_SHIM_INPUT_H
#define APKSIM_IOS_UIKITMAC_SHIM_INPUT_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Single tap at device pixel coordinates (x, y).
BOOL apksim_shim_input_tap(double x, double y);

/// Low-level pointer event ("down", "move", "up", "cancel") at device pixel (x, y).
BOOL apksim_shim_input_touch(NSString *action, double x, double y);

/// Swipe from (x1, y1) to (x2, y2) over durationMs (default 300ms). Lifts immediately (flings).
BOOL apksim_shim_input_swipe(double x1, double y1, double x2, double y2, int durationMs);

/// Drag from (x1, y1) to (x2, y2) over durationMs (default 300ms). Holds briefly before lift (no fling).
BOOL apksim_shim_input_drag(double x1, double y1, double x2, double y2, int durationMs);

/// Two-finger pinch centered at (cx, cy) from diameter `fromDist` to `toDist` over durationMs.
BOOL apksim_shim_input_pinch(double cx, double cy, double fromDist, double toDist, int durationMs);

/// Scroll/wheel at device pixel (x, y) by vertical delta `amount`.
BOOL apksim_shim_input_wheel(double x, double y, double amount);

/// Types UTF-8 text into the currently focused UIResponder (UIKeyInput / UITextInput).
BOOL apksim_shim_input_type(NSString *text);

/// Sends a named hardware/navigation key (ENTER, DEL, TAB, ESCAPE, SPACE, A..Z, 0..9, etc.).
BOOL apksim_shim_input_key(NSString *keyName, int count, NSArray<NSString *> *modifiers);

/// Pastes UIPasteboard.generalPasteboard.string into the currently focused text responder.
BOOL apksim_shim_input_paste(void);

/// Returns last touch-down coordinates formatted as "x,y" (or "none"), for `stats`.
NSString *apksim_shim_input_last_down(void);

NS_ASSUME_NONNULL_END

#endif  // APKSIM_IOS_UIKITMAC_SHIM_INPUT_H
