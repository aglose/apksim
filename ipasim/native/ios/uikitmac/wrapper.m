// UIKitForMac Wrapper/<Name>.app bundle builder and cache manager.
// Reuses native/ios/common/ios_archive for zip-slip validation, Info.plist parsing,
// and Mach-O inspection, and codesign.m for entitlement sanitization and ad-hoc signing.
#import "wrapper.h"
#import "codesign.h"

#include "../common/ios_archive.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

@implementation ApksimWrappedBundle
@end

static NSString *const kApksimWrapperErrorDomain = @"dev.apksim.ios.uikitmac.wrapper";

static NSError *make_wrapper_error(NSInteger code, NSString *msg) {
  return [NSError errorWithDomain:kApksimWrapperErrorDomain
                             code:code
                         userInfo:@{NSLocalizedDescriptionKey: msg ?: @"wrapper error"}];
}

// Sanitizes a bundle identifier into a safe single path component (no slashes or "..").
static NSString *safe_slot_component(NSString *raw) {
  if (raw.length == 0) return @"unknown.bundle";
  NSMutableString *out = [NSMutableString stringWithCapacity:raw.length];
  for (NSUInteger i = 0; i < raw.length; i++) {
    unichar c = [raw characterAtIndex:i];
    BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
              (c >= '0' && c <= '9') || c == '.' || c == '-' || c == '_';
    [out appendFormat:@"%C", (unichar)(ok ? c : '_')];
  }
  while ([out containsString:@".."]) {
    [out replaceOccurrencesOfString:@".." withString:@"_" options:0 range:NSMakeRange(0, out.length)];
  }
  if (out.length == 0 || [out isEqualToString:@"."]) return @"unknown.bundle";
  if (out.length > 160) return [out substringToIndex:160];
  return out;
}

static uint64_t fnv1a(uint64_t h, const void *data, size_t len) {
  const uint8_t *p = (const uint8_t *)data;
  for (size_t i = 0; i < len; i++) h = (h ^ p[i]) * 0x100000001b3ull;
  return h;
}

// Every file's path, size, times and mode (a link's target), in whatever order the folder lists them.
static uint64_t app_folder_fingerprint(NSString *appDir) {
  uint64_t sum = 0;
  NSDirectoryEnumerator<NSString *> *en = [[NSFileManager defaultManager] enumeratorAtPath:appDir];
  for (NSString *rel in en) {
    const char *full = [appDir stringByAppendingPathComponent:rel].fileSystemRepresentation;
    struct stat st;
    if (lstat(full, &st) != 0 || S_ISDIR(st.st_mode)) continue;
    const char *name = rel.fileSystemRepresentation;
    uint64_t h = fnv1a(0xcbf29ce484222325ull, name, strlen(name) + 1);
    int64_t fields[4] = {(int64_t)st.st_size, (int64_t)st.st_mtimespec.tv_sec,
                         (int64_t)st.st_mtimespec.tv_nsec, (int64_t)st.st_mode};
    h = fnv1a(h, fields, sizeof(fields));
    if (S_ISLNK(st.st_mode)) {
      char target[PATH_MAX];
      ssize_t n = readlink(full, target, sizeof(target));
      if (n > 0) h = fnv1a(h, target, (size_t)n);
    }
    sum += h;
  }
  return sum;
}

// Computes a deterministic cache stamp for inputPath: what tells a changed file, or a change inside an .app folder.
static NSString *compute_input_stamp(NSString *resolvedInput, const ApksimIosAppInfo *info) {
  struct stat st;
  if (stat(resolvedInput.fileSystemRepresentation, &st) != 0) {
    return @"";
  }
  if (S_ISDIR(st.st_mode)) {
    return [NSString stringWithFormat:@"v3:dir:%@:%016llx:%s:%s",
            resolvedInput,
            (unsigned long long)app_folder_fingerprint(resolvedInput),
            info->bundle_id,
            info->executable_name];
  }
  return [NSString stringWithFormat:@"v3:file:%@:%lld:%lld.%09ld:%lld.%09ld:%llu:%s:%s",
          resolvedInput,
          (long long)st.st_size,
          (long long)st.st_mtimespec.tv_sec, (long)st.st_mtimespec.tv_nsec,
          (long long)st.st_ctimespec.tv_sec, (long)st.st_ctimespec.tv_nsec,
          (unsigned long long)st.st_ino,
          info->bundle_id,
          info->executable_name];
}

// Opens a lock file and takes `op` (LOCK_SH or LOCK_EX) on it, waiting only if asked to. Returns -1 when another
// process has it. The lock belongs to the open file, so a child the descriptor is left open for shares it.
static int open_locked(NSString *path, int op, BOOL wait, BOOL inherit) {
  int fd = open(path.fileSystemRepresentation, O_RDWR | O_CREAT | O_NOFOLLOW | (inherit ? 0 : O_CLOEXEC), 0600);
  if (fd < 0) return -1;
  while (flock(fd, wait ? op : (op | LOCK_NB)) != 0) {
    if (errno == EINTR) continue;
    if (errno == EWOULDBLOCK) {
      close(fd);
      return -1;
    }
    break;  // a file system without locks
  }
  return fd;
}

// How many launches of one app can run side by side.
static const int kMaxInstances = 64;

// The first of `first`, `<next>-1`, `<next>-2`, ... in `parent` that no running instance has.
static NSString *acquire_data_dir(NSString *parent, NSString *first, NSString *next, NSError **errorOut) {
  for (int i = 0; i < kMaxInstances; i++) {
    NSString *name = i == 0 ? first : [NSString stringWithFormat:@"%@-%d", next, i];
    NSString *dir = [parent stringByAppendingPathComponent:name];
    if (![[NSFileManager defaultManager] createDirectoryAtPath:dir
                                   withIntermediateDirectories:YES
                                                    attributes:@{NSFilePosixPermissions: @(0700)}
                                                         error:errorOut]) {
      return nil;
    }
    if (open_locked([dir stringByAppendingPathComponent:@".lock"], LOCK_EX, NO, YES) >= 0) return dir;
  }
  if (errorOut) {
    *errorOut = make_wrapper_error(21, [NSString stringWithFormat:@"no free data slot in %@", parent]);
  }
  return nil;
}

// Removes what launches that were killed while they prepared a bundle left in `dir`: `<prefix><pid>[-...]`.
static void sweep_leftovers(NSString *dir, NSString *prefix) {
  for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil]) {
    if (![name hasPrefix:prefix]) continue;
    int pid = [[name substringFromIndex:prefix.length] intValue];
    if (pid <= 0 || pid == (int)getpid() || kill(pid, 0) == 0 || errno != ESRCH) continue;
    (void)apksim_remove_tree([dir stringByAppendingPathComponent:name].fileSystemRepresentation);
  }
}

// Ensures the isolated app sandbox container directories exist with private permissions.
static BOOL ensure_data_container(NSString *dataDir, BOOL fresh, NSError **errorOut) {
  NSFileManager *fm = [NSFileManager defaultManager];
  if (fresh) {
    for (NSString *name in [fm contentsOfDirectoryAtPath:dataDir error:nil]) {
      if ([name isEqualToString:@".lock"]) continue;
      if (apksim_remove_tree([dataDir stringByAppendingPathComponent:name].fileSystemRepresentation)) continue;
      if (errorOut) {
        *errorOut = make_wrapper_error(20, [NSString stringWithFormat:@"failed to clear data slot %@", dataDir]);
      }
      return NO;
    }
  }

  NSArray<NSString *> *subdirs = @[
    @"",
    @"Documents",
    @"Library",
    @"Library/Caches",
    @"Library/Preferences",
    @"Library/Application Support",
    @"tmp",
  ];
  NSDictionary *attrs = @{NSFilePosixPermissions: @(0700)};
  for (NSString *sub in subdirs) {
    NSString *full = sub.length > 0 ? [dataDir stringByAppendingPathComponent:sub] : dataDir;
    if (![fm createDirectoryAtPath:full withIntermediateDirectories:YES attributes:attrs error:errorOut]) {
      return NO;
    }
  }
  return YES;
}

ApksimWrappedBundle *apksim_wrapper_prepare(NSString *inputPath,
                                            NSString *stateDir,
                                            NSString *dataSlots,
                                            BOOL fresh,
                                            NSError **errorOut) {
  if (inputPath.length == 0) {
    if (errorOut) *errorOut = make_wrapper_error(1, @"missing iOS app target (.ipa, .app.zip, or .app)");
    return nil;
  }

  char resolvedBuf[PATH_MAX];
  if (!realpath(inputPath.fileSystemRepresentation, resolvedBuf)) {
    if (errorOut) {
      *errorOut = make_wrapper_error(
          2, [NSString stringWithFormat:@"cannot access target %@: %s", inputPath, strerror(errno)]);
    }
    return nil;
  }
  NSString *resolvedInput = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:resolvedBuf
                                                                                        length:strlen(resolvedBuf)];

  NSString *baseRoot = [stateDir stringByAppendingPathComponent:@"ios/uikitmac"];
  NSFileManager *fm = [NSFileManager defaultManager];
  if (![fm createDirectoryAtPath:baseRoot
     withIntermediateDirectories:YES
                      attributes:@{NSFilePosixPermissions: @(0700)}
                           error:errorOut]) {
    return nil;
  }

  sweep_leftovers(baseRoot, @".stage-");

  // Stage into a unique temporary directory so zip-slip validation and inspection happen
  // before touching any existing cached bundle or data slot.
  NSString *stageDir = [baseRoot stringByAppendingPathComponent:
      [NSString stringWithFormat:@".stage-%d-%u", (int)getpid(), arc4random()]];
  if (![fm createDirectoryAtPath:stageDir
     withIntermediateDirectories:YES
                      attributes:@{NSFilePosixPermissions: @(0700)}
                           error:errorOut]) {
    return nil;
  }

  ApksimWrappedBundle *result = nil;
  int prepareLock = -1;
  @try {
    ApksimIosAppInfo appInfo;
    memset(&appInfo, 0, sizeof(appInfo));
    if (!apksim_unpack_ios_bundle(resolvedInput.fileSystemRepresentation,
                                  stageDir.fileSystemRepresentation,
                                  &appInfo)) {
      if (errorOut) {
        NSString *msg = appInfo.error[0]
            ? [NSString stringWithUTF8String:appInfo.error]
            : @"failed to inspect or unpack iOS archive";
        *errorOut = make_wrapper_error(3, msg);
      }
      return nil;
    }

    // Validate binary suitability for Apple Silicon UIKitForMac single-process execution.
    if (appInfo.macho.is_encrypted) {
      if (errorOut) {
        *errorOut = make_wrapper_error(
            4,
            @"App binary is FairPlay-encrypted (LC_ENCRYPTION_INFO cryptid != 0). "
             "Encrypted App Store .ipa files cannot be executed directly on macOS; "
             "provide an unencrypted arm64 device build (e.g. xcodebuild -sdk iphoneos CODE_SIGNING_ALLOWED=NO).");
      }
      return nil;
    }

    if (appInfo.macho.has_simulator_slice && !appInfo.macho.has_device_slice) {
      if (errorOut) {
        *errorOut = make_wrapper_error(
            5,
            @"App binary is built for the iOS Simulator (PLATFORM_IOSSIMULATOR), not iOS device (PLATFORM_IOS). "
             "Run with `--ios-backend coresim` (or `--ios-backend auto`).");
      }
      return nil;
    }

    if (!appInfo.macho.has_arm64) {
      if (errorOut) {
        *errorOut = make_wrapper_error(
            6,
            @"App binary does not contain an arm64 slice required for Apple Silicon UIKitForMac execution.");
      }
      return nil;
    }

    if (!appInfo.macho.has_device_slice && appInfo.macho.platform != APKSIM_IOS_PLATFORM_DEVICE) {
      if (errorOut) {
        *errorOut = make_wrapper_error(
            7,
            [NSString stringWithFormat:@"App binary is not a PLATFORM_IOS device binary (%s).",
                                       appInfo.unsupported_reason[0] ? appInfo.unsupported_reason : "unsupported platform"]);
      }
      return nil;
    }

    NSString *bundleId = appInfo.bundle_id[0]
        ? [NSString stringWithUTF8String:appInfo.bundle_id]
        : @"dev.apksim.ios.app";
    NSString *displayName = appInfo.display_name[0]
        ? [NSString stringWithUTF8String:appInfo.display_name]
        : bundleId;
    NSString *execName = appInfo.executable_name[0]
        ? [NSString stringWithUTF8String:appInfo.executable_name]
        : nil;
    if (execName.length == 0 || [execName containsString:@"/"] || [execName containsString:@".."]) {
      if (errorOut) *errorOut = make_wrapper_error(8, @"invalid CFBundleExecutable in Info.plist");
      return nil;
    }

    NSString *unpackedAppPath = appInfo.app_bundle_path[0]
        ? [NSString stringWithUTF8String:appInfo.app_bundle_path]
        : nil;
    if (unpackedAppPath.length == 0) {
      if (errorOut) *errorOut = make_wrapper_error(8, @"failed to resolve unpacked .app bundle path");
      return nil;
    }
    NSString *appDirName = unpackedAppPath.lastPathComponent;
    if (![appDirName hasSuffix:@".app"] || [appDirName containsString:@"/"]) {
      appDirName = [NSString stringWithFormat:@"%@.app", safe_slot_component(execName)];
    }

    NSString *slotKey = safe_slot_component(bundleId);
    NSString *slotDir = [baseRoot stringByAppendingPathComponent:slotKey];
    if (![fm createDirectoryAtPath:slotDir
       withIntermediateDirectories:YES
                        attributes:@{NSFilePosixPermissions: @(0700)}
                             error:errorOut]) {
      return nil;
    }

    // One launch of an app prepares at a time.
    prepareLock = open_locked([slotDir stringByAppendingPathComponent:@".prepare.lock"], LOCK_EX, YES, NO);
    sweep_leftovers(slotDir, @"bundle.new-");
    sweep_leftovers(slotDir, @"bundle.old-");

    // Reuse the signed Wrapper/<Name>.app cache when the input artifact's stamp matches,
    // even on `--fresh` (which clears `dataBase` below) so `apksim serve` launches stay sub-second.
    // Otherwise replace the first one no running app was started from (it still loads its resources from there):
    // `bundle`, `bundle-1`, ...
    NSString *wantStamp = compute_input_stamp(resolvedInput, &appInfo);
    NSString *bundleRoot = nil;
    int bundleLock = -1;
    BOOL cacheHit = NO;
    for (int pass = 0; pass < 2 && !bundleRoot; pass++) {
      for (int i = 0; i < kMaxInstances && !bundleRoot; i++) {
        NSString *root = [slotDir stringByAppendingPathComponent:
            i == 0 ? @"bundle" : [NSString stringWithFormat:@"bundle-%d", i]];
        NSString *lock = [root stringByAppendingString:@".lock"];
        if (pass == 0) {
          NSString *stamp = [NSString stringWithContentsOfFile:
              [root stringByAppendingPathComponent:@".apksim-wrap-stamp"] encoding:NSUTF8StringEncoding error:nil];
          NSString *exec = [[[root stringByAppendingPathComponent:@"Wrapper"]
              stringByAppendingPathComponent:appDirName] stringByAppendingPathComponent:execName];
          NSString *link = [root stringByAppendingPathComponent:@"WrappedBundle"];
          if (wantStamp.length == 0 || ![stamp isEqualToString:wantStamp] || ![fm fileExistsAtPath:exec] ||
              [fm attributesOfItemAtPath:link error:nil] == nil) {
            continue;
          }
          cacheHit = YES;
        }
        bundleLock = open_locked(lock, pass == 0 ? LOCK_SH : LOCK_EX, NO, NO);
        if (bundleLock >= 0) bundleRoot = root;
        else cacheHit = NO;
      }
    }
    if (!bundleRoot) {
      if (errorOut) {
        *errorOut = make_wrapper_error(9, [NSString stringWithFormat:@"no free bundle slot in %@", slotDir]);
      }
      return nil;
    }
    NSString *wrapperDir = [bundleRoot stringByAppendingPathComponent:@"Wrapper"];
    NSString *wrappedAppPath = [wrapperDir stringByAppendingPathComponent:appDirName];
    NSString *symlinkPath = [bundleRoot stringByAppendingPathComponent:@"WrappedBundle"];
    NSString *wrappedExecPath = [wrappedAppPath stringByAppendingPathComponent:execName];

    if (!cacheHit) {
      // Build into a fresh directory and rename into place so any previously mapped executable
      // pages from an earlier process are never modified in place.
      NSString *newBundleRoot = [slotDir stringByAppendingPathComponent:
          [NSString stringWithFormat:@"bundle.new-%d", (int)getpid()]];
      (void)apksim_remove_tree(newBundleRoot.fileSystemRepresentation);

      NSString *newWrapperDir = [newBundleRoot stringByAppendingPathComponent:@"Wrapper"];
      if (![fm createDirectoryAtPath:newWrapperDir
         withIntermediateDirectories:YES
                          attributes:@{NSFilePosixPermissions: @(0755)}
                               error:errorOut]) {
        return nil;
      }

      NSString *newWrappedApp = [newWrapperDir stringByAppendingPathComponent:appDirName];
      BOOL unpackedInsideStage = [unpackedAppPath hasPrefix:[stageDir stringByAppendingString:@"/"]];
      BOOL placed = NO;
      if (unpackedInsideStage) {
        placed = [fm moveItemAtPath:unpackedAppPath toPath:newWrappedApp error:errorOut];
      } else {
        placed = [fm copyItemAtPath:unpackedAppPath toPath:newWrappedApp error:errorOut];
      }
      if (!placed) {
        (void)apksim_remove_tree(newBundleRoot.fileSystemRepresentation);
        return nil;
      }

      // Create the macOS iOS-on-Mac `WrappedBundle` relative symlink -> `Wrapper/<Name>.app`.
      NSString *newSymlink = [newBundleRoot stringByAppendingPathComponent:@"WrappedBundle"];
      NSString *relTarget = [@"Wrapper" stringByAppendingPathComponent:appDirName];
      if (![fm createSymbolicLinkAtPath:newSymlink withDestinationPath:relTarget error:errorOut]) {
        (void)apksim_remove_tree(newBundleRoot.fileSystemRepresentation);
        return nil;
      }

      // Ensure main executable has +x permission bits.
      NSString *newExecPath = [newWrappedApp stringByAppendingPathComponent:execName];
      (void)chmod(newExecPath.fileSystemRepresentation, 0755);

      // Strip restricted entitlements, remove embedded.mobileprovision, and ad-hoc re-sign bottom-up.
      if (!apksim_codesign_resign_app_bundle(newWrappedApp, errorOut)) {
        (void)apksim_remove_tree(newBundleRoot.fileSystemRepresentation);
        return nil;
      }

      NSString *newStampPath = [newBundleRoot stringByAppendingPathComponent:@".apksim-wrap-stamp"];
      [wantStamp writeToFile:newStampPath atomically:YES encoding:NSUTF8StringEncoding error:nil];

      // Replace old bundle directory cleanly.
      if ([fm fileExistsAtPath:bundleRoot]) {
        NSString *oldBundleRoot = [slotDir stringByAppendingPathComponent:
            [NSString stringWithFormat:@"bundle.old-%d", (int)getpid()]];
        (void)apksim_remove_tree(oldBundleRoot.fileSystemRepresentation);
        if ([fm moveItemAtPath:bundleRoot toPath:oldBundleRoot error:nil]) {
          if (![fm moveItemAtPath:newBundleRoot toPath:bundleRoot error:errorOut]) {
            (void)[fm moveItemAtPath:oldBundleRoot toPath:bundleRoot error:nil];
            (void)apksim_remove_tree(newBundleRoot.fileSystemRepresentation);
            return nil;
          }
          (void)apksim_remove_tree(oldBundleRoot.fileSystemRepresentation);
        } else {
          (void)apksim_remove_tree(bundleRoot.fileSystemRepresentation);
          if (![fm moveItemAtPath:newBundleRoot toPath:bundleRoot error:errorOut]) {
            (void)apksim_remove_tree(newBundleRoot.fileSystemRepresentation);
            return nil;
          }
        }
      } else {
        if (![fm moveItemAtPath:newBundleRoot toPath:bundleRoot error:errorOut]) {
          (void)apksim_remove_tree(newBundleRoot.fileSystemRepresentation);
          return nil;
        }
      }
    }

    (void)flock(bundleLock, LOCK_SH);  // other launches of this build may use it too
    (void)fcntl(bundleLock, F_SETFD, 0);  // the app keeps it; codesign, which outlives a killed launch, must not

    NSString *dataBase = nil;
    if (dataSlots.length == 0) {
      dataBase = acquire_data_dir(slotDir, @"data", @"data", errorOut);
    } else if ([dataSlots containsString:@"/"]) {
      dataBase = acquire_data_dir(dataSlots, slotKey, slotKey, errorOut);
    } else {
      NSString *name = safe_slot_component(dataSlots);
      NSString *parent = [[stateDir stringByAppendingPathComponent:@"cache/data"]
          stringByAppendingPathComponent:slotKey];
      dataBase = acquire_data_dir(parent, [name stringByAppendingString:@"-0"], name, errorOut);
    }
    if (!dataBase || !ensure_data_container(dataBase, fresh, errorOut)) {
      return nil;
    }

    result = [[ApksimWrappedBundle alloc] init];
    result.bundleId = bundleId;
    result.displayName = displayName;
    result.executableName = execName;
    result.slotDir = slotDir;
    result.wrapperRootDir = bundleRoot;
    result.wrappedAppPath = wrappedAppPath;
    result.wrappedSymlinkPath = symlinkPath;
    result.executablePath = wrappedExecPath;
    result.dataDir = dataBase;
    result.reusedCache = cacheHit;
  } @finally {
    if (prepareLock >= 0) close(prepareLock);
    (void)apksim_remove_tree(stageDir.fileSystemRepresentation);
  }
  return result;
}
