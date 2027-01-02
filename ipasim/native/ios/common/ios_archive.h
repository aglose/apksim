// Shared iOS bundle inspector (Mach-O + Info.plist), zip-slip-safe archive
// extraction, Beam data container packer/unpacker, and safe posix_spawn runner.
// Compatible with both macOS and Mac Catalyst (-target arm64-apple-ios15.0-macabi).
#ifndef APKSIM_IOS_ARCHIVE_H
#define APKSIM_IOS_ARCHIVE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
  APKSIM_IOS_PLATFORM_UNKNOWN = 0,
  APKSIM_IOS_PLATFORM_SIMULATOR = 1,
  APKSIM_IOS_PLATFORM_DEVICE = 2,
  APKSIM_IOS_PLATFORM_MACCATALYST = 3,
  APKSIM_IOS_PLATFORM_MACOS = 4
} ApksimIosPlatform;

typedef struct {
  bool valid;
  bool has_arm64;
  bool has_x86_64;
  bool has_armv7;
  bool has_i386;
  bool is_universal;
  bool is_encrypted;              // LC_ENCRYPTION_INFO(_64) cryptid != 0
  bool has_simulator_slice;
  bool has_device_slice;
  ApksimIosPlatform platform;     // Primary platform (prefers simulator or arm64 device)
  char min_os_version[32];        // e.g. "16.0"
  char error[256];
} ApksimMachoInfo;

typedef struct {
  bool valid;
  char bundle_id[256];
  char display_name[256];
  char executable_name[256];
  char short_version[64];
  char bundle_version[64];
  char min_os_version[32];
  char platform_name[64];         // DTPlatformName ("iphonesimulator", "iphoneos", ...)
  char recommended_backend[32];   // "coresim", "uikitmac", or "unsupported"
  char unsupported_reason[256];
  char app_bundle_path[1024];     // Resolved path to <Name>.app
  char executable_path[1024];     // Resolved path to <Name>.app/<CFBundleExecutable>
  bool has_launch_screen;         // Without one iOS shows an app built with an old SDK small, in the middle of the screen
  ApksimMachoInfo macho;
  char error[256];
} ApksimIosAppInfo;

// Spawns argv[0] via posix_spawn with explicit argv (zero shell interpolation).
// If cwd is non-NULL, sets child working directory via posix_spawn_file_actions_addchdir_np.
// If envp is NULL, inherits the current process environment via *_NSGetEnviron().
// Captures stdout (plus stderr if merge_stderr is true) into *out_text (malloc'd, NUL-terminated).
// timeout_ms <= 0 waits indefinitely. Returns exit status (0..255), or -1 on spawn/timeout error (*out_text is then NULL
// after a timeout).
int apksim_spawn_exec(const char *const *argv,
                      const char *const *envp,
                      const char *cwd,
                      int timeout_ms,
                      bool merge_stderr,
                      char **out_text,
                      size_t *out_len);

// How a program ended: why there is no exit status, when apksim_spawn_run returns -1.
typedef struct {
  int spawn_errno;  // it never started
  int timeout_ms;   // it was still running after this long and was killed; 0 when it ended by itself
  int signal;       // it died of this signal
  int status;       // its exit status, when none of the above is set
} ApksimSpawnEnd;

// As apksim_spawn_exec, with how the program ended in *end. What it said before a timeout is in *out_text too.
int apksim_spawn_run(const char *const *argv,
                     const char *const *envp,
                     const char *cwd,
                     int timeout_ms,
                     bool merge_stderr,
                     char **out_text,
                     size_t *out_len,
                     ApksimSpawnEnd *end);

// Writes how it ended and its own words on one line, of long ones the start and, mostly, the end: `exit status 22: Invalid device`, `no answer in 120 s, and it said nothing`.
void apksim_spawn_describe(const ApksimSpawnEnd *end, const char *said, char *buf, size_t cap);

// Inspects a Mach-O executable (thin 32/64-bit, FAT, FAT64) for architectures,
// platform (simulator vs device), min OS version, and FairPlay encryption.
bool apksim_inspect_macho(const char *exec_path, ApksimMachoInfo *out_info);

// Reads Info.plist (XML or binary bplist00) from app_bundle_path, inspects the
// Mach-O binary, and computes recommended_backend ("coresim" / "uikitmac" / "unsupported").
bool apksim_read_app_info(const char *app_bundle_path, ApksimIosAppInfo *out_info);

// Validates a ZIP file's Central Directory (including ZIP64) against zip-slip
// (absolute paths, backslashes, NUL bytes, ".." components, symlink traversal).
bool apksim_validate_zip(const char *zip_path, char *err_buf, size_t err_cap);

// Validates zip_path and safely extracts it into dest_dir using /usr/bin/unzip via
// posix_spawn, then verifies every extracted symlink stays strictly within dest_dir.
bool apksim_safe_unzip(const char *zip_path,
                       const char *dest_dir,
                       char *err_buf,
                       size_t err_cap);

// Prepares an input .app directory, .app.zip, or .ipa.
// Archives are extracted safely into work_dir; .app directories are inspected in place.
bool apksim_unpack_ios_bundle(const char *input_path,
                              const char *work_dir,
                              ApksimIosAppInfo *out_info);

// Packs container_dir (Documents/, Library/ excluding transient caches, tmp/)
// into a ZIP archive at out_zip_path atomically (tmp + rename), omitting symlinks
// that escape container_dir. Writes resulting file size into *out_bytes.
bool apksim_pack_container(const char *container_dir,
                           const char *out_zip_path,
                           uint64_t *out_bytes,
                           char *err_buf,
                           size_t err_cap);

// Validates zip_path against zip-slip and unpacks it into container_dir,
// replacing existing Documents/, Library/, and tmp/ contents safely.
bool apksim_unpack_container(const char *zip_path,
                             const char *container_dir,
                             char *err_buf,
                             size_t err_cap);

// Recursively removes a directory tree (never follows symlinks).
bool apksim_remove_tree(const char *path);

#ifdef __cplusplus
}
#endif

#endif  // APKSIM_IOS_ARCHIVE_H
