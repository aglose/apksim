// The parties around a phone that are not Apple's servers: Bluetooth devices, game controllers, a watch, tags, other phones, and those that
// are never there. check.py plays them with control commands, and has the app do things by its links, check://NAME/ARGUMENT.
#import <CoreBluetooth/CoreBluetooth.h>
#import <UIKit/UIKit.h>
#import "Radios.h"

void say(NSString *format, ...) {
  va_list a;
  va_start(a, format);
  NSLog(@"* %@", [[NSString alloc] initWithFormat:format arguments:a]);
  va_end(a);
}
NSString *why(NSError *e) { return e ? [NSString stringWithFormat:@"%@ %ld", e.domain, (long)e.code] : @"ok"; }
NSString *text(NSData *d) { return d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"nil"; }

@interface AppDelegate : UIResponder <UIApplicationDelegate, CBCentralManagerDelegate, CBPeripheralDelegate, CBPeripheralManagerDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
static NSMutableDictionary<NSString *, void (^)(NSString *)> *gLinks;
void on(NSString *name, void (^block)(NSString *argument)) {
  if (!gLinks) gLinks = [NSMutableDictionary dictionary];
  gLinks[name] = block;
}
@implementation AppDelegate {
  CBCentralManager *_central;
  CBPeripheralManager *_shop;
  CBMutableCharacteristic *_open;
  CBPeripheral *_near;
  CBCharacteristic *_old;
  dispatch_queue_t _queue;
  NSUInteger _seen;
}
static CBCharacteristic *find(CBPeripheral *p, NSString *uuid) {
  for (CBService *s in p.services) for (CBCharacteristic *c in s.characteristics) if ([c.UUID isEqual:[CBUUID UUIDWithString:uuid]]) return c;
  return nil;
}
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [UIViewController new];
  self.window.rootViewController.view.backgroundColor = UIColor.whiteColor;
  [self.window makeKeyAndVisible];
  CBUUID *small = [CBUUID UUIDWithString:@"180d"], *large = [CBUUID UUIDWithString:@"0000180D-0000-1000-8000-00805F9B34FB"];
  BOOL threw = NO;
  @try { [CBUUID UUIDWithString:@"xyz"]; } @catch (NSException *e) { threw = YES; }
  say(@"uuid %@ %d %d %d %lu", small, [small isEqual:large], small.hash == large.hash, threw, (unsigned long)large.data.length);
  on(@"central", ^(NSString *argument) {
    self->_queue = dispatch_queue_create("radio", DISPATCH_QUEUE_SERIAL);
    self->_central = [[CBCentralManager alloc] initWithDelegate:self queue:self->_queue options:@{CBCentralManagerOptionRestoreIdentifierKey : @"again"}];
    say(@"central state=%ld auth=%ld", (long)self->_central.state, (long)CBCentralManager.authorization);
  });
  on(@"scan", ^(NSString *uuid) {
    self->_seen = 0;
    BOOL again = [uuid hasSuffix:@"+"];
    if (again) uuid = [uuid substringToIndex:uuid.length - 1];
    dispatch_sync(self->_queue, ^{  // so that "scanning" is said before what is found
      [self->_central scanForPeripheralsWithServices:uuid.length ? @[ [CBUUID UUIDWithString:uuid] ] : nil
                                             options:@{CBCentralManagerScanOptionAllowDuplicatesKey : @(again)}];
      say(@"scanning %d", self->_central.isScanning);
    });
  });
  on(@"stop", ^(NSString *a) {
    [self->_central stopScan];
    say(@"scanning %d", self->_central.isScanning);
  });
  on(@"connect", ^(NSString *a) {
    [self->_central connectPeripheral:self->_near options:a.length ? @{CBConnectPeripheralOptionEnableAutoReconnect : @YES} : nil];
  });
  on(@"cancel", ^(NSString *a) { [self->_central cancelPeripheralConnection:self->_near]; });
  on(@"connected", ^(NSString *a) {
    say(@"connected %lu known %lu", (unsigned long)[self->_central retrieveConnectedPeripheralsWithServices:@[ [CBUUID UUIDWithString:a] ]].count,
        (unsigned long)[self->_central retrievePeripheralsWithIdentifiers:@[ self->_near.identifier, [NSUUID UUID] ]].count);
  });
  on(@"read", ^(NSString *a) { [self->_near readValueForCharacteristic:find(self->_near, a) ?: self->_old]; });
  on(@"notify", ^(NSString *a) { [self->_near setNotifyValue:YES forCharacteristic:find(self->_near, a)]; });
  on(@"write", ^(NSString *a) {
    [self->_near writeValue:[@"on" dataUsingEncoding:NSUTF8StringEncoding] forCharacteristic:find(self->_near, a) type:CBCharacteristicWriteWithResponse];
  });
  on(@"descriptors", ^(NSString *a) { [self->_near discoverDescriptorsForCharacteristic:find(self->_near, a)]; });
  on(@"sound", ^(NSString *a) {
    say(@"supports %d", [CBCentralManager supportsFeatures:CBCentralManagerFeatureChannelSounding]);
    [self->_near startChannelSoundingSession:[[CBChannelSoundingSessionConfiguration alloc] initWithRole:CBChannelSoundingSessionConfigurationRoleInitiator]];
  });
  on(@"rssi", ^(NSString *a) { [self->_near readRSSI]; });
  on(@"shop", ^(NSString *a) { self->_shop = [[CBPeripheralManager alloc] initWithDelegate:self queue:nil]; });
  on(@"news", ^(NSString *a) {
    say(@"sent %d to %lu", [self->_shop updateValue:[a dataUsingEncoding:NSUTF8StringEncoding] forCharacteristic:self->_open onSubscribedCentrals:nil],
        (unsigned long)self->_open.subscribedCentrals.count);
  });
  others(self.window);
  say(@"ready");
  return YES;
}
- (BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary *)options {
  void (^block)(NSString *) = gLinks[url.host];
  if (block) block(url.path.length > 1 ? [url.path substringFromIndex:1] : @"");
  else say(@"no link %@", url);
  return YES;
}

- (void)centralManagerDidUpdateState:(CBCentralManager *)c {
  dispatch_assert_queue(_queue);
  say(@"central is %ld auth=%ld near=%ld", (long)c.state, (long)c.authorization, (long)_near.state);
}
- (void)centralManager:(CBCentralManager *)c didDiscoverPeripheral:(CBPeripheral *)p advertisementData:(NSDictionary *)ad RSSI:(NSNumber *)rssi {
  if (_seen++ > 3) return;
  say(@"found %@ %@ %@ connectable=%@ made=%@", p.name, rssi, [ad[CBAdvertisementDataServiceUUIDsKey] componentsJoinedByString:@","],
      ad[CBAdvertisementDataIsConnectable], ad[CBAdvertisementDataManufacturerDataKey]);
  _near = p;
  p.delegate = self;
}
- (void)centralManager:(CBCentralManager *)c didConnectPeripheral:(CBPeripheral *)p {
  say(@"connected to %@ %ld", p.name, (long)p.state);
  [p discoverServices:nil];
}
- (void)centralManager:(CBCentralManager *)c didFailToConnectPeripheral:(CBPeripheral *)p error:(NSError *)e { say(@"no connection %@", why(e)); }
- (void)centralManager:(CBCentralManager *)c didDisconnectPeripheral:(CBPeripheral *)p timestamp:(CFAbsoluteTime)t isReconnecting:(BOOL)again error:(NSError *)e {
  say(@"disconnected %@ again=%d services=%lu", why(e), again, (unsigned long)p.services.count);
}
- (void)peripheral:(CBPeripheral *)p didDiscoverServices:(NSError *)e {
  for (CBService *s in p.services) {
    [p discoverIncludedServices:nil forService:s];
    [p discoverCharacteristics:nil forService:s];
  }
}
- (void)peripheral:(CBPeripheral *)p didDiscoverIncludedServicesForService:(CBService *)s error:(NSError *)e {
  if (s.includedServices.count) say(@"%@ includes %@", s.UUID, s.includedServices[0].UUID);
}
- (void)peripheral:(CBPeripheral *)p didDiscoverCharacteristicsForService:(CBService *)s error:(NSError *)e {
  NSMutableArray *all = [NSMutableArray array];
  for (CBCharacteristic *c in s.characteristics) [all addObject:[NSString stringWithFormat:@"%@:%lx", c.UUID, (unsigned long)c.properties]];
  say(@"%@ has %@", s.UUID, [all componentsJoinedByString:@" "]);
  _old = s.characteristics.firstObject;
}
- (void)peripheral:(CBPeripheral *)p didUpdateValueForCharacteristic:(CBCharacteristic *)c error:(NSError *)e {
  say(@"value %@ %@ %@", c.UUID, e ? why(e) : text(c.value), c.isNotifying ? @"notifying" : @"");
}
- (void)peripheral:(CBPeripheral *)p didWriteValueForCharacteristic:(CBCharacteristic *)c error:(NSError *)e { say(@"wrote %@ %@", c.UUID, why(e)); }
- (void)peripheral:(CBPeripheral *)p didUpdateNotificationStateForCharacteristic:(CBCharacteristic *)c error:(NSError *)e {
  say(@"notify %@ %d %@", c.UUID, c.isNotifying, why(e));
}
- (void)peripheral:(CBPeripheral *)p didDiscoverDescriptorsForCharacteristic:(CBCharacteristic *)c error:(NSError *)e {
  for (CBDescriptor *d in c.descriptors) [p readValueForDescriptor:d];
}
- (void)peripheral:(CBPeripheral *)p didUpdateValueForDescriptor:(CBDescriptor *)d error:(NSError *)e { say(@"descriptor %@ %@", d.UUID, d.value); }
- (void)peripheral:(CBPeripheral *)p didCompleteChannelSoundingSession:(NSError *)e { say(@"sounding %d", e.code == CBErrorChannelSoundingConfigurationFailed); }
- (void)peripheral:(CBPeripheral *)p didReadRSSI:(NSNumber *)rssi error:(NSError *)e { say(@"rssi %@", rssi); }

- (void)peripheralManagerDidUpdateState:(CBPeripheralManager *)m {
  say(@"shop is %ld", (long)m.state);
  if (m.state != CBManagerStatePoweredOn) return;
  CBMutableService *s = [[CBMutableService alloc] initWithType:[CBUUID UUIDWithString:@"FFE0"] primary:YES];
  _open = [[CBMutableCharacteristic alloc] initWithType:[CBUUID UUIDWithString:@"FFE1"]
      properties:CBCharacteristicPropertyRead | CBCharacteristicPropertyWrite | CBCharacteristicPropertyNotify value:nil
     permissions:CBAttributePermissionsReadable | CBAttributePermissionsWriteable];
  s.characteristics = @[ _open, [[CBMutableCharacteristic alloc] initWithType:[CBUUID UUIDWithString:@"FFE2"] properties:CBCharacteristicPropertyRead
                                                                         value:[@"shop" dataUsingEncoding:NSUTF8StringEncoding] permissions:CBAttributePermissionsReadable] ];
  [m addService:s];
}
- (void)peripheralManager:(CBPeripheralManager *)m didAddService:(CBService *)s error:(NSError *)e {
  say(@"added %@ %@", s.UUID, why(e));
  [m startAdvertising:@{CBAdvertisementDataLocalNameKey : @"Shop", CBAdvertisementDataServiceUUIDsKey : @[ s.UUID ]}];
}
- (void)peripheralManagerDidStartAdvertising:(CBPeripheralManager *)m error:(NSError *)e { say(@"advertising %d %@", m.isAdvertising, why(e)); }
- (void)peripheralManager:(CBPeripheralManager *)m didReceiveReadRequest:(CBATTRequest *)r {
  r.value = [@"9-17" dataUsingEncoding:NSUTF8StringEncoding];
  [m respondToRequest:r withResult:CBATTErrorSuccess];
}
- (void)peripheralManager:(CBPeripheralManager *)m didReceiveWriteRequests:(NSArray<CBATTRequest *> *)rs {
  say(@"asked to write %@", text(rs[0].value));
  [m respondToRequest:rs[0] withResult:CBATTErrorInsufficientAuthorization];
}
- (void)peripheralManager:(CBPeripheralManager *)m central:(CBCentral *)c didSubscribeToCharacteristic:(CBCharacteristic *)ch { say(@"subscribed %@", ch.UUID); }
@end

int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
