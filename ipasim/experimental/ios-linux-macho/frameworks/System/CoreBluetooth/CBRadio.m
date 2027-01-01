// The state of the radio, the devices around it, and the control command `bluetooth`.
#import "CB_Private.h"
#import <CommonCrypto/CommonDigest.h>

@implementation ApxBTAttribute
@end
@implementation ApxBTDevice
@end
enum { kDevicesMost = 100, kAttributesMost = 100 };
static NSMutableArray<ApxBTDevice *> *gDevices;
static NSHashTable<CBManager *> *gManagers;
static CBManagerState gRadio = CBManagerStatePoweredOn;

NSArray<ApxBTDevice *> *ApxBTDevices(void) {
  RADIO { return [gDevices copy] ?: @[]; }
}
NSArray<CBManager *> *ApxBTManagers(Class kind) {
  NSMutableArray *found = [NSMutableArray array];
  RADIO {
    for (CBManager *m in gManagers) if ([m isKindOfClass:kind]) [found addObject:m];
  }
  return found;
}

// ---- The managers ----
static CBManagerAuthorization authorization(void) {
  NSInteger answer = ApxPermission(@"bluetooth");
  return answer > 0 ? CBManagerAuthorizationAllowedAlways : answer < 0 ? CBManagerAuthorizationDenied : CBManagerAuthorizationNotDetermined;
}
static CBManagerState stateNow(void) {
  CBManagerState radio;
  RADIO { radio = gRadio; }
  if (radio == CBManagerStateUnsupported) return radio;
  CBManagerAuthorization a = authorization();
  return a == CBManagerAuthorizationAllowedAlways ? radio : a == CBManagerAuthorizationDenied ? CBManagerStateUnauthorized : CBManagerStateUnknown;
}
static void refresh(CBManager *m) {
  dispatch_async(m->_queue, ^{
    CBManagerState now = stateNow();
    if (now == m.apxState) return;
    m.apxState = now;
    [m _apxStateChanged];
  });
}
static void refreshAll(void) {
  for (CBManager *m in ApxBTManagers([CBManager class])) refresh(m);
}
@implementation CBManager
- (instancetype)initApxQueue:(dispatch_queue_t)queue options:(NSDictionary *)options {
  if (options[CBCentralManagerOptionRestoreIdentifierKey] || options[CBPeripheralManagerOptionRestoreIdentifierKey])
    apx_gap("CoreBluetooth: an app is not launched again for its devices, so it gets no willRestoreState");
  if (!(self = [super init])) return nil;
  _queue = queue ?: dispatch_get_main_queue();
  RADIO {
    if (!gManagers) gManagers = [NSHashTable weakObjectsHashTable];
    [gManagers addObject:self];
  }
  static dispatch_once_t once;
  dispatch_once(&once, ^{ ApxOnMain(^{ ApxParameterObserve(@"permissions", ^{ refreshAll(); }); }); });
  NSString *key = @"NSBluetoothAlwaysUsageDescription", *old = @"NSBluetoothPeripheralUsageDescription";
  BOOL alert = [options[CBCentralManagerOptionShowPowerAlertKey] boolValue] || [options[CBPeripheralManagerOptionShowPowerAlertKey] boolValue];
  __weak CBManager *weak = self;
  void (^start)(NSInteger) = ^(NSInteger answer) {
    CBManager *m = weak;
    if (m) refresh(m);
    if (m && alert && stateNow() == CBManagerStatePoweredOff)
      ApxSystemAlert([NSString stringWithFormat:@"Turn On Bluetooth to Allow “%@” to Connect to Accessories", ApxAppName()], nil, @[ @"OK" ], ^(NSInteger i) {});
  };
  if (stateNow() == CBManagerStateUnsupported) ApxOnMain(^{ start(0); });
  else ApxPermissionAskSimple(@"bluetooth", !ApxUsage(key) && ApxUsage(old) ? old : key, @"Use Bluetooth", start);
  return self;
}
- (CBManagerState)state { return self.apxState; }
+ (CBManagerAuthorization)authorization { return authorization(); }
- (CBManagerAuthorization)authorization { return authorization(); }
- (void)_apxStateChanged {}
- (BOOL)_apxOn:(const char *)what {
  if (self.apxState == CBManagerStatePoweredOn) return YES;
  apx_log([NSString stringWithFormat:@"CoreBluetooth: %s before the manager's state is poweredOn: ignored", what].UTF8String);
  return NO;
}
@end

// ---- Text and bytes ----
NSString *ApxBTHex(NSData *data) {
  NSMutableString *s = [NSMutableString string];
  const uint8_t *b = data.bytes;
  for (NSUInteger i = 0; i < data.length; i++) [s appendFormat:@"%02X", b[i]];
  return s;
}
NSData *ApxBTBytes(id text) {
  if (![text isKindOfClass:[NSString class]] || [text length] > 4 * kValueLongest) return nil;
  if ([text hasPrefix:@"text:"]) {
    NSData *d = [[text substringFromIndex:5] dataUsingEncoding:NSUTF8StringEncoding];
    return d.length <= kValueLongest ? d : nil;
  }
  NSMutableData *d = [NSMutableData data];
  int high = -1;
  for (const char *c = [text UTF8String]; c && *c; c++) {
    if (*c == ' ' && high < 0) continue;
    int n = *c >= '0' && *c <= '9' ? *c - '0' : (*c | 32) >= 'a' && (*c | 32) <= 'f' ? (*c | 32) - 'a' + 10 : -1;
    if (n < 0) return nil;
    if (high < 0) { high = n; continue; }
    uint8_t byte = (uint8_t)(high << 4 | n);
    [d appendBytes:&byte length:1];
    high = -1;
  }
  return high < 0 && d.length <= kValueLongest ? d : nil;
}

// ---- Devices from JSON ----
// Each of these gives nil and sets the error if something is not as docs/internals/ios-protocol.md says.
static id bad(NSString **error, NSString *what) {
  if (!*error) *error = what;
  return nil;
}
static NSArray *list(NSDictionary *from, NSString *key, NSString **error) {
  id v = from[key];
  if (!v) return @[];
  return [v isKindOfClass:[NSArray class]] && [v count] <= kAttributesMost ? v : bad(error, [key stringByAppendingString:@" is not a list, or too long"]);
}
static NSArray<CBUUID *> *uuids(NSDictionary *from, NSString *key, NSString **error) {
  NSMutableArray *all = [NSMutableArray array];
  for (id text in list(from, key, error)) {
    CBUUID *u = ApxBTUUID(text);
    if (!u) return bad(error, [NSString stringWithFormat:@"%@: %@ is not a UUID", key, text]);
    [all addObject:u];
  }
  return all;
}
static NSInteger number(NSDictionary *from, NSString *key, NSInteger otherwise) {
  return [from[key] isKindOfClass:[NSNumber class]] ? [from[key] integerValue] : otherwise;
}
static NSString *const kProperties[] = {@"broadcast", @"read", @"writeWithoutResponse", @"write", @"notify", @"indicate", @"authenticatedSignedWrites",
                                        @"extendedProperties", @"notifyEncryptionRequired", @"indicateEncryptionRequired"};
enum { kService, kCharacteristic, kDescriptor };
static ApxBTAttribute *attribute(NSDictionary *from, int kind, NSString **error) {
  if (![from isKindOfClass:[NSDictionary class]]) return bad(error, @"a service, characteristic or descriptor is not an object");
  ApxBTAttribute *a = [ApxBTAttribute new];
  if (!(a->_uuid = ApxBTUUID(from[@"uuid"]))) return bad(error, [NSString stringWithFormat:@"uuid: %@ is not a UUID", from[@"uuid"]]);
  a->_error = (int)number(from, @"error", 0);
  if (from[@"value"] && !(a->_value = ApxBTBytes(from[@"value"]))) return bad(error, [NSString stringWithFormat:@"value: %@ is not hex or text:…", from[@"value"]]);
  if (kind == kService) {
    a->_primary = number(from, @"primary", 1) != 0;
    if (!(a->_includes = uuids(from, @"includes", error))) return nil;
  }
  if (kind == kCharacteristic) {
    for (id name in list(from, @"properties", error)) {
      size_t i = 0, n = sizeof kProperties / sizeof *kProperties;
      while (i < n && ![kProperties[i] isEqual:name]) i++;
      if (i == n) return bad(error, [NSString stringWithFormat:@"%@ is not a property", name]);
      a->_properties |= 1u << i;
    }
    if (!from[@"properties"]) a->_properties = CBCharacteristicPropertyRead;
    NSMutableDictionary *replies = [NSMutableDictionary dictionary];
    if ([from[@"replies"] isKindOfClass:[NSDictionary class]])
      for (NSString *key in from[@"replies"]) {
        NSData *written = [key isEqualToString:@"*"] ? nil : ApxBTBytes(key);
        id then = from[@"replies"][key];
        if ((!written && ![key isEqualToString:@"*"]) || ![then isKindOfClass:[NSDictionary class]]) return bad(error, @"replies: {\"0A\": {\"2A37\": \"01\"}}");
        for (NSString *to in then) if (!ApxBTUUID(to) || !ApxBTBytes(then[to])) return bad(error, @"replies: a UUID and its new value");
        replies[written ? ApxBTHex(written) : key] = then;
      }
    a->_replies = replies;
  }
  if (kind == kDescriptor) return a;
  NSMutableArray *children = [NSMutableArray array];
  for (id child in list(from, kind == kService ? @"characteristics" : @"descriptors", error)) {
    ApxBTAttribute *c = attribute(child, kind + 1, error);
    if (!c) return nil;
    [children addObject:c];
  }
  if (*error) return nil;
  // Who can notify has the descriptor that a client turns that on with.
  if (a->_properties & (CBCharacteristicPropertyNotify | CBCharacteristicPropertyIndicate) &&
      ![[children valueForKey:@"uuid"] containsObject:ApxBTUUID(CBUUIDClientCharacteristicConfigurationString)]) {
    ApxBTAttribute *c = [ApxBTAttribute new];
    c->_uuid = ApxBTUUID(CBUUIDClientCharacteristicConfigurationString);
    [children addObject:c];
  }
  a->_children = children;
  return a;
}
static ApxBTDevice *device(NSDictionary *from, NSString **error) {
  if (![from isKindOfClass:[NSDictionary class]]) return bad(error, @"a device is not an object");
  ApxBTDevice *d = [ApxBTDevice new];
  NSString *name = from[@"name"];
  if (name && ![name isKindOfClass:[NSString class]]) return bad(error, @"name is not a text");
  d->_name = name;
  if (from[@"id"]) {
    if (![from[@"id"] isKindOfClass:[NSString class]] || !(d->_identifier = [[NSUUID alloc] initWithUUIDString:from[@"id"]])) return bad(error, @"id is not a UUID");
  } else if (name) {  // of the name, so that it is the same at the next launch
    uint8_t hash[CC_SHA256_DIGEST_LENGTH];
    NSData *text = [name dataUsingEncoding:NSUTF8StringEncoding];
    CC_SHA256(text.bytes, (CC_LONG)text.length, hash);
    d->_identifier = [[NSUUID alloc] initWithUUIDBytes:hash];
  } else return bad(error, @"a device needs a name or an id");
  d->_rssi = (int)number(from, @"rssi", -50);
  d->_refuses = number(from, @"refuses", 0) != 0;
  d->_linked = number(from, @"connected", 0) != 0;
  NSMutableArray *services = [NSMutableArray array], *primary = [NSMutableArray array];
  for (id s in list(from, @"services", error)) {
    ApxBTAttribute *a = attribute(s, kService, error);
    if (!a) return nil;
    [services addObject:a];
    if (a->_primary) [primary addObject:a->_uuid];
  }
  d->_services = services;
  NSMutableDictionary *ad = [NSMutableDictionary dictionary];
  NSArray *shown = from[@"advertise"] ? uuids(from, @"advertise", error) : primary;
  if (*error) return nil;
  if (shown.count) ad[CBAdvertisementDataServiceUUIDsKey] = shown;
  if (name) ad[CBAdvertisementDataLocalNameKey] = name;
  ad[CBAdvertisementDataIsConnectable] = @(number(from, @"connectable", 1) != 0);
  if ([from[@"txPower"] isKindOfClass:[NSNumber class]]) ad[CBAdvertisementDataTxPowerLevelKey] = from[@"txPower"];
  if (from[@"manufacturer"] && !(ad[CBAdvertisementDataManufacturerDataKey] = ApxBTBytes(from[@"manufacturer"]))) return bad(error, @"manufacturer is not hex");
  if ([from[@"serviceData"] isKindOfClass:[NSDictionary class]]) {
    NSMutableDictionary *data = [NSMutableDictionary dictionary];
    for (NSString *key in from[@"serviceData"]) {
      CBUUID *u = ApxBTUUID(key);
      NSData *v = ApxBTBytes(from[@"serviceData"][key]);
      if (!u || !v) return bad(error, @"serviceData: a UUID and its bytes in hex");
      data[u] = v;
    }
    ad[CBAdvertisementDataServiceDataKey] = data;
  }
  d->_advertisement = ad;
  return d;
}

ApxBTAttribute *ApxBTFind(ApxBTDevice *d, NSString *path) {
  NSArray *parts = [path componentsSeparatedByString:@"/"];
  CBUUID *of = parts.count > 1 ? ApxBTUUID(parts[0]) : nil, *u = ApxBTUUID(parts.lastObject);
  for (ApxBTAttribute *s in d->_services)
    if (parts.count == 1 || [s->_uuid isEqual:of])
      for (ApxBTAttribute *c in s->_children) if ([c->_uuid isEqual:u]) return c;
  return nil;
}
void ApxBTWritten(ApxBTDevice *d, ApxBTAttribute *c, NSData *value) {
  RADIO { c->_value = [value copy]; }
  NSDictionary *then = c->_replies[ApxBTHex(value)] ?: c->_replies[@"*"];
  for (NSString *to in then) {
    ApxBTAttribute *other = ApxBTFind(d, to);
    if (other) ApxBTChanged(d, other, ApxBTBytes(then[to]));
  }
}

// ---- The command ----
// Its words are parted by spaces, so a name is given without those it has.
static ApxBTDevice *named(NSString *name) {
  NSUUID *u = [[NSUUID alloc] initWithUUIDString:name];
  for (ApxBTDevice *d in ApxBTDevices()) if ([[d->_name stringByReplacingOccurrencesOfString:@" " withString:@""] isEqualToString:name] || [d->_identifier isEqual:u]) return d;
  return nil;
}
static NSString *add(NSString *json) {
  NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
  id given = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
  if (!given) return @"error: bluetooth add JSON, a device or a list of them";
  NSMutableArray *all = [NSMutableArray array];
  NSString *error = nil;
  for (id one in [given isKindOfClass:[NSArray class]] ? given : @[ given ]) {
    ApxBTDevice *d = all.count < kDevicesMost ? device(one, &error) : bad(&error, @"too many devices");
    if (!d) return [@"error: " stringByAppendingString:error];
    [all addObject:d];
  }
  for (ApxBTDevice *d in all) {
    RADIO {
      if (!gDevices) gDevices = [NSMutableArray array];
      NSUInteger i = [[gDevices valueForKey:@"identifier"] indexOfObject:d->_identifier];
      if (i == NSNotFound && gDevices.count >= kDevicesMost) return @"error: too many devices";
      if (i != NSNotFound) {
        gDevices[i]->_gone = YES;
        ApxBTLost(gDevices[i]);
        gDevices[i] = d;
      } else [gDevices addObject:d];
    }
    ApxBTArrived(d);
  }
  return @"ok";
}
static NSString *status(void) {
  static NSString *const states[] = {@"unknown", @"resetting", @"unsupported", @"unauthorized", @"off", @"on"};
  NSMutableString *s = [NSMutableString stringWithString:states[stateNow()]];
  for (ApxBTDevice *d in ApxBTDevices())
    [s appendFormat:@"; %@ \"%@\" rssi %d%@", d->_identifier.UUIDString, d->_name ?: @"", d->_rssi, ApxBTConnections(d) ? @" connected" : @""];
  return s;
}
static NSString *run(NSArray<NSString *> *w, NSString *json) {
  NSString *verb = w.count ? w[0].lowercaseString : @"status";
  if ([verb isEqualToString:@"status"] || [verb isEqualToString:@"list"]) return status();
  NSNumber *state = @{@"on" : @(CBManagerStatePoweredOn), @"off" : @(CBManagerStatePoweredOff), @"resetting" : @(CBManagerStateResetting),
                      @"unsupported" : @(CBManagerStateUnsupported)}[verb];
  if (state) {
    RADIO { gRadio = state.integerValue; }
    refreshAll();
    return @"ok";
  }
  if ([verb isEqualToString:@"add"]) return add(json);
  if ([verb isEqualToString:@"central"]) return ApxBTCentralCommand([w subarrayWithRange:NSMakeRange(1, w.count - 1)]);
  ApxBTDevice *d = w.count > 1 ? named(w[1]) : nil;
  if (w.count > 1 && !d) return [NSString stringWithFormat:@"error: no device is called %@", w[1]];
  if ([verb isEqualToString:@"remove"] && (d || w.count == 1)) {
    for (ApxBTDevice *one in d ? @[ d ] : ApxBTDevices()) {
      RADIO {
        one->_gone = YES;
        [gDevices removeObjectIdenticalTo:one];
      }
      ApxBTLost(one);
    }
    return @"ok";
  }
  if (d && [verb isEqualToString:@"drop"]) {
    ApxBTLost(d);
    return @"ok";
  }
  if (d && w.count == 3 && [verb isEqualToString:@"rssi"]) {
    long n;
    if (!ApxInteger(w[2], -127, 127, &n)) return @"error: bluetooth rssi DEVICE N, from -127 to 127";
    d->_rssi = (int)n;
    ApxBTAdvertised(d);
    return @"ok";
  }
  ApxBTAttribute *c = d && w.count > 2 ? ApxBTFind(d, w[2]) : nil;
  if (d && w.count > 2 && !c) return [NSString stringWithFormat:@"error: %@ has no characteristic %@", w[1], w[2]];
  if (c && w.count == 3 && [verb isEqualToString:@"value"]) {
    RADIO { return ApxBTHex(c->_value); }
  }
  if (c && [verb isEqualToString:@"value"]) {
    NSData *value = ApxBTBytes([[w subarrayWithRange:NSMakeRange(3, w.count - 3)] componentsJoinedByString:@" "]);
    if (!value) return @"error: the value is not hex or text:…, or longer than 512 bytes";
    ApxBTChanged(d, c, value);
    return @"ok";
  }
  if (c && w.count == 4 && [verb isEqualToString:@"fail"]) {
    long n;
    if (!ApxInteger(w[3], 0, 255, &n)) return @"error: bluetooth fail DEVICE UUID N, an ATT error from 1 to 255, or 0 for none";
    c->_error = (int)n;
    return @"ok";
  }
  return @"error: bluetooth on|off|resetting|unsupported|status|add JSON|remove [DEVICE]|drop DEVICE|rssi DEVICE N|value DEVICE UUID [HEX]|fail DEVICE UUID N|central …";
}
// Of `bluetooth`. `raw` is what follows the first word after it, for JSON. The caller frees the answer.
char *ApxBluetoothCommand(int argc, char **argv, const char *raw) {
  NSMutableArray *words = [NSMutableArray array];
  for (int i = 1; i < argc; i++) [words addObject:@(argv[i]) ?: @""];
  return strdup(run(words, @(raw) ?: @"").UTF8String);
}
