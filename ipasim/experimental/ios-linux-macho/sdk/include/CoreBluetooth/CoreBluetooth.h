#ifndef APX_COREBLUETOOTH_H
#define APX_COREBLUETOOTH_H
#import <Foundation/Foundation.h>
// The bits of CBCharacteristicProperties and the numbers of CBATTError are those of the Bluetooth core specification
// (volume 3, parts G and F).
NS_ASSUME_NONNULL_BEGIN
@class CBCentral, CBCentralManager, CBPeripheral, CBL2CAPChannel, CBPeripheralManager, CBAttribute, CBService,
    CBMutableService, CBCharacteristic, CBMutableCharacteristic, CBDescriptor, CBMutableDescriptor, CBManager,
    CBATTRequest, CBPeer, CBUUID;
@protocol CBCentralManagerDelegate, CBPeripheralDelegate, CBPeripheralManagerDelegate;
typedef NSString * CBConnectionEventMatchingOption NS_TYPED_EXTENSIBLE_ENUM;
typedef uint16_t CBL2CAPPSM;
FOUNDATION_EXPORT NSString *const CBErrorDomain;
FOUNDATION_EXPORT NSString *const CBATTErrorDomain;
typedef NS_OPTIONS(NSUInteger, CBCentralManagerFeature) {
  CBCentralManagerFeatureExtendedScanAndConnect = 1 << 0,
  CBCentralManagerFeatureChannelSounding = 1 << 1,
} NS_SWIFT_NAME(CBCentralManager.Feature);
typedef NS_ENUM(NSInteger, CBConnectionEvent) {
  CBConnectionEventPeerConnected,
  CBConnectionEventPeerDisconnected,
};
typedef NS_ENUM(NSInteger, CBCentralManagerState) {
  CBCentralManagerStateUnknown = 0,
  CBCentralManagerStateResetting = 1,
  CBCentralManagerStateUnsupported = 2,
  CBCentralManagerStateUnauthorized = 3,
  CBCentralManagerStatePoweredOff = 4,
  CBCentralManagerStatePoweredOn = 5,
};
typedef NS_ENUM(NSInteger, CBCharacteristicWriteType) {
  CBCharacteristicWriteWithResponse,
  CBCharacteristicWriteWithoutResponse,
};
typedef NS_ENUM(NSInteger, CBPeripheralState) {
  CBPeripheralStateDisconnected,
  CBPeripheralStateConnecting,
  CBPeripheralStateConnected,
  CBPeripheralStateDisconnecting,
};
typedef NS_ENUM(NSInteger, CBPeripheralManagerAuthorizationStatus) {
  CBPeripheralManagerAuthorizationStatusNotDetermined,
  CBPeripheralManagerAuthorizationStatusRestricted,
  CBPeripheralManagerAuthorizationStatusDenied,
  CBPeripheralManagerAuthorizationStatusAuthorized,
};
typedef NS_ENUM(NSInteger, CBPeripheralManagerState) {
  CBPeripheralManagerStateUnknown,
  CBPeripheralManagerStateResetting,
  CBPeripheralManagerStateUnsupported,
  CBPeripheralManagerStateUnauthorized,
  CBPeripheralManagerStatePoweredOff,
  CBPeripheralManagerStatePoweredOn,
};
typedef NS_ENUM(NSInteger, CBPeripheralManagerConnectionLatency) {
  CBPeripheralManagerConnectionLatencyLow,
  CBPeripheralManagerConnectionLatencyMedium,
  CBPeripheralManagerConnectionLatencyHigh,
};
typedef NS_OPTIONS(NSUInteger, CBAttributePermissions) {
  CBAttributePermissionsReadable = 1 << 0,
  CBAttributePermissionsWriteable = 1 << 1,
  CBAttributePermissionsReadEncryptionRequired = 1 << 2,
  CBAttributePermissionsWriteEncryptionRequired = 1 << 3,
};
typedef NS_OPTIONS(NSUInteger, CBCharacteristicProperties) {
  CBCharacteristicPropertyBroadcast NS_SWIFT_NAME(broadcast) = 1 << 0,
  CBCharacteristicPropertyRead NS_SWIFT_NAME(read) = 1 << 1,
  CBCharacteristicPropertyWriteWithoutResponse NS_SWIFT_NAME(writeWithoutResponse) = 1 << 2,
  CBCharacteristicPropertyWrite NS_SWIFT_NAME(write) = 1 << 3,
  CBCharacteristicPropertyNotify NS_SWIFT_NAME(notify) = 1 << 4,
  CBCharacteristicPropertyIndicate NS_SWIFT_NAME(indicate) = 1 << 5,
  CBCharacteristicPropertyAuthenticatedSignedWrites NS_SWIFT_NAME(authenticatedSignedWrites) = 1 << 6,
  CBCharacteristicPropertyExtendedProperties NS_SWIFT_NAME(extendedProperties) = 1 << 7,
  CBCharacteristicPropertyNotifyEncryptionRequired NS_SWIFT_NAME(notifyEncryptionRequired) = 1 << 8,
  CBCharacteristicPropertyIndicateEncryptionRequired NS_SWIFT_NAME(indicateEncryptionRequired) = 1 << 9,
};
typedef NS_ENUM(NSInteger, CBManagerState) {
  CBManagerStateUnknown = 0,
  CBManagerStateResetting = 1,
  CBManagerStateUnsupported = 2,
  CBManagerStateUnauthorized = 3,
  CBManagerStatePoweredOff = 4,
  CBManagerStatePoweredOn = 5,
};
typedef NS_ENUM(NSInteger, CBManagerAuthorization) {
  CBManagerAuthorizationNotDetermined = 0,
  CBManagerAuthorizationRestricted = 1,
  CBManagerAuthorizationDenied = 2,
  CBManagerAuthorizationAllowedAlways = 3,
};
typedef NS_ERROR_ENUM(CBErrorDomain, CBError) {
  CBErrorUnknown,
  CBErrorInvalidParameters,
  CBErrorInvalidHandle,
  CBErrorNotConnected,
  CBErrorOutOfSpace,
  CBErrorOperationCancelled,
  CBErrorConnectionTimeout,
  CBErrorPeripheralDisconnected,
  CBErrorUUIDNotAllowed,
  CBErrorAlreadyAdvertising,
  CBErrorConnectionFailed,
  CBErrorConnectionLimitReached,
  CBErrorOperationNotSupported,
  CBErrorUnknownDevice,
  CBErrorUnkownDevice NS_SWIFT_NAME(unkownDevice) = CBErrorUnknownDevice,
  CBErrorEncryptionTimedOut,
  CBErrorPeerRemovedPairingInformation,
  CBErrorTooManyLEPairedDevices,
  CBErrorChannelSoundingConfigurationFailed,  // UNDOCUMENTED: this number and the next
  CBErrorChannelSoundingProcedureFailed,
};
typedef NS_ERROR_ENUM(CBATTErrorDomain, CBATTError) {
  CBATTErrorSuccess = 0x00,
  CBATTErrorInvalidHandle = 0x01,
  CBATTErrorReadNotPermitted = 0x02,
  CBATTErrorWriteNotPermitted = 0x03,
  CBATTErrorInvalidPdu = 0x04,
  CBATTErrorInsufficientAuthentication = 0x05,
  CBATTErrorRequestNotSupported = 0x06,
  CBATTErrorInvalidOffset = 0x07,
  CBATTErrorInsufficientAuthorization = 0x08,
  CBATTErrorPrepareQueueFull = 0x09,
  CBATTErrorAttributeNotFound = 0x0a,
  CBATTErrorAttributeNotLong = 0x0b,
  CBATTErrorInsufficientEncryptionKeySize = 0x0c,
  CBATTErrorInvalidAttributeValueLength = 0x0d,
  CBATTErrorUnlikelyError = 0x0e,
  CBATTErrorInsufficientEncryption = 0x0f,
  CBATTErrorUnsupportedGroupType = 0x10,
  CBATTErrorInsufficientResources = 0x11,
};
FOUNDATION_EXPORT NSString *const CBCentralManagerOptionShowPowerAlertKey;
FOUNDATION_EXPORT NSString *const CBCentralManagerOptionRestoreIdentifierKey;
FOUNDATION_EXPORT NSString *const CBCentralManagerRestoredStatePeripheralsKey;
FOUNDATION_EXPORT NSString *const CBCentralManagerRestoredStateScanServicesKey;
FOUNDATION_EXPORT NSString *const CBCentralManagerRestoredStateScanOptionsKey;
FOUNDATION_EXPORT NSString *const CBConnectPeripheralOptionEnableAutoReconnect;
FOUNDATION_EXPORT NSString *const CBConnectPeripheralOptionEnableTransportBridgingKey;
FOUNDATION_EXPORT NSString *const CBConnectPeripheralOptionNotifyOnConnectionKey;
FOUNDATION_EXPORT NSString *const CBConnectPeripheralOptionNotifyOnDisconnectionKey;
FOUNDATION_EXPORT NSString *const CBConnectPeripheralOptionNotifyOnNotificationKey;
FOUNDATION_EXPORT NSString *const CBConnectPeripheralOptionRequiresANCS;
FOUNDATION_EXPORT NSString *const CBConnectPeripheralOptionStartDelayKey;
FOUNDATION_EXPORT NSString *const CBCentralManagerScanOptionAllowDuplicatesKey;
FOUNDATION_EXPORT NSString *const CBCentralManagerScanOptionSolicitedServiceUUIDsKey;
FOUNDATION_EXPORT CBConnectionEventMatchingOption const CBConnectionEventMatchingOptionPeripheralUUIDs;
FOUNDATION_EXPORT CBConnectionEventMatchingOption const CBConnectionEventMatchingOptionServiceUUIDs;
FOUNDATION_EXPORT NSString *const CBAdvertisementDataLocalNameKey;
FOUNDATION_EXPORT NSString *const CBAdvertisementDataManufacturerDataKey;
FOUNDATION_EXPORT NSString *const CBAdvertisementDataServiceDataKey;
FOUNDATION_EXPORT NSString *const CBAdvertisementDataServiceUUIDsKey;
FOUNDATION_EXPORT NSString *const CBAdvertisementDataOverflowServiceUUIDsKey;
FOUNDATION_EXPORT NSString *const CBAdvertisementDataTxPowerLevelKey;
FOUNDATION_EXPORT NSString *const CBAdvertisementDataIsConnectable;
FOUNDATION_EXPORT NSString *const CBAdvertisementDataSolicitedServiceUUIDsKey;
FOUNDATION_EXPORT NSString *const CBPeripheralManagerOptionShowPowerAlertKey;
FOUNDATION_EXPORT NSString *const CBPeripheralManagerOptionRestoreIdentifierKey;
FOUNDATION_EXPORT NSString *const CBPeripheralManagerRestoredStateServicesKey;
FOUNDATION_EXPORT NSString *const CBPeripheralManagerRestoredStateAdvertisementDataKey;
FOUNDATION_EXPORT NSString *const CBUUIDCharacteristicObservationScheduleString;
FOUNDATION_EXPORT NSString *const CBUUIDCharacteristicExtendedPropertiesString;
FOUNDATION_EXPORT NSString *const CBUUIDCharacteristicUserDescriptionString;
FOUNDATION_EXPORT NSString *const CBUUIDClientCharacteristicConfigurationString;
FOUNDATION_EXPORT NSString *const CBUUIDServerCharacteristicConfigurationString;
FOUNDATION_EXPORT NSString *const CBUUIDCharacteristicFormatString;
FOUNDATION_EXPORT NSString *const CBUUIDCharacteristicAggregateFormatString;
FOUNDATION_EXPORT NSString *const CBUUIDL2CAPPSMCharacteristicString;
FOUNDATION_EXPORT NSString *const CBCentralManagerOptionDeviceAccessForMedia;
FOUNDATION_EXPORT NSString *const CBUUIDCharacteristicValidRangeString;
@protocol CBCentralManagerDelegate <NSObject>
@optional
- (void)centralManager:(CBCentralManager *)central didConnectPeripheral:(CBPeripheral *)peripheral
    NS_SWIFT_NAME(centralManager(_:didConnect:));
- (void)centralManager:(CBCentralManager *)central didDisconnectPeripheral:(CBPeripheral *)peripheral
    error:(nullable NSError *)error;
- (void)centralManager:(CBCentralManager *)central didFailToConnectPeripheral:(CBPeripheral *)peripheral
    error:(nullable NSError *)error NS_SWIFT_NAME(centralManager(_:didFailToConnect:error:));
- (void)centralManager:(CBCentralManager *)central connectionEventDidOccur:(CBConnectionEvent)event
    forPeripheral:(CBPeripheral *)peripheral NS_SWIFT_NAME(centralManager(_:connectionEventDidOccur:for:));
- (void)centralManager:(CBCentralManager *)central didDiscoverPeripheral:(CBPeripheral *)peripheral
    advertisementData:(NSDictionary<NSString *, id> *)advertisementData RSSI:(NSNumber *)RSSI
    NS_SWIFT_NAME(centralManager(_:didDiscover:advertisementData:rssi:));
@required
- (void)centralManagerDidUpdateState:(CBCentralManager *)central;
@optional
- (void)centralManager:(CBCentralManager *)central willRestoreState:(NSDictionary<NSString *, id> *)dict;
- (void)centralManager:(CBCentralManager *)central didUpdateANCSAuthorizationForPeripheral:(CBPeripheral *)peripheral
    NS_SWIFT_NAME(centralManager(_:didUpdateANCSAuthorizationFor:));
- (void)centralManager:(CBCentralManager *)central didDisconnectPeripheral:(CBPeripheral *)peripheral
    timestamp:(CFAbsoluteTime)timestamp isReconnecting:(BOOL)isReconnecting error:(nullable NSError *)error;
@end
typedef NS_ENUM(NSInteger, CBChannelSoundingSessionConfigurationRole) { CBChannelSoundingSessionConfigurationRoleInitiator } NS_SWIFT_NAME(CBChannelSoundingSessionConfiguration.Role);
@interface CBChannelSoundingSessionConfiguration : NSObject
@property (nonatomic, readonly) CBChannelSoundingSessionConfigurationRole role;
- (instancetype)initWithRole:(CBChannelSoundingSessionConfigurationRole)role;
@end
@interface CBChannelSoundingProcedureResults : NSObject  // only a session makes them
@property (nonatomic, readonly) double distance;
@end
@protocol CBPeripheralDelegate <NSObject>
@optional
- (void)peripheral:(CBPeripheral *)peripheral didDiscoverServices:(nullable NSError *)error;
- (void)peripheral:(CBPeripheral *)peripheral didDiscoverIncludedServicesForService:(CBService *)service
    error:(nullable NSError *)error NS_SWIFT_NAME(peripheral(_:didDiscoverIncludedServicesFor:error:));
- (void)peripheral:(CBPeripheral *)peripheral didDiscoverCharacteristicsForService:(CBService *)service
    error:(nullable NSError *)error NS_SWIFT_NAME(peripheral(_:didDiscoverCharacteristicsFor:error:));
- (void)peripheral:(CBPeripheral *)peripheral
    didDiscoverDescriptorsForCharacteristic:(CBCharacteristic *)characteristic error:(nullable NSError *)error
    NS_SWIFT_NAME(peripheral(_:didDiscoverDescriptorsFor:error:));
- (void)peripheral:(CBPeripheral *)peripheral didUpdateValueForCharacteristic:(CBCharacteristic *)characteristic
    error:(nullable NSError *)error NS_SWIFT_NAME(peripheral(_:didUpdateValueFor:error:));
- (void)peripheral:(CBPeripheral *)peripheral didUpdateValueForDescriptor:(CBDescriptor *)descriptor
    error:(nullable NSError *)error NS_SWIFT_NAME(peripheral(_:didUpdateValueFor:error:));
- (void)peripheral:(CBPeripheral *)peripheral didWriteValueForCharacteristic:(CBCharacteristic *)characteristic
    error:(nullable NSError *)error NS_SWIFT_NAME(peripheral(_:didWriteValueFor:error:));
- (void)peripheral:(CBPeripheral *)peripheral didWriteValueForDescriptor:(CBDescriptor *)descriptor
    error:(nullable NSError *)error NS_SWIFT_NAME(peripheral(_:didWriteValueFor:error:));
- (void)peripheralIsReadyToSendWriteWithoutResponse:(CBPeripheral *)peripheral
    NS_SWIFT_NAME(peripheralIsReady(toSendWriteWithoutResponse:));
- (void)peripheral:(CBPeripheral *)peripheral
    didUpdateNotificationStateForCharacteristic:(CBCharacteristic *)characteristic error:(nullable NSError *)error
    NS_SWIFT_NAME(peripheral(_:didUpdateNotificationStateFor:error:));
- (void)peripheral:(CBPeripheral *)peripheral didReadRSSI:(NSNumber *)RSSI error:(nullable NSError *)error;
- (void)peripheralDidUpdateRSSI:(CBPeripheral *)peripheral error:(nullable NSError *)error;
- (void)peripheralDidUpdateName:(CBPeripheral *)peripheral;
- (void)peripheral:(CBPeripheral *)peripheral didModifyServices:(NSArray<CBService *> *)invalidatedServices;
- (void)peripheral:(CBPeripheral *)peripheral didOpenL2CAPChannel:(nullable CBL2CAPChannel *)channel
    error:(nullable NSError *)error NS_SWIFT_NAME(peripheral(_:didOpen:error:));
- (void)peripheral:(CBPeripheral *)peripheral didReceiveChannelSoundingProcedureResults:(nullable CBChannelSoundingProcedureResults *)results
    error:(nullable NSError *)error NS_SWIFT_NAME(peripheral(_:didReceive:error:));
- (void)peripheral:(CBPeripheral *)peripheral didCompleteChannelSoundingSession:(nullable NSError *)error;
@end
@protocol CBPeripheralManagerDelegate <NSObject>
- (void)peripheralManagerDidUpdateState:(CBPeripheralManager *)peripheral;
@optional
- (void)peripheralManager:(CBPeripheralManager *)peripheral willRestoreState:(NSDictionary<NSString *, id> *)dict;
- (void)peripheralManager:(CBPeripheralManager *)peripheral didAddService:(CBService *)service
    error:(nullable NSError *)error NS_SWIFT_NAME(peripheralManager(_:didAdd:error:));
- (void)peripheralManagerDidStartAdvertising:(CBPeripheralManager *)peripheral error:(nullable NSError *)error;
- (void)peripheralManager:(CBPeripheralManager *)peripheral central:(CBCentral *)central
    didSubscribeToCharacteristic:(CBCharacteristic *)characteristic
    NS_SWIFT_NAME(peripheralManager(_:central:didSubscribeTo:));
- (void)peripheralManager:(CBPeripheralManager *)peripheral central:(CBCentral *)central
    didUnsubscribeFromCharacteristic:(CBCharacteristic *)characteristic
    NS_SWIFT_NAME(peripheralManager(_:central:didUnsubscribeFrom:));
- (void)peripheralManagerIsReadyToUpdateSubscribers:(CBPeripheralManager *)peripheral
    NS_SWIFT_NAME(peripheralManagerIsReady(toUpdateSubscribers:));
- (void)peripheralManager:(CBPeripheralManager *)peripheral didReceiveReadRequest:(CBATTRequest *)request
    NS_SWIFT_NAME(peripheralManager(_:didReceiveRead:));
- (void)peripheralManager:(CBPeripheralManager *)peripheral
    didReceiveWriteRequests:(NSArray<CBATTRequest *> *)requests NS_SWIFT_NAME(peripheralManager(_:didReceiveWrite:));
- (void)peripheralManager:(CBPeripheralManager *)peripheral didPublishL2CAPChannel:(CBL2CAPPSM)PSM
    error:(nullable NSError *)error;
- (void)peripheralManager:(CBPeripheralManager *)peripheral didUnpublishL2CAPChannel:(CBL2CAPPSM)PSM
    error:(nullable NSError *)error;
- (void)peripheralManager:(CBPeripheralManager *)peripheral didOpenL2CAPChannel:(nullable CBL2CAPChannel *)channel
    error:(nullable NSError *)error NS_SWIFT_NAME(peripheralManager(_:didOpen:error:));
@end
@interface CBPeer : NSObject <NSCopying>
@property (nonatomic, readonly) NSUUID *identifier;
@end
@interface CBCentral : CBPeer <NSCopying>
@property (nonatomic, readonly) NSUInteger maximumUpdateValueLength;
@end
@interface CBManager : NSObject
@property (nonatomic, readonly) CBManagerState state;
@property (class, nonatomic, readonly) CBManagerAuthorization authorization;
@property (nonatomic, readonly) CBManagerAuthorization authorization;
@end
@interface CBCentralManager : CBManager
- (instancetype)init;
- (instancetype)initWithDelegate:(nullable id<CBCentralManagerDelegate>)delegate queue:(nullable dispatch_queue_t)queue;
- (instancetype)initWithDelegate:(nullable id<CBCentralManagerDelegate>)delegate
    queue:(nullable dispatch_queue_t)queue options:(nullable NSDictionary<NSString *, id> *)options;
- (void)connectPeripheral:(CBPeripheral *)peripheral options:(nullable NSDictionary<NSString *, id> *)options
    NS_SWIFT_NAME(connect(_:options:));
- (void)cancelPeripheralConnection:(CBPeripheral *)peripheral;
- (NSArray<CBPeripheral *> *)retrieveConnectedPeripheralsWithServices:(NSArray<CBUUID *> *)serviceUUIDs
    NS_SWIFT_NAME(retrieveConnectedPeripherals(withServices:));
- (NSArray<CBPeripheral *> *)retrievePeripheralsWithIdentifiers:(NSArray<NSUUID *> *)identifiers
    NS_SWIFT_NAME(retrievePeripherals(withIdentifiers:));
- (void)scanForPeripheralsWithServices:(nullable NSArray<CBUUID *> *)serviceUUIDs
    options:(nullable NSDictionary<NSString *, id> *)options NS_SWIFT_NAME(scanForPeripherals(withServices:options:));
- (void)stopScan;
@property (nonatomic, readonly) BOOL isScanning;
+ (BOOL)supportsFeatures:(CBCentralManagerFeature)features NS_SWIFT_NAME(supports(_:));
@property (nonatomic, weak, nullable) id<CBCentralManagerDelegate> delegate;
- (void)registerForConnectionEventsWithOptions:(nullable NSDictionary<NSString *, id> *)options
    NS_SWIFT_NAME(registerForConnectionEvents(options:));
@end
@interface CBPeripheral : CBPeer <NSCopying>
@property (readonly, nullable) NSString *name;
@property (nonatomic, weak, nullable) id<CBPeripheralDelegate> delegate;
- (void)discoverServices:(nullable NSArray<CBUUID *> *)serviceUUIDs;
- (void)discoverIncludedServices:(nullable NSArray<CBUUID *> *)includedServiceUUIDs forService:(CBService *)service
    NS_SWIFT_NAME(discoverIncludedServices(_:for:));
@property (readonly, nullable) NSArray<CBService *> *services;
- (void)discoverCharacteristics:(nullable NSArray<CBUUID *> *)characteristicUUIDs forService:(CBService *)service
    NS_SWIFT_NAME(discoverCharacteristics(_:for:));
- (void)discoverDescriptorsForCharacteristic:(CBCharacteristic *)characteristic
    NS_SWIFT_NAME(discoverDescriptors(for:));
- (void)readValueForCharacteristic:(CBCharacteristic *)characteristic NS_SWIFT_NAME(readValue(for:));
- (void)readValueForDescriptor:(CBDescriptor *)descriptor NS_SWIFT_NAME(readValue(for:));
- (void)writeValue:(NSData *)data forCharacteristic:(CBCharacteristic *)characteristic
    type:(CBCharacteristicWriteType)type NS_SWIFT_NAME(writeValue(_:for:type:));
- (void)writeValue:(NSData *)data forDescriptor:(CBDescriptor *)descriptor NS_SWIFT_NAME(writeValue(_:for:));
- (NSUInteger)maximumWriteValueLengthForType:(CBCharacteristicWriteType)type
    NS_SWIFT_NAME(maximumWriteValueLength(for:));
- (void)setNotifyValue:(BOOL)enabled forCharacteristic:(CBCharacteristic *)characteristic
    NS_SWIFT_NAME(setNotifyValue(_:for:));
@property (readonly) CBPeripheralState state;
@property (readonly) BOOL canSendWriteWithoutResponse;
- (void)readRSSI;
@property (readonly, nullable) NSNumber *RSSI NS_SWIFT_NAME(rssi);
- (void)openL2CAPChannel:(CBL2CAPPSM)PSM;
- (void)startChannelSoundingSession:(CBChannelSoundingSessionConfiguration *)configuration;
- (void)cancelChannelSoundingSession;
@property (readonly) BOOL ancsAuthorized;
@end
@interface CBL2CAPChannel : NSObject
@property (nonatomic, readonly, nullable) NSInputStream *inputStream;
@property (nonatomic, readonly, nullable) NSOutputStream *outputStream;
@property (nonatomic, readonly, nullable) CBPeer *peer;
@property (nonatomic, readonly) CBL2CAPPSM PSM NS_SWIFT_NAME(psm);
@end
@interface CBPeripheralManager : CBManager
- (instancetype)init;
- (instancetype)initWithDelegate:(nullable id<CBPeripheralManagerDelegate>)delegate
    queue:(nullable dispatch_queue_t)queue;
- (instancetype)initWithDelegate:(nullable id<CBPeripheralManagerDelegate>)delegate
    queue:(nullable dispatch_queue_t)queue options:(nullable NSDictionary<NSString *, id> *)options;
@property (nonatomic, weak, nullable) id<CBPeripheralManagerDelegate> delegate;
+ (CBPeripheralManagerAuthorizationStatus)authorizationStatus;
- (void)addService:(CBMutableService *)service NS_SWIFT_NAME(add(_:));
- (void)removeService:(CBMutableService *)service NS_SWIFT_NAME(remove(_:));
- (void)removeAllServices;
- (void)startAdvertising:(nullable NSDictionary<NSString *, id> *)advertisementData;
- (void)stopAdvertising;
@property (nonatomic, readonly) BOOL isAdvertising;
- (BOOL)updateValue:(NSData *)value forCharacteristic:(CBMutableCharacteristic *)characteristic
    onSubscribedCentrals:(nullable NSArray<CBCentral *> *)centrals
    NS_SWIFT_NAME(updateValue(_:for:onSubscribedCentrals:));
- (void)respondToRequest:(CBATTRequest *)request withResult:(CBATTError)result NS_SWIFT_NAME(respond(to:withResult:));
- (void)setDesiredConnectionLatency:(CBPeripheralManagerConnectionLatency)latency forCentral:(CBCentral *)central
    NS_SWIFT_NAME(setDesiredConnectionLatency(_:for:));
- (void)publishL2CAPChannelWithEncryption:(BOOL)encryptionRequired NS_SWIFT_NAME(publishL2CAPChannel(withEncryption:));
- (void)unpublishL2CAPChannel:(CBL2CAPPSM)PSM;
@end
@interface CBAttribute : NSObject
@property (nonatomic, readonly) CBUUID *UUID NS_SWIFT_NAME(uuid);
@end
@interface CBService : CBAttribute
@property (nonatomic, weak, readonly, nullable) CBPeripheral *peripheral;
@property (nonatomic, readonly) BOOL isPrimary;
@property (readonly, nullable) NSArray<CBCharacteristic *> *characteristics;
@property (readonly, nullable) NSArray<CBService *> *includedServices;
@end
@interface CBMutableService : CBService
- (instancetype)initWithType:(CBUUID *)UUID primary:(BOOL)isPrimary;
@property (nullable) NSArray<CBCharacteristic *> *characteristics;
@property (nullable) NSArray<CBService *> *includedServices;
@end
@interface CBCharacteristic : CBAttribute
@property (nonatomic, weak, readonly, nullable) CBService *service;
@property (readonly, nullable) NSData *value;
@property (readonly, nullable) NSArray<CBDescriptor *> *descriptors;
@property (nonatomic, readonly) CBCharacteristicProperties properties;
@property (readonly) BOOL isNotifying;
@property (readonly) BOOL isBroadcasted;
@end
@interface CBMutableCharacteristic : CBCharacteristic
- (instancetype)initWithType:(CBUUID *)UUID properties:(CBCharacteristicProperties)properties
    value:(nullable NSData *)value permissions:(CBAttributePermissions)permissions;
@property (nullable) NSData *value;
@property (nullable) NSArray<CBDescriptor *> *descriptors;
@property (nonatomic) CBCharacteristicProperties properties;
@property (nonatomic) CBAttributePermissions permissions;
@property (readonly, nullable) NSArray<CBCentral *> *subscribedCentrals;
@end
@interface CBDescriptor : CBAttribute
@property (nonatomic, weak, readonly, nullable) CBCharacteristic *characteristic;
@property (readonly, nullable) id value;
@end
@interface CBMutableDescriptor : CBDescriptor
- (instancetype)initWithType:(CBUUID *)UUID value:(nullable id)value;
@end
@interface CBATTRequest : NSObject
@property (nonatomic, readonly) CBCentral *central;
@property (nonatomic, readonly) CBCharacteristic *characteristic;
@property (copy, nullable) NSData *value;
@property (nonatomic, readonly) NSUInteger offset;
@end
@interface CBUUID : NSObject <NSCopying>
+ (CBUUID *)UUIDWithString:(NSString *)theString NS_SWIFT_NAME(init(string:));
+ (CBUUID *)UUIDWithData:(NSData *)theData NS_SWIFT_NAME(init(data:));
+ (CBUUID *)UUIDWithCFUUID:(CFUUIDRef)theUUID NS_SWIFT_NAME(init(cfuuid:));
+ (CBUUID *)UUIDWithNSUUID:(NSUUID *)theUUID NS_SWIFT_NAME(init(nsuuid:));
@property (nonatomic, readonly) NSData *data;
@property (nonatomic, readonly) NSString *UUIDString NS_SWIFT_NAME(uuidString);
@end
NS_ASSUME_NONNULL_END
#endif
