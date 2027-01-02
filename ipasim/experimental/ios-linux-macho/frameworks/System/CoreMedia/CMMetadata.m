// Metadata in tracks: identifiers, the registry of the kinds of values, and the descriptions of 'mebx' tracks, whose layout is the QuickTime File Format's.
#include "Buffer_Private.h"

// UNDOCUMENTED: the texts of all these keys and kinds, and of the names of a film's own metadata that the file format does not list.
const CFStringRef kCMFormatDescriptionExtensionKey_MetadataKeyTable = CFSTR("MetadataKeyTable"),
                  kCMMetadataFormatDescription_StructuralDependencyKey_DependencyIsInvalidFlag = CFSTR("DependencyIsInvalidFlag");
#define V(name, text) const CFStringRef name = CFSTR(text);
V(kCMMetadataKeySpace_QuickTimeUserData, "udta") V(kCMMetadataKeySpace_ISOUserData, "uiso") V(kCMMetadataKeySpace_QuickTimeMetadata, "mdta")
V(kCMMetadataKeySpace_iTunes, "itsk") V(kCMMetadataKeySpace_ID3, "org.id3") V(kCMMetadataKeySpace_Icy, "icy") V(kCMMetadataKeySpace_HLSDateRange, "lsdr")
#define KEY(name) const CFStringRef kCMMetadataFormatDescriptionKey_##name = CFSTR(#name);
KEY(Namespace) KEY(Value) KEY(LocalID) KEY(DataType) KEY(DataTypeNamespace) KEY(ConformingDataTypes) KEY(LanguageTag) KEY(StructuralDependency) KEY(SetupData) KEY(HumanReadableString)
#define SPEC(name) const CFStringRef kCMMetadataFormatDescriptionMetadataSpecificationKey_##name = CFSTR(#name);
SPEC(Identifier) SPEC(DataType) SPEC(ExtendedLanguageTag) SPEC(StructuralDependency) SPEC(SetupData) SPEC(HumanReadableString)
#define FILM(name, text) const CFStringRef kCMMetadataIdentifier_QuickTimeMetadata##name = CFSTR("mdta/com.apple.quicktime." text);
FILM(Location_ISO6709, "location.ISO6709") FILM(Direction_Facing, "direction.facing") FILM(PreferredAffineTransform, "preferred-affine-transform")
FILM(VideoOrientation, "video-orientation") FILM(LivePhotoStillImageTransform, "live-photo-still-image-transform")
FILM(LivePhotoStillImageTransformReferenceDimensions, "live-photo-still-image-transform-reference-dimensions") FILM(SegmentIdentifier, "segment-identifier")
FILM(SceneIlluminance, "scene-illuminance")

// Name, text, the number that the file format has for it (0: none), and what it is.
#define T "com.apple.metadata.datatype."
#define KINDS(X)                                                                                                                                      \
  X(RawData, "raw-data", 0, "Bytes") X(UTF8, "UTF-8", 1, "UTF-8 text") X(UTF16, "UTF-16", 2, "UTF-16 text") X(GIF, "GIF", 0, "GIF picture")           \
  X(JPEG, "JPEG", 13, "JPEG picture") X(PNG, "PNG", 14, "PNG picture") X(BMP, "BMP", 27, "BMP picture") X(Float32, "float32", 23, "Number, 32 bits")  \
  X(Float64, "float64", 24, "Number, 64 bits") X(SInt8, "int8", 65, "Whole number, 8 bits") X(SInt16, "int16", 66, "Whole number, 16 bits")           \
  X(SInt32, "int32", 67, "Whole number, 32 bits") X(SInt64, "int64", 74, "Whole number, 64 bits") X(UInt8, "uint8", 75, "Number from 0 on, 8 bits")   \
  X(UInt16, "uint16", 76, "Number from 0 on, 16 bits") X(UInt32, "uint32", 77, "Number from 0 on, 32 bits")                                           \
  X(UInt64, "uint64", 78, "Number from 0 on, 64 bits") X(PointF32, "point-float32", 70, "Point") X(DimensionsF32, "dimensions-float32", 71, "Size")   \
  X(RectF32, "rect-float32", 72, "Rectangle") X(AffineTransformF64, "affine-transform-float64", 79, "Affine transform")                               \
  X(PerspectiveTransformF64, "perspective-transform-float64", 0, "Perspective transform") X(PolygonF32, "polygon-float32", 0, "Polygon")              \
  X(PolylineF32, "polyline-float32", 0, "Line of several parts") X(JSON, "JSON", 0, "JSON") X(RasterRectangleValue, "raster-rectangle", 0, "Raster rectangle") \
  X(ExtendedRasterRectangleValue, "extended-raster-rectangle", 0, "Extended raster rectangle") X(ISOLatin1, "ISO-Latin-1", 0, "ISO Latin 1 text")     \
  X(MacRoman, "Mac-Roman", 0, "Mac Roman text")
#define X(name, text, number, what) const CFStringRef kCMMetadataBaseDataType_##name = CFSTR(T text);
KINDS(X)
#undef X
const CFStringRef kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709 = CFSTR("com.apple.quicktime.metadata.location.ISO6709"),
                  kCMMetadataDataType_QuickTimeMetadataDirection = CFSTR("com.apple.quicktime.metadata.direction");

// ---- Identifiers: the key space, a slash, and the key with what a URL cannot have as %xx ----
static NSString *const FRONT_COMMON = @"common", *const FRONT_ID3 = @"id3";
static BOOL four(NSString *space) { return [@[ ns(kCMMetadataKeySpace_QuickTimeUserData), ns(kCMMetadataKeySpace_ISOUserData), ns(kCMMetadataKeySpace_iTunes), ns(kCMMetadataKeySpace_ID3) ] containsObject:space]; }
static OSStatus keyBytes(id key, NSString *space, NSData **out) {
  NSData *d = nil;
  if ([key isKindOfClass:NSNumber.class]) {
    if (!four(space)) return kCMMetadataIdentifierError_BadKeyType;
    if ([key longLongValue] > UINT32_MAX || [key longLongValue] < INT32_MIN) return kCMMetadataIdentifierError_BadNumberKey;
    uint32_t n = CFSwapInt32HostToBig((uint32_t)[key longLongValue]);
    d = [NSData dataWithBytes:&n length:4];
  } else if ([key isKindOfClass:NSString.class]) {  // the sign © that such keys begin with is one byte
    d = [key dataUsingEncoding:four(space) ? NSISOLatin1StringEncoding : NSUTF8StringEncoding];
  } else if ([key isKindOfClass:NSData.class]) {
    d = key;
  } else {
    return kCMMetadataIdentifierError_BadKeyType;
  }
  if (!d.length) return kCMMetadataIdentifierError_BadKey;
  if (four(space) && d.length != 4) return kCMMetadataIdentifierError_BadKeyLength;
  *out = d;
  return 0;
}
static NSString *identifierOf(NSData *key, NSString *space) {
  NSMutableString *s = [NSMutableString stringWithFormat:@"%@/", [space isEqual:ns(kCMMetadataKeySpace_ID3)] ? FRONT_ID3 : [space isEqual:@"comn"] ? FRONT_COMMON : space];
  const uint8_t *p = key.bytes;
  for (NSUInteger i = 0; i < key.length; i++) {
    BOOL plain = p[i] < 128 && (isalnum(p[i]) || (p[i] && strchr("-._~", p[i])));
    [s appendFormat:plain ? @"%c" : @"%%%02X", p[i]];
  }
  return s;
}
static OSStatus apart(CFStringRef identifier, NSString **space, NSData **key) {
  if (!identifier) return kCMMetadataIdentifierError_RequiredParameterMissing;
  const char *s = [ns(identifier) UTF8String], *slash = s ? strchr(s, '/') : NULL;
  if (!slash || slash == s) return kCMMetadataIdentifierError_BadIdentifier;
  NSString *front = [ns(identifier) substringToIndex:[ns(identifier) rangeOfString:@"/"].location];
  *space = [front isEqual:FRONT_ID3] ? ns(kCMMetadataKeySpace_ID3) : [front isEqual:FRONT_COMMON] ? @"comn" : front;
  NSMutableData *d = [NSMutableData data];
  for (s = slash + 1; *s;) {
    unsigned v;
    if (*s == '%') {
      if (!isxdigit((uint8_t)s[1]) || !isxdigit((uint8_t)s[2]) || sscanf(s + 1, "%2x", &v) != 1) return kCMMetadataIdentifierError_BadIdentifier;
      s += 3;
    } else {
      v = (uint8_t)*s++;
    }
    uint8_t b = (uint8_t)v;
    [d appendBytes:&b length:1];
  }
  *key = d;
  return 0;
}
OSStatus CMMetadataCreateIdentifierForKeyAndKeySpace(CFAllocatorRef a, CFTypeRef key, CFStringRef space, CFStringRef *out) {
  if (!key || !space || !out) return kCMMetadataIdentifierError_RequiredParameterMissing;
  *out = NULL;
  if (![ns(space) isKindOfClass:NSString.class] || ![ns(space) length] || [ns(space) containsString:@"/"]) return kCMMetadataIdentifierError_BadKeySpace;
  NSData *d;
  OSStatus e = keyBytes(ns(key), ns(space), &d);
  if (!e) *out = (CFStringRef)CFBridgingRetain(identifierOf(d, ns(space)));
  return e;
}
OSStatus CMMetadataCreateKeyFromIdentifierAsCFData(CFAllocatorRef a, CFStringRef identifier, CFDataRef *out) {
  if (!out) return kCMMetadataIdentifierError_RequiredParameterMissing;
  *out = NULL;
  NSString *space;
  NSData *key = nil;
  OSStatus e = apart(identifier, &space, &key);
  if (!e && !key.length) e = kCMMetadataIdentifierError_NoKeyValueAvailable;
  if (!e) *out = (CFDataRef)CFBridgingRetain(key);
  return e;
}
OSStatus CMMetadataCreateKeyFromIdentifier(CFAllocatorRef a, CFStringRef identifier, CFTypeRef *out) {
  if (!out) return kCMMetadataIdentifierError_RequiredParameterMissing;
  *out = NULL;
  NSString *space;
  NSData *key = nil;
  OSStatus e = apart(identifier, &space, &key);
  if (e) return e;
  if (!key.length) return kCMMetadataIdentifierError_NoKeyValueAvailable;
  id k = key;
  if (four(space)) {
    if (key.length != 4) return kCMMetadataIdentifierError_BadKeyLength;
    uint32_t n;
    memcpy(&n, key.bytes, 4);
    k = @((int32_t)CFSwapInt32BigToHost(n));
  } else if ([space isEqual:ns(kCMMetadataKeySpace_QuickTimeMetadata)] || [space isEqual:ns(kCMMetadataKeySpace_Icy)]) {
    k = [[NSString alloc] initWithData:key encoding:NSUTF8StringEncoding];
    if (!k) return kCMMetadataIdentifierError_BadIdentifier;
  }
  *out = CFBridgingRetain(k);
  return 0;
}
OSStatus CMMetadataCreateKeySpaceFromIdentifier(CFAllocatorRef a, CFStringRef identifier, CFStringRef *out) {
  if (!out) return kCMMetadataIdentifierError_RequiredParameterMissing;
  *out = NULL;
  NSString *space;
  NSData *key;
  OSStatus e = apart(identifier, &space, &key);
  if (!e) *out = (CFStringRef)CFBridgingRetain(space);
  return e;
}

// ---- Kinds of values ----
static NSArray *gBase;
static NSDictionary<NSString *, NSNumber *> *gNumbers;
static NSMutableDictionary<NSString *, NSArray *> *gKinds;  // what it is, and what it conforms to; guarded by itself
static NSMutableDictionary *kinds(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableArray *base = [NSMutableArray array];
    NSMutableDictionary *numbers = [NSMutableDictionary dictionary];
    gKinds = [NSMutableDictionary dictionary];
#define X(name, text, number, what)       \
  [base addObject:@T text];               \
  if (number) numbers[@T text] = @number; \
  gKinds[@T text] = @[ @what, @[] ];
    KINDS(X)
#undef X
    NSArray *text = @[ ns(kCMMetadataBaseDataType_UTF8) ];
    gKinds[ns(kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709)] = @[ @"Place as ISO 6709 has it", text ];
    gKinds[ns(kCMMetadataDataType_QuickTimeMetadataDirection)] = @[ @"Degrees from magnetic north", text ];
    gBase = base;
    gNumbers = numbers;
  });
  return gKinds;
}
static NSArray *kind(CFStringRef type) {
  NSMutableDictionary *all = kinds();
  @synchronized(all) { return type ? all[ns(type)] : nil; }
}
// Every kind only conforms to ones that were there before it, so there are no circles.
static void collect(NSString *type, NSMutableSet *seen) {
  if (!type || [seen containsObject:type]) return;
  [seen addObject:type];
  for (NSString *more in kind((__bridge CFStringRef)type)[1]) collect(more, seen);
}
static NSSet *all(CFStringRef type) {
  NSMutableSet *s = [NSMutableSet set];
  if (kind(type)) collect(ns(type), s);
  return s;
}
static NSArray *basesOf(NSSet *types) {
  kinds();
  NSMutableArray *found = [NSMutableArray array];
  for (NSString *b in gBase) if ([types containsObject:b]) [found addObject:b];
  return found;
}
OSStatus CMMetadataDataTypeRegistryRegisterDataType(CFStringRef type, CFStringRef what, CFArrayRef conforming) {
  enum { MOST_LEVELS = 32 };  // UNDOCUMENTED: how long a chain may be
  if (!type || !what || !conforming) return kCMMetadataDataTypeRegistryError_RequiredParameterMissing;
  if (![ns(type) length] || ![ns(type) dataUsingEncoding:NSASCIIStringEncoding]) return kCMMetadataDataTypeRegistryError_BadDataTypeIdentifier;
  NSMutableDictionary *kinds_ = kinds();
  @synchronized(kinds_) {
    NSArray *there = kind(type), *to = [ns(conforming) copy];
    if (there) return [[NSSet setWithArray:there[1]] isEqual:[NSSet setWithArray:to]] ? 0 : kCMMetadataDataTypeRegistryError_DataTypeAlreadyRegistered;
    NSMutableSet *seen = [NSMutableSet set];
    for (NSString *one in to) {
      if (![one isKindOfClass:NSString.class]) return kCMMetadataDataTypeRegistryError_BadDataTypeIdentifier;
      collect(one, seen);
    }
    NSUInteger n = basesOf(seen).count;
    if (!n || seen.count > MOST_LEVELS) return kCMMetadataDataTypeRegistryError_RequiresConformingBaseType;
    if (n > 1) return kCMMetadataDataTypeRegistryError_MultipleConformingBaseTypes;
    kinds_[[ns(type) copy]] = @[ [ns(what) copy], to ];
  }
  return 0;
}
Boolean CMMetadataDataTypeRegistryDataTypeIsRegistered(CFStringRef type) { return kind(type) != nil; }
CFStringRef CMMetadataDataTypeRegistryGetDataTypeDescription(CFStringRef type) { return (__bridge CFStringRef)kind(type)[0]; }  // the registry keeps them for good
CFArrayRef CMMetadataDataTypeRegistryGetConformingDataTypes(CFStringRef type) { return (__bridge CFArrayRef)kind(type)[1]; }
Boolean CMMetadataDataTypeRegistryDataTypeConformsToDataType(CFStringRef type, CFStringRef to) {
  return type && to && ([ns(type) isEqual:ns(to)] || [all(type) containsObject:ns(to)]);
}
CFArrayRef CMMetadataDataTypeRegistryGetBaseDataTypes(void) {
  kinds();
  return (__bridge CFArrayRef)gBase;
}
Boolean CMMetadataDataTypeRegistryDataTypeIsBaseDataType(CFStringRef type) { return type && [ns(CMMetadataDataTypeRegistryGetBaseDataTypes()) containsObject:ns(type)]; }
CFStringRef CMMetadataDataTypeRegistryGetBaseDataTypeForConformingDataType(CFStringRef type) { return (__bridge CFStringRef)basesOf(all(type)).firstObject; }

// ---- Descriptions ----
enum { MOST_KEYS = 4096 };
static NSArray<NSDictionary *> *tableOf(CMFormatDescriptionRef f) {
  id t = f && CMFormatDescriptionGetMediaType(f) == kCMMediaType_Metadata ? ns(CMFormatDescriptionGetExtension(f, kCMFormatDescriptionExtensionKey_MetadataKeyTable)) : nil;
  return [t isKindOfClass:NSArray.class] ? t : nil;
}
#define K(name) (__bridge NSString *)kCMMetadataFormatDescriptionKey_##name
static OSStatus describe(CMMetadataFormatType type, NSArray *table, CMFormatDescriptionRef *out) {
  if (table.count > MOST_KEYS) return kCMFormatDescriptionError_InvalidParameter;
  return CMFormatDescriptionCreate(NULL, kCMMediaType_Metadata, type, table ? (__bridge CFDictionaryRef) @{ns(kCMFormatDescriptionExtensionKey_MetadataKeyTable) : table} : NULL, out);
}
// The entries behind those of `before`, whose numbers stay. One that is there already does not come again.
static OSStatus add(NSArray<NSDictionary *> *before, NSArray<NSDictionary *> *fresh, NSArray **out) {
  NSMutableArray *all = [before mutableCopy] ?: [NSMutableArray array];
  NSMutableSet *used = [NSMutableSet set], *there = [NSMutableSet set];
  NSDictionary *(^plain)(NSDictionary *) = ^(NSDictionary *d) {
    NSMutableDictionary *m = [d mutableCopy];
    [m removeObjectForKey:K(LocalID)];
    return [m copy];
  };
  uint32_t last = 0;
  for (NSDictionary *d in all) {
    [used addObject:d[K(LocalID)] ?: @0];
    [there addObject:plain(d)];
  }
  for (NSDictionary *d in fresh) {
    if (all.count >= MOST_KEYS) return kCMFormatDescriptionError_InvalidParameter;
    if ([there containsObject:plain(d)]) continue;
    [there addObject:plain(d)];
    NSMutableDictionary *m = [d mutableCopy];
    NSNumber *own = d[K(LocalID)];
    if (!own || [used containsObject:own]) {
      do last++;
      while ([used containsObject:@(last)]);
      own = @(last);
    }
    m[K(LocalID)] = own;
    [used addObject:own];
    [all addObject:[m copy]];
  }
  *out = all;
  return 0;
}
static uint32_t spaceNumber(NSString *space) {  // of a file: the text's own four letters
  if ([space isEqual:ns(kCMMetadataKeySpace_ID3)]) return 'id3 ';
  if ([space isEqual:ns(kCMMetadataKeySpace_Icy)]) return 'icy ';
  NSData *d = [space dataUsingEncoding:NSASCIIStringEncoding];
  uint32_t n = 0;
  if (d.length == 4) memcpy(&n, d.bytes, 4);
  return CFSwapInt32BigToHost(n);
}
static NSString *spaceText(uint32_t n) {
  if (n == 'id3 ') return ns(kCMMetadataKeySpace_ID3);
  if (n == 'icy ') return ns(kCMMetadataKeySpace_Icy);
  uint32_t big = CFSwapInt32HostToBig(n);
  return [[NSString alloc] initWithBytes:&big length:4 encoding:NSISOLatin1StringEncoding];
}
static OSStatus entries(CFArrayRef specifications, NSArray **out) {
  NSMutableArray *all = [NSMutableArray array];
#define S(name) one[(__bridge NSString *)kCMMetadataFormatDescriptionMetadataSpecificationKey_##name]
  for (NSDictionary *one in ns(specifications)) {
    if (![one isKindOfClass:NSDictionary.class]) return kCMFormatDescriptionError_InvalidParameter;
    NSString *identifier = S(Identifier), *type = S(DataType), *space, *tag = S(ExtendedLanguageTag);
    NSData *key;
    if (![identifier isKindOfClass:NSString.class] || ![type isKindOfClass:NSString.class] || !type.length) return kCMFormatDescriptionError_InvalidParameter;
    OSStatus e = apart((__bridge CFStringRef)identifier, &space, &key);
    if (e) return e;
    if (!spaceNumber(space)) return kCMMetadataIdentifierError_BadKeySpace;
    if (!key.length) return kCMMetadataIdentifierError_BadKey;
    NSNumber *number = (kinds(), gNumbers[type]);
    uint32_t big = CFSwapInt32HostToBig(number.unsignedIntValue);
    NSMutableDictionary *m = [@{K(Namespace) : @(spaceNumber(space)), K(Value) : key, K(DataTypeNamespace) : number ? @0 : @1,
                                K(DataType) : number ? [NSData dataWithBytes:&big length:4] : [type dataUsingEncoding:NSUTF8StringEncoding]} mutableCopy];
    if ([tag isKindOfClass:NSString.class] && tag.length) m[K(LanguageTag)] = tag;
    if (S(SetupData)) m[K(SetupData)] = S(SetupData);
    if (S(StructuralDependency)) m[K(StructuralDependency)] = S(StructuralDependency);
    if (S(HumanReadableString)) m[K(HumanReadableString)] = S(HumanReadableString);
    NSArray *to = kind((__bridge CFStringRef)type)[1];
    if (to.count) m[K(ConformingDataTypes)] = to;
    [all addObject:m];
  }
  *out = all;
  return 0;
}
OSStatus CMMetadataFormatDescriptionCreateWithKeys(CFAllocatorRef a, CMMetadataFormatType type, CFArrayRef keys, CMFormatDescriptionRef *out) {
  if (!out) return kCMFormatDescriptionError_InvalidParameter;
  *out = NULL;
  if (!keys) return describe(type, nil, out);
  for (NSDictionary *d in ns(keys))
    if (![d isKindOfClass:NSDictionary.class] || ![d[K(Namespace)] isKindOfClass:NSNumber.class] || ![d[K(Value)] isKindOfClass:NSData.class] ||
        (d[K(LocalID)] && ([d[K(LocalID)] unsignedIntValue] == 0 || [d[K(LocalID)] unsignedIntValue] == UINT32_MAX)))
      return kCMFormatDescriptionError_InvalidParameter;
  NSArray *table;
  return add(nil, ns(keys), &table) ?: describe(type, table, out);
}
OSStatus CMMetadataFormatDescriptionCreateWithMetadataSpecifications(CFAllocatorRef a, CMMetadataFormatType type, CFArrayRef specifications, CMFormatDescriptionRef *out) {
  if (!out || !specifications) return kCMFormatDescriptionError_InvalidParameter;
  *out = NULL;
  NSArray *fresh, *table;
  return entries(specifications, &fresh) ?: add(nil, fresh, &table) ?: describe(type, table, out);
}
OSStatus CMMetadataFormatDescriptionCreateWithMetadataFormatDescriptionAndMetadataSpecifications(CFAllocatorRef a, CMFormatDescriptionRef from, CFArrayRef specifications,
                                                                                                 CMFormatDescriptionRef *out) {
  if (!out || !specifications || !from || CMFormatDescriptionGetMediaType(from) != kCMMediaType_Metadata) return kCMFormatDescriptionError_InvalidParameter;
  *out = NULL;
  NSArray *fresh, *table;
  return entries(specifications, &fresh) ?: add(tableOf(from), fresh, &table) ?: describe(CMFormatDescriptionGetMediaSubType(from), table, out);
}
OSStatus CMMetadataFormatDescriptionCreateByMergingMetadataFormatDescriptions(CFAllocatorRef a, CMFormatDescriptionRef one, CMFormatDescriptionRef other, CMFormatDescriptionRef *out) {
  if (!out || !one || !other || CMFormatDescriptionGetMediaType(one) != kCMMediaType_Metadata || CMFormatDescriptionGetMediaType(other) != kCMMediaType_Metadata ||
      CMFormatDescriptionGetMediaSubType(one) != CMFormatDescriptionGetMediaSubType(other))
    return kCMFormatDescriptionError_InvalidParameter;
  *out = NULL;
  NSArray *table;
  return add(tableOf(one), tableOf(other), &table) ?: describe(CMFormatDescriptionGetMediaSubType(one), table, out);
}
CFDictionaryRef CMMetadataFormatDescriptionGetKeyWithLocalID(CMFormatDescriptionRef f, OSType number) {
  for (NSDictionary *d in tableOf(f)) if ([d[K(LocalID)] unsignedIntValue] == number) return (__bridge CFDictionaryRef)d;
  return NULL;
}
CFArrayRef CMMetadataFormatDescriptionGetIdentifiers(CMFormatDescriptionRef f) {
  NSArray *table = tableOf(f);
  if (!table) return NULL;
  NSMutableArray *all = [NSMutableArray array];
  for (NSDictionary *d in table) {
    NSString *s = identifierOf(d[K(Value)], spaceText([d[K(Namespace)] unsignedIntValue]));
    if (![all containsObject:s]) [all addObject:s];
  }
  return (CFArrayRef)CFAutorelease(CFBridgingRetain(all));
}
// For AVFoundation: the identifier and the kind of the values of an entry.
void ApxMetadataKeyOf(NSDictionary *entry, NSString **identifier, NSString **type) {
  *identifier = identifierOf(entry[K(Value)], spaceText([entry[K(Namespace)] unsignedIntValue]));
  NSData *d = entry[K(DataType)];
  *type = ns(kCMMetadataBaseDataType_RawData);
  if ([entry[K(DataTypeNamespace)] unsignedIntValue] == 1) {
    *type = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: *type;
  } else if (d.length == 4) {
    uint32_t n;
    memcpy(&n, d.bytes, 4);
    n = CFSwapInt32BigToHost(n);
    kinds();
    for (NSString *name in gNumbers) if (gNumbers[name].unsignedIntValue == n) *type = name;
  }
}

// ---- As in a file: [size]'mebx'[6 bytes 0][data reference], 'keys' { [size][number of the key] { 'keyd', 'dtyp', 'loca' } ... } ----
static uint32_t be32(const uint8_t *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }
static const uint8_t *box(const uint8_t **p, const uint8_t *end, uint32_t *type, size_t *n) {  // the next one's inside
  if (end - *p < 8) return NULL;
  uint32_t size = be32(*p);
  if (size < 8 || size > (size_t)(end - *p)) return NULL;
  const uint8_t *in = *p + 8;
  *type = be32(*p + 4), *n = size - 8, *p += size;
  return in;
}
OSStatus CMMetadataFormatDescriptionCreateFromBigEndianMetadataDescriptionData(CFAllocatorRef a, const uint8_t *data, size_t size, CMMetadataDescriptionFlavor flavor, CMFormatDescriptionRef *out) {
  if (!data || !out) return kCMFormatDescriptionError_InvalidParameter;
  *out = NULL;
  uint32_t codec, type;
  size_t n, m;
  const uint8_t *p = data, *in = box(&p, data + size, &codec, &n), *end = in + n, *b;
  if (!in || n < 8) return kCMFormatDescriptionError_InvalidParameter;
  if (codec != kCMMetadataFormatType_Boxed) return describe(codec, nil, out);
  NSMutableArray *all = [NSMutableArray array];
  for (in += 8; (b = box(&in, end, &type, &n));) {
    if (type != 'keys') continue;
    const uint8_t *keysEnd = b + n, *key;
    while (all.count < MOST_KEYS && (key = box(&b, keysEnd, &type, &n))) {
      if (!type || type == UINT32_MAX) continue;  // no number of a key
      NSMutableDictionary *d = [@{K(LocalID) : @(type)} mutableCopy];
      const uint8_t *keyEnd = key + n, *part;
      while ((part = box(&key, keyEnd, &type, &m))) {
        if (type == 'keyd' && m > 4) d[K(Namespace)] = @(be32(part)), d[K(Value)] = [NSData dataWithBytes:part + 4 length:m - 4];
        if (type == 'dtyp' && m > 4) d[K(DataTypeNamespace)] = @(be32(part)), d[K(DataType)] = [NSData dataWithBytes:part + 4 length:m - 4];
        if (type == 'loca' && m) {
          NSString *tag = [[NSString alloc] initWithBytes:part length:strnlen((const char *)part, m) encoding:NSUTF8StringEncoding];
          if (tag.length) d[K(LanguageTag)] = tag;
        }
      }
      if (d[K(Value)]) [all addObject:[d copy]];
    }
  }
  return describe(codec, all, out);
}
OSStatus CMMetadataFormatDescriptionCreateFromBigEndianMetadataDescriptionBlockBuffer(CFAllocatorRef a, CMBlockBufferRef block, CMMetadataDescriptionFlavor flavor, CMFormatDescriptionRef *out) {
  if (!block || !out) return kCMFormatDescriptionError_InvalidParameter;
  NSMutableData *d = [NSMutableData dataWithLength:CMBlockBufferGetDataLength(block)];
  OSStatus e = CMBlockBufferCopyDataBytes(block, 0, d.length, d.mutableBytes);
  return e ?: CMMetadataFormatDescriptionCreateFromBigEndianMetadataDescriptionData(a, d.bytes, d.length, flavor, out);
}
static void word(NSMutableData *d, uint32_t v) {
  v = CFSwapInt32HostToBig(v);
  [d appendBytes:&v length:4];
}
static void put(NSMutableData *d, uint32_t type, NSData *in) {
  word(d, (uint32_t)in.length + 8);
  word(d, type);
  [d appendData:in];
}
NSData *ApxMetadataEntry(CMFormatDescriptionRef f, uint16_t reference) {  // for AVFoundation's files too
  NSMutableData *keys = [NSMutableData data], *in = [NSMutableData dataWithLength:6], *out = [NSMutableData data];
  for (NSDictionary *one in tableOf(f)) {
    NSMutableData *parts = [NSMutableData data], *d = [NSMutableData data];
    word(d, [one[K(Namespace)] unsignedIntValue]);
    [d appendData:one[K(Value)]];
    put(parts, 'keyd', d);
    if ([one[K(DataType)] isKindOfClass:NSData.class]) {
      d = [NSMutableData data];
      word(d, [one[K(DataTypeNamespace)] unsignedIntValue]);
      [d appendData:one[K(DataType)]];
      put(parts, 'dtyp', d);
    }
    if (one[K(LanguageTag)]) {
      d = [[one[K(LanguageTag)] dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
      [d increaseLengthBy:1];
      put(parts, 'loca', d);
    }
    put(keys, [one[K(LocalID)] unsignedIntValue], parts);
  }
  reference = CFSwapInt16HostToBig(reference);
  [in appendBytes:&reference length:2];
  if (CMFormatDescriptionGetMediaSubType(f) == kCMMetadataFormatType_Boxed) put(in, 'keys', keys);
  put(out, CMFormatDescriptionGetMediaSubType(f), in);
  return out;
}
OSStatus CMMetadataFormatDescriptionCopyAsBigEndianMetadataDescriptionBlockBuffer(CFAllocatorRef a, CMFormatDescriptionRef f, CMMetadataDescriptionFlavor flavor, CMBlockBufferRef *out) {
  if (!f || !out || CMFormatDescriptionGetMediaType(f) != kCMMediaType_Metadata) return kCMFormatDescriptionError_InvalidParameter;
  *out = NULL;
  NSData *d = ApxMetadataEntry(f, 0xffff);
  CMBlockBufferRef b = NULL;
  OSStatus e = CMBlockBufferCreateWithMemoryBlock(NULL, NULL, d.length, NULL, NULL, 0, d.length, kCMBlockBufferAssureMemoryNowFlag, &b);
  if (!e) e = CMBlockBufferReplaceDataBytes(d.bytes, b, 0, d.length);
  if (!e) *out = b;
  else if (b) CFRelease(b);
  return e;
}
