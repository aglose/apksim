// Identifiers, constants, and the objects that hold a service and what is in it.
#import "CB_Private.h"

NSString *const CBErrorDomain = @"CBErrorDomain", *const CBATTErrorDomain = @"CBATTErrorDomain";
#define KEY(name) NSString *const name = @#name
KEY(CBCentralManagerOptionShowPowerAlertKey);
KEY(CBCentralManagerOptionRestoreIdentifierKey);
KEY(CBCentralManagerOptionDeviceAccessForMedia);
KEY(CBCentralManagerRestoredStatePeripheralsKey);
KEY(CBCentralManagerRestoredStateScanServicesKey);
KEY(CBCentralManagerRestoredStateScanOptionsKey);
KEY(CBConnectPeripheralOptionEnableAutoReconnect);
KEY(CBConnectPeripheralOptionEnableTransportBridgingKey);
KEY(CBConnectPeripheralOptionNotifyOnConnectionKey);
KEY(CBConnectPeripheralOptionNotifyOnDisconnectionKey);
KEY(CBConnectPeripheralOptionNotifyOnNotificationKey);
KEY(CBConnectPeripheralOptionRequiresANCS);
KEY(CBConnectPeripheralOptionStartDelayKey);
KEY(CBCentralManagerScanOptionAllowDuplicatesKey);
KEY(CBCentralManagerScanOptionSolicitedServiceUUIDsKey);
KEY(CBConnectionEventMatchingOptionPeripheralUUIDs);
KEY(CBConnectionEventMatchingOptionServiceUUIDs);
KEY(CBAdvertisementDataLocalNameKey);
KEY(CBAdvertisementDataManufacturerDataKey);
KEY(CBAdvertisementDataServiceDataKey);
KEY(CBAdvertisementDataServiceUUIDsKey);
KEY(CBAdvertisementDataOverflowServiceUUIDsKey);
KEY(CBAdvertisementDataTxPowerLevelKey);
KEY(CBAdvertisementDataIsConnectable);
KEY(CBAdvertisementDataSolicitedServiceUUIDsKey);
KEY(CBPeripheralManagerOptionShowPowerAlertKey);
KEY(CBPeripheralManagerOptionRestoreIdentifierKey);
KEY(CBPeripheralManagerRestoredStateServicesKey);
KEY(CBPeripheralManagerRestoredStateAdvertisementDataKey);
// The numbers that the Bluetooth SIG has assigned to the descriptors.
NSString *const CBUUIDCharacteristicExtendedPropertiesString = @"2900", *const CBUUIDCharacteristicUserDescriptionString = @"2901",
                *const CBUUIDClientCharacteristicConfigurationString = @"2902", *const CBUUIDServerCharacteristicConfigurationString = @"2903",
                *const CBUUIDCharacteristicFormatString = @"2904", *const CBUUIDCharacteristicAggregateFormatString = @"2905",
                *const CBUUIDCharacteristicValidRangeString = @"2906", *const CBUUIDCharacteristicObservationScheduleString = @"2910";
// The one that is not the SIG's. UNDOCUMENTED: its value, so an app's own string of it is another one.
NSString *const CBUUIDL2CAPPSMCharacteristicString = @"A5D06E2C-5B0F-4E0B-9C3A-4C32434150A1";

NSError *ApxBTError(NSString *domain, NSInteger code) { return [NSError errorWithDomain:domain code:code userInfo:nil]; }

@implementation CBUUID {
  uint8_t _whole[16];
}
static CBUUID *make(NSData *d) {
  if (d.length != 2 && d.length != 4 && d.length != 16) return nil;
  CBUUID *u = [CBUUID new];
  u->_data = [d copy];
  // A short one stands for this one, with its number at the start (volume 3, part B, 2.5.1).
  static const uint8_t base[16] = {0, 0, 0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0x80, 0x5F, 0x9B, 0x34, 0xFB};
  memcpy(u->_whole, base, 16);
  memcpy(u->_whole + (d.length == 2 ? 2 : 0), d.bytes, d.length);
  return u;
}
CBUUID *ApxBTUUID(id text) {
  if (![text isKindOfClass:[NSString class]]) return nil;
  if ([text length] == 36) {
    NSUUID *u = [[NSUUID alloc] initWithUUIDString:text];
    return u ? [CBUUID UUIDWithNSUUID:u] : nil;
  }
  return [text length] == 4 || [text length] == 8 ? make(ApxBTBytes(text)) : nil;
}
+ (CBUUID *)UUIDWithString:(NSString *)text {
  CBUUID *u = ApxBTUUID(text);
  if (!u) [NSException raise:NSInvalidArgumentException format:@"%@ is not a UUID of 16, 32 or 128 bits", text];
  return u;
}
+ (CBUUID *)UUIDWithData:(NSData *)data {
  CBUUID *u = make(data);
  if (!u) [NSException raise:NSInvalidArgumentException format:@"a UUID has 2, 4 or 16 bytes, not %lu", (unsigned long)data.length];
  return u;
}
+ (CBUUID *)UUIDWithCFUUID:(CFUUIDRef)uuid {
  CFUUIDBytes b = CFUUIDGetUUIDBytes(uuid);
  return make([NSData dataWithBytes:&b length:sizeof b]);
}
+ (CBUUID *)UUIDWithNSUUID:(NSUUID *)uuid {
  uuid_t b;
  [uuid getUUIDBytes:b];
  return make([NSData dataWithBytes:b length:sizeof b]);
}
- (NSString *)UUIDString { return _data.length == 16 ? [[NSUUID alloc] initWithUUIDBytes:_whole].UUIDString : ApxBTHex(_data); }
- (BOOL)isEqual:(id)other { return [other isKindOfClass:[CBUUID class]] && !memcmp(_whole, ((CBUUID *)other)->_whole, 16); }
- (NSUInteger)hash { return [NSData dataWithBytesNoCopy:_whole length:16 freeWhenDone:NO].hash; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSString *)description { return self.UUIDString; }
@end

@implementation CBPeer
- (NSUUID *)identifier { return _identifier; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation CBCentral
- (NSUInteger)maximumUpdateValueLength { return kPacketLongest; }
@end
@implementation CBL2CAPChannel
@end

@implementation CBAttribute
- (CBUUID *)UUID { return _UUID; }
@end
@implementation CBService
- (CBPeripheral *)peripheral { return _peripheral; }
- (BOOL)isPrimary { return _isPrimary; }
@end
@implementation CBMutableService
@dynamic characteristics, includedServices;
- (instancetype)initWithType:(CBUUID *)uuid primary:(BOOL)primary {
  if ((self = [super init])) {
    _UUID = uuid;
    _isPrimary = primary;
  }
  return self;
}
- (void)setCharacteristics:(NSArray<CBCharacteristic *> *)all {
  for (CBCharacteristic *c in all) c->_service = self;
  [super setCharacteristics:[all copy]];
}
@end
@implementation CBCharacteristic
- (CBService *)service { return _service; }
- (CBCharacteristicProperties)properties { return _properties; }
- (BOOL)isBroadcasted { return NO; }
@end
@implementation CBMutableCharacteristic
@dynamic value, descriptors, properties;
- (instancetype)initWithType:(CBUUID *)uuid properties:(CBCharacteristicProperties)properties value:(NSData *)value
                 permissions:(CBAttributePermissions)permissions {
  if ((self = [super init])) {
    _UUID = uuid;
    // One with a value is answered from it, and can only be read.
    _properties = value ? CBCharacteristicPropertyRead : properties;
    _permissions = value ? CBAttributePermissionsReadable : permissions;
    self.value = [value copy];
  }
  return self;
}
- (NSArray<CBCentral *> *)subscribedCentrals { return self.apxSubscribed ? @[ ApxBTCentral() ] : @[]; }
- (void)setProperties:(CBCharacteristicProperties)properties { _properties = properties; }
- (void)setDescriptors:(NSArray<CBDescriptor *> *)all {
  for (CBDescriptor *d in all) d->_characteristic = self;
  [super setDescriptors:[all copy]];
}
@end
@implementation CBDescriptor
- (CBCharacteristic *)characteristic { return _characteristic; }
@end
@implementation CBMutableDescriptor
- (instancetype)initWithType:(CBUUID *)uuid value:(id)value {
  if ((self = [super init])) {
    _UUID = uuid;
    self.value = value;
  }
  return self;
}
@end
