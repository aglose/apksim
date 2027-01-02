// CoreSimulator Accessibility bridge (`nodes`, `viewtree`, `tap-text`) via
// dynamically-loaded AccessibilityPlatformTranslation (`AXPTranslator`) and
// `SimDevice -sendAccessibilityRequestAsync:completionQueue:completionHandler:`.
#ifndef APKSIM_SIM_A11Y_H
#define APKSIM_SIM_A11Y_H

#include "sim_capture.h"
#include "sim_pool.h"
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// The reply of `nodes`, `viewtree` and the like when the app has the shim and its main thread does not answer.
#define SIM_A11Y_SILENT "error: the app did not answer in time: its main thread is busy or stopped"

typedef struct ApksimSimA11y ApksimSimA11y;

ApksimSimA11y *sim_a11y_create(ApksimSimPool *pool, ApksimSimCapture *capture);
bool sim_a11y_available(const ApksimSimA11y *a11y);

// Returns a newly malloc'd string formatted identically to Nodes.java (`nodes` or `nodes tree`).
// Caller frees the returned pointer.
char *sim_a11y_nodes(ApksimSimA11y *a11y, bool tree_mode, bool include_all, bool include_ids);

// Returns a newly malloc'd multi-line string formatted identically to ViewTree.java (`viewtree`).
// Caller frees the returned pointer.
char *sim_a11y_viewtree(ApksimSimA11y *a11y);

// Finds the first accessibility element matching text (case-insensitive) and writes its
// center in device pixels to (*out_x, *out_y). Returns true if found.
bool sim_a11y_find_text(ApksimSimA11y *a11y, const char *text, int *out_x, int *out_y);

// Queries the in-process simulator shim (when loaded) or AXPTranslator to tap/find text.
// Returns: 2 = already activated in-process (e.g. SwiftUI accessibilityActivate),
//          1 = found coordinates (*out_x, *out_y) for HID tap,
//          0 = not found,
//         -1 = the app did not answer (SIM_A11Y_SILENT) and may still make the tap: do not make another.
int sim_a11y_tap_text(ApksimSimA11y *a11y, const char *text, int *out_x, int *out_y);

// Queries the in-process simulator shim (when loaded) or AXPTranslator to tap/find an element by
// accessibilityIdentifier (React Native testID). Same return convention as sim_a11y_tap_text.
int sim_a11y_tap_id(ApksimSimA11y *a11y, const char *res_id, int *out_x, int *out_y);

void sim_a11y_destroy(ApksimSimA11y *a11y);

#ifdef __cplusplus
}
#endif

#endif  // APKSIM_SIM_A11Y_H
