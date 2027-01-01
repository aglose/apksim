// Entitlement inspection, sanitization, and ad-hoc code signing for UIKitForMac bundles.
// Uses Security.framework to read existing entitlements and posix_spawn(/usr/bin/codesign)
// with explicit argv arrays (zero shell interpolation) to re-sign bottom-up.
#import "codesign.h"

#import <Security/Security.h>
#include <crt_externs.h>
#include <errno.h>
#include <fcntl.h>
#include <libkern/OSByteOrder.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#ifndef PLATFORM_IOS
#define PLATFORM_IOS 2
#endif
#ifndef PLATFORM_MACCATALYST
#define PLATFORM_MACCATALYST 6
#endif

static NSString *const kApksimCodesignErrorDomain = @"dev.apksim.ios.uikitmac.codesign";

static NSError *make_codesign_error(NSInteger code, NSString *message) {
  return [NSError errorWithDomain:kApksimCodesignErrorDomain
                             code:code
                         userInfo:@{NSLocalizedDescriptionKey: message ?: @"codesign error"}];
}

// Runs /usr/bin/codesign with the given arguments using posix_spawn. Captures combined
// stdout/stderr into outputOut when non-NULL. Returns exit status (0 on success, -1 on spawn error).
static int run_codesign(NSArray<NSString *> *args, NSString **outputOut) {
  NSUInteger count = args.count;
  // argv[0] = "/usr/bin/codesign", argv[1..count] = args, argv[count+1] = NULL.
  char **argv = calloc(count + 2, sizeof(char *));
  if (!argv) return -1;

  argv[0] = strdup("/usr/bin/codesign");
  if (!argv[0]) {
    free(argv);
    return -1;
  }
  for (NSUInteger i = 0; i < count; i++) {
    const char *utf8 = [args[i] fileSystemRepresentation];
    argv[i + 1] = strdup(utf8 ? utf8 : "");
    if (!argv[i + 1]) {
      for (NSUInteger j = 0; j <= i; j++) free(argv[j]);
      free(argv);
      return -1;
    }
  }
  argv[count + 1] = NULL;

  int pipefd[2] = {-1, -1};
  if (pipe(pipefd) != 0) {
    for (NSUInteger i = 0; i <= count; i++) free(argv[i]);
    free(argv);
    return -1;
  }
  (void)fcntl(pipefd[0], F_SETFD, FD_CLOEXEC);
  (void)fcntl(pipefd[1], F_SETFD, FD_CLOEXEC);

  posix_spawn_file_actions_t actions;
  posix_spawn_file_actions_init(&actions);
  posix_spawn_file_actions_addclose(&actions, pipefd[0]);
  posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDOUT_FILENO);
  posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDERR_FILENO);
  posix_spawn_file_actions_addclose(&actions, pipefd[1]);

  pid_t pid = 0;
  int rc = posix_spawn(&pid, "/usr/bin/codesign", &actions, NULL, argv, *_NSGetEnviron());
  posix_spawn_file_actions_destroy(&actions);
  close(pipefd[1]);

  for (NSUInteger i = 0; i <= count; i++) free(argv[i]);
  free(argv);

  if (rc != 0) {
    close(pipefd[0]);
    if (outputOut) {
      *outputOut = [NSString stringWithFormat:@"posix_spawn(/usr/bin/codesign) failed: %s", strerror(rc)];
    }
    return -1;
  }

  NSMutableData *buf = [NSMutableData data];
  uint8_t chunk[2048];
  for (;;) {
    ssize_t n = read(pipefd[0], chunk, sizeof(chunk));
    if (n > 0) {
      [buf appendBytes:chunk length:(NSUInteger)n];
    } else if (n == 0) {
      break;
    } else if (errno != EINTR) {
      break;
    }
  }
  close(pipefd[0]);

  int status = 0;
  while (waitpid(pid, &status, 0) < 0) {
    if (errno != EINTR) {
      if (outputOut) {
        *outputOut = [NSString stringWithFormat:@"waitpid failed: %s", strerror(errno)];
      }
      return -1;
    }
  }

  if (outputOut) {
    NSString *text = [[NSString alloc] initWithData:buf encoding:NSUTF8StringEncoding];
    *outputOut = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
  }

  if (WIFEXITED(status)) return WEXITSTATUS(status);
  return 128 + WTERMSIG(status);
}

NSDictionary<NSString *, id> *apksim_codesign_read_entitlements(NSString *bundleOrBinaryPath) {
  if (bundleOrBinaryPath.length == 0) return @{};

  NSURL *url = [NSURL fileURLWithPath:bundleOrBinaryPath];
  SecStaticCodeRef staticCode = NULL;
  OSStatus st = SecStaticCodeCreateWithPath((__bridge CFURLRef)url, kSecCSDefaultFlags, &staticCode);
  if (st != errSecSuccess || !staticCode) {
    return @{};
  }

  CFDictionaryRef info = NULL;
  st = SecCodeCopySigningInformation(staticCode, kSecCSSigningInformation, &info);
  CFRelease(staticCode);
  if (st != errSecSuccess || !info) {
    return @{};
  }

  NSDictionary *result = @{};
  CFTypeRef rawEnt = CFDictionaryGetValue(info, kSecCodeInfoEntitlementsDict);
  if (rawEnt && CFGetTypeID(rawEnt) == CFDictionaryGetTypeID()) {
    result = [(__bridge NSDictionary *)rawEnt copy];
  }
  CFRelease(info);
  return result ?: @{};
}

// Returns YES if an entitlement key requires a provisioning profile / Apple team ID
// and would cause AMFI to kill an ad-hoc signed iOS-on-Mac process at launch.
static BOOL is_restricted_entitlement(NSString *key) {
  static NSSet<NSString *> *exactRestricted = nil;
  static NSArray<NSString *> *restrictedPrefixes = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    exactRestricted = [NSSet setWithArray:@[
      @"aps-environment",
      @"application-identifier",
      @"com.apple.application-identifier",
      @"beta-reports-active",
      @"get-task-allow",
      @"keychain-access-groups",
      @"com.apple.developer.team-identifier",
      @"com.apple.developer.associated-domains",
      @"com.apple.developer.associated-domains.applinks.read-write",
      @"com.apple.developer.applesignin",
      @"com.apple.developer.in-app-payments",
      @"com.apple.developer.pass-type-identifiers",
      @"com.apple.developer.siri",
      @"com.apple.developer.homekit",
      @"com.apple.developer.healthkit",
      @"com.apple.developer.healthkit.access",
      @"com.apple.developer.default-data-protection",
      @"com.apple.developer.devicecheck.appattest-environment",
      @"com.apple.developer.group-session",
      @"com.apple.developer.push-to-talk",
      @"com.apple.developer.sustained-execution",
      @"com.apple.developer.kernel.extended-virtual-addressing",
      @"com.apple.developer.kernel.increased-memory-limit",
      @"com.apple.developer.nfc.readersession.formats",
      @"com.apple.developer.usernotifications.filtering",
      @"com.apple.developer.usernotifications.time-sensitive",
      @"com.apple.developer.usernotifications.communication",
      @"com.apple.developer.weatherkit",
      @"com.apple.developer.game-center",
      @"com.apple.developer.classkit-environment",
      @"com.apple.developer.coremedia.hls.low-latency",
      @"com.apple.developer.family-controls",
      @"com.apple.developer.managed-app-distribution.install-ui",
      @"com.apple.security.application-groups",
      @"com.apple.security.app-sandbox",
      @"com.apple.private.security.container-required",
      @"inter-app-audio",
    ]];
    // Every one of these needs a provisioning profile, including those the list above does not name.
    restrictedPrefixes = @[
      @"com.apple.developer.",
      @"com.apple.private.",
      @"com.apple.external-accessory.",
    ];
  });

  if ([exactRestricted containsObject:key]) return YES;
  for (NSString *prefix in restrictedPrefixes) {
    if ([key hasPrefix:prefix]) return YES;
  }
  return NO;
}

NSDictionary<NSString *, id> *apksim_codesign_sanitize_entitlements(
    NSDictionary<NSString *, id> *rawEntitlements,
    BOOL forAppExtension) {
  NSMutableDictionary<NSString *, id> *clean = [NSMutableDictionary dictionary];
  if (rawEntitlements) {
    for (NSString *key in rawEntitlements) {
      if (![key isKindOfClass:[NSString class]]) continue;
      if (is_restricted_entitlement(key)) continue;
      clean[key] = rawEntitlements[key];
    }
  }

  // Always grant task-allow and disable-library-validation on the main app so
  // DYLD_INSERT_LIBRARIES can inject libapksim_ios_shim.dylib on Apple Silicon macOS.
  if (!forAppExtension) {
    clean[@"com.apple.security.get-task-allow"] = @YES;
    clean[@"com.apple.security.cs.disable-library-validation"] = @YES;
    clean[@"com.apple.security.cs.allow-dyld-environment-variables"] = @YES;
    clean[@"com.apple.security.network.client"] = @YES;
    clean[@"com.apple.security.network.server"] = @YES;
  }
  return clean;
}

// Writes an entitlements dictionary as XML plist into a private temp file (mode 0600).
// Caller is responsible for unlinking the returned path.
static NSString *write_temp_entitlements(NSDictionary<NSString *, id> *entitlements, NSError **errorOut) {
  NSData *xml = [NSPropertyListSerialization dataWithPropertyList:entitlements
                                                           format:NSPropertyListXMLFormat_v1_0
                                                          options:0
                                                            error:errorOut];
  if (!xml) return nil;

  NSString *tmplStr = [NSTemporaryDirectory() stringByAppendingPathComponent:@"apksim-ent-XXXXXX.plist"];
  const char *tmplUtf8 = [tmplStr fileSystemRepresentation];
  char *buf = strdup(tmplUtf8);
  if (!buf) {
    if (errorOut) *errorOut = make_codesign_error(1, @"out of memory creating temp entitlements path");
    return nil;
  }

  int fd = mkstemps(buf, 6);  // 6 = strlen(".plist")
  if (fd < 0) {
    int err = errno;
    free(buf);
    if (errorOut) {
      *errorOut = make_codesign_error(2, [NSString stringWithFormat:@"mkstemps failed: %s", strerror(err)]);
    }
    return nil;
  }
  (void)fchmod(fd, 0600);

  const uint8_t *bytes = xml.bytes;
  NSUInteger remaining = xml.length;
  NSUInteger offset = 0;
  while (remaining > 0) {
    ssize_t w = write(fd, bytes + offset, remaining);
    if (w < 0) {
      if (errno == EINTR) continue;
      int err = errno;
      close(fd);
      unlink(buf);
      free(buf);
      if (errorOut) {
        *errorOut = make_codesign_error(3, [NSString stringWithFormat:@"failed writing entitlements plist: %s", strerror(err)]);
      }
      return nil;
    }
    offset += (NSUInteger)w;
    remaining -= (NSUInteger)w;
  }
  close(fd);

  NSString *path = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:buf length:strlen(buf)];
  free(buf);
  return path;
}

// Rewrites LC_BUILD_VERSION platform from PLATFORM_IOS (2) to PLATFORM_MACCATALYST (6)
// for a single 64-bit Mach-O slice so Apple Silicon macOS with SIP enabled will execute
// an ad-hoc signed iOS .ipa binary (AMFI rejects ad-hoc PLATFORM_IOS binaries with SIGKILL,
// whereas ad-hoc PLATFORM_MACCATALYST binaries run natively on Apple Silicon UIKitForMac
// and match the platform of libapksim_ios_shim.dylib).
// Sets *failedOut when such a slice could not be written back.
static BOOL patch_macho64_slice(int fd, uint64_t sliceOff, uint64_t sliceSize, BOOL *needsVtoolOut, BOOL *failedOut) {
  if (sliceSize < sizeof(struct mach_header_64)) return NO;

  struct mach_header_64 hdr;
  if (pread(fd, &hdr, sizeof(hdr), (off_t)sliceOff) != (ssize_t)sizeof(hdr)) return NO;
  if (hdr.magic != MH_MAGIC_64) return NO;
  if ((uint64_t)sizeof(hdr) + (uint64_t)hdr.sizeofcmds > sliceSize) return NO;

  uint64_t cmdOff = sliceOff + sizeof(hdr);
  uint64_t cmdEnd = cmdOff + hdr.sizeofcmds;
  BOOL patched = NO;
  BOOL sawBuildVersion = NO;
  BOOL sawMinIphoneOS = NO;

  for (uint32_t i = 0; i < hdr.ncmds; i++) {
    if (cmdOff + sizeof(struct load_command) > cmdEnd) break;
    struct load_command lc;
    if (pread(fd, &lc, sizeof(lc), (off_t)cmdOff) != (ssize_t)sizeof(lc)) break;
    if (lc.cmdsize < sizeof(struct load_command) || cmdOff + lc.cmdsize > cmdEnd) break;

    if (lc.cmd == LC_BUILD_VERSION && lc.cmdsize >= sizeof(struct build_version_command)) {
      sawBuildVersion = YES;
      struct build_version_command bvc;
      if (pread(fd, &bvc, sizeof(bvc), (off_t)cmdOff) == (ssize_t)sizeof(bvc)) {
        if (bvc.platform == PLATFORM_IOS) {
          bvc.platform = PLATFORM_MACCATALYST;
          const uint32_t kMinCatalyst = (13u << 16) | (1u << 8);  // 13.1.0
          if (bvc.minos < kMinCatalyst) bvc.minos = kMinCatalyst;
          if (bvc.sdk < bvc.minos) bvc.sdk = bvc.minos;
          if (pwrite(fd, &bvc, sizeof(bvc), (off_t)cmdOff) == (ssize_t)sizeof(bvc)) {
            patched = YES;
          } else if (failedOut) {
            *failedOut = YES;
          }
        }
      }
    } else if (lc.cmd == LC_VERSION_MIN_IPHONEOS) {
      sawMinIphoneOS = YES;
    }

    cmdOff += lc.cmdsize;
  }

  if (!sawBuildVersion && sawMinIphoneOS && needsVtoolOut) {
    *needsVtoolOut = YES;
  }
  return patched;
}

static BOOL run_vtool_to_maccatalyst(NSString *path) {
  NSString *tmpPath = [path stringByAppendingFormat:@".vtool-%d-%u", (int)getpid(), arc4random()];
  const char *argv[] = {
      "/usr/bin/vtool",
      "-set-build-version", "maccatalyst", "15.0", "15.0",
      "-replace",
      "-output", tmpPath.fileSystemRepresentation,
      path.fileSystemRepresentation,
      NULL};
  pid_t pid = 0;
  int rc = posix_spawn(&pid, "/usr/bin/vtool", NULL, NULL, (char *const *)argv, *_NSGetEnviron());
  if (rc != 0) return NO;
  int status = 0;
  while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
  if (!WIFEXITED(status) || WEXITSTATUS(status) != 0) {
    unlink(tmpPath.fileSystemRepresentation);
    return NO;
  }
  if (rename(tmpPath.fileSystemRepresentation, path.fileSystemRepresentation) != 0) {
    unlink(tmpPath.fileSystemRepresentation);
    return NO;
  }
  return YES;
}

// Inspects a single regular file; if it is a Mach-O containing PLATFORM_IOS slices,
// rewrites them to PLATFORM_MACCATALYST before ad-hoc code signing. Returns NO when one is left as it was.
static BOOL patch_macho_file_if_ios(NSString *path) {
  const char *fs = path.fileSystemRepresentation;
  struct stat st;
  if (lstat(fs, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size < (off_t)sizeof(struct mach_header_64)) {
    return YES;
  }

  int fd = open(fs, O_RDONLY);
  if (fd < 0) return YES;
  uint32_t magic = 0;
  ssize_t n = pread(fd, &magic, sizeof(magic), 0);
  close(fd);
  if (n != (ssize_t)sizeof(magic)) return YES;

  BOOL isThin64 = (magic == MH_MAGIC_64);
  BOOL isFat32 = (magic == FAT_MAGIC || magic == FAT_CIGAM);
  BOOL isFat64 = (magic == FAT_MAGIC_64 || magic == FAT_CIGAM_64);
  if (!isThin64 && !isFat32 && !isFat64) return YES;

  BOOL restoredMode = NO;
  mode_t origMode = st.st_mode & 07777;
  if ((origMode & S_IWUSR) == 0) {
    if (chmod(fs, origMode | S_IWUSR) == 0) restoredMode = YES;
  }

  fd = open(fs, O_RDWR);
  if (fd < 0) {
    if (restoredMode) (void)chmod(fs, origMode);
    return NO;
  }

  uint64_t fileSize = (uint64_t)st.st_size;
  BOOL needsVtool = NO;
  BOOL failed = NO;
  BOOL swap = (magic == FAT_CIGAM || magic == FAT_CIGAM_64);

  if (isThin64) {
    (void)patch_macho64_slice(fd, 0, fileSize, &needsVtool, &failed);
  } else {
    struct fat_header fh;
    if (pread(fd, &fh, sizeof(fh), 0) == (ssize_t)sizeof(fh)) {
      uint32_t nfat = swap ? OSSwapInt32(fh.nfat_arch) : fh.nfat_arch;
      if (nfat > 64) nfat = 64;
      for (uint32_t i = 0; i < nfat; i++) {
        uint64_t sOff = 0, sSize = 0;
        if (isFat32) {
          struct fat_arch fa;
          off_t ao = (off_t)(sizeof(fh) + (size_t)i * sizeof(fa));
          if (pread(fd, &fa, sizeof(fa), ao) != (ssize_t)sizeof(fa)) break;
          sOff = swap ? OSSwapInt32(fa.offset) : fa.offset;
          sSize = swap ? OSSwapInt32(fa.size) : fa.size;
        } else {
          struct fat_arch_64 fa64;
          off_t ao = (off_t)(sizeof(fh) + (size_t)i * sizeof(fa64));
          if (pread(fd, &fa64, sizeof(fa64), ao) != (ssize_t)sizeof(fa64)) break;
          sOff = swap ? OSSwapInt64(fa64.offset) : fa64.offset;
          sSize = swap ? OSSwapInt64(fa64.size) : fa64.size;
        }
        if (sOff <= fileSize && sSize <= fileSize - sOff) {
          (void)patch_macho64_slice(fd, sOff, sSize, &needsVtool, &failed);
        }
      }
    }
  }
  close(fd);

  if (needsVtool && !run_vtool_to_maccatalyst(path)) {
    failed = YES;
  }
  if (restoredMode || needsVtool) {  // vtool wrote a new file
    (void)chmod(fs, origMode);
  }
  return !failed;
}

// A main executable left as PLATFORM_IOS is killed at launch without a word, and its wrapper would be kept for the
// next launch, so that is an error; another binary may never be loaded, so that is a warning.
static BOOL patch_bundle_machos_for_maccatalyst(NSString *appBundlePath, NSError **errorOut) {
  NSFileManager *fm = [NSFileManager defaultManager];
  NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:
      [appBundlePath stringByAppendingPathComponent:@"Info.plist"]];
  id mainExec = plist[@"CFBundleExecutable"];
  NSDirectoryEnumerator<NSString *> *en = [fm enumeratorAtPath:appBundlePath];
  BOOL ok = YES;
  for (NSString *rel in en) {
    NSString *full = [appBundlePath stringByAppendingPathComponent:rel];
    if (patch_macho_file_if_ios(full)) continue;
    if ([mainExec isKindOfClass:[NSString class]] && [rel isEqualToString:mainExec]) {
      ok = NO;
      if (errorOut) {
        *errorOut = make_codesign_error(
            13, [NSString stringWithFormat:@"could not rewrite %@ for Mac Catalyst (a binary built for an old iOS "
                                            "version needs /usr/bin/vtool, from the Xcode command line tools)", rel]);
      }
    } else {
      fprintf(stderr, "[apksim] uikitmac: could not rewrite %s for Mac Catalyst\n", rel.UTF8String);
    }
  }
  return ok;
}

// Removes any embedded.mobileprovision files inside appBundlePath (App Store or ad-hoc
// provisioning profiles conflict with local ad-hoc signatures under AMFI).
static void strip_mobileprovision_files(NSString *appBundlePath) {
  NSFileManager *fm = [NSFileManager defaultManager];
  NSDirectoryEnumerator<NSString *> *en = [fm enumeratorAtPath:appBundlePath];
  NSMutableArray<NSString *> *toRemove = [NSMutableArray array];
  for (NSString *rel in en) {
    if ([[rel lastPathComponent] isEqualToString:@"embedded.mobileprovision"]) {
      [toRemove addObject:[appBundlePath stringByAppendingPathComponent:rel]];
    }
  }
  for (NSString *path in toRemove) {
    [fm removeItemAtPath:path error:nil];
  }
}

// Collects nested signable components inside appBundlePath sorted deepest-first so inner
// code is always sealed before its enclosing framework/plugin/app bundle.
static NSArray<NSString *> *collect_nested_signables(NSString *appBundlePath) {
  NSFileManager *fm = [NSFileManager defaultManager];
  NSMutableArray<NSString *> *targets = [NSMutableArray array];
  NSDirectoryEnumerator<NSString *> *en = [fm enumeratorAtPath:appBundlePath];

  for (NSString *rel in en) {
    NSString *full = [appBundlePath stringByAppendingPathComponent:rel];
    NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
    if ([attrs[NSFileType] isEqualToString:NSFileTypeSymbolicLink]) {
      continue;
    }
    NSString *ext = [[rel pathExtension] lowercaseString];
    BOOL isDir = [attrs[NSFileType] isEqualToString:NSFileTypeDirectory];
    if (!isDir && ([ext isEqualToString:@"dylib"] || [ext isEqualToString:@"so"])) {
      [targets addObject:full];
    } else if (isDir && ([ext isEqualToString:@"framework"] ||
                         [ext isEqualToString:@"appex"] ||
                         [ext isEqualToString:@"xpc"] ||
                         [ext isEqualToString:@"bundle"])) {
      // Only include .bundle directories if they contain an Info.plist + executable or Mach-O.
      if ([ext isEqualToString:@"bundle"]) {
        NSString *plistPath = [full stringByAppendingPathComponent:@"Info.plist"];
        NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:plistPath];
        id rawExec = plist[@"CFBundleExecutable"];
        if (![rawExec isKindOfClass:[NSString class]]) {
          continue;
        }
        NSString *exec = (NSString *)rawExec;
        if (exec.length == 0 || ![fm fileExistsAtPath:[full stringByAppendingPathComponent:exec]]) {
          continue;
        }
      }
      [targets addObject:full];
    }
  }

  // Deepest path components first, deterministic lexicographic tiebreaker.
  [targets sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
    NSUInteger da = a.pathComponents.count;
    NSUInteger db = b.pathComponents.count;
    if (da != db) return da > db ? NSOrderedAscending : NSOrderedDescending;
    return [a compare:b];
  }];
  return targets;
}

static BOOL sign_single_target(NSString *path, NSString *entPlistPath, NSError **errorOut) {
  NSMutableArray<NSString *> *args = [NSMutableArray arrayWithObjects:
      @"--force", @"--sign", @"-", @"--timestamp=none", nil];
  if (entPlistPath.length > 0) {
    [args addObject:@"--entitlements"];
    [args addObject:entPlistPath];
  }
  [args addObject:@"--"];
  [args addObject:path];

  NSString *out = nil;
  int rc = run_codesign(args, &out);
  if (rc != 0) {
    if (errorOut) {
      *errorOut = make_codesign_error(
          10, [NSString stringWithFormat:@"codesign failed (%d) for %@: %@", rc, path, out ?: @""]);
    }
    return NO;
  }
  return YES;
}

BOOL apksim_codesign_resign_app_bundle(NSString *appBundlePath, NSError **errorOut) {
  if (appBundlePath.length == 0) {
    if (errorOut) *errorOut = make_codesign_error(4, @"empty app bundle path");
    return NO;
  }

  // Read original entitlements BEFORE removing signatures/provisioning profiles.
  NSDictionary<NSString *, id> *origAppEnt = apksim_codesign_read_entitlements(appBundlePath);
  NSDictionary<NSString *, id> *sanitizedAppEnt = apksim_codesign_sanitize_entitlements(origAppEnt, NO);

  // Strip embedded provisioning profiles that conflict with ad-hoc signing, and rewrite
  // PLATFORM_IOS slices to PLATFORM_MACCATALYST so ad-hoc signed binaries launch natively
  // on Apple Silicon macOS with SIP enabled and accept libapksim_ios_shim.dylib.
  strip_mobileprovision_files(appBundlePath);
  if (!patch_bundle_machos_for_maccatalyst(appBundlePath, errorOut)) return NO;

  // Sign nested binaries/frameworks/plugins from deepest to shallowest.
  NSArray<NSString *> *nested = collect_nested_signables(appBundlePath);
  for (NSString *item in nested) {
    NSString *ext = [[item pathExtension] lowercaseString];
    if ([ext isEqualToString:@"appex"] || [ext isEqualToString:@"xpc"]) {
      NSDictionary *origExt = apksim_codesign_read_entitlements(item);
      NSDictionary *cleanExt = apksim_codesign_sanitize_entitlements(origExt, YES);
      NSString *tmpExtEnt = nil;
      if (cleanExt.count > 0) {
        tmpExtEnt = write_temp_entitlements(cleanExt, errorOut);
        if (!tmpExtEnt) return NO;
      }
      BOOL ok = sign_single_target(item, tmpExtEnt, errorOut);
      if (tmpExtEnt) unlink([tmpExtEnt fileSystemRepresentation]);
      if (!ok) return NO;
    } else {
      if (!sign_single_target(item, nil, errorOut)) return NO;
    }
  }

  // Write sanitized entitlements for the main app bundle and sign it last.
  NSString *tmpAppEnt = write_temp_entitlements(sanitizedAppEnt, errorOut);
  if (!tmpAppEnt) return NO;

  BOOL ok = NO;
  @try {
    ok = sign_single_target(appBundlePath, tmpAppEnt, errorOut);
  } @finally {
    unlink([tmpAppEnt fileSystemRepresentation]);
  }
  return ok;
}

BOOL apksim_codesign_ensure_dylib_signed(NSString *dylibPath, NSError **errorOut) {
  if (dylibPath.length == 0) {
    if (errorOut) *errorOut = make_codesign_error(5, @"empty dylib path");
    return NO;
  }
  NSString *verifyOut = nil;
  int verifyRc = run_codesign(@[@"--verify", @"--strict", @"--", dylibPath], &verifyOut);
  if (verifyRc == 0) return YES;

  // Never mutate a mapped dylib in place (.claude/rules/native.md): copy to a sibling temp
  // file, ad-hoc sign the copy, and atomically rename() it over dylibPath.
  NSString *parentDir = [dylibPath stringByDeletingLastPathComponent];
  if (access([parentDir fileSystemRepresentation], W_OK) != 0) {
    if (errorOut) {
      *errorOut = make_codesign_error(
          11, [NSString stringWithFormat:@"shim dylib %@ is not validly signed and its directory is not writable: %@",
                                         dylibPath, verifyOut ?: @""]);
    }
    return NO;
  }

  NSFileManager *fm = [NSFileManager defaultManager];
  NSString *tmpPath = [dylibPath stringByAppendingFormat:@".sign-%d-%u", (int)getpid(), arc4random()];
  if (![fm copyItemAtPath:dylibPath toPath:tmpPath error:errorOut]) {
    return NO;
  }
  if (!sign_single_target(tmpPath, nil, errorOut)) {
    [fm removeItemAtPath:tmpPath error:nil];
    return NO;
  }
  if (rename([tmpPath fileSystemRepresentation], [dylibPath fileSystemRepresentation]) != 0) {
    int err = errno;
    [fm removeItemAtPath:tmpPath error:nil];
    if (errorOut) {
      *errorOut = make_codesign_error(
          12, [NSString stringWithFormat:@"failed to atomically replace signed dylib %@: %s",
                                         dylibPath, strerror(err)]);
    }
    return NO;
  }
  return YES;
}
