// A radio with devices around it that the control command `bluetooth` describes. The kit has no part of a real radio.
#ifndef APX_CB_PRIVATE_H
#define APX_CB_PRIVATE_H
#import <CoreBluetooth/CoreBluetooth.h>
#import "ApxSystem_Private.h"

// ---- The devices ----
// A service, characteristic or descriptor of a device.
@interface ApxBTAttribute : NSObject {
 @package
  CBUUID *_uuid;
  NSData *_value;
  CBCharacteristicProperties _properties;
  BOOL _primary;
  int _error;  // of CBATTError, for whoever reads or writes it
  NSArray<ApxBTAttribute *> *_children;
  NSArray<CBUUID *> *_includes;
  NSDictionary<NSString *, NSDictionary *> *_replies;  // written bytes in hex, or "*": characteristic to its new value
}
@end
@interface ApxBTDevice : NSObject {
 @package
  NSUUID *_identifier;
  NSString *_name;
  NSDictionary<NSString *, id> *_advertisement;
  int _rssi;
  BOOL _refuses, _linked;  // refuses every connection; is connected to the phone, though not through the app
  BOOL _gone;
  NSArray<ApxBTAttribute *> *_services;
}
@end
// What the lists and the devices are read and changed under. Never while an app's code runs.
#define RADIO @synchronized([ApxBTDevice class])
enum { kValueLongest = 512 };  // of an attribute, by the core specification (volume 3, part F, 3.2.9)
// What fits in one packet of the longest kind (251 bytes, volume 6, part B, 4.5.10) after the headers of L2CAP and ATT. UNDOCUMENTED:
// what a phone and a device agree on differs.
enum { kPacketLongest = 251 - 4 - 3 };
NSArray<ApxBTDevice *> *ApxBTDevices(void);
CBUUID *ApxBTUUID(id text);       // nil if it is none
NSData *ApxBTBytes(id text);      // "0A ff", or "text:hello"; nil if it is neither or too long
NSString *ApxBTHex(NSData *data);
void ApxBTChanged(ApxBTDevice *device, ApxBTAttribute *characteristic, NSData *value);  // tells who is subscribed
void ApxBTWritten(ApxBTDevice *device, ApxBTAttribute *characteristic, NSData *value);  // and what the device answers
ApxBTAttribute *ApxBTFind(ApxBTDevice *device, NSString *path);  // "2A37" or "180D/2A37"
void ApxBTAdvertised(ApxBTDevice *device);
void ApxBTArrived(ApxBTDevice *device);  // is new, or instead of one with the same identifier
void ApxBTLost(ApxBTDevice *device);
NSUInteger ApxBTConnections(ApxBTDevice *device);
NSString *ApxBTCentralCommand(NSArray<NSString *> *words);  // the reply (CBPeripheralManager.m)

// ---- The app's objects ----
NSError *ApxBTError(NSString *domain, NSInteger code);
@interface CBManager () {
 @package
  dispatch_queue_t _queue;
}
@property (atomic) CBManagerState apxState;
- (instancetype)initApxQueue:(dispatch_queue_t)queue options:(NSDictionary *)options;
- (void)_apxStateChanged;  // on the queue
- (BOOL)_apxOn:(const char *)what;  // NO, and a line in the log, unless the radio is on
@end
NSArray<CBManager *> *ApxBTManagers(Class kind);
@interface CBPeer () {
 @package
  NSUUID *_identifier;
}
@end
@interface CBAttribute () {
 @package
  CBUUID *_UUID;
  ApxBTAttribute *_model;
  NSUInteger _link;  // the connection it was discovered in
}
@end
@interface CBService () {
 @package
  __weak CBPeripheral *_peripheral;
  BOOL _isPrimary;
}
@property (readwrite) NSArray<CBCharacteristic *> *characteristics;
@property (readwrite) NSArray<CBService *> *includedServices;
@end
@interface CBCharacteristic () {
 @package
  __weak CBService *_service;
  CBCharacteristicProperties _properties;
}
@property (readwrite) NSData *value;
@property (readwrite) NSArray<CBDescriptor *> *descriptors;
@property (readwrite) BOOL isNotifying;
@end
CBCentral *ApxBTCentral(void);  // the only one
@interface CBMutableCharacteristic ()
@property (atomic) BOOL apxSubscribed;
@end
@interface CBDescriptor () {
 @package
  __weak CBCharacteristic *_characteristic;
}
@property (readwrite) id value;
@end
#endif
