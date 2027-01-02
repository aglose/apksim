// The central role: scanning, connections, and an app's copy of what a device offers.
#import "CB_Private.h"

@interface CBPeripheral () {
 @package
  __weak CBCentralManager *_manager;
  ApxBTDevice *_device;
  NSUInteger _link;  // counts connections and their ends: work and attributes of an earlier one are void. On the manager's queue
  NSDictionary *_options;
}
@property (readwrite) CBPeripheralState state;
@property (readwrite) NSArray<CBService *> *services;
@property (readwrite) NSNumber *RSSI;
@end
@interface CBCentralManager ()
- (void)_apxTry:(CBPeripheral *)p;
- (void)_apxEnd:(CBPeripheral *)p error:(NSError *)error;
- (void)_apxSee:(ApxBTDevice *)d;
- (NSArray<CBPeripheral *> *)_apxPeripherals;
@end
static NSArray<CBPeripheral *> *copiesOf(ApxBTDevice *d) {
  NSMutableArray *all = [NSMutableArray array];
  for (CBCentralManager *m in ApxBTManagers([CBCentralManager class]))
    for (CBPeripheral *p in [m _apxPeripherals]) if ([p->_identifier isEqual:d->_identifier]) [all addObject:p];
  return all;
}

// ---- What the devices do ----
void ApxBTAdvertised(ApxBTDevice *d) {
  for (CBCentralManager *m in ApxBTManagers([CBCentralManager class])) dispatch_async(m->_queue, ^{ [m _apxSee:d]; });
}
void ApxBTArrived(ApxBTDevice *d) {
  for (CBPeripheral *p in copiesOf(d)) {
    CBCentralManager *m = p->_manager;
    if (!m) continue;
    dispatch_async(m->_queue, ^{
      p->_device = d;
      [m _apxTry:p];  // that has waited for it
    });
  }
  ApxBTAdvertised(d);
}
void ApxBTLost(ApxBTDevice *d) {
  for (CBPeripheral *p in copiesOf(d)) {
    CBCentralManager *m = p->_manager;
    if (!m) continue;
    dispatch_async(m->_queue, ^{
      if (p.state == CBPeripheralStateConnected) [m _apxEnd:p error:ApxBTError(CBErrorDomain, CBErrorPeripheralDisconnected)];
    });
  }
}
NSUInteger ApxBTConnections(ApxBTDevice *d) {
  NSUInteger n = d->_linked;
  for (CBPeripheral *p in copiesOf(d)) n += p.state == CBPeripheralStateConnected;
  return n;
}
void ApxBTChanged(ApxBTDevice *d, ApxBTAttribute *a, NSData *value) {
  RADIO { a->_value = [value copy]; }
  for (CBPeripheral *p in copiesOf(d)) {
    CBCentralManager *m = p->_manager;
    if (!m) continue;
    dispatch_async(m->_queue, ^{
      for (CBService *s in p.services)
        for (CBCharacteristic *c in s.characteristics) {
          if (c->_model != a || !c.isNotifying) continue;
          c.value = value;
          if ([p.delegate respondsToSelector:@selector(peripheral:didUpdateValueForCharacteristic:error:)])
            [p.delegate peripheral:p didUpdateValueForCharacteristic:c error:nil];
        }
    });
  }
}

// ---- The manager ----
@implementation CBCentralManager {
  NSMapTable<NSUUID *, CBPeripheral *> *_peripherals;  // weak: an app keeps those it wants
  NSUInteger _scan;  // counts scans; 0 of the queue's own: none
  NSArray<CBUUID *> *_wanted;
  BOOL _again;
  NSMutableSet<NSUUID *> *_seen;
  NSDictionary *_events;
}
- (instancetype)init { return [self initWithDelegate:nil queue:nil options:nil]; }
- (instancetype)initWithDelegate:(id<CBCentralManagerDelegate>)delegate queue:(dispatch_queue_t)queue {
  return [self initWithDelegate:delegate queue:queue options:nil];
}
- (instancetype)initWithDelegate:(id<CBCentralManagerDelegate>)delegate queue:(dispatch_queue_t)queue options:(NSDictionary *)options {
  if ((self = [super initApxQueue:queue options:options])) {
    _delegate = delegate;
    _peripherals = [NSMapTable strongToWeakObjectsMapTable];
  }
  return self;
}
+ (BOOL)supportsFeatures:(CBCentralManagerFeature)features { return features == 0; }
- (NSArray<CBPeripheral *> *)_apxPeripherals {
  RADIO { return _peripherals.objectEnumerator.allObjects ?: @[]; }
}
- (CBPeripheral *)_apxPeripheral:(ApxBTDevice *)d {
  RADIO {
    CBPeripheral *p = [_peripherals objectForKey:d->_identifier];
    if (p) return p;
    p = [CBPeripheral new];
    p->_identifier = d->_identifier;
    p->_manager = self;
    p->_device = d;
    [_peripherals setObject:p forKey:d->_identifier];
    return p;
  }
}
- (void)_apxStateChanged {
  if (self.apxState != CBManagerStatePoweredOn) {
    [self stopScan];
    // UNDOCUMENTED: that no delegate method tells of the connections that end so.
    for (CBPeripheral *p in [self _apxPeripherals]) {
      p->_link++;
      p.state = CBPeripheralStateDisconnected;
      p.services = nil;
    }
  }
  [self.delegate centralManagerDidUpdateState:self];
}

- (BOOL)isScanning {
  RADIO { return _seen != nil; }
}
- (void)stopScan {
  RADIO {
    _scan++;
    _seen = nil;
  }
}
- (void)scanForPeripheralsWithServices:(NSArray<CBUUID *> *)services options:(NSDictionary *)options {
  if (![self _apxOn:"scanForPeripherals"]) return;
  if (options[CBCentralManagerScanOptionSolicitedServiceUUIDsKey]) apx_gap("CBCentralManager: no device asks for services, so a scan for those that do is a plain one");
  NSUInteger scan;
  RADIO {
    scan = ++_scan;
    _wanted = services.count ? [services copy] : nil;
    _again = [options[CBCentralManagerScanOptionAllowDuplicatesKey] boolValue];
    _seen = [NSMutableSet set];
  }
  dispatch_async(_queue, ^{ [self _apxRound:scan]; });
}
// All devices advertise once a second. UNDOCUMENTED: how often; each device does it as it likes.
- (void)_apxRound:(NSUInteger)scan {
  RADIO { if (scan != _scan) return; }
  for (ApxBTDevice *d in ApxBTDevices()) [self _apxSee:d];
  RADIO { if (scan != _scan || !_again) return; }
  __weak CBCentralManager *weak = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), _queue, ^{ [weak _apxRound:scan]; });
}
- (void)_apxSee:(ApxBTDevice *)d {
  int rssi;
  RADIO {
    if (!_seen || d->_gone || (!_again && [_seen containsObject:d->_identifier])) return;
    NSArray *offered = d->_advertisement[CBAdvertisementDataServiceUUIDsKey];
    if (_wanted && !(offered && [_wanted firstObjectCommonWithArray:offered])) return;
    if ([_peripherals objectForKey:d->_identifier].state == CBPeripheralStateConnected) return;  // it is silent meanwhile
    [_seen addObject:d->_identifier];
    rssi = d->_rssi;
  }
  if ([self.delegate respondsToSelector:@selector(centralManager:didDiscoverPeripheral:advertisementData:RSSI:)])
    [self.delegate centralManager:self didDiscoverPeripheral:[self _apxPeripheral:d] advertisementData:d->_advertisement RSSI:@(rssi)];
}
- (NSArray<CBPeripheral *> *)retrievePeripheralsWithIdentifiers:(NSArray<NSUUID *> *)identifiers {
  NSMutableArray *found = [NSMutableArray array];
  if (![self _apxOn:"retrievePeripherals"]) return found;
  for (NSUUID *id in identifiers)
    for (ApxBTDevice *d in ApxBTDevices()) if ([d->_identifier isEqual:id]) [found addObject:[self _apxPeripheral:d]];
  return found;
}
- (NSArray<CBPeripheral *> *)retrieveConnectedPeripheralsWithServices:(NSArray<CBUUID *> *)services {
  NSMutableArray *found = [NSMutableArray array];
  if (![self _apxOn:"retrieveConnectedPeripherals"]) return found;
  for (ApxBTDevice *d in ApxBTDevices()) {
    BOOL has = NO;
    for (ApxBTAttribute *s in d->_services) has |= [services containsObject:s->_uuid];
    if (has && ApxBTConnections(d)) [found addObject:[self _apxPeripheral:d]];
  }
  return found;
}
- (void)registerForConnectionEventsWithOptions:(NSDictionary *)options {
  RADIO { _events = options ? [options copy] : @{}; }
}
// Of a device that one of the app's managers has connected or lost: no other app has any.
static void tellOfEvent(ApxBTDevice *d, CBConnectionEvent event) {
  for (CBCentralManager *m in ApxBTManagers([CBCentralManager class])) {
    NSDictionary *o;
    RADIO { o = m->_events; }
    if (!o) continue;
    NSArray *ids = o[CBConnectionEventMatchingOptionPeripheralUUIDs], *services = o[CBConnectionEventMatchingOptionServiceUUIDs];
    BOOL fits = (!ids && !services) || [ids containsObject:d->_identifier];
    for (ApxBTAttribute *s in d->_services) fits |= [services containsObject:s->_uuid];
    if (!fits) continue;
    dispatch_async(m->_queue, ^{
      if ([m.delegate respondsToSelector:@selector(centralManager:connectionEventDidOccur:forPeripheral:)])
        [m.delegate centralManager:m connectionEventDidOccur:event forPeripheral:[m _apxPeripheral:d]];
    });
  }
}

- (void)connectPeripheral:(CBPeripheral *)p options:(NSDictionary *)options {
  if (![self _apxOn:"connect"]) return;
  if (p->_manager != self) {
    apx_log("CoreBluetooth: connect with a peripheral of another manager: ignored");
    return;
  }
  dispatch_async(_queue, ^{
    if (self.apxState != CBManagerStatePoweredOn || p.state == CBPeripheralStateConnected) return;
    p->_options = [options copy];
    if ([options[CBConnectPeripheralOptionRequiresANCS] boolValue]) apx_gap("CBCentralManager: no device asks for the phone's notifications (ANCS)");
    p.state = CBPeripheralStateConnecting;
    double delay = [options[CBConnectPeripheralOptionStartDelayKey] doubleValue];
    if (delay > 0) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MIN(delay, 1e6) * NSEC_PER_SEC)), self->_queue, ^{ [self _apxTry:p]; });
    else [self _apxTry:p];
  });
}
// An attempt does not time out: it waits until the device is there.
- (void)_apxTry:(CBPeripheral *)p {
  ApxBTDevice *d = p->_device;
  if (p.state != CBPeripheralStateConnecting || d->_gone || ![d->_advertisement[CBAdvertisementDataIsConnectable] boolValue]) return;
  if (d->_refuses) {
    p.state = CBPeripheralStateDisconnected;
    if ([self.delegate respondsToSelector:@selector(centralManager:didFailToConnectPeripheral:error:)])
      [self.delegate centralManager:self didFailToConnectPeripheral:p error:ApxBTError(CBErrorDomain, CBErrorConnectionFailed)];
    return;
  }
  p->_link++;
  p.state = CBPeripheralStateConnected;
  tellOfEvent(d, CBConnectionEventPeerConnected);
  if ([self.delegate respondsToSelector:@selector(centralManager:didConnectPeripheral:)]) [self.delegate centralManager:self didConnectPeripheral:p];
}
- (void)cancelPeripheralConnection:(CBPeripheral *)p {
  if (p->_manager != self) return;
  dispatch_async(_queue, ^{
    if (p.state == CBPeripheralStateDisconnected) return;
    p.state = CBPeripheralStateDisconnecting;
    dispatch_async(self->_queue, ^{ [self _apxEnd:p error:nil]; });
  });
}
- (void)_apxEnd:(CBPeripheral *)p error:(NSError *)error {
  if (p.state == CBPeripheralStateDisconnected) return;
  BOOL again = error && [p->_options[CBConnectPeripheralOptionEnableAutoReconnect] boolValue];
  p->_link++;
  p.services = nil;
  p.state = again ? CBPeripheralStateConnecting : CBPeripheralStateDisconnected;
  tellOfEvent(p->_device, CBConnectionEventPeerDisconnected);
  id<CBCentralManagerDelegate> d = self.delegate;
  // UNDOCUMENTED: that an app with both methods gets the newer one only.
  if ([d respondsToSelector:@selector(centralManager:didDisconnectPeripheral:timestamp:isReconnecting:error:)])
    [d centralManager:self didDisconnectPeripheral:p timestamp:CFAbsoluteTimeGetCurrent() isReconnecting:again error:error];
  else if ([d respondsToSelector:@selector(centralManager:didDisconnectPeripheral:error:)])
    [d centralManager:self didDisconnectPeripheral:p error:error];
  if (again) dispatch_async(_queue, ^{ [self _apxTry:p]; });
}
@end

// ---- A device ----
@implementation CBPeripheral
- (NSString *)name { return _device->_name; }
- (BOOL)canSendWriteWithoutResponse { return self.state == CBPeripheralStateConnected; }
- (BOOL)ancsAuthorized { return NO; }
- (NSUInteger)maximumWriteValueLengthForType:(CBCharacteristicWriteType)type {
  return type == CBCharacteristicWriteWithResponse ? kValueLongest : kPacketLongest;
}
// Does it on the queue if the connection still is what it was. `on`: an attribute of this connection, or nil.
- (void)_apxDo:(const char *)what on:(CBAttribute *)attribute work:(void (^)(id<CBPeripheralDelegate> d, ApxBTAttribute *model))work {
  CBCentralManager *m = _manager;
  if (!m) return;
  dispatch_async(m->_queue, ^{
    if (self.state != CBPeripheralStateConnected || (attribute && attribute->_link != self->_link)) {
      apx_log([NSString stringWithFormat:@"CoreBluetooth: %s without a connection, or with what was found in an earlier one: ignored", what].UTF8String);
      return;
    }
    work(self.delegate, attribute ? attribute->_model : nil);
  });
}
// The objects for those of `models` that are wanted, after those that are there already, in the device's order.
static NSArray *objects(CBPeripheral *p, Class kind, NSArray<ApxBTAttribute *> *models, NSArray<CBUUID *> *wanted, NSArray<CBAttribute *> *have) {
  NSMutableArray *all = [NSMutableArray array];
  for (ApxBTAttribute *a in models) {
    CBAttribute *o = nil;
    for (CBAttribute *h in have) if (h->_model == a) o = h;
    if (!o) {
      if (wanted.count && ![wanted containsObject:a->_uuid]) continue;
      o = [kind new];
      o->_model = a;
      o->_UUID = a->_uuid;
      o->_link = p->_link;
    }
    [all addObject:o];
  }
  return all;
}
- (NSArray<CBService *> *)_apxServices:(NSArray<ApxBTAttribute *> *)models wanted:(NSArray<CBUUID *> *)wanted have:(NSArray *)have {
  NSArray<CBService *> *all = objects(self, [CBService class], models, wanted, have);
  for (CBService *s in all) {
    s->_peripheral = self;
    s->_isPrimary = s->_model->_primary;
  }
  return all;
}
- (void)discoverServices:(NSArray<CBUUID *> *)uuids {
  [self _apxDo:"discoverServices" on:nil work:^(id<CBPeripheralDelegate> d, ApxBTAttribute *none) {
    NSMutableArray *primary = [NSMutableArray array];
    for (ApxBTAttribute *a in self->_device->_services) if (a->_primary) [primary addObject:a];
    self.services = [self _apxServices:primary wanted:uuids have:self.services];
    if ([d respondsToSelector:@selector(peripheral:didDiscoverServices:)]) [d peripheral:self didDiscoverServices:nil];
  }];
}
- (void)discoverIncludedServices:(NSArray<CBUUID *> *)uuids forService:(CBService *)service {
  [self _apxDo:"discoverIncludedServices" on:service work:^(id<CBPeripheralDelegate> d, ApxBTAttribute *model) {
    NSMutableArray *included = [NSMutableArray array];
    for (ApxBTAttribute *a in self->_device->_services) if ([model->_includes containsObject:a->_uuid]) [included addObject:a];
    service.includedServices = [self _apxServices:included wanted:uuids have:service.includedServices];
    if ([d respondsToSelector:@selector(peripheral:didDiscoverIncludedServicesForService:error:)])
      [d peripheral:self didDiscoverIncludedServicesForService:service error:nil];
  }];
}
- (void)discoverCharacteristics:(NSArray<CBUUID *> *)uuids forService:(CBService *)service {
  [self _apxDo:"discoverCharacteristics" on:service work:^(id<CBPeripheralDelegate> d, ApxBTAttribute *model) {
    NSArray<CBCharacteristic *> *all = objects(self, [CBCharacteristic class], model->_children, uuids, service.characteristics);
    for (CBCharacteristic *c in all) {
      c->_service = service;
      c->_properties = c->_model->_properties;
    }
    service.characteristics = all;
    if ([d respondsToSelector:@selector(peripheral:didDiscoverCharacteristicsForService:error:)])
      [d peripheral:self didDiscoverCharacteristicsForService:service error:nil];
  }];
}
- (void)discoverDescriptorsForCharacteristic:(CBCharacteristic *)c {
  [self _apxDo:"discoverDescriptors" on:c work:^(id<CBPeripheralDelegate> d, ApxBTAttribute *model) {
    NSArray<CBDescriptor *> *all = objects(self, [CBDescriptor class], model->_children, nil, c.descriptors);
    for (CBDescriptor *one in all) one->_characteristic = c;
    c.descriptors = all;
    if ([d respondsToSelector:@selector(peripheral:didDiscoverDescriptorsForCharacteristic:error:)])
      [d peripheral:self didDiscoverDescriptorsForCharacteristic:c error:nil];
  }];
}
static NSError *refusal(ApxBTAttribute *a, BOOL allowed, CBATTError otherwise) {
  return a->_error ? ApxBTError(CBATTErrorDomain, a->_error) : allowed ? nil : ApxBTError(CBATTErrorDomain, otherwise);
}
- (void)readValueForCharacteristic:(CBCharacteristic *)c {
  [self _apxDo:"readValue" on:c work:^(id<CBPeripheralDelegate> d, ApxBTAttribute *model) {
    NSError *e = refusal(model, model->_properties & CBCharacteristicPropertyRead, CBATTErrorReadNotPermitted);
    if (!e) RADIO { c.value = model->_value ?: [NSData data]; }
    if ([d respondsToSelector:@selector(peripheral:didUpdateValueForCharacteristic:error:)]) [d peripheral:self didUpdateValueForCharacteristic:c error:e];
  }];
}
- (void)readValueForDescriptor:(CBDescriptor *)one {
  [self _apxDo:"readValue" on:one work:^(id<CBPeripheralDelegate> d, ApxBTAttribute *model) {
    NSError *e = refusal(model, YES, 0);
    if (!e) {
      NSData *bytes;
      RADIO { bytes = model->_value ?: [NSData data]; }
      NSString *kind = one->_UUID.UUIDString;
      uint8_t low[2] = {0};
      [bytes getBytes:low length:MIN(bytes.length, 2)];
      if ([kind isEqualToString:CBUUIDCharacteristicUserDescriptionString]) one.value = [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding];
      else if ([kind isEqualToString:CBUUIDClientCharacteristicConfigurationString]) {
        CBCharacteristic *c = one->_characteristic;
        one.value = @(!c.isNotifying ? 0 : c->_properties & CBCharacteristicPropertyNotify ? 1 : 2);  // the bits of volume 3, part G, 3.3.3.3
      } else if ([@[ CBUUIDCharacteristicExtendedPropertiesString, CBUUIDServerCharacteristicConfigurationString ] containsObject:kind])
        one.value = @(low[0] | low[1] << 8);
      else one.value = bytes;
    }
    if ([d respondsToSelector:@selector(peripheral:didUpdateValueForDescriptor:error:)]) [d peripheral:self didUpdateValueForDescriptor:one error:e];
  }];
}
- (void)writeValue:(NSData *)data forCharacteristic:(CBCharacteristic *)c type:(CBCharacteristicWriteType)type {
  data = [data copy];
  [self _apxDo:"writeValue" on:c work:^(id<CBPeripheralDelegate> d, ApxBTAttribute *model) {
    BOOL answered = type == CBCharacteristicWriteWithResponse;
    NSError *e = refusal(model, model->_properties & (answered ? CBCharacteristicPropertyWrite : CBCharacteristicPropertyWriteWithoutResponse), CBATTErrorWriteNotPermitted);
    if (!e && data.length > [self maximumWriteValueLengthForType:type]) e = ApxBTError(CBATTErrorDomain, CBATTErrorInvalidAttributeValueLength);
    if (e && !answered) apx_log("CoreBluetooth: a write without response was lost: too long, or the characteristic does not take it");
    if (answered && [d respondsToSelector:@selector(peripheral:didWriteValueForCharacteristic:error:)]) [d peripheral:self didWriteValueForCharacteristic:c error:e];
    if (!e) ApxBTWritten(self->_device, model, data);
  }];
}
- (void)writeValue:(NSData *)data forDescriptor:(CBDescriptor *)one {
  data = [data copy];
  [self _apxDo:"writeValue" on:one work:^(id<CBPeripheralDelegate> d, ApxBTAttribute *model) {
    // That one is what setNotifyValue is for.
    NSError *e = refusal(model, ![one->_UUID.UUIDString isEqualToString:CBUUIDClientCharacteristicConfigurationString], CBATTErrorWriteNotPermitted);
    if (!e && data.length > kValueLongest) e = ApxBTError(CBATTErrorDomain, CBATTErrorInvalidAttributeValueLength);
    if (!e) RADIO { model->_value = data; }
    if ([d respondsToSelector:@selector(peripheral:didWriteValueForDescriptor:error:)]) [d peripheral:self didWriteValueForDescriptor:one error:e];
  }];
}
- (void)setNotifyValue:(BOOL)on forCharacteristic:(CBCharacteristic *)c {
  [self _apxDo:"setNotifyValue" on:c work:^(id<CBPeripheralDelegate> d, ApxBTAttribute *model) {
    NSError *e = refusal(model, model->_properties & (CBCharacteristicPropertyNotify | CBCharacteristicPropertyIndicate), CBATTErrorRequestNotSupported);
    if (!e) c.isNotifying = on;
    if ([d respondsToSelector:@selector(peripheral:didUpdateNotificationStateForCharacteristic:error:)])
      [d peripheral:self didUpdateNotificationStateForCharacteristic:c error:e];
  }];
}
- (void)readRSSI {
  [self _apxDo:"readRSSI" on:nil work:^(id<CBPeripheralDelegate> d, ApxBTAttribute *none) {
    self.RSSI = @(self->_device->_rssi);
    if ([d respondsToSelector:@selector(peripheral:didReadRSSI:error:)]) [d peripheral:self didReadRSSI:self.RSSI error:nil];
    else if ([d respondsToSelector:@selector(peripheralDidUpdateRSSI:error:)]) [d peripheralDidUpdateRSSI:self error:nil];
  }];
}
- (void)openL2CAPChannel:(CBL2CAPPSM)psm {
  apx_gap("CBPeripheral: no device opens an L2CAP channel");
  [self _apxDo:"openL2CAPChannel" on:nil work:^(id<CBPeripheralDelegate> d, ApxBTAttribute *none) {
    if ([d respondsToSelector:@selector(peripheral:didOpenL2CAPChannel:error:)])
      [d peripheral:self didOpenL2CAPChannel:nil error:ApxBTError(CBErrorDomain, CBErrorOperationNotSupported)];
  }];
}
// As on every device whose radio cannot do it: supportsFeatures: says so, and a session ends at once.
- (void)startChannelSoundingSession:(CBChannelSoundingSessionConfiguration *)configuration {
  [self _apxDo:"startChannelSoundingSession" on:nil work:^(id<CBPeripheralDelegate> d, ApxBTAttribute *none) {
    if ([d respondsToSelector:@selector(peripheral:didCompleteChannelSoundingSession:)]) [d peripheral:self didCompleteChannelSoundingSession:ApxBTError(CBErrorDomain, CBErrorChannelSoundingConfigurationFailed)];
  }];
}
- (void)cancelChannelSoundingSession {}  // there is never one
@end
@implementation CBChannelSoundingSessionConfiguration
- (instancetype)initWithRole:(CBChannelSoundingSessionConfigurationRole)role {
  if ((self = [super init])) _role = role;
  return self;
}
@end
@implementation CBChannelSoundingProcedureResults
@end
