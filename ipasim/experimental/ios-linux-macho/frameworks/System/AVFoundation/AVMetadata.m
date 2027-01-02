// What is known of a film or a sound, as items with a name in the space of its format and, for the usual ones, a common name.
#import "AVPlayer_Private.h"

#define K(name) AVMetadataExtraAttributeKey const name = @ #name;

// UNDOCUMENTED: which names are common ones. These are the obvious pairs.
static NSDictionary *commonNames(void) {
  static NSDictionary *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSString *q = @"com.apple.quicktime.";
    NSMutableDictionary *d = [@{
      AVMetadataKeySpaceiTunes : @{
        @"©nam" : AVMetadataCommonKeyTitle, @"©ART" : AVMetadataCommonKeyArtist, @"©alb" : AVMetadataCommonKeyAlbumName, @"©wrt" : AVMetadataCommonKeyCreator,
        @"©day" : AVMetadataCommonKeyCreationDate, @"©gen" : AVMetadataCommonKeyType, @"cprt" : AVMetadataCommonKeyCopyrights, @"covr" : AVMetadataCommonKeyArtwork,
        @"©too" : AVMetadataCommonKeySoftware, @"desc" : AVMetadataCommonKeyDescription, @"©pub" : AVMetadataCommonKeyPublisher
      },
      AVMetadataKeySpaceID3 : @{
        @"TIT2" : AVMetadataCommonKeyTitle, @"TPE1" : AVMetadataCommonKeyArtist, @"TALB" : AVMetadataCommonKeyAlbumName, @"TCOM" : AVMetadataCommonKeyCreator,
        @"TCON" : AVMetadataCommonKeyType, @"TCOP" : AVMetadataCommonKeyCopyrights, @"TPUB" : AVMetadataCommonKeyPublisher, @"APIC" : AVMetadataCommonKeyArtwork,
        @"TDRC" : AVMetadataCommonKeyCreationDate, @"TYER" : AVMetadataCommonKeyCreationDate, @"TLAN" : AVMetadataCommonKeyLanguage
      },
      AVMetadataKeySpaceAudioFile : @{
        @"TITLE" : AVMetadataCommonKeyTitle, @"ARTIST" : AVMetadataCommonKeyArtist, @"ALBUM" : AVMetadataCommonKeyAlbumName, @"COMPOSER" : AVMetadataCommonKeyCreator,
        @"DATE" : AVMetadataCommonKeyCreationDate, @"GENRE" : AVMetadataCommonKeyType, @"COPYRIGHT" : AVMetadataCommonKeyCopyrights,
        @"DESCRIPTION" : AVMetadataCommonKeyDescription, @"APIC" : AVMetadataCommonKeyArtwork
      }
    } mutableCopy];
    NSDictionary *names = @{
      @"title" : AVMetadataCommonKeyTitle, @"artist" : AVMetadataCommonKeyArtist, @"album" : AVMetadataCommonKeyAlbumName, @"author" : AVMetadataCommonKeyAuthor,
      @"creationdate" : AVMetadataCommonKeyCreationDate, @"make" : AVMetadataCommonKeyMake, @"model" : AVMetadataCommonKeyModel,
      @"software" : AVMetadataCommonKeySoftware, @"copyright" : AVMetadataCommonKeyCopyrights, @"description" : AVMetadataCommonKeyDescription,
      @"location.ISO6709" : AVMetadataCommonKeyLocation, @"artwork" : AVMetadataCommonKeyArtwork, @"publisher" : AVMetadataCommonKeyPublisher
    };
    NSMutableDictionary *full = [NSMutableDictionary dictionary];
    [names enumerateKeysAndObjectsUsingBlock:^(id k, id v, BOOL *stop) { full[[q stringByAppendingString:k]] = v; }];
    d[AVMetadataKeySpaceQuickTimeMetadata] = full;
    all = d;
  });
  return all;
}
static AVMetadataKey commonOf(id key, AVMetadataKeySpace space) {
  if ([space isEqual:AVMetadataKeySpaceCommon]) return key;
  return key && space ? commonNames()[space][key] : nil;
}

// ---- Items ----
static AVMetadataIdentifier identifierOf(id key, AVMetadataKeySpace space) {
  if (![key isKindOfClass:NSString.class] || !space) return nil;
  // "comn" and "org.id3" are "common" and "id3" in front of the slash. Keys are escaped byte by byte; © is 0xa9 there.
  NSString *front = [space isEqual:AVMetadataKeySpaceCommon] ? @"common" : [space isEqual:AVMetadataKeySpaceID3] ? @"id3" : space;
  NSMutableString *out = [NSMutableString stringWithFormat:@"%@/", front];
  NSData *bytes = [key dataUsingEncoding:NSISOLatin1StringEncoding] ?: [key dataUsingEncoding:NSUTF8StringEncoding];
  const uint8_t *p = bytes.bytes;
  for (NSUInteger i = 0; i < bytes.length; i++) {
    BOOL plain = isalnum(p[i]) || (p[i] && strchr("-._~", p[i]));
    [out appendFormat:p[i] < 128 && plain ? @"%c" : @"%%%02X", p[i]];
  }
  return out;
}
static NSString *spaceOf(AVMetadataIdentifier identifier) {
  NSRange slash = [identifier rangeOfString:@"/"];
  if (!identifier || slash.location == NSNotFound) return nil;
  NSString *front = [identifier substringToIndex:slash.location];
  return [front isEqual:@"common"] ? AVMetadataKeySpaceCommon : [front isEqual:@"id3"] ? AVMetadataKeySpaceID3 : front;
}
static NSString *keyOf(AVMetadataIdentifier identifier) {
  NSRange slash = [identifier rangeOfString:@"/"];
  if (!identifier || slash.location == NSNotFound) return nil;  // an item need not have one yet
  const char *s = [identifier substringFromIndex:slash.location + 1].UTF8String;
  if (!s) return nil;  // half a character has no bytes
  NSMutableData *bytes = [NSMutableData data];
  while (*s) {
    unsigned v;
    if (*s == '%' && isxdigit((uint8_t)s[1]) && isxdigit((uint8_t)s[2]) && sscanf(s + 1, "%2x", &v) == 1) s += 3;
    else v = (uint8_t)*s++;
    uint8_t b = (uint8_t)v;
    [bytes appendBytes:&b length:1];
  }
  return [[NSString alloc] initWithData:bytes encoding:NSISOLatin1StringEncoding];
}

@interface AVMetadataItem () {
 @package
  NSString *_identifier, *_extendedLanguageTag, *_dataType, *_keySpace;
  id _value, _key;
  NSLocale *_locale;
  NSDictionary *_extraAttributes;
  NSDate *_startDate;
  CMTime _time, _duration;
}
@end
@implementation AVMetadataItem
- (instancetype)init {
  if ((self = [super init])) _time = _duration = kCMTimeInvalid;
  return self;
}
- (id)_apxCopyAs:(Class)kind {
  AVMetadataItem *o = [kind new];
  o->_identifier = _identifier;
  o->_extendedLanguageTag = _extendedLanguageTag;
  o->_dataType = _dataType;
  o->_keySpace = _keySpace;
  o->_value = _value;
  o->_key = _key;
  o->_locale = _locale;
  o->_extraAttributes = _extraAttributes;
  o->_startDate = _startDate;
  o->_time = _time;
  o->_duration = _duration;
  return o;
}
- (id)copyWithZone:(NSZone *)zone { return self.class == AVMetadataItem.class ? self : [self _apxCopyAs:AVMetadataItem.class]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [self _apxCopyAs:AVMutableMetadataItem.class]; }
- (AVKeyValueStatus)statusOfValueForKey:(NSString *)key error:(NSError **)error {
  if (error) *error = nil;
  return AVKeyValueStatusLoaded;
}
- (void)loadValuesAsynchronouslyForKeys:(NSArray *)keys completionHandler:(void (^)(void))handler {
  if (handler) dispatch_async(dispatch_get_global_queue(0, 0), handler);
}
- (AVMetadataIdentifier)identifier { return _identifier ?: identifierOf(_key, _keySpace); }
- (NSString *)extendedLanguageTag { return _extendedLanguageTag; }
- (NSLocale *)locale { return _locale; }
- (CMTime)time { return _time; }
- (CMTime)duration { return _duration; }
- (NSString *)dataType { return _dataType; }
- (id)value { return _value; }
- (NSDictionary *)extraAttributes { return _extraAttributes; }
- (NSDate *)startDate { return _startDate; }
- (id)key { return _key ?: keyOf(_identifier); }
- (AVMetadataKeySpace)keySpace { return _keySpace ?: spaceOf(_identifier); }
- (AVMetadataKey)commonKey { return commonOf(self.key, self.keySpace); }
- (NSString *)stringValue {
  if ([_value isKindOfClass:NSString.class]) return _value;
  return [_value isKindOfClass:NSNumber.class] ? [_value stringValue] : nil;
}
- (NSNumber *)numberValue {
  if ([_value isKindOfClass:NSNumber.class]) return _value;
  double d;
  NSScanner *scan = [_value isKindOfClass:NSString.class] ? [NSScanner scannerWithString:_value] : nil;
  return [scan scanDouble:&d] && scan.isAtEnd ? @(d) : nil;
}
- (NSDate *)dateValue {
  if ([_value isKindOfClass:NSDate.class]) return _value;
  if (![_value isKindOfClass:NSString.class]) return nil;
  NSDateFormatter *f = [NSDateFormatter new];
  f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
  for (NSString *format in @[ @"yyyy-MM-dd'T'HH:mm:ssZZZZZ", @"yyyy-MM-dd'T'HH:mm:ssZ", @"yyyy-MM-dd'T'HH:mm:ss", @"yyyy-MM-dd", @"yyyy" ]) {
    f.dateFormat = format;
    NSDate *d = [f dateFromString:_value];
    if (d) return d;
  }
  return nil;
}
- (NSData *)dataValue {
  if ([_value isKindOfClass:NSData.class]) return _value;
  return [_value isKindOfClass:NSString.class] ? [_value dataUsingEncoding:NSUTF8StringEncoding] : nil;
}
- (NSString *)description {
  return [NSString stringWithFormat:@"<%@: %p, identifier=%@, dataType=%@, value=%@>", self.class, self, self.identifier, _dataType,
                                    [_value isKindOfClass:NSData.class] ? [NSString stringWithFormat:@"%lu bytes", (unsigned long)[_value length]] : _value];
}
+ (AVMetadataIdentifier)identifierForKey:(id)key keySpace:(AVMetadataKeySpace)space { return identifierOf(key, space); }
+ (AVMetadataKeySpace)keySpaceForIdentifier:(AVMetadataIdentifier)identifier { return spaceOf(identifier); }
+ (id)keyForIdentifier:(AVMetadataIdentifier)identifier { return keyOf(identifier); }
static NSArray *filter(NSArray *items, BOOL (^fits)(AVMetadataItem *)) {
  return [items objectsAtIndexes:[items indexesOfObjectsPassingTest:^BOOL(id i, NSUInteger n, BOOL *stop) { return fits(i); }]];
}
+ (NSArray *)metadataItemsFromArray:(NSArray *)items filteredByIdentifier:(AVMetadataIdentifier)identifier {
  // One of the common names finds what has it as its common name.
  NSString *common = [spaceOf(identifier) isEqual:AVMetadataKeySpaceCommon] ? keyOf(identifier) : nil;
  return filter(items, ^(AVMetadataItem *i) { return (BOOL)([i.identifier isEqual:identifier] || (common && [i.commonKey isEqual:common])); });
}
+ (NSArray *)metadataItemsFromArray:(NSArray *)items withKey:(id)key keySpace:(AVMetadataKeySpace)space {
  BOOL common = [space isEqual:AVMetadataKeySpaceCommon];
  return filter(items, ^(AVMetadataItem *i) {
    if (common) return (BOOL)(key ? [i.commonKey isEqual:key] : i.commonKey != nil);
    return (BOOL)((!space || [i.keySpace isEqual:space]) && (!key || [(id)i.key isEqual:key]));
  });
}
+ (NSArray *)metadataItemsFromArray:(NSArray *)items filteredAndSortedAccordingToPreferredLanguages:(NSArray *)languages {
  NSMutableArray *out = [NSMutableArray array];
  for (NSString *language in languages)
    for (AVMetadataItem *i in items)
      if (i.extendedLanguageTag && [NSBundle preferredLocalizationsFromArray:@[ i.extendedLanguageTag, @"zxx" ] forPreferences:@[ language ]].firstObject == i.extendedLanguageTag &&
          ![out containsObject:i])
        [out addObject:i];
  return out.count ? out : items;
}
@end
@implementation AVMutableMetadataItem
@dynamic identifier, extendedLanguageTag, locale, time, duration, dataType, value, extraAttributes, startDate, key, keySpace;
+ (AVMutableMetadataItem *)metadataItem { return [self new]; }
- (void)setIdentifier:(AVMetadataIdentifier)v {
  _identifier = [v copy];
  _key = _keySpace = nil;
}
- (void)setExtendedLanguageTag:(NSString *)v { _extendedLanguageTag = [v copy]; }
- (void)setLocale:(NSLocale *)v { _locale = [v copy]; }
- (void)setTime:(CMTime)v { _time = v; }
- (void)setDuration:(CMTime)v { _duration = v; }
- (void)setDataType:(NSString *)v { _dataType = [v copy]; }
- (void)setValue:(id<NSObject, NSCopying>)v { _value = [(id)v copy]; }
- (void)setExtraAttributes:(NSDictionary *)v { _extraAttributes = [v copy]; }
- (void)setStartDate:(NSDate *)v { _startDate = v; }
- (void)setKey:(id<NSObject, NSCopying>)v {
  _keySpace = self.keySpace;
  _key = [(id)v copy];
  _identifier = nil;
}
- (void)setKeySpace:(AVMetadataKeySpace)v {
  _key = self.key;
  _keySpace = [v copy];
  _identifier = nil;
}
@end

// ---- For a file ----
// What the file's own space has no name for is left out. UNDOCUMENTED: that common names, and those of other spaces, are translated.
NSArray<NSArray *> *ApxMetadataForFile(NSArray<AVMetadataItem *> *items, BOOL movie) {
  AVMetadataKeySpace space = movie ? AVMetadataKeySpaceQuickTimeMetadata : AVMetadataKeySpaceiTunes;
  NSMutableArray *all = [NSMutableArray array];
  for (AVMetadataItem *i in items) {
    NSString *key = [i.keySpace isEqual:space] ? (id)i.key : nil, *common = i.commonKey;
    if (!key && common) key = [[commonNames()[space] allKeysForObject:common] sortedArrayUsingSelector:@selector(compare:)].firstObject;
    if (![key isKindOfClass:NSString.class] || (!movie && [key dataUsingEncoding:NSISOLatin1StringEncoding].length != 4) || !key.length || key.length > 1000) continue;
    id value = i.value;
    if ([value isKindOfClass:NSDate.class]) value = [[NSISO8601DateFormatter new] stringFromDate:value];
    if ([value isKindOfClass:NSNumber.class] && CFNumberIsFloatType((__bridge CFNumberRef)value)) value = [value stringValue];
    unsigned type = 1;
    NSData *bytes = nil;
    if ([value isKindOfClass:NSString.class]) {
      bytes = [value dataUsingEncoding:NSUTF8StringEncoding];
    } else if ([value isKindOfClass:NSNumber.class]) {
      uint64_t v = CFSwapInt64HostToBig((uint64_t)[value longLongValue]);
      bytes = [NSData dataWithBytes:&v length:8];
      type = 21;
    } else if ([value isKindOfClass:NSData.class]) {
      const uint8_t *p = [value bytes];
      bytes = value;
      type = bytes.length > 3 && p[0] == 0xff && p[1] == 0xd8 ? 13 : bytes.length > 3 && !memcmp(p, "\x89PNG", 4) ? 14 : 0;
    }
    if (bytes && bytes.length < 1u << 28 && all.count < 1000) [all addObject:@[ key, bytes, @(type) ]];
  }
  return all;
}

K(AVMetadataExtraAttributeInfoKey) K(AVMetadataExtraAttributeBaseURIKey) K(AVMetadataExtraAttributeValueURIKey)
AVMetadataItem *ApxMetadataItem(AVMetadataKeySpace space, id key, id value, NSString *type) {
  AVMetadataItem *i = [AVMetadataItem new];
  i->_keySpace = space;
  i->_key = key;
  i->_value = value;
  i->_dataType = type;
  return i;
}
// The tags of a moment of a stream, one after the other. The clock that a sound without a container has in a tag is nothing for an app.
NSArray<AVMetadataItem *> *ApxMetadataOfTags(NSData *tags, CMTime at) {
  NSMutableArray *all = [NSMutableArray array];
  const uint8_t *p = tags.bytes;
  size_t n = tags.length;
  while (n >= 10 && !memcmp(p, "ID3", 3)) {
    size_t size = 10 + ((size_t)(p[6] & 127) << 21 | (size_t)(p[7] & 127) << 14 | (size_t)(p[8] & 127) << 7 | (size_t)(p[9] & 127)) + (p[3] == 4 && p[5] & 0x10 ? 10 : 0);
    ApxMedia *m = NULL;
    if (!ApxMediaTags(p, n, &m)) {
      for (AVMetadataItem *i in ApxMetadataOf(m, AVMetadataKeySpaceID3)) {
        if ([i->_key isEqual:@"PRIV"] && [i->_extraAttributes[AVMetadataExtraAttributeInfoKey] isEqual:@"com.apple.streaming.transportStreamTimestamp"]) continue;
        i->_time = at;
        i->_duration = kCMTimeIndefinite;
        [all addObject:i];
      }
      ApxMediaClose(m);
    }
    if (size >= n || all.count > 1000) break;
    p += size, n -= size;
  }
  return all;
}

// ---- From a file ----
NSArray<AVMetadataItem *> *ApxMetadataOf(const ApxMedia *m, AVMetadataKeySpace space) {
  NSMutableArray *all = [NSMutableArray array];
  for (int i = 0; i < m->texts; i++) {
    const ApxMediaText *t = m->text + i;
    AVMetadataItem *item = [AVMetadataItem new];
    if (t->name) {
      item->_key = [NSString stringWithUTF8String:t->name];
    } else {
      uint8_t c[4] = {t->key >> 24, t->key >> 16, t->key >> 8, t->key};
      item->_key = [[NSString alloc] initWithBytes:c length:4 encoding:NSISOLatin1StringEncoding];
    }
    if (!item->_key) continue;
    item->_keySpace = space ?: t->name && ![item->_key containsString:@"/"] ? AVMetadataKeySpaceQuickTimeMetadata : AVMetadataKeySpaceiTunes;
    if (t->type == 1) {
      item->_value = [[NSString alloc] initWithBytes:t->bytes length:t->size encoding:NSUTF8StringEncoding];
      item->_dataType = @"com.apple.metadata.datatype.UTF-8";
    } else if ((t->type == 21 || t->type == 22) && t->size && t->size <= 8) {
      int64_t v = t->type == 21 ? (int8_t)t->bytes[0] : t->bytes[0];
      for (size_t k = 1; k < t->size; k++) v = (int64_t)((uint64_t)v << 8 | t->bytes[k]);
      item->_value = @(v);
      item->_dataType = @"com.apple.metadata.datatype.int64";
    } else {
      item->_value = [NSData dataWithBytes:t->bytes length:t->size];
      item->_dataType = t->type == 13 ? @"com.apple.metadata.datatype.JPEG" : t->type == 14 ? @"com.apple.metadata.datatype.PNG" : @"com.apple.metadata.datatype.raw-data";
    }
    if (t->info) item->_extraAttributes = @{AVMetadataExtraAttributeInfoKey : @(t->info) ?: @""};
    if (item->_value) [all addObject:item];
  }
  return all;
}
