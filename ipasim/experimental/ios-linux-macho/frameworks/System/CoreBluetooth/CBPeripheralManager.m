// The peripheral role. One central, which `bluetooth central` plays, reads, writes and subscribes.
#import "CB_Private.h"

enum { kReceivedMost = 100 };
static NSMutableArray<NSString *> *gReceived;  // what the central got, until it is asked
static void received(NSString *line) {
  RADIO {
    if (!gReceived) gReceived = [NSMutableArray array];
    if (gReceived.count == kReceivedMost) [gReceived removeObjectAtIndex:0];
    [gReceived addObject:line];
  }
}
CBCentral *ApxBTCentral(void) {
  static CBCentral *c;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    c = [CBCentral new];
    c->_identifier = [NSUUID UUID];
  });
  return c;
}
@interface CBATTRequest () {
 @package
  CBMutableCharacteristic *_of;
  BOOL _write, _answered;
}
@end
@implementation CBATTRequest
- (CBCentral *)central { return ApxBTCentral(); }
- (CBCharacteristic *)characteristic { return _of; }
- (NSUInteger)offset { return 0; }
@end

@implementation CBPeripheralManager {
  NSMutableArray<CBMutableService *> *_services;
  NSDictionary *_shown;
}
- (instancetype)init { return [self initWithDelegate:nil queue:nil options:nil]; }
- (instancetype)initWithDelegate:(id<CBPeripheralManagerDelegate>)delegate queue:(dispatch_queue_t)queue {
  return [self initWithDelegate:delegate queue:queue options:nil];
}
- (instancetype)initWithDelegate:(id<CBPeripheralManagerDelegate>)delegate queue:(dispatch_queue_t)queue options:(NSDictionary *)options {
  if ((self = [super initApxQueue:queue options:options])) {
    _delegate = delegate;
    _services = [NSMutableArray array];
  }
  return self;
}
+ (CBPeripheralManagerAuthorizationStatus)authorizationStatus { return (CBPeripheralManagerAuthorizationStatus)CBManager.authorization; }
- (void)_apxStateChanged {
  if (self.apxState != CBManagerStatePoweredOn) {
    [self stopAdvertising];
    for (CBMutableService *s in [self _apxServices])
      for (CBCharacteristic *c in s.characteristics) if ([c isKindOfClass:[CBMutableCharacteristic class]]) ((CBMutableCharacteristic *)c).apxSubscribed = NO;
    if (self.apxState < CBManagerStatePoweredOff) [self removeAllServices];
  }
  [self.delegate peripheralManagerDidUpdateState:self];
}
- (NSArray<CBMutableService *> *)_apxServices {
  RADIO { return [_services copy]; }
}
- (void)addService:(CBMutableService *)service {
  if (![self _apxOn:"addService"]) return;
  NSError *e = nil;
  RADIO {
    for (CBService *in in service.includedServices) if (![_services containsObject:(id)in]) e = ApxBTError(CBErrorDomain, CBErrorInvalidParameters);
    if (!e && ![_services containsObject:service]) [_services addObject:service];
  }
  dispatch_async(_queue, ^{
    if ([self.delegate respondsToSelector:@selector(peripheralManager:didAddService:error:)]) [self.delegate peripheralManager:self didAddService:service error:e];
  });
}
- (void)removeService:(CBMutableService *)service {
  RADIO { [_services removeObject:service]; }
}
- (void)removeAllServices {
  RADIO { [_services removeAllObjects]; }
}
- (void)startAdvertising:(NSDictionary *)data {
  if (![self _apxOn:"startAdvertising"]) return;
  NSError *e = nil;
  for (NSString *key in data)
    if (![@[ CBAdvertisementDataLocalNameKey, CBAdvertisementDataServiceUUIDsKey ] containsObject:key])
      apx_log([NSString stringWithFormat:@"CBPeripheralManager: an app cannot advertise %@", key].UTF8String);
  RADIO {
    if (_shown) e = ApxBTError(CBErrorDomain, CBErrorAlreadyAdvertising);
    else _shown = data ? [data copy] : @{};
  }
  dispatch_async(_queue, ^{
    if ([self.delegate respondsToSelector:@selector(peripheralManagerDidStartAdvertising:error:)]) [self.delegate peripheralManagerDidStartAdvertising:self error:e];
  });
}
- (void)stopAdvertising {
  RADIO { _shown = nil; }
}
- (NSDictionary *)_apxShown {
  RADIO { return _shown; }
}
- (BOOL)isAdvertising { return [self _apxShown] != nil; }
- (BOOL)updateValue:(NSData *)value forCharacteristic:(CBMutableCharacteristic *)c onSubscribedCentrals:(NSArray<CBCentral *> *)to {
  if (![self _apxOn:"updateValue"]) return NO;
  if (c.apxSubscribed && (!to || [to containsObject:ApxBTCentral()]))
    received([NSString stringWithFormat:@"notify %@ %@", c.UUID.UUIDString, ApxBTHex([value subdataWithRange:NSMakeRange(0, MIN(value.length, kPacketLongest))])]);
  return YES;
}
- (void)respondToRequest:(CBATTRequest *)r withResult:(CBATTError)result {
  if (r->_answered) {
    apx_log("CBPeripheralManager: a request was answered twice");
    return;
  }
  r->_answered = YES;
  NSString *verb = r->_write ? @"write" : @"read", *of = r->_of.UUID.UUIDString;
  received(result ? [NSString stringWithFormat:@"%@ %@ error %ld", verb, of, (long)result]
           : r->_write ? [NSString stringWithFormat:@"write %@ ok", of] : [NSString stringWithFormat:@"read %@ %@", of, ApxBTHex(r.value)]);
}
- (void)setDesiredConnectionLatency:(CBPeripheralManagerConnectionLatency)latency forCentral:(CBCentral *)central {}
- (void)publishL2CAPChannelWithEncryption:(BOOL)encrypted {
  apx_gap("CBPeripheralManager: no central opens an L2CAP channel");
  dispatch_async(_queue, ^{
    if ([self.delegate respondsToSelector:@selector(peripheralManager:didPublishL2CAPChannel:error:)])
      [self.delegate peripheralManager:self didPublishL2CAPChannel:0 error:ApxBTError(CBErrorDomain, CBErrorOperationNotSupported)];
  });
}
- (void)unpublishL2CAPChannel:(CBL2CAPPSM)psm {
  dispatch_async(_queue, ^{
    if ([self.delegate respondsToSelector:@selector(peripheralManager:didUnpublishL2CAPChannel:error:)])
      [self.delegate peripheralManager:self didUnpublishL2CAPChannel:psm error:ApxBTError(CBErrorDomain, CBErrorInvalidParameters)];
  });
}

// ---- What the central does ----
- (void)_apxAsk:(CBMutableCharacteristic *)c write:(NSData *)value answered:(BOOL)answered {
  CBATTRequest *r = [CBATTRequest new];
  r->_of = c;
  r->_write = value != nil;
  r->_answered = !answered;
  r.value = value;
  dispatch_async(_queue, ^{
    id<CBPeripheralManagerDelegate> d = self.delegate;
    SEL s = value ? @selector(peripheralManager:didReceiveWriteRequests:) : @selector(peripheralManager:didReceiveReadRequest:);
    if (![d respondsToSelector:s]) {
      if (answered) [self respondToRequest:r withResult:CBATTErrorRequestNotSupported];
    } else if (value) [d peripheralManager:self didReceiveWriteRequests:@[ r ]];
    else [d peripheralManager:self didReceiveReadRequest:r];
  });
}
- (void)_apxSubscribe:(CBMutableCharacteristic *)c on:(BOOL)on {
  dispatch_async(_queue, ^{
    if (c.apxSubscribed == on) return;
    c.apxSubscribed = on;
    id<CBPeripheralManagerDelegate> d = self.delegate;
    if (on && [d respondsToSelector:@selector(peripheralManager:central:didSubscribeToCharacteristic:)])
      [d peripheralManager:self central:ApxBTCentral() didSubscribeToCharacteristic:c];
    if (!on && [d respondsToSelector:@selector(peripheralManager:central:didUnsubscribeFromCharacteristic:)])
      [d peripheralManager:self central:ApxBTCentral() didUnsubscribeFromCharacteristic:c];
  });
}
@end

NSString *ApxBTCentralCommand(NSArray<NSString *> *w) {
  NSString *verb = w.firstObject.lowercaseString ?: @"services";
  if ([verb isEqualToString:@"received"]) {
    RADIO {
      NSString *all = gReceived.count ? [gReceived componentsJoinedByString:@"; "] : @"nothing";
      [gReceived removeAllObjects];
      return all;
    }
  }
  CBUUID *u = w.count > 1 ? ApxBTUUID(w[1]) : nil;
  CBPeripheralManager *of = nil;
  CBMutableCharacteristic *c = nil;
  NSMutableArray *lines = [NSMutableArray array];
  for (CBPeripheralManager *m in ApxBTManagers([CBPeripheralManager class])) {
    if (m.apxState != CBManagerStatePoweredOn) continue;
    NSDictionary *shown = [m _apxShown];
    if (shown) [lines addObject:[NSString stringWithFormat:@"advertising \"%@\" %@", shown[CBAdvertisementDataLocalNameKey] ?: @"",
                                                           [[shown[CBAdvertisementDataServiceUUIDsKey] valueForKey:@"UUIDString"] componentsJoinedByString:@" "] ?: @""]];
    for (CBMutableService *s in [m _apxServices]) {
      [lines addObject:[NSString stringWithFormat:@"service %@: %@", s.UUID.UUIDString, [[s.characteristics valueForKeyPath:@"UUID.UUIDString"] ?: @[] componentsJoinedByString:@" "]]];
      for (CBCharacteristic *one in s.characteristics)
        if (!c && [one.UUID isEqual:u] && [one isKindOfClass:[CBMutableCharacteristic class]]) {
          c = (CBMutableCharacteristic *)one;
          of = m;
        }
    }
  }
  if ([verb isEqualToString:@"services"]) return lines.count ? [lines componentsJoinedByString:@"; "] : @"nothing";
  if (w.count > 1 && !c) return [NSString stringWithFormat:@"error: the app publishes no characteristic %@", w[1]];
  CBCharacteristicProperties p = c.properties;
  if (c && [verb isEqualToString:@"read"]) {
    if (!(p & CBCharacteristicPropertyRead) || !(c.permissions & (CBAttributePermissionsReadable | CBAttributePermissionsReadEncryptionRequired)))
      return @"error: it cannot be read";
    if (c.value) received([NSString stringWithFormat:@"read %@ %@", c.UUID.UUIDString, ApxBTHex(c.value)]);
    else [of _apxAsk:c write:nil answered:YES];
    return @"ok";
  }
  if (c && w.count > 2 && [verb isEqualToString:@"write"]) {
    NSData *value = ApxBTBytes([[w subarrayWithRange:NSMakeRange(2, w.count - 2)] componentsJoinedByString:@" "]);
    if (!value) return @"error: the value is not hex or text:…, or longer than 512 bytes";
    if (!(p & (CBCharacteristicPropertyWrite | CBCharacteristicPropertyWriteWithoutResponse)) ||
        !(c.permissions & (CBAttributePermissionsWriteable | CBAttributePermissionsWriteEncryptionRequired)))
      return @"error: it cannot be written";
    [of _apxAsk:c write:value answered:(p & CBCharacteristicPropertyWrite) != 0];
    return @"ok";
  }
  BOOL on = [verb isEqualToString:@"subscribe"];
  if (c && (on || [verb isEqualToString:@"unsubscribe"])) {
    if (!(p & (CBCharacteristicPropertyNotify | CBCharacteristicPropertyIndicate | CBCharacteristicPropertyNotifyEncryptionRequired | CBCharacteristicPropertyIndicateEncryptionRequired))) return @"error: it does not notify";
    [of _apxSubscribe:c on:on];
    return @"ok";
  }
  return @"error: bluetooth central services|read UUID|write UUID HEX|subscribe UUID|unsubscribe UUID|received";
}
