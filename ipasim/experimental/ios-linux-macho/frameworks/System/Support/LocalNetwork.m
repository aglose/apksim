// The question about devices in the local network, for NSNetService and the Network overlay. Connections by themselves do not ask: what an
// app reaches here are this machine and, by its host names, the internet.
#import "ApxSystem_Private.h"
#include "bonjour.h"

static BOOL listedService(const char *type) {
  NSString *wanted = @(type);
  id all = [NSBundle.mainBundle objectForInfoDictionaryKey:@"NSBonjourServices"];
  for (NSString *one in [all isKindOfClass:NSArray.class] ? all : @[])
    if ([one isKindOfClass:NSString.class] &&
        [[one stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"."]] caseInsensitiveCompare:wanted] == 0)
      return YES;
  return NO;
}

// Reading an endpoint's TXT record is synchronous and must never raise a permission prompt.
int ApxLocalNetworkCanBrowse(const char *type) {
  return type && ApxPermission(@"local-network") > 0 && listedService(type);
}

// 0, or what mDNSResponder's API calls kDNSServiceErr_NoAuth (the type is not among the app's NSBonjourServices; browsing only) or
// kDNSServiceErr_PolicyDenied (the user said no). `done` runs on the main thread, later. type NULL: not for browsing.
void ApxLocalNetworkAsk(const char *type, void (^done)(int error)) {
  if (type && !listedService(type)) {
    apx_log([NSString stringWithFormat:@"Bonjour: the app may not look for %@: its Info.plist does not have it in NSBonjourServices", @(type)].UTF8String);
    ApxOnMain(^{ done(-65555); });
    return;
  }
  // UNDOCUMENTED: the words. Without NSLocalNetworkUsageDescription a device asks all the same, with a text of its own.
  ApxPermissionAsk(@"local-network", nil, [NSString stringWithFormat:@"“%@” Would Like to Find and Connect to Devices on Your Local Network", ApxAppName()],
                   ApxUsage(@"NSLocalNetworkUsageDescription") ?: @"This app will be able to discover and connect to devices on the networks you use.",
                   @[ @"Don’t Allow", @"Allow" ], @[ @-1, @1 ], ^(NSInteger answer) { done(answer > 0 ? 0 : -65570); });
}
// What a service without a name of its own is called; free() it.
char *ApxLocalNetworkName(void) { return strdup(UIDevice.currentDevice.name.UTF8String ?: "iPhone"); }
