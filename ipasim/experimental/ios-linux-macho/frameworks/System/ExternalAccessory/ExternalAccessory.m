// No accessory is ever connected.
#import <ExternalAccessory/ExternalAccessory.h>
#import "ApxSystem_Private.h"

NSString *const EAAccessoryKey = @"EAAccessoryKey", *const EAAccessorySelectedKey = @"EAAccessorySelectedKey",
                *const EABluetoothAccessoryPickerErrorDomain = @"EABluetoothAccessoryPickerErrorDomain",
                *const EAAccessoryDidConnectNotification = @"EAAccessoryDidConnectNotification",
                *const EAAccessoryDidDisconnectNotification = @"EAAccessoryDidDisconnectNotification";

@implementation EAAccessoryManager
+ (EAAccessoryManager *)sharedAccessoryManager {
  static EAAccessoryManager *manager;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ manager = [EAAccessoryManager new]; });
  return manager;
}
- (NSArray<EAAccessory *> *)connectedAccessories { return @[]; }
- (void)registerForLocalNotifications {}
- (void)unregisterForLocalNotifications {}
- (void)showBluetoothAccessoryPickerWithNameFilter:(NSPredicate *)predicate completion:(EABluetoothAccessoryPickerCompletion)completion {
  ApxSystemAlert(@"Select an Accessory", @"There is none near.", @[ @"Cancel" ], ^(NSInteger index) {
    if (completion) completion([NSError errorWithDomain:EABluetoothAccessoryPickerErrorDomain code:EABluetoothAccessoryPickerResultCancelled userInfo:nil]);
  });
}
@end
@implementation EAAccessory
- (BOOL)isConnected { return NO; }
- (NSUInteger)connectionID { return 0; }
- (NSString *)name { return @""; }
- (NSString *)manufacturer { return @""; }
- (NSString *)modelNumber { return @""; }
- (NSString *)serialNumber { return @""; }
- (NSString *)firmwareRevision { return @""; }
- (NSString *)hardwareRevision { return @""; }
- (NSString *)dockType { return @""; }
- (NSArray<NSString *> *)protocolStrings { return @[]; }
@end
@implementation EASession
- (instancetype)initWithAccessory:(EAAccessory *)accessory forProtocol:(NSString *)protocol { return nil; }
@end

@implementation EAWiFiUnconfiguredAccessoryBrowser {
  dispatch_queue_t _queue;
}
- (instancetype)initWithDelegate:(id<EAWiFiUnconfiguredAccessoryBrowserDelegate>)delegate queue:(dispatch_queue_t)queue {
  if ((self = [super init])) {
    _delegate = delegate;
    _queue = queue ?: dispatch_get_main_queue();
  }
  return self;
}
- (NSSet<EAWiFiUnconfiguredAccessory *> *)unconfiguredAccessories { return [NSSet set]; }
- (void)_apxState:(EAWiFiUnconfiguredAccessoryBrowserState)state {
  dispatch_async(_queue ?: dispatch_get_main_queue(), ^{ [self.delegate accessoryBrowser:self didUpdateState:state]; });
}
- (void)startSearchingForUnconfiguredAccessoriesMatchingPredicate:(NSPredicate *)predicate {
  apx_gap("EAWiFiUnconfiguredAccessoryBrowser: no accessory is ever found");
  [self _apxState:EAWiFiUnconfiguredAccessoryBrowserStateSearching];
}
- (void)stopSearchingForUnconfiguredAccessories { [self _apxState:EAWiFiUnconfiguredAccessoryBrowserStateStopped]; }
- (void)configureAccessory:(EAWiFiUnconfiguredAccessory *)accessory withConfigurationUIOnViewController:(UIViewController *)vc {
  dispatch_async(_queue ?: dispatch_get_main_queue(), ^{
    [self.delegate accessoryBrowser:self didFinishConfiguringAccessory:accessory withStatus:EAWiFiUnconfiguredAccessoryConfigurationStatusFailed];
  });
}
@end
@implementation EAWiFiUnconfiguredAccessory
- (NSString *)name { return @""; }
- (NSString *)manufacturer { return @""; }
- (NSString *)model { return @""; }
- (NSString *)ssid { return @""; }
- (NSString *)macAddress { return @""; }
- (EAWiFiUnconfiguredAccessoryProperties)properties { return 0; }
@end
