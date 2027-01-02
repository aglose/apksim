// NDEF messages, and commands to tags. NFC Forum: NDEF 1.0, URI RTD 1.0, Text RTD 1.0.
#import "NFC_Private.h"

NSErrorDomain const NFCErrorDomain = @"NFCErrorDomain";
NSString *const NFCISO15693TagResponseErrorKey = @"NFCISO15693TagResponseErrorKey",
                *const NFCTagResponseUnexpectedLengthErrorKey = @"NFCTagResponseUnexpectedLengthErrorKey";
NSError *ApxNFCError(NSInteger code) { return [NSError errorWithDomain:NFCErrorDomain code:code userInfo:nil]; }

enum { kMessageLongest = 128 * 1024, kRecordsMost = 1000 };
enum { kBegin = 0x80, kEnd = 0x40, kChunked = 0x20, kShort = 0x10, kHasID = 0x08 };

static NSString *const kPrefixes[] = {
    @"", @"http://www.", @"https://www.", @"http://", @"https://", @"tel:", @"mailto:", @"ftp://anonymous:anonymous@", @"ftp://ftp.", @"ftps://", @"sftp://",
    @"smb://", @"nfs://", @"ftp://", @"dav://", @"news:", @"telnet://", @"imap:", @"rtsp://", @"urn:", @"pop:", @"sip:", @"sips:", @"tftp:", @"btspp://",
    @"btl2cap://", @"btgoep://", @"tcpobex://", @"irdaobex://", @"file://", @"urn:epc:id:", @"urn:epc:tag:", @"urn:epc:pat:", @"urn:epc:raw:", @"urn:epc:", @"urn:nfc:"};
@implementation NFCNDEFPayload {
 @package
  size_t _chunk;
}
- (instancetype)initWithFormat:(NFCTypeNameFormat)format type:(NSData *)type identifier:(NSData *)identifier payload:(NSData *)payload chunkSize:(size_t)chunk {
  if ((self = [super init])) {
    _typeNameFormat = format;
    _type = [type copy] ?: [NSData data];
    _identifier = [identifier copy] ?: [NSData data];
    _payload = [payload copy] ?: [NSData data];
    _chunk = chunk;
  }
  return self;
}
- (instancetype)initWithFormat:(NFCTypeNameFormat)format type:(NSData *)type identifier:(NSData *)identifier payload:(NSData *)payload {
  return [self initWithFormat:format type:type identifier:identifier payload:payload chunkSize:0];
}
static NFCNDEFPayload *known(char type, NSData *payload) {
  return [[NFCNDEFPayload alloc] initWithFormat:NFCTypeNameFormatNFCWellKnown type:[NSData dataWithBytes:&type length:1] identifier:nil payload:payload];
}
+ (instancetype)wellKnownTypeURIPayloadWithURL:(NSURL *)url { return [self wellKnownTypeURIPayloadWithString:url.absoluteString]; }
+ (instancetype)wellKnownTypeURIPayloadWithString:(NSString *)uri {
  if (!uri.length) return nil;
  uint8_t best = 0;
  for (uint8_t i = 1; i < sizeof kPrefixes / sizeof *kPrefixes; i++)
    if ([uri hasPrefix:kPrefixes[i]] && kPrefixes[i].length > kPrefixes[best].length) best = i;
  NSMutableData *d = [NSMutableData dataWithBytes:&best length:1];
  [d appendData:[[uri substringFromIndex:kPrefixes[best].length] dataUsingEncoding:NSUTF8StringEncoding]];
  return known('U', d);
}
+ (instancetype)wellKnownTypeTextPayloadWithString:(NSString *)text locale:(NSLocale *)locale {
  NSData *language = [locale.languageCode ?: @"en" dataUsingEncoding:NSASCIIStringEncoding];
  if (!text || language.length > 63) return nil;
  uint8_t status = (uint8_t)language.length;
  NSMutableData *d = [NSMutableData dataWithBytes:&status length:1];
  [d appendData:language];
  [d appendData:[text dataUsingEncoding:NSUTF8StringEncoding]];
  return known('T', d);
}
+ (instancetype)wellKnowTypeTextPayloadWithString:(NSString *)text locale:(NSLocale *)locale {
  return [self wellKnownTypeTextPayloadWithString:text locale:locale];
}
- (BOOL)_apxIs:(char)type { return _typeNameFormat == NFCTypeNameFormatNFCWellKnown && _type.length == 1 && *(char *)_type.bytes == type && _payload.length; }
- (NSURL *)wellKnownTypeURIPayload {
  if (![self _apxIs:'U']) return nil;
  uint8_t prefix = *(uint8_t *)_payload.bytes;
  NSString *rest = [[NSString alloc] initWithData:[_payload subdataWithRange:NSMakeRange(1, _payload.length - 1)] encoding:NSUTF8StringEncoding];
  if (!rest || prefix >= sizeof kPrefixes / sizeof *kPrefixes) return nil;
  return [NSURL URLWithString:[kPrefixes[prefix] stringByAppendingString:rest]];
}
- (NSString *)wellKnownTypeTextPayloadWithLocale:(NSLocale **)locale {
  if (![self _apxIs:'T']) return nil;
  uint8_t status = *(uint8_t *)_payload.bytes;
  NSUInteger n = status & 0x3F;
  if (1 + n > _payload.length) return nil;
  NSString *language = [[NSString alloc] initWithData:[_payload subdataWithRange:NSMakeRange(1, n)] encoding:NSASCIIStringEncoding];
  if (locale) *locale = language ? [NSLocale localeWithLocaleIdentifier:language] : nil;
  return [[NSString alloc] initWithData:[_payload subdataWithRange:NSMakeRange(1 + n, _payload.length - 1 - n)]
                               encoding:status & 0x80 ? NSUTF16BigEndianStringEncoding : NSUTF8StringEncoding];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeInt:_typeNameFormat forKey:@"format"];
  [coder encodeObject:_type forKey:@"type"];
  [coder encodeObject:_identifier forKey:@"identifier"];
  [coder encodeObject:_payload forKey:@"payload"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  return [self initWithFormat:(NFCTypeNameFormat)[coder decodeIntForKey:@"format"] type:[coder decodeObjectOfClass:[NSData class] forKey:@"type"]
                   identifier:[coder decodeObjectOfClass:[NSData class] forKey:@"identifier"] payload:[coder decodeObjectOfClass:[NSData class] forKey:@"payload"]];
}
@end

@implementation NFCNDEFMessage
- (instancetype)initWithNDEFRecords:(NSArray<NFCNDEFPayload *> *)records {
  if ((self = [super init])) _records = [records copy];
  return self;
}
static void put(NSMutableData *to, uint8_t flags, NSData *type, NSData *identifier, NSData *payload, NSRange part) {
  BOOL small = part.length < 256;
  uint8_t head[] = {(uint8_t)(flags | (small ? kShort : 0) | (identifier.length ? kHasID : 0)), (uint8_t)type.length};
  [to appendBytes:head length:2];
  uint32_t big = CFSwapInt32HostToBig((uint32_t)part.length);
  uint8_t one = (uint8_t)part.length, n = (uint8_t)identifier.length;
  [to appendBytes:small ? (void *)&one : &big length:small ? 1 : 4];
  if (n) [to appendBytes:&n length:1];
  [to appendData:type];
  [to appendData:identifier];
  [to appendData:[payload subdataWithRange:part]];
}
static NSData *shorter(NSData *d) { return d.length > 255 ? [d subdataWithRange:NSMakeRange(0, 255)] : d; }
- (NSData *)_apxData {
  NSMutableData *d = [NSMutableData data];
  NSData *none = [NSData data];
  NSUInteger last = _records.count - 1;
  if (!_records.count) put(d, kBegin | kEnd, none, none, none, NSMakeRange(0, 0));
  [_records enumerateObjectsUsingBlock:^(NFCNDEFPayload *r, NSUInteger i, BOOL *stop) {
    NSUInteger all = r.payload.length, chunk = r->_chunk && r->_chunk < all ? r->_chunk : all, at = 0;
    do {
      NSRange part = NSMakeRange(at, MIN(chunk, all - at));
      BOOL first = !at, end = NSMaxRange(part) == all;
      put(d, (uint8_t)((first && !i ? kBegin : 0) | (end && i == last ? kEnd : 0) | (end ? 0 : kChunked) | (first ? r.typeNameFormat & 7 : NFCTypeNameFormatUnchanged)),
          first ? shorter(r.type) : none, first ? shorter(r.identifier) : none, r.payload, part);
      at = NSMaxRange(part);
    } while (at < all);
  }];
  return d;
}
- (NSUInteger)length { return [self _apxData].length; }
+ (instancetype)ndefMessageWithData:(NSData *)data {
  const uint8_t *p = data.bytes, *end = p + data.length;
  NSMutableArray *records = [NSMutableArray array];
  NFCNDEFPayload *open = nil;  // that has chunks to come
  NSMutableData *body = nil;
  if (data.length > kMessageLongest) return nil;
  for (BOOL first = YES, last = NO; !last; first = NO) {
    if (end - p < 3 || records.count >= kRecordsMost) return nil;
    uint8_t flags = *p++;
    NSUInteger type = *p++, size = *p++, identifier = 0;
    last = (flags & kEnd) != 0;
    if (first != ((flags & kBegin) != 0)) return nil;
    if (!(flags & kShort)) {
      if (end - p < 3) return nil;
      size = size << 24 | (NSUInteger)p[0] << 16 | (NSUInteger)p[1] << 8 | p[2];
      p += 3;
    }
    if (flags & kHasID) {
      if (p >= end) return nil;
      identifier = *p++;
    }
    if ((NSUInteger)(end - p) < type + identifier + size) return nil;
    BOOL more = (flags & 7) == NFCTypeNameFormatUnchanged;
    if (more != (open != nil) || (more && (type || identifier))) return nil;
    if (!open) {
      open = [[NFCNDEFPayload alloc] initWithFormat:(NFCTypeNameFormat)(flags & 7) type:[NSData dataWithBytes:p length:type]
                                         identifier:[NSData dataWithBytes:p + type length:identifier] payload:nil];
      body = [NSMutableData data];
    }
    [body appendBytes:p + type + identifier length:size];
    p += type + identifier + size;
    if (flags & kChunked) {
      if (last) return nil;
      continue;
    }
    open.payload = body;
    [records addObject:open];
    open = nil;
  }
  return p == end ? [[self alloc] initWithNDEFRecords:records] : nil;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_records forKey:@"records"]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  return [self initWithNDEFRecords:[coder decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [NFCNDEFPayload class], nil] forKey:@"records"] ?: @[]];
}
@end

// ---- Commands ----
@implementation NFCISO7816APDU
- (instancetype)initWithInstructionClass:(uint8_t)cla instructionCode:(uint8_t)ins p1Parameter:(uint8_t)p1 p2Parameter:(uint8_t)p2 data:(NSData *)data
                  expectedResponseLength:(NSInteger)expected {
  if ((self = [super init])) {
    _instructionClass = cla;
    _instructionCode = ins;
    _p1Parameter = p1;
    _p2Parameter = p2;
    _data = data.length ? [data copy] : nil;
    _expectedResponseLength = expected;
  }
  return self;
}
// The seven forms of ISO 7816-4, 5.1: with and without data and an expected length, short and extended.
- (instancetype)initWithData:(NSData *)all {
  const uint8_t *b = all.bytes;
  NSUInteger n = all.length, lc = 0, at = 4;
  NSInteger le = -1;
  if (n < 4) return nil;
  if (n == 5) le = b[4] ?: 256;
  else if (n == 7 && !b[4]) le = (b[5] << 8 | b[6]) ?: 65536;
  else if (n > 5) {
    BOOL extended = !b[4];
    if (extended && n < 7) return nil;
    lc = extended ? (NSUInteger)(b[5] << 8 | b[6]) : b[4];
    at = extended ? 7 : 5;
    if (!lc || at + lc > n) return nil;
    NSUInteger left = n - at - lc;
    if (left && left != (extended ? 2u : 1u)) return nil;
    if (left) le = extended ? (b[n - 2] << 8 | b[n - 1]) ?: 65536 : b[n - 1] ?: 256;
  }
  return [self initWithInstructionClass:b[0] instructionCode:b[1] p1Parameter:b[2] p2Parameter:b[3] data:[all subdataWithRange:NSMakeRange(at, lc)]
                 expectedResponseLength:le];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation NFCTagCommandConfiguration
- (id)copyWithZone:(NSZone *)zone {
  NFCTagCommandConfiguration *c = [self.class new];
  c.maximumRetries = _maximumRetries;
  c.retryInterval = _retryInterval;
  return c;
}
@end
@implementation NFCISO15693CustomCommandConfiguration
- (instancetype)initWithManufacturerCode:(NSUInteger)maker customCommandCode:(NSUInteger)code requestParameters:(NSData *)parameters {
  return [self initWithManufacturerCode:maker customCommandCode:code requestParameters:parameters maximumRetries:0 retryInterval:0];
}
- (instancetype)initWithManufacturerCode:(NSUInteger)maker customCommandCode:(NSUInteger)code requestParameters:(NSData *)parameters
                          maximumRetries:(NSUInteger)retries retryInterval:(NSTimeInterval)interval {
  if ((self = [super init])) {
    _manufacturerCode = maker;
    _customCommandCode = code;
    _requestParameters = [parameters copy];
    self.maximumRetries = retries;
    self.retryInterval = interval;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  NFCISO15693CustomCommandConfiguration *c = [super copyWithZone:zone];
  c.manufacturerCode = _manufacturerCode;
  c.customCommandCode = _customCommandCode;
  c.requestParameters = _requestParameters;
  return c;
}
@end
@implementation NFCISO15693ReadMultipleBlocksConfiguration
- (instancetype)initWithRange:(NSRange)range chunkSize:(NSUInteger)size { return [self initWithRange:range chunkSize:size maximumRetries:0 retryInterval:0]; }
- (instancetype)initWithRange:(NSRange)range chunkSize:(NSUInteger)size maximumRetries:(NSUInteger)retries retryInterval:(NSTimeInterval)interval {
  if ((self = [super init])) {
    _range = range;
    _chunkSize = size;
    self.maximumRetries = retries;
    self.retryInterval = interval;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  NFCISO15693ReadMultipleBlocksConfiguration *c = [super copyWithZone:zone];
  c.range = _range;
  c.chunkSize = _chunkSize;
  return c;
}
@end
@implementation NFCVASCommandConfiguration
- (instancetype)initWithVASMode:(NFCVASMode)mode passTypeIdentifier:(NSString *)identifier url:(NSURL *)url {
  if ((self = [super init])) {
    _mode = mode;
    _passTypeIdentifier = identifier;
    _url = url;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return [[NFCVASCommandConfiguration alloc] initWithVASMode:_mode passTypeIdentifier:_passTypeIdentifier url:_url]; }
@end
@implementation NFCVASResponse
- (NSData *)vasData { return [NSData data]; }
- (NSData *)mobileToken { return [NSData data]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation NFCTagReaderSessionConfiguration
- (instancetype)initWithPollingOption:(NFCPollingOption)option iso7816SelectIdentifiers:(NSArray<NSString *> *)aids felicaSystemCodes:(NSArray<NSString *> *)codes {
  if ((self = [super init])) {
    _polling = option;
    _iso7816SelectIdentifiers = aids;
    _felicaSystemCodes = codes;
  }
  return self;
}
@end
