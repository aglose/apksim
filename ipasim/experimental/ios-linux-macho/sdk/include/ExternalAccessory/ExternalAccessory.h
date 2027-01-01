#ifndef APX_EXTERNALACCESSORY_H
#define APX_EXTERNALACCESSORY_H
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@class UIViewController, EAAccessoryManager, EAAccessory, EASession, EAWiFiUnconfiguredAccessoryBrowser,
    EAWiFiUnconfiguredAccessory;
@protocol EAAccessoryDelegate, EAWiFiUnconfiguredAccessoryBrowserDelegate;
typedef void (^EABluetoothAccessoryPickerCompletion)(NSError *_Nullable error);
FOUNDATION_EXPORT NSString *const EABluetoothAccessoryPickerErrorDomain;
typedef NS_ERROR_ENUM(EABluetoothAccessoryPickerErrorDomain, EABluetoothAccessoryPickerErrorCode) {
  EABluetoothAccessoryPickerAlreadyConnected,
  EABluetoothAccessoryPickerResultNotFound,
  EABluetoothAccessoryPickerResultCancelled,
  EABluetoothAccessoryPickerResultFailed,
};
typedef NS_ENUM(NSInteger, EAWiFiUnconfiguredAccessoryBrowserState) {
  EAWiFiUnconfiguredAccessoryBrowserStateWiFiUnavailable,
  EAWiFiUnconfiguredAccessoryBrowserStateStopped,
  EAWiFiUnconfiguredAccessoryBrowserStateSearching,
  EAWiFiUnconfiguredAccessoryBrowserStateConfiguring,
};
typedef NS_ENUM(NSInteger, EAWiFiUnconfiguredAccessoryConfigurationStatus) {
  EAWiFiUnconfiguredAccessoryConfigurationStatusSuccess,
  EAWiFiUnconfiguredAccessoryConfigurationStatusUserCancelledConfiguration,
  EAWiFiUnconfiguredAccessoryConfigurationStatusFailed,
};
typedef NS_OPTIONS(NSUInteger, EAWiFiUnconfiguredAccessoryProperties) {
  EAWiFiUnconfiguredAccessoryPropertySupportsAirPlay NS_SWIFT_NAME(propertySupportsAirPlay) = 1 << 0,
  EAWiFiUnconfiguredAccessoryPropertySupportsAirPrint NS_SWIFT_NAME(propertySupportsAirPrint) = 1 << 1,
  EAWiFiUnconfiguredAccessoryPropertySupportsHomeKit NS_SWIFT_NAME(propertySupportsHomeKit) = 1 << 2,
};
FOUNDATION_EXPORT NSString *const EAAccessoryKey;
FOUNDATION_EXPORT NSString *const EAAccessorySelectedKey;
FOUNDATION_EXPORT NSString *const EAAccessoryDidConnectNotification;
FOUNDATION_EXPORT NSString *const EAAccessoryDidDisconnectNotification;
@protocol EAAccessoryDelegate <NSObject>
@optional
- (void)accessoryDidDisconnect:(EAAccessory *)accessory;
@end
@protocol EAWiFiUnconfiguredAccessoryBrowserDelegate <NSObject>
- (void)accessoryBrowser:(EAWiFiUnconfiguredAccessoryBrowser *)browser
    didUpdateState:(EAWiFiUnconfiguredAccessoryBrowserState)state NS_SWIFT_NAME(accessoryBrowser(_:didUpdate:));
- (void)accessoryBrowser:(EAWiFiUnconfiguredAccessoryBrowser *)browser
    didFinishConfiguringAccessory:(EAWiFiUnconfiguredAccessory *)accessory
    withStatus:(EAWiFiUnconfiguredAccessoryConfigurationStatus)status
    NS_SWIFT_NAME(accessoryBrowser(_:didFinishConfiguringAccessory:with:));
- (void)accessoryBrowser:(EAWiFiUnconfiguredAccessoryBrowser *)browser
    didFindUnconfiguredAccessories:(NSSet<EAWiFiUnconfiguredAccessory *> *)accessories;
- (void)accessoryBrowser:(EAWiFiUnconfiguredAccessoryBrowser *)browser
    didRemoveUnconfiguredAccessories:(NSSet<EAWiFiUnconfiguredAccessory *> *)accessories;
@end
@interface EAAccessoryManager : NSObject
+ (EAAccessoryManager *)sharedAccessoryManager NS_SWIFT_NAME(shared());
- (void)registerForLocalNotifications;
- (void)unregisterForLocalNotifications;
- (void)showBluetoothAccessoryPickerWithNameFilter:(nullable NSPredicate *)predicate
    completion:(EABluetoothAccessoryPickerCompletion)completion
    NS_SWIFT_NAME(showBluetoothAccessoryPicker(withNameFilter:completion:));
@property (nonatomic, readonly) NSArray<EAAccessory *> *connectedAccessories;
@end
@interface EAAccessory : NSObject
@property (nonatomic, weak, nullable) id<EAAccessoryDelegate> delegate;
@property (nonatomic, readonly, getter=isConnected) BOOL connected;
@property (nonatomic, readonly) NSUInteger connectionID;
@property (nonatomic, readonly) NSString *name;
@property (nonatomic, readonly) NSString *manufacturer;
@property (nonatomic, readonly) NSString *modelNumber;
@property (nonatomic, readonly) NSString *serialNumber;
@property (nonatomic, readonly) NSString *firmwareRevision;
@property (nonatomic, readonly) NSString *hardwareRevision;
@property (nonatomic, readonly) NSArray<NSString *> *protocolStrings;
@property (nonatomic, readonly) NSString *dockType;
@end
@interface EASession : NSObject
- (nullable instancetype)initWithAccessory:(EAAccessory *)accessory forProtocol:(NSString *)protocolString;
@property (nonatomic, readonly, nullable) EAAccessory *accessory;
@property (nonatomic, readonly, nullable) NSString *protocolString;
@property (nonatomic, readonly, nullable) NSInputStream *inputStream;
@property (nonatomic, readonly, nullable) NSOutputStream *outputStream;
@end
@interface EAWiFiUnconfiguredAccessoryBrowser : NSObject
- (instancetype)initWithDelegate:(nullable id<EAWiFiUnconfiguredAccessoryBrowserDelegate>)delegate
    queue:(nullable dispatch_queue_t)queue;
@property (nonatomic, weak, nullable) id<EAWiFiUnconfiguredAccessoryBrowserDelegate> delegate;
- (void)configureAccessory:(EAWiFiUnconfiguredAccessory *)accessory
    withConfigurationUIOnViewController:(UIViewController *)viewController
    NS_SWIFT_NAME(configureAccessory(_:withConfigurationUIOn:));
- (void)startSearchingForUnconfiguredAccessoriesMatchingPredicate:(nullable NSPredicate *)predicate
    NS_SWIFT_NAME(startSearchingForUnconfiguredAccessories(matching:));
- (void)stopSearchingForUnconfiguredAccessories;
@property (copy, readonly) NSSet<EAWiFiUnconfiguredAccessory *> *unconfiguredAccessories;
@end
@interface EAWiFiUnconfiguredAccessory : NSObject
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, copy, readonly) NSString *manufacturer;
@property (nonatomic, copy, readonly) NSString *model;
@property (nonatomic, copy, readonly) NSString *ssid;
@property (nonatomic, copy, readonly) NSString *macAddress;
@property (nonatomic, readonly) EAWiFiUnconfiguredAccessoryProperties properties;
@end
NS_ASSUME_NONNULL_END
#endif
