// The codes on an accessory that set it up, read and written as the published Matter Core Specification has them (chapter 5.1): the QR code
// ("MT:" and 88 bits or more in base 38) and the manual one of 11 or 21 digits. Everything of a code is untrusted: its length is limited, and a
// field that does not fit makes no payload.
// UNDOCUMENTED: a manual code of 21 digits counts as the custom flow, and what an app sets wrongly is told only when a code is written.
#import <Matter/Matter.h>
#import <CommonCrypto/CommonRandom.h>
#import "ApxSystem_Private.h"

NSErrorDomain const MTRErrorDomain = @"MTRErrorDomain";
enum { MOST = 4296, SERIAL = 0 };  // the characters of the largest QR code; the tag of the serial number

static NSError *failure(MTRErrorCode code, NSString *text) {
  return [NSError errorWithDomain:MTRErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey : text}];
}

static BOOL same(id a, id b) { return a == b || [a isEqual:b]; }

@implementation MTROptionalQRCodeInfo {
  NSNumber *_integerValue;
  NSString *_stringValue;
}
- (instancetype)initWithTag:(NSNumber *)tag stringValue:(NSString *)value {
  if ((self = [super init])) _tag = [tag copy], _type = MTROptionalQRCodeInfoTypeString, _stringValue = [value copy];
  return self;
}
- (instancetype)initWithTag:(NSNumber *)tag int32Value:(int32_t)value {
  if ((self = [super init])) _tag = [tag copy], _type = MTROptionalQRCodeInfoTypeInt32, _integerValue = @(value);
  return self;
}
- (instancetype)init {
  if ((self = [super init])) _tag = @0;
  return self;
}
- (void)setTag:(NSNumber *)tag { _tag = [tag copy]; }
- (void)setType:(MTROptionalQRCodeInfoType)type { _type = type; }
- (NSNumber *)infoType { return @(_type); }
- (void)setInfoType:(NSNumber *)type { _type = type.unsignedIntegerValue; }
- (NSNumber *)integerValue { return _type == MTROptionalQRCodeInfoTypeInt32 ? _integerValue : nil; }
- (NSString *)stringValue { return _type == MTROptionalQRCodeInfoTypeString ? _stringValue : nil; }
- (void)setIntegerValue:(NSNumber *)value { _integerValue = [value copy], _type = MTROptionalQRCodeInfoTypeInt32; }
- (void)setStringValue:(NSString *)value { _stringValue = [value copy], _type = MTROptionalQRCodeInfoTypeString; }
- (id)copyWithZone:(NSZone *)zone {
  MTROptionalQRCodeInfo *c = [[self class] new];
  c->_tag = _tag, c->_type = _type, c->_integerValue = _integerValue, c->_stringValue = _stringValue;
  return c;
}
- (BOOL)isEqual:(id)o {
  if (![o isKindOfClass:[MTROptionalQRCodeInfo class]]) return NO;
  MTROptionalQRCodeInfo *b = o;
  return [_tag isEqual:b.tag] && _type == b.type && same(self.integerValue, b.integerValue) && same(self.stringValue, b.stringValue);
}
- (NSUInteger)hash { return _tag.hash; }
@end

// ---- Base 38: three bytes, the lowest first, are five characters, two are four and one is two ----
static const char DIGITS[] = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ-.";
static NSString *write38(NSData *d) {
  const uint8_t *b = d.bytes;
  NSMutableString *s = [NSMutableString string];
  for (NSUInteger i = 0; i < d.length; i += 3) {
    NSUInteger n = MIN(d.length - i, 3), characters = n == 3 ? 5 : n * 2;
    uint32_t v = 0;
    for (NSUInteger k = 0; k < n; k++) v |= (uint32_t)b[i + k] << 8 * k;
    for (; characters--; v /= 38) [s appendFormat:@"%c", DIGITS[v % 38]];
  }
  return s;
}
static NSData *read38(NSString *s) {
  NSMutableData *d = [NSMutableData data];
  NSUInteger length = s.length;
  for (NSUInteger i = 0; i < length;) {
    NSUInteger characters = MIN(length - i, 5), n = characters == 5 ? 3 : characters / 2;
    if (characters == 1 || characters == 3) return nil;
    uint32_t v = 0;
    for (NSUInteger k = characters; k--;) {
      unichar c = [s characterAtIndex:i + k];
      const char *at = c && c < 128 ? strchr(DIGITS, c) : NULL;
      if (!at) return nil;
      v = v * 38 + (uint32_t)(at - DIGITS);  // below 38^5 < 2^32
    }
    if (v >> 8 * n) return nil;
    for (NSUInteger k = 0; k < n; k++) [d appendBytes:&(uint8_t){v >> 8 * k} length:1];
    i += characters;
  }
  return d;
}

// ---- The check digit of a manual code, by Verhoeff: products in the group of a pentagon's symmetries, each place permuted once more ----
static int product(int a, int b) { return a < 5 ? (b < 5 ? (a + b) % 5 : 5 + (a + b) % 5) : b < 5 ? 5 + (a + 5 - b) % 5 : (a + 5 - b) % 5; }
static int check_digit(NSString *digits) {
  static const int once[10] = {1, 5, 7, 6, 2, 8, 3, 0, 9, 4};
  int c = 0;
  for (NSUInteger i = digits.length, place = 1; i--; place++) {
    int v = [digits characterAtIndex:i] - '0';
    for (NSUInteger k = place % 8; k--;) v = once[v];
    c = product(c, v);
  }
  return c < 5 ? (5 - c) % 5 : c;  // the inverse of c
}

@implementation MTRSetupPayload {
  NSMutableDictionary<NSNumber *, MTROptionalQRCodeInfo *> *_elements;  // of the maker, by tag
  NSArray<MTRSetupPayload *> *_parts;                                   // two or more, or nil
  NSNumber *_version, *_vendorID, *_productID, *_discriminator, *_setupPasscode;
  NSString *_serialNumber;
  MTRCommissioningFlow _commissioningFlow;
  MTRDiscoveryCapabilities _discoveryCapabilities;
  BOOL _hasShortDiscriminator;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _version = _vendorID = _productID = _discriminator = _setupPasscode = @0;
  _elements = [NSMutableDictionary dictionary];
  return self;
}
- (instancetype)initWithSetupPasscode:(NSNumber *)passcode discriminator:(NSNumber *)discriminator {
  if ((self = [self init])) _setupPasscode = [passcode copy], _discriminator = [discriminator copy], _discoveryCapabilities = MTRDiscoveryCapabilitiesOnNetwork;
  return self;
}
- (instancetype)initWithPayload:(NSString *)payload {
  if (!(self = [self init])) return nil;
  return [self _apxRead:payload] ? self : nil;
}
+ (MTRSetupPayload *)setupPayloadWithOnboardingPayload:(NSString *)payload error:(NSError **)error {
  MTRSetupPayload *p = [[self alloc] initWithPayload:payload];
  if (!p && error) *error = failure(MTRErrorCodeInvalidArgument, @"The code is not one of an accessory.");
  return p;
}

// ---- Reading ----
- (BOOL)_apxRead:(NSString *)code {
  if (![code isKindOfClass:[NSString class]] || code.length > MOST) return NO;
  if (![code hasPrefix:@"MT:"]) return [self _apxReadManual:code];
  NSArray<NSString *> *all = [[code substringFromIndex:3] componentsSeparatedByString:@"*"];
  if (![self _apxReadBits:read38(all[0])]) return NO;
  if (all.count == 1) return YES;
  NSMutableArray *parts = [NSMutableArray array];
  for (NSString *one in all) {
    MTRSetupPayload *p = [[self class] new];
    if (![p _apxReadBits:read38(one)]) return NO;
    [parts addObject:p];
  }
  _parts = parts;
  return YES;
}
static uint32_t bits(const uint8_t *b, unsigned at, unsigned count) {
  uint32_t v = 0;
  for (unsigned i = 0; i < count; i++) v |= (uint32_t)(b[(at + i) / 8] >> (at + i) % 8 & 1) << i;
  return v;
}
- (BOOL)_apxReadBits:(NSData *)d {
  if (d.length < 11) return NO;
  const uint8_t *b = d.bytes;
  uint32_t version = bits(b, 0, 3), flow = bits(b, 35, 2), passcode = bits(b, 57, 27);
  if (version || flow == MTRCommissioningFlowInvalid || bits(b, 84, 4) || ![MTRSetupPayload isValidSetupPasscode:@(passcode)]) return NO;
  _vendorID = @(bits(b, 3, 16)), _productID = @(bits(b, 19, 16)), _commissioningFlow = flow;
  _discoveryCapabilities = bits(b, 37, 8), _discriminator = @(bits(b, 45, 12)), _setupPasscode = @(passcode);
  return [self _apxReadElements:b + 11 end:b + d.length];
}
// The rest is one structure without a tag, of strings and whole numbers with a tag of one byte. Zeros may follow it.
- (BOOL)_apxReadElements:(const uint8_t *)p end:(const uint8_t *)end {
  if (p == end) return YES;
  if (*p++ != 0x15) return NO;
  for (; p < end && *p != 0x18;) {
    uint8_t type = *p & 0x1f, tag;
    if (*p++ >> 5 != 1 || p == end) return NO;
    tag = *p++;
    size_t width = (size_t)1 << (type & 3);
    if (type > 0x0f || (type >= 8 && type < 0x0c) || (size_t)(end - p) < width) return NO;  // whole numbers, signed and not, and strings
    uint64_t v = 0;
    for (size_t i = 0; i < width; i++) v |= (uint64_t)p[i] << 8 * i;
    p += width;
    NSString *text = nil;
    int64_t number = (int64_t)v;
    if (type >= 0x0c) {
      if (v > (uint64_t)(end - p) || !(text = [[NSString alloc] initWithBytes:p length:(NSUInteger)v encoding:NSUTF8StringEncoding])) return NO;
      p += v;
    } else if (type < 4 && width < 8) {
      number = (int64_t)(v << (64 - 8 * width)) >> (64 - 8 * width);
    }
    if (tag == SERIAL) _serialNumber = text ?: [NSString stringWithFormat:type < 4 ? @"%lld" : @"%llu", (long long)number];
    if (tag < 0x80) continue;  // of the specification, and nothing here reads it
    if (text) _elements[@(tag)] = [[MTROptionalQRCodeInfo alloc] initWithTag:@(tag) stringValue:text];
    else if (number >= INT32_MIN && number <= INT32_MAX && (type < 4 || v <= INT32_MAX)) _elements[@(tag)] = [[MTROptionalQRCodeInfo alloc] initWithTag:@(tag) int32Value:(int32_t)number];
    else return NO;
  }
  if (p == end || *p++ != 0x18) return NO;
  for (; p < end; p++)
    if (*p) return NO;
  return YES;
}
- (BOOL)_apxReadManual:(NSString *)code {
  code = [[code stringByReplacingOccurrencesOfString:@"-" withString:@""] stringByReplacingOccurrencesOfString:@" " withString:@""];
  NSUInteger length = code.length;
  if (length != 11 && length != 21) return NO;
  for (NSUInteger i = 0; i < length; i++)
    if ([code characterAtIndex:i] < '0' || [code characterAtIndex:i] > '9') return NO;
  if (check_digit([code substringToIndex:length - 1]) != [code characterAtIndex:length - 1] - '0') return NO;
  uint32_t (^digits)(NSUInteger, NSUInteger) = ^uint32_t(NSUInteger at, NSUInteger count) {
    return (uint32_t)[code substringWithRange:NSMakeRange(at, count)].integerValue;
  };
  uint32_t first = digits(0, 1), second = digits(1, 5), third = digits(6, 4), passcode = (second & 0x3fff) | third << 14;
  if (first > 7 || second > 0xffff || third > 0x1fff || (first >> 2) != (length == 21) || ![MTRSetupPayload isValidSetupPasscode:@(passcode)]) return NO;
  if (length == 21) {
    uint32_t vendor = digits(10, 5), product = digits(15, 5);
    if (vendor > 0xffff || product > 0xffff) return NO;
    _vendorID = @(vendor), _productID = @(product), _commissioningFlow = MTRCommissioningFlowCustom;
  }
  _hasShortDiscriminator = YES, _discriminator = @((first & 3) << 2 | second >> 14), _setupPasscode = @(passcode);
  return YES;
}

// ---- What is in it. To change something of joined payloads leaves the first one of them ----
#define FIELD(type, get, set, ivar, value) \
  -(type)get { return ivar; }              \
  -(void)set : (type)v { ivar = value, _parts = nil; }
FIELD(NSNumber *, version, setVersion, _version, [v copy] ?: @0)
FIELD(NSNumber *, vendorID, setVendorID, _vendorID, [v copy] ?: @0)
FIELD(NSNumber *, productID, setProductID, _productID, [v copy] ?: @0)
FIELD(NSNumber *, discriminator, setDiscriminator, _discriminator, [v copy] ?: @0)
FIELD(NSNumber *, setupPasscode, setSetupPasscode, _setupPasscode, [v copy] ?: @0)
FIELD(NSNumber *, setUpPINCode, setSetUpPINCode, _setupPasscode, [v copy] ?: @0)
FIELD(NSString *, serialNumber, setSerialNumber, _serialNumber, [v copy])
FIELD(MTRCommissioningFlow, commissioningFlow, setCommissioningFlow, _commissioningFlow, v)
FIELD(MTRDiscoveryCapabilities, discoveryCapabilities, setDiscoveryCapabilities, _discoveryCapabilities, v)
FIELD(BOOL, hasShortDiscriminator, setHasShortDiscriminator, _hasShortDiscriminator, v)
- (NSNumber *)rendezvousInformation { return _discoveryCapabilities ? @(_discoveryCapabilities) : nil; }
- (void)setRendezvousInformation:(NSNumber *)n { self.discoveryCapabilities = n.unsignedIntegerValue; }
- (NSArray *)vendorElements {
  NSMutableArray *all = [NSMutableArray array];
  for (NSNumber *tag in [_elements.allKeys sortedArrayUsingSelector:@selector(compare:)]) [all addObject:[_elements[tag] copy]];
  return all;
}
- (NSArray *)getAllOptionalVendorData:(NSError **)error { return self.vendorElements; }
- (MTROptionalQRCodeInfo *)vendorElementWithTag:(NSNumber *)tag { return tag ? [_elements[tag] copy] : nil; }
- (void)removeVendorElementWithTag:(NSNumber *)tag {
  if (tag) [_elements removeObjectForKey:tag];
  _parts = nil;
}
- (void)addOrReplaceVendorElement:(MTROptionalQRCodeInfo *)element {
  if (element) _elements[element.tag] = [element copy];
  _parts = nil;
}
- (BOOL)isConcatenated { return _parts != nil; }
- (NSArray *)subPayloads { return _parts ?: @[]; }
- (void)setSubPayloads:(NSArray<MTRSetupPayload *> *)parts {
  MTRSetupPayload *first = parts.firstObject;
  if (first && first != self) [self _apxTake:first];
  _parts = parts.count > 1 ? [[NSArray alloc] initWithArray:parts copyItems:YES] : nil;
}
- (void)_apxTake:(MTRSetupPayload *)o {
  _version = o->_version, _vendorID = o->_vendorID, _productID = o->_productID, _discriminator = o->_discriminator, _setupPasscode = o->_setupPasscode;
  _commissioningFlow = o->_commissioningFlow, _discoveryCapabilities = o->_discoveryCapabilities, _hasShortDiscriminator = o->_hasShortDiscriminator;
  _serialNumber = o->_serialNumber;
  _elements = [[NSMutableDictionary alloc] initWithDictionary:o->_elements copyItems:YES];
}
- (id)copyWithZone:(NSZone *)zone {
  MTRSetupPayload *c = [[self class] new];
  [c _apxTake:self];
  c->_parts = _parts ? [[NSArray alloc] initWithArray:_parts copyItems:YES] : nil;
  return c;
}
- (BOOL)isEqual:(id)o {
  if (![o isKindOfClass:[MTRSetupPayload class]]) return NO;
  MTRSetupPayload *b = o;
  return [_version isEqual:b->_version] && [_vendorID isEqual:b->_vendorID] && [_productID isEqual:b->_productID] && [_discriminator isEqual:b->_discriminator] &&
         [_setupPasscode isEqual:b->_setupPasscode] && _commissioningFlow == b->_commissioningFlow && _discoveryCapabilities == b->_discoveryCapabilities &&
         _hasShortDiscriminator == b->_hasShortDiscriminator && same(_serialNumber, b->_serialNumber) && [_elements isEqual:b->_elements] && same(_parts, b->_parts);
}
- (NSUInteger)hash { return _setupPasscode.hash ^ _discriminator.hash << 8; }

// ---- Writing ----
- (NSError *)_apxWrong {
  if (_version.integerValue || ![MTRSetupPayload isValidSetupPasscode:_setupPasscode]) return failure(MTRErrorCodeInvalidArgument, @"The version or the passcode is not valid.");
  if (_vendorID.unsignedLongLongValue > 0xffff || _productID.unsignedLongLongValue > 0xffff || _discriminator.unsignedLongLongValue > (_hasShortDiscriminator ? 0xf : 0xfff) ||
      _commissioningFlow > MTRCommissioningFlowCustom)
    return failure(MTRErrorCodeInvalidIntegerValue, @"A number of the payload is out of its range.");
  return nil;
}
static void element(NSMutableData *d, uint8_t tag, NSString *text, NSNumber *number) {
  if (text) {
    NSData *utf8 = [text dataUsingEncoding:NSUTF8StringEncoding];
    [d appendBytes:(uint8_t[]){0x2c, tag, utf8.length} length:3];
    [d appendData:utf8];
  } else {
    int32_t v = number.intValue;
    [d appendBytes:(uint8_t[]){0x22, tag, v, v >> 8, v >> 16, v >> 24} length:6];
  }
}
- (NSString *)_apxBits:(NSError **)error {
  NSError *wrong = [self _apxWrong];
  if (!wrong && (_hasShortDiscriminator || _discoveryCapabilities > 0xff || !_discoveryCapabilities))
    wrong = failure(MTRErrorCodeInvalidArgument, @"A QR code has the whole discriminator and how the accessory is found.");
  if (!wrong && [_serialNumber lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 32) wrong = failure(MTRErrorCodeInvalidStringLength, @"The serial number is too long.");
  for (NSNumber *tag in _elements) {
    MTROptionalQRCodeInfo *e = _elements[tag];
    if (tag.integerValue < 0x80 || tag.integerValue > 0xff || (!e.stringValue && !e.integerValue) || [e.stringValue lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 255)
      wrong = wrong ?: failure(MTRErrorCodeInvalidArgument, @"An element of the maker is not valid.");
  }
  if (wrong) {
    if (error) *error = wrong;
    return nil;
  }
  uint8_t b[11] = {0};
  unsigned at = 0;
  const uint32_t fields[][2] = {{0, 3}, {_vendorID.unsignedIntValue, 16}, {_productID.unsignedIntValue, 16}, {(uint32_t)_commissioningFlow, 2},
                                {(uint32_t)_discoveryCapabilities, 8}, {_discriminator.unsignedIntValue, 12}, {_setupPasscode.unsignedIntValue, 27}};
  for (unsigned f = 0; f < sizeof fields / sizeof *fields; f++)
    for (unsigned i = 0; i < fields[f][1]; i++, at++) b[at / 8] |= (fields[f][0] >> i & 1) << at % 8;
  NSMutableData *d = [NSMutableData dataWithBytes:b length:sizeof b];
  if (_serialNumber || _elements.count) {
    [d appendBytes:"\x15" length:1];
    if (_serialNumber) element(d, SERIAL, _serialNumber, nil);
    for (MTROptionalQRCodeInfo *e in self.vendorElements) element(d, e.tag.unsignedCharValue, e.stringValue, e.integerValue);
    [d appendBytes:"\x18" length:1];
  }
  return write38(d);
}
- (NSString *)qrCodeString:(NSError **)error {
  NSMutableArray *all = [NSMutableArray array];
  for (MTRSetupPayload *p in _parts ?: @[ self ]) {
    NSString *one = [p _apxBits:error];
    if (!one) return nil;
    [all addObject:one];
  }
  return [@"MT:" stringByAppendingString:[all componentsJoinedByString:@"*"]];
}
- (NSString *)qrCodeString { return [self qrCodeString:NULL]; }
- (NSString *)manualEntryCode {
  if ([self _apxWrong]) return nil;
  uint32_t top = _hasShortDiscriminator ? _discriminator.unsignedIntValue : _discriminator.unsignedIntValue >> 8, passcode = _setupPasscode.unsignedIntValue;
  BOOL whole = _commissioningFlow != MTRCommissioningFlowStandard;  // these need the maker and the product to be told
  NSMutableString *s = [NSMutableString stringWithFormat:@"%u%05u%04u", top >> 2 | whole << 2, (top & 3) << 14 | (passcode & 0x3fff), passcode >> 14];
  if (whole) [s appendFormat:@"%05u%05u", _vendorID.unsignedIntValue, _productID.unsignedIntValue];
  [s appendFormat:@"%d", check_digit(s)];
  return s;
}

// ---- Passcodes: eight digits, without those that are too easy ----
+ (BOOL)isValidSetupPasscode:(NSNumber *)n {
  long long v = n.longLongValue;
  return v > 0 && v < 99999999 && v % 11111111 && v != 12345678 && v != 87654321;
}
+ (NSNumber *)generateRandomSetupPasscode {
  for (;;) {
    uint32_t v;
    if (CCRandomGenerateBytes(&v, sizeof v)) v = arc4random();
    NSNumber *n = @(v % 99999998 + 1);
    if ([self isValidSetupPasscode:n]) return n;
  }
}
+ (NSUInteger)generateRandomPIN { return [self generateRandomSetupPasscode].unsignedIntegerValue; }

// ---- Kept ----
- (void)encodeWithCoder:(NSCoder *)c {
  NSMutableArray *elements = [NSMutableArray array];
  for (MTROptionalQRCodeInfo *e in self.vendorElements) [elements addObject:@[ e.tag, e.stringValue ?: e.integerValue ?: @0 ]];
  [c encodeObject:@[ _version, _vendorID, _productID, _discriminator, _setupPasscode, @(_commissioningFlow), @(_discoveryCapabilities), @(_hasShortDiscriminator) ] forKey:@"numbers"];
  [c encodeObject:_serialNumber forKey:@"serial"];
  [c encodeObject:elements forKey:@"elements"];
  [c encodeObject:_parts forKey:@"parts"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [self init])) return nil;
  NSSet *plain = [NSSet setWithObjects:[NSArray class], [NSNumber class], [NSString class], nil];
  NSArray *n = [c decodeObjectOfClasses:plain forKey:@"numbers"], *elements = [c decodeObjectOfClasses:plain forKey:@"elements"];
  if (![n isKindOfClass:[NSArray class]] || n.count != 8) return nil;
  for (id one in n)
    if (![one isKindOfClass:[NSNumber class]]) return nil;
  _version = n[0], _vendorID = n[1], _productID = n[2], _discriminator = n[3], _setupPasscode = n[4];
  _commissioningFlow = [n[5] unsignedIntegerValue], _discoveryCapabilities = [n[6] unsignedIntegerValue], _hasShortDiscriminator = [n[7] boolValue];
  _serialNumber = [c decodeObjectOfClass:[NSString class] forKey:@"serial"];
  for (NSArray *e in [elements isKindOfClass:[NSArray class]] ? elements : @[]) {
    if (![e isKindOfClass:[NSArray class]] || e.count != 2 || ![e[0] isKindOfClass:[NSNumber class]]) continue;
    _elements[e[0]] = [e[1] isKindOfClass:[NSString class]] ? [[MTROptionalQRCodeInfo alloc] initWithTag:e[0] stringValue:e[1]]
                      : [e[1] isKindOfClass:[NSNumber class]] ? [[MTROptionalQRCodeInfo alloc] initWithTag:e[0] int32Value:[e[1] intValue]] : nil;
  }
  NSArray *parts = [c decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [MTRSetupPayload class], nil] forKey:@"parts"];
  for (id one in [parts isKindOfClass:[NSArray class]] ? parts : @[])
    if (![one isKindOfClass:[MTRSetupPayload class]]) return nil;
  if ([parts isKindOfClass:[NSArray class]] && parts.count > 1) _parts = parts;
  return self;
}
@end

@implementation MTROnboardingPayloadParser
+ (MTRSetupPayload *)setupPayloadForOnboardingPayload:(NSString *)payload error:(NSError **)error {
  return [MTRSetupPayload setupPayloadWithOnboardingPayload:payload error:error];
}
@end
