// NSProcessInfo and NSUserActivity. APX_NO_ARC
#import "Foundation_Private.h"
#include <objc/message.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

NSNotificationName const NSProcessInfoThermalStateDidChangeNotification =
                             @"NSProcessInfoThermalStateDidChangeNotification",
                         NSProcessInfoPowerStateDidChangeNotification = @"NSProcessInfoPowerStateDidChangeNotification";
extern char ***_NSGetArgv(void), ***_NSGetEnviron(void);
extern int *_NSGetArgc(void);

@interface _APXActivity : NSObject
@end
@implementation _APXActivity
@end
@implementation NSProcessInfo { NSString *_name; }
+ (NSProcessInfo *)processInfo {
  static NSProcessInfo *info;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ info = [[self alloc] init]; });
  return info;
}
- (NSDictionary *)environment {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  for (char **e = *_NSGetEnviron(); e && *e; e++) {
    const char *eq = strchr(*e, '=');
    if (!eq) continue;
    NSString *key = APXStringUTF8(*e, (NSUInteger)(eq - *e)), *value = [NSString stringWithUTF8String:eq + 1];
    if (key && value) [d setObject:value forKey:key];
  }
  return [[d copy] autorelease];
}
- (NSArray *)arguments {
  NSMutableArray *a = [NSMutableArray array];
  char **argv = *_NSGetArgv();
  for (int i = 0, n = *_NSGetArgc(); i < n; i++) [a addObject:[NSString stringWithUTF8String:argv[i]] ?: @""];
  return [[a copy] autorelease];
}
static NSString *sys_string(const char *name, NSString *otherwise) {
  char text[128];
  size_t n = sizeof text;
  return sysctlbyname(name, text, &n, NULL, 0) ? otherwise : [NSString stringWithUTF8String:text];
}
- (NSString *)hostName { return sys_string("kern.hostname", @"localhost"); }
- (NSString *)processName {
  const char *exec = apx_param("execName");
  if (_name) return _name;
  return exec ? [NSString stringWithUTF8String:exec] : [[[self arguments] firstObject] lastPathComponent] ?: @"";
}
- (void)setProcessName:(NSString *)name { [_name autorelease]; _name = [name copy]; }
- (int)processIdentifier { return getpid(); }
- (NSString *)globallyUniqueString {
  static volatile int count;
  return
      [NSString stringWithFormat:@"%@-%d-%08X", [[NSUUID UUID] UUIDString], getpid(), __sync_add_and_fetch(&count, 1)];
}
- (NSOperatingSystemVersion)operatingSystemVersion {
  NSArray *v = [sys_string("kern.osproductversion", @"17.0") componentsSeparatedByString:@"."];
  NSInteger n[3] = {0, 0, 0};
  for (NSUInteger i = 0; i < 3 && i < [v count]; i++) n[i] = [[v objectAtIndex:i] integerValue];
  return (NSOperatingSystemVersion){n[0], n[1], n[2]};
}
- (NSString *)operatingSystemVersionString {
  return [NSString stringWithFormat:@"Version %@ (Build %@)", sys_string("kern.osproductversion", @"17.0"),
                                    sys_string("kern.osversion", @"21A329")];
}
- (BOOL)isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion)w {
  NSOperatingSystemVersion v = [self operatingSystemVersion];
  if (v.majorVersion != w.majorVersion) return v.majorVersion > w.majorVersion;
  if (v.minorVersion != w.minorVersion) return v.minorVersion > w.minorVersion;
  return v.patchVersion >= w.patchVersion;
}
static long long sys_number(const char *name, long long otherwise) {
  long long v = 0;
  size_t n = sizeof v;
  return sysctlbyname(name, &v, &n, NULL, 0) || !v ? otherwise : v;
}
- (NSUInteger)processorCount { return (NSUInteger)(int)sys_number("hw.ncpu", 6); }
- (NSUInteger)activeProcessorCount { return [self processorCount]; }
- (unsigned long long)physicalMemory { return (unsigned long long)sys_number("hw.memsize", 4ll << 30); }
- (NSTimeInterval)systemUptime { return apx_now(); }
- (id<NSObject>)beginActivityWithOptions:(NSActivityOptions)options reason:(NSString *)reason {
  return [[[_APXActivity alloc] init] autorelease];  // nothing here sleeps or ends an idle app
}
- (void)endActivity:(id<NSObject>)activity {}
- (void)performActivityWithOptions:(NSActivityOptions)options
                            reason:(NSString *)reason
                        usingBlock:(void (^)(void))block {
  block();
}
- (void)performExpiringActivityWithReason:(NSString *)reason usingBlock:(void (^)(BOOL))block {
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ block(NO); });
}
- (NSProcessInfoThermalState)thermalState { return NSProcessInfoThermalStateNominal; }
- (BOOL)isLowPowerModeEnabled { return NO; }
- (BOOL)isMacCatalystApp { return NO; }
- (BOOL)isiOSAppOnMac { return NO; }
@end
