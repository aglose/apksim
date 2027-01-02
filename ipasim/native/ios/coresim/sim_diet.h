// The diet profile (--ios-profile diet, the default): background services of the simulator that an app under test does not
// need are off. Their launchd disable overrides are written into the store of the simulator while it is off, so that it
// starts none of them, at its first boot too. After the boot the runner asks launchd what is loaded, stops what still is
// with one `launchctl unload -w`, and only what that leaves one by one.
#ifndef APKSIM_SIM_DIET_H
#define APKSIM_SIM_DIET_H

#include "sim_pool.h"
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// What --ios-keep LIST names, as a set of bits; false with a reason for a name that is none of them. Names of what is never
// off (push, location, ...) are allowed and add nothing.
bool sim_diet_parse_keep(const char *list, unsigned *kept, char *err_buf, size_t err_cap);

// The groups that an app with this key in its Info.plist uses, such as NSContactsUsageDescription.
unsigned sim_diet_needed_by(const char *info_key);

// The groups that the frameworks need which this executable or library links, such as PhotosUI: its picker asks for no permission.
unsigned sim_diet_needed_by_binary(const char *path);

// The groups a control command's permission name (photos, contacts, ...) is about, and a list of the groups in a set.
unsigned sim_diet_for_permission(const char *name);
const char *sim_diet_names(unsigned groups, char *buf, size_t cap);

// Writes the overrides of a simulator that is off: with diet the services outside of kept are disabled, and without it the
// file has no word about any service of ours. False when that failed.
bool sim_diet_write_overrides(const char *udid, bool diet, unsigned kept);

// Of a booted simulator: reads back what is loaded, stops what should not be, and says what is off. True when launchd
// answered to the end: then a later launch in the same boot need not ask again.
bool sim_diet_apply(const ApksimSimPool *pool, unsigned kept);

// Of a simulator booted for the full profile after a diet: how many of our services are still disabled, or -1 without an answer.
int sim_diet_still_disabled(const ApksimSimPool *pool);

#ifdef __cplusplus
}
#endif

#endif  // APKSIM_SIM_DIET_H
