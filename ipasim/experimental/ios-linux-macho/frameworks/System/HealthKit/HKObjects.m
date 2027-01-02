// What the store holds: samples, where they came from, and the predicates over them.
#import "HK_Private.h"
#import <sys/utsname.h>

NSError *ApxHKError(HKErrorCode code, NSString *text) {
  return [NSError errorWithDomain:HKErrorDomain code:code userInfo:text ? @{NSLocalizedDescriptionKey : text} : nil];
}
id ApxHKEncode(id value) {
  if ([value isKindOfClass:[HKQuantity class]])
    return @{@"apxValue" : @([(HKQuantity *)value _apxValue]), @"apxUnit" : [value _apxUnit].unitString};
  if (![value isKindOfClass:[NSDictionary class]]) return value;
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  for (NSString *key in value) d[key] = ApxHKEncode(value[key]);
  return d;
}
id ApxHKDecode(id value) {
  if (![value isKindOfClass:[NSDictionary class]]) return value;
  if (value[@"apxUnit"])
    return [HKQuantity quantityWithUnit:[HKUnit unitFromString:value[@"apxUnit"]] doubleValue:[value[@"apxValue"] doubleValue]];
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  for (NSString *key in value) d[key] = ApxHKDecode(value[key]);
  return d;
}
// A coder gets the property list.
#define CODING                                                                                               \
  +(BOOL)supportsSecureCoding { return YES; }                                                                \
  -(void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:[self _apxPlist] forKey:@"plist"]; }         \
  -(instancetype)initWithCoder:(NSCoder *)coder {                                                            \
    NSSet *plain = [NSSet setWithArray:@[ [NSDictionary class], [NSArray class], [NSString class], [NSNumber class], \
                                          [NSDate class], [NSData class] ]];                                 \
    NSDictionary *plist = [coder decodeObjectOfClasses:plain forKey:@"plist"];                               \
    return plist ? (id)[[self class] _apxFromPlist:plist] : nil;                                             \
  }

@implementation HKSource {
  NSString *_bundleIdentifier, *_name;
}
CODING
+ (HKSource *)_apxNamed:(NSString *)name bundle:(NSString *)bundle {
  HKSource *s = [HKSource new];
  s->_name = [name copy];
  s->_bundleIdentifier = [bundle copy];
  return s;
}
+ (HKSource *)defaultSource {
  return [self _apxNamed:ApxAppName() bundle:[NSBundle mainBundle].bundleIdentifier ?: @""];
}
- (NSString *)bundleIdentifier { return _bundleIdentifier; }
- (NSString *)name { return _name; }
- (NSDictionary *)_apxPlist { return @{@"name" : _name, @"bundle" : _bundleIdentifier}; }
+ (instancetype)_apxFromPlist:(NSDictionary *)p { return (id)[self _apxNamed:p[@"name"] bundle:p[@"bundle"]]; }
- (BOOL)isEqual:(HKSource *)o {
  return self == o || ([o isKindOfClass:[HKSource class]] && [o.bundleIdentifier isEqual:_bundleIdentifier]);
}
- (NSUInteger)hash { return _bundleIdentifier.hash; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSString *)description { return [NSString stringWithFormat:@"<HKSource: %@ (%@)>", _name, _bundleIdentifier]; }
@end

@implementation HKSourceRevision {
  HKSource *_source;
  NSString *_version, *_productType;
  NSOperatingSystemVersion _system;
}
CODING
- (instancetype)initWithSource:(HKSource *)source version:(NSString *)version {
  return [self initWithSource:source version:version productType:HKSourceRevisionAnyProductType
              operatingSystemVersion:HKSourceRevisionAnyOperatingSystem];
}
- (instancetype)initWithSource:(HKSource *)source version:(NSString *)version productType:(NSString *)productType
        operatingSystemVersion:(NSOperatingSystemVersion)operatingSystemVersion {
  if (!(self = [super init])) return nil;
  _source = source;
  _version = [version copy];
  _productType = [productType copy];
  _system = operatingSystemVersion;
  return self;
}
+ (HKSourceRevision *)_apxOf:(HKSource *)source version:(NSString *)version {
  struct utsname u;
  uname(&u);
  return [[self alloc] initWithSource:source version:version productType:@(u.machine)
               operatingSystemVersion:[NSProcessInfo processInfo].operatingSystemVersion];
}
+ (HKSourceRevision *)_apxMine {
  static HKSourceRevision *mine;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    mine = [self _apxOf:[HKSource defaultSource] version:[NSBundle mainBundle].infoDictionary[@"CFBundleVersion"]];
  });
  return mine;
}
+ (HKSourceRevision *)_apxHealthApp {
  return [self _apxOf:[HKSource _apxNamed:@"Health" bundle:@"com.apple.Health"] version:UIDevice.currentDevice.systemVersion];
}
- (HKSource *)source { return _source; }
- (NSString *)version { return _version; }
- (NSString *)productType { return _productType; }
- (NSOperatingSystemVersion)operatingSystemVersion { return _system; }
- (NSDictionary *)_apxPlist {
  NSMutableDictionary *d = [[_source _apxPlist] mutableCopy];
  d[@"version"] = _version;
  d[@"product"] = _productType;
  d[@"system"] = @[ @(_system.majorVersion), @(_system.minorVersion), @(_system.patchVersion) ];
  return d;
}
+ (instancetype)_apxFromPlist:(NSDictionary *)p {
  NSArray *s = p[@"system"];
  NSOperatingSystemVersion v = {[s[0] integerValue], [s[1] integerValue], [s[2] integerValue]};
  return [[self alloc] initWithSource:[HKSource _apxFromPlist:p] version:p[@"version"] productType:p[@"product"]
               operatingSystemVersion:v];
}
- (BOOL)isEqual:(HKSourceRevision *)o {
  return self == o || ([o isKindOfClass:[HKSourceRevision class]] && [[o _apxPlist] isEqual:[self _apxPlist]]);
}
// Whether `one` is of this revision, in which some values may stand for any.
- (BOOL)_apxMatches:(HKSourceRevision *)one {
  BOOL anySystem = _system.majorVersion == HKSourceRevisionAnyOperatingSystem.majorVersion;
  NSOperatingSystemVersion v = one->_system;
  return [_source isEqual:one->_source] &&
         ([_version isEqual:HKSourceRevisionAnyVersion] || _version == one->_version || [_version isEqual:one->_version]) &&
         ([_productType isEqual:HKSourceRevisionAnyProductType] || _productType == one->_productType ||
          [_productType isEqual:one->_productType]) &&
         (anySystem || (v.majorVersion == _system.majorVersion && v.minorVersion == _system.minorVersion &&
                        v.patchVersion == _system.patchVersion));
}
- (NSUInteger)hash { return _source.hash; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

@implementation HKDevice {
  NSDictionary<NSString *, NSString *> *_properties;  // by HKDevicePropertyKey
}
CODING
- (instancetype)initWithName:(NSString *)name manufacturer:(NSString *)manufacturer model:(NSString *)model
             hardwareVersion:(NSString *)hardwareVersion firmwareVersion:(NSString *)firmwareVersion
             softwareVersion:(NSString *)softwareVersion localIdentifier:(NSString *)localIdentifier
         UDIDeviceIdentifier:(NSString *)UDIDeviceIdentifier {
  if (!(self = [super init])) return nil;
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  d[HKDevicePropertyKeyName] = name;
  d[HKDevicePropertyKeyManufacturer] = manufacturer;
  d[HKDevicePropertyKeyModel] = model;
  d[HKDevicePropertyKeyHardwareVersion] = hardwareVersion;
  d[HKDevicePropertyKeyFirmwareVersion] = firmwareVersion;
  d[HKDevicePropertyKeySoftwareVersion] = softwareVersion;
  d[HKDevicePropertyKeyLocalIdentifier] = localIdentifier;
  d[HKDevicePropertyKeyUDIDeviceIdentifier] = UDIDeviceIdentifier;
  _properties = d;
  return self;
}
+ (HKDevice *)localDevice {
  struct utsname u;
  uname(&u);
  UIDevice *d = UIDevice.currentDevice;
  return [[self alloc] initWithName:d.model manufacturer:@"Apple Inc." model:d.model hardwareVersion:@(u.machine)
                    firmwareVersion:nil softwareVersion:d.systemVersion localIdentifier:nil UDIDeviceIdentifier:nil];
}
#define PROPERTY(name, key) - (NSString *)name { return _properties[HKDevicePropertyKey##key]; }
PROPERTY(name, Name) PROPERTY(manufacturer, Manufacturer) PROPERTY(model, Model) PROPERTY(hardwareVersion, HardwareVersion)
PROPERTY(firmwareVersion, FirmwareVersion) PROPERTY(softwareVersion, SoftwareVersion)
PROPERTY(localIdentifier, LocalIdentifier) PROPERTY(UDIDeviceIdentifier, UDIDeviceIdentifier)
- (NSDictionary *)_apxPlist { return _properties; }
+ (instancetype)_apxFromPlist:(NSDictionary *)p {
  HKDevice *d = [self new];
  d->_properties = [p copy];
  return d;
}
- (BOOL)_apxMatches:(HKDevice *)one {
  for (NSString *key in _properties)
    if (![_properties[key] isEqual:one->_properties[key]]) return NO;
  return one != nil;
}
- (BOOL)isEqual:(HKDevice *)o {
  return self == o || ([o isKindOfClass:[HKDevice class]] && [o->_properties isEqual:_properties]);
}
- (NSUInteger)hash { return _properties.count; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSString *)description { return [NSString stringWithFormat:@"<HKDevice: %@>", _properties]; }
@end

@implementation HKObject {
  NSUUID *_UUID;
  NSDictionary *_metadata;
  HKDevice *_device;
  HKSourceRevision *_sourceRevision;
}
CODING
- (instancetype)init {
  if ((self = [super init])) _UUID = [NSUUID UUID];
  return self;
}
- (void)_apxSetDevice:(HKDevice *)device metadata:(NSDictionary *)metadata {
  for (NSString *key in metadata) {
    id v = metadata[key];
    if (![key isKindOfClass:[NSString class]]) ApxHKRaise(@"Metadata keys must be NSString, not %@", [key class]);
    if (![v isKindOfClass:[NSString class]] && ![v isKindOfClass:[NSNumber class]] && ![v isKindOfClass:[NSDate class]] &&
        ![v isKindOfClass:[HKQuantity class]])
      ApxHKRaise(@"Metadata values must be NSString, NSNumber, NSDate or HKQuantity, not %@ (key %@)", [v class], key);
  }
  if (metadata[HKMetadataKeySyncIdentifier] && !metadata[HKMetadataKeySyncVersion])
    ApxHKRaise(@"HKMetadataKeySyncVersion must be set with HKMetadataKeySyncIdentifier");
  _device = device;
  _metadata = metadata.count ? [metadata copy] : nil;
}
- (void)_apxSetSource:(HKSourceRevision *)source { _sourceRevision = source; }
- (NSUUID *)UUID { return _UUID; }
- (NSDictionary *)metadata { return _metadata; }
- (HKDevice *)device { return _device; }
- (HKSourceRevision *)sourceRevision { return _sourceRevision ?: [HKSourceRevision _apxMine]; }
- (HKSource *)source { return self.sourceRevision.source; }
- (NSDictionary *)_apxPlist {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  d[@"class"] = NSStringFromClass([self class]);
  d[@"id"] = _UUID.UUIDString;
  d[@"device"] = [_device _apxPlist];
  if (_metadata) d[@"metadata"] = ApxHKEncode(_metadata);
  d[@"source"] = [_sourceRevision _apxPlist];
  [self _apxWrite:d];
  return d;
}
- (void)_apxWrite:(NSMutableDictionary *)plist {}
- (void)_apxRead:(NSDictionary *)plist {}
static id objectOf(NSDictionary *p) {
  Class class = NSClassFromString(p[@"class"]);
  if (![class isSubclassOfClass:[HKObject class]]) return nil;
  HKObject *o = [class new];
  NSUUID *id = [[NSUUID alloc] initWithUUIDString:p[@"id"]];
  if (!id) return nil;
  o->_UUID = id;
  if (p[@"device"]) o->_device = [HKDevice _apxFromPlist:p[@"device"]];
  if (p[@"metadata"]) o->_metadata = ApxHKDecode(p[@"metadata"]);
  if (p[@"source"]) o->_sourceRevision = [HKSourceRevision _apxFromPlist:p[@"source"]];
  [o _apxRead:p];
  if ([o isKindOfClass:[HKSample class]]) {
    HKSample *s = (HKSample *)o;
    if (!s.sampleType || ![s.startDate isKindOfClass:[NSDate class]] || ![s.endDate isKindOfClass:[NSDate class]]) return nil;
  }
  return o;
}
+ (instancetype)_apxFromPlist:(NSDictionary *)p { return objectOf(p); }
- (BOOL)isEqual:(HKObject *)o { return self == o || ([o isKindOfClass:[HKObject class]] && [o.UUID isEqual:_UUID]); }
- (NSUInteger)hash { return _UUID.hash; }
@end

@implementation HKSample {
  NSDate *_startDate, *_endDate;
  HKSampleType *_sampleType;
}
- (instancetype)_initApxType:(HKSampleType *)type start:(NSDate *)start end:(NSDate *)end {
  if (!type) ApxHKRaise(@"%@ needs a type", [self class]);
  if (!start || !end) ApxHKRaise(@"%@ needs a startDate and an endDate", [self class]);
  if ([start compare:end] == NSOrderedDescending)
    ApxHKRaise(@"%@: startDate (%@) must not be after endDate (%@)", [self class], start, end);
  if (!(self = [super init])) return nil;
  _sampleType = type;
  _startDate = [start copy];
  _endDate = [end copy];
  return self;
}
- (NSDate *)startDate { return _startDate; }
- (NSDate *)endDate { return _endDate; }
- (HKSampleType *)sampleType { return _sampleType; }
- (BOOL)hasUndeterminedDuration { return [_endDate isEqual:[NSDate distantFuture]]; }
- (void)_apxWrite:(NSMutableDictionary *)d {
  d[@"type"] = _sampleType.identifier;
  d[@"start"] = _startDate;
  d[@"end"] = _endDate;
}
- (void)_apxRead:(NSDictionary *)p {
  _sampleType = (HKSampleType *)[HKObjectType _apxTypeFor:p[@"type"]];
  _startDate = p[@"start"];
  _endDate = p[@"end"];
}
- (NSString *)description {
  return [NSString stringWithFormat:@"%@ %@ %@ (%@ - %@)", _sampleType, self.UUID.UUIDString, self.source.name, _startDate, _endDate];
}
@end

@implementation ApxHKPoint
@end
@implementation HKQuantitySample {
  HKQuantity *_quantity;
  NSArray<ApxHKPoint *> *_points;  // of a series
}
static Class classFor(HKQuantityType *type) {
  BOOL sums = type.aggregationStyle == HKQuantityAggregationStyleCumulative;
  return sums ? [HKCumulativeQuantitySample class] : [HKDiscreteQuantitySample class];
}
+ (instancetype)quantitySampleWithType:(HKQuantityType *)type quantity:(HKQuantity *)quantity startDate:(NSDate *)start
                               endDate:(NSDate *)end {
  return [self quantitySampleWithType:type quantity:quantity startDate:start endDate:end device:nil metadata:nil];
}
+ (instancetype)quantitySampleWithType:(HKQuantityType *)type quantity:(HKQuantity *)quantity startDate:(NSDate *)start
                               endDate:(NSDate *)end metadata:(NSDictionary *)metadata {
  return [self quantitySampleWithType:type quantity:quantity startDate:start endDate:end device:nil metadata:metadata];
}
+ (instancetype)quantitySampleWithType:(HKQuantityType *)type quantity:(HKQuantity *)quantity startDate:(NSDate *)start
                               endDate:(NSDate *)end device:(HKDevice *)device metadata:(NSDictionary *)metadata {
  if (![type isKindOfClass:[HKQuantityType class]] || !quantity)
    ApxHKRaise(@"HKQuantitySample needs a quantity type and a quantity");
  if (![type isCompatibleWithUnit:quantity._apxUnit])
    ApxHKRaise(@"HKQuantitySample %p requires unit of type %@. Incompatible unit: %@", self, type._apxUnit, quantity._apxUnit);
  HKQuantitySample *s = [[classFor(type) alloc] _initApxType:type start:start end:end];
  s->_quantity = quantity;
  [s _apxSetDevice:device metadata:metadata];
  return s;
}
+ (HKQuantitySample *)_apxSeries:(HKQuantityType *)type points:(NSArray<ApxHKPoint *> *)points end:(NSDate *)end
                          device:(HKDevice *)device metadata:(NSDictionary *)metadata {
  double total = 0;
  for (ApxHKPoint *p in points) total += p.value;
  if (type.aggregationStyle != HKQuantityAggregationStyleCumulative) total /= points.count;
  HKQuantitySample *s = [self quantitySampleWithType:type quantity:[HKQuantity quantityWithUnit:type._apxUnit doubleValue:total]
                                           startDate:points[0].start endDate:end device:device metadata:metadata];
  s->_points = [points copy];
  return s;
}
- (NSArray<ApxHKPoint *> *)_apxPoints {
  if (_points) return _points;
  ApxHKPoint *p = [ApxHKPoint new];
  p.value = [_quantity doubleValueForUnit:self.quantityType._apxUnit];
  p.start = self.startDate;
  p.end = self.endDate;
  return @[ p ];
}
- (HKQuantity *)quantity { return _quantity; }
- (HKQuantityType *)quantityType { return (HKQuantityType *)self.sampleType; }
- (NSInteger)count { return _points ? _points.count : 1; }
- (HKQuantity *)_apxValue:(double)value { return [HKQuantity quantityWithUnit:self.quantityType._apxUnit doubleValue:value]; }
- (void)_apxWrite:(NSMutableDictionary *)d {
  [super _apxWrite:d];
  d[@"value"] = @(_quantity._apxValue);
  d[@"unit"] = _quantity._apxUnit.unitString;
  if (!_points) return;
  NSMutableArray *all = [NSMutableArray array];
  for (ApxHKPoint *p in _points) [all addObject:@[ @(p.value), p.start, p.end ]];
  d[@"points"] = all;
}
- (void)_apxRead:(NSDictionary *)p {
  [super _apxRead:p];
  _quantity = [HKQuantity quantityWithUnit:[HKUnit unitFromString:p[@"unit"]] doubleValue:[p[@"value"] doubleValue]];
  if (!p[@"points"]) return;
  NSMutableArray *all = [NSMutableArray array];
  for (NSArray *one in p[@"points"]) {
    ApxHKPoint *q = [ApxHKPoint new];
    q.value = [one[0] doubleValue];
    q.start = one[1];
    q.end = one[2];
    [all addObject:q];
  }
  _points = all;
}
- (NSString *)description { return [NSString stringWithFormat:@"%@ %@", _quantity, [super description]]; }
@end
@implementation HKCumulativeQuantitySample
- (HKQuantity *)sumQuantity { return self.quantity; }
@end
@implementation HKCumulativeQuantitySeriesSample
- (HKQuantity *)sum { return self.quantity; }
@end
@implementation HKDiscreteQuantitySample
- (HKQuantity *)averageQuantity { return self.quantity; }
- (HKQuantity *)maximumQuantity {
  double m = -INFINITY;
  for (ApxHKPoint *p in [self _apxPoints]) m = fmax(m, p.value);
  return self.count == 1 ? self.quantity : [self _apxValue:m];
}
- (HKQuantity *)minimumQuantity {
  double m = INFINITY;
  for (ApxHKPoint *p in [self _apxPoints]) m = fmin(m, p.value);
  return self.count == 1 ? self.quantity : [self _apxValue:m];
}
- (HKQuantity *)mostRecentQuantity {
  return self.count == 1 ? self.quantity : [self _apxValue:[self _apxPoints].lastObject.value];
}
- (NSDateInterval *)mostRecentQuantityDateInterval {
  ApxHKPoint *p = [self _apxPoints].lastObject;
  return [[NSDateInterval alloc] initWithStartDate:p.start endDate:p.end];
}
@end

@implementation HKCategorySample {
  NSInteger _value;
}
+ (instancetype)categorySampleWithType:(HKCategoryType *)type value:(NSInteger)value startDate:(NSDate *)start
                               endDate:(NSDate *)end {
  return [self categorySampleWithType:type value:value startDate:start endDate:end device:nil metadata:nil];
}
+ (instancetype)categorySampleWithType:(HKCategoryType *)type value:(NSInteger)value startDate:(NSDate *)start
                               endDate:(NSDate *)end metadata:(NSDictionary *)metadata {
  return [self categorySampleWithType:type value:value startDate:start endDate:end device:nil metadata:metadata];
}
+ (instancetype)categorySampleWithType:(HKCategoryType *)type value:(NSInteger)value startDate:(NSDate *)start
                               endDate:(NSDate *)end device:(HKDevice *)device metadata:(NSDictionary *)metadata {
  if (![type isKindOfClass:[HKCategoryType class]]) ApxHKRaise(@"HKCategorySample needs a category type");
  HKCategorySample *s = [[self alloc] _initApxType:type start:start end:end];
  s->_value = value;
  [s _apxSetDevice:device metadata:metadata];
  return s;
}
- (HKCategoryType *)categoryType { return (HKCategoryType *)self.sampleType; }
- (NSInteger)value { return _value; }
- (void)_apxWrite:(NSMutableDictionary *)d {
  [super _apxWrite:d];
  d[@"value"] = @(_value);
}
- (void)_apxRead:(NSDictionary *)p {
  [super _apxRead:p];
  _value = [p[@"value"] integerValue];
}
@end

@implementation HKCorrelation {
  NSSet<HKSample *> *_objects;
}
+ (instancetype)correlationWithType:(HKCorrelationType *)type startDate:(NSDate *)start endDate:(NSDate *)end
                            objects:(NSSet<HKSample *> *)objects {
  return [self correlationWithType:type startDate:start endDate:end objects:objects device:nil metadata:nil];
}
+ (instancetype)correlationWithType:(HKCorrelationType *)type startDate:(NSDate *)start endDate:(NSDate *)end
                            objects:(NSSet<HKSample *> *)objects metadata:(NSDictionary *)metadata {
  return [self correlationWithType:type startDate:start endDate:end objects:objects device:nil metadata:metadata];
}
+ (instancetype)correlationWithType:(HKCorrelationType *)type startDate:(NSDate *)start endDate:(NSDate *)end
                            objects:(NSSet<HKSample *> *)objects device:(HKDevice *)device metadata:(NSDictionary *)metadata {
  if (!objects.count) ApxHKRaise(@"HKCorrelation needs at least one object");
  for (HKSample *o in objects)
    if (![o isKindOfClass:[HKQuantitySample class]] && ![o isKindOfClass:[HKCategorySample class]])
      ApxHKRaise(@"HKCorrelation holds quantity and category samples, not %@", [o class]);
  HKCorrelation *c = [[self alloc] _initApxType:type start:start end:end];
  c->_objects = [objects copy];
  [c _apxSetDevice:device metadata:metadata];
  return c;
}
- (HKCorrelationType *)correlationType { return (HKCorrelationType *)self.sampleType; }
- (NSSet *)objects { return _objects; }
- (void)_apxSetObjects:(NSSet<HKSample *> *)objects { _objects = [objects copy]; }
- (NSSet *)objectsForType:(HKObjectType *)type {
  return [_objects objectsPassingTest:^BOOL(HKSample *s, BOOL *stop) { return [s.sampleType isEqual:type]; }];
}
- (void)_apxWrite:(NSMutableDictionary *)d {
  [super _apxWrite:d];
  NSMutableArray *all = [NSMutableArray array];
  for (HKSample *s in _objects) [all addObject:[s _apxPlist]];
  d[@"objects"] = all;
}
- (void)_apxRead:(NSDictionary *)p {
  [super _apxRead:p];
  NSMutableSet *all = [NSMutableSet set];
  for (NSDictionary *one in p[@"objects"]) {
    HKSample *s = [HKSample _apxFromPlist:one];
    if (s) [all addObject:s];
  }
  _objects = all;
}
@end

@implementation HKDeletedObject {
  NSUUID *_UUID;
  NSDictionary *_metadata;
  HKObject *_object;
}
CODING
- (instancetype)_initApx:(HKObject *)object {
  if (!(self = [super init])) return nil;
  _UUID = object.UUID;
  _object = object;
  // Of the metadata, only what identifies the object to its app stays (as documented for `metadata`).
  _metadata = [object.metadata dictionaryWithValuesForKeys:[@[ HKMetadataKeySyncIdentifier, HKMetadataKeySyncVersion,
      HKMetadataKeyExternalUUID ] filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *key, id b) {
        return object.metadata[key] != nil;
      }]]];
  return self;
}
- (HKObject *)_apxObject { return _object; }
- (NSUUID *)UUID { return _UUID; }
- (NSDictionary *)metadata { return _metadata.count ? _metadata : nil; }
- (NSDictionary *)_apxPlist { return @{@"id" : _UUID.UUIDString, @"metadata" : _metadata ?: @{}}; }
+ (instancetype)_apxFromPlist:(NSDictionary *)p {
  HKDeletedObject *o = [self new];
  o->_UUID = [[NSUUID alloc] initWithUUIDString:p[@"id"]];
  o->_metadata = p[@"metadata"];
  return o->_UUID ? o : nil;
}
@end
