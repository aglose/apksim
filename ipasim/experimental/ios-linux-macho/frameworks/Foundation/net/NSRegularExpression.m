// On runtime/regex.c, whose head lists where PCRE2 differs from ICU.
#import "Net_Private.h"
#include "../../../runtime/apx.h"

// A compiled pattern, shared by equal expressions.
@interface __APXPattern : NSObject {
 @public
  ApxRegex *_regex;
}
@end
@implementation __APXPattern
- (void)dealloc { apx_regex_free(_regex); }
@end

static __APXPattern *compile(NSString *pattern, NSRegularExpressionOptions options) {
  static NSCache *cache;  // searches by pattern compile the same one again and again
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    cache = [[NSCache alloc] init];
    cache.countLimit = 200;
  });
  NSString *key = [NSString stringWithFormat:@"%lx %@", (unsigned long)options, pattern];
  __APXPattern *p = [cache objectForKey:key];
  if (p) return p;
  int o = 0;
  if (options & NSRegularExpressionCaseInsensitive) o |= APX_REGEX_CASELESS;
  if (options & NSRegularExpressionAllowCommentsAndWhitespace) o |= APX_REGEX_COMMENTS;
  if (options & NSRegularExpressionIgnoreMetacharacters) o |= APX_REGEX_LITERAL;
  if (options & NSRegularExpressionDotMatchesLineSeparators) o |= APX_REGEX_DOTALL;
  if (options & NSRegularExpressionAnchorsMatchLines) o |= APX_REGEX_MULTILINE;
  if (options & NSRegularExpressionUseUnixLineSeparators) o |= APX_REGEX_UNIX_LINES;
  NSUInteger n;
  unichar *s = APXCopyChars(pattern, &n);
  ApxRegex *r = apx_regex_compile(s, n, o);
  free(s);
  if (!r) return nil;
  p = [__APXPattern new];
  p->_regex = r;
  [cache setObject:p forKey:key];
  return p;
}

// ---- Results ----
@interface NSTextCheckingResult () {
 @package
  NSTextCheckingType _type;
  NSRange _range;
  NSUInteger _count;
  NSRange *_ranges;  // all of them, the whole match first; NULL for one
  NSRegularExpression *_expression;
  NSURL *_URL;
  NSString *_phone;
  NSDate *_date;
  NSTimeZone *_zone;
  double _duration;
  NSDictionary *_components;
}
@end
@interface NSRegularExpression ()
- (NSUInteger)_apxGroupNamed:(NSString *)name;  // NSNotFound when there is none
@end

// Of an address or a flight.
NSTextCheckingKey const NSTextCheckingNameKey = @"Name";
NSTextCheckingKey const NSTextCheckingJobTitleKey = @"JobTitle";
NSTextCheckingKey const NSTextCheckingOrganizationKey = @"Organization";
NSTextCheckingKey const NSTextCheckingStreetKey = @"Street";
NSTextCheckingKey const NSTextCheckingCityKey = @"City";
NSTextCheckingKey const NSTextCheckingStateKey = @"State";
NSTextCheckingKey const NSTextCheckingZIPKey = @"ZIP";
NSTextCheckingKey const NSTextCheckingCountryKey = @"Country";
NSTextCheckingKey const NSTextCheckingPhoneKey = @"Phone";
NSTextCheckingKey const NSTextCheckingAirlineKey = @"Airline";
NSTextCheckingKey const NSTextCheckingFlightKey = @"Flight";
@implementation NSTextCheckingResult
+ (BOOL)supportsSecureCoding { return YES; }
- (void)dealloc { free(_ranges); }
+ (NSTextCheckingResult *)regularExpressionCheckingResultWithRanges:(NSRangePointer)ranges count:(NSUInteger)count
                                                  regularExpression:(NSRegularExpression *)e {
  NSTextCheckingResult *r = [self new];
  r->_type = NSTextCheckingTypeRegularExpression;
  r->_count = count;
  r->_range = count ? ranges[0] : NSMakeRange(NSNotFound, 0);
  r->_expression = e;
  if (count > 1) {
    r->_ranges = malloc(count * sizeof(NSRange));
    memcpy(r->_ranges, ranges, count * sizeof(NSRange));
  }
  return r;
}
+ (NSTextCheckingResult *)linkCheckingResultWithRange:(NSRange)range URL:(NSURL *)url {
  NSTextCheckingResult *r = [self new];
  r->_type = NSTextCheckingTypeLink;
  r->_count = 1;
  r->_range = range;
  r->_URL = url;
  return r;
}
+ (NSTextCheckingResult *)phoneNumberCheckingResultWithRange:(NSRange)range phoneNumber:(NSString *)phone {
  NSTextCheckingResult *r = [self new];
  r->_type = NSTextCheckingTypePhoneNumber;
  r->_count = 1;
  r->_range = range;
  r->_phone = [phone copy];
  return r;
}
+ (NSTextCheckingResult *)dateCheckingResultWithRange:(NSRange)range date:(NSDate *)date {
  NSTextCheckingResult *r = [self new];
  r->_type = NSTextCheckingTypeDate;
  r->_count = 1;
  r->_range = range;
  r->_date = [date copy];
  return r;
}
+ (NSTextCheckingResult *)dateCheckingResultWithRange:(NSRange)range
                                                 date:(NSDate *)date
                                             timeZone:(NSTimeZone *)zone
                                             duration:(double)duration {
  NSTextCheckingResult *r = [self dateCheckingResultWithRange:range date:date];
  r->_zone = [zone copy];
  r->_duration = duration;
  return r;
}
+ (NSTextCheckingResult *)addressCheckingResultWithRange:(NSRange)range components:(NSDictionary *)components {
  NSTextCheckingResult *r = [self new];
  r->_type = NSTextCheckingTypeAddress;
  r->_count = 1;
  r->_range = range;
  r->_components = [components copy];
  return r;
}
+ (NSTextCheckingResult *)transitInformationCheckingResultWithRange:(NSRange)range
                                                         components:(NSDictionary *)components {
  NSTextCheckingResult *r = [self addressCheckingResultWithRange:range components:components];
  r->_type = NSTextCheckingTypeTransitInformation;
  return r;
}
- (NSTextCheckingType)resultType { return _type; }
- (NSRange)range { return _range; }
- (NSUInteger)numberOfRanges { return _count; }
- (NSRange)rangeAtIndex:(NSUInteger)i {
  if (i >= _count) APXRaise(NSRangeException, @"*** %@: index %lu beyond bounds [0 .. %lu]", APXMethodName(self, _cmd), (unsigned long)i, (unsigned long)_count - 1);
  return _ranges ? _ranges[i] : _range;
}
- (NSRange)rangeWithName:(NSString *)name {
  NSUInteger group = _expression ? [_expression _apxGroupNamed:name] : NSNotFound;
  return group < _count ? [self rangeAtIndex:group] : NSMakeRange(NSNotFound, 0);
}
- (NSRegularExpression *)regularExpression { return _expression; }
- (NSURL *)URL { return _URL; }
- (NSString *)phoneNumber { return _phone; }
- (NSDate *)date { return _date; }
- (NSTimeZone *)timeZone { return _zone; }
- (double)duration { return _duration; }
- (NSDictionary *)components { return _components; }
- (NSDictionary *)addressComponents { return _type == NSTextCheckingTypeAddress ? _components : nil; }
- (NSTextCheckingResult *)resultByAdjustingRangesWithOffset:(NSInteger)offset {
  NSTextCheckingResult *r = [NSTextCheckingResult new];
  r->_type = _type;
  r->_count = _count;
  r->_expression = _expression;
  r->_URL = _URL;
  r->_phone = _phone;
  r->_date = _date;
  r->_zone = _zone;
  r->_duration = _duration;
  r->_components = _components;
  r->_range = _range;
  if (_ranges) r->_ranges = malloc(_count * sizeof(NSRange));
  for (NSUInteger i = 0; i < _count; i++) {
    NSRange x = [self rangeAtIndex:i];
    if (x.location != NSNotFound) {
      if (offset < 0 && x.location < (NSUInteger)-offset)
        APXRaise(NSInvalidArgumentException, @"*** %@: offset %ld would make a range negative", APXMethodName(self, _cmd), (long)offset);
      x.location += offset;
    }
    if (!i) r->_range = x;
    if (_ranges) r->_ranges[i] = x;
  }
  return r;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o {
  if (o == self) return YES;
  if (![o isKindOfClass:[NSTextCheckingResult class]]) return NO;
  NSTextCheckingResult *r = o;
  if (_type != r->_type || _count != r->_count || (_URL != r->_URL && ![_URL isEqual:r->_URL]) || (_phone != r->_phone && ![_phone isEqual:r->_phone]))
    return NO;
  if ((_date != r->_date && ![_date isEqual:r->_date]) ||
      (_components != r->_components && ![_components isEqual:r->_components]))
    return NO;
  for (NSUInteger i = 0; i < _count; i++) if (!NSEqualRanges([self rangeAtIndex:i], [r rangeAtIndex:i])) return NO;
  return _expression == r->_expression || [_expression isEqual:r->_expression];
}
- (NSUInteger)hash { return _range.location * 31 + _range.length; }
- (NSString *)description {
  NSMutableString *s = [NSMutableString stringWithFormat:@"<%@: %p>{%lu, %lu}", [self class], self, (unsigned long)_range.location, (unsigned long)_range.length];
  if (_expression) [s appendFormat:@"{%@}", _expression];
  if (_URL || _phone) [s appendFormat:@"{%@}", _URL ?: _phone];
  return s;
}
- (void)encodeWithCoder:(NSCoder *)c {
  NSMutableArray *all = [NSMutableArray array];
  for (NSUInteger i = 0; i < _count; i++) [all addObject:NSStringFromRange([self rangeAtIndex:i])];
  [c encodeInt64:_type forKey:@"NSResultType"];
  [c encodeObject:[all componentsJoinedByString:@";"] forKey:@"NSRangeArray"];
  [c encodeObject:_expression forKey:@"NSRegularExpression"];
  [c encodeObject:_URL forKey:@"NSURL"];
  [c encodeObject:_phone forKey:@"NSPhoneNumber"];
  [c encodeObject:_date forKey:@"NSDate"];
  [c encodeObject:_zone forKey:@"NSTimeZone"];
  [c encodeDouble:_duration forKey:@"NSDuration"];
  [c encodeObject:_components forKey:@"NSComponents"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [super init])) return nil;
  NSArray *all = [[c decodeObjectOfClass:[NSString class] forKey:@"NSRangeArray"] componentsSeparatedByString:@";"];
  _type = [c decodeInt64ForKey:@"NSResultType"];
  _count = all.count;
  if (!_count) return nil;
  _ranges = malloc(_count * sizeof(NSRange));
  for (NSUInteger i = 0; i < _count; i++) _ranges[i] = NSRangeFromString(all[i]);
  _range = _ranges[0];
  _expression = [c decodeObjectOfClass:[NSRegularExpression class] forKey:@"NSRegularExpression"];
  _URL = [c decodeObjectOfClass:[NSURL class] forKey:@"NSURL"];
  _phone = [c decodeObjectOfClass:[NSString class] forKey:@"NSPhoneNumber"];
  _date = [c decodeObjectOfClass:[NSDate class] forKey:@"NSDate"];
  _zone = [c decodeObjectOfClass:[NSTimeZone class] forKey:@"NSTimeZone"];
  _duration = [c decodeDoubleForKey:@"NSDuration"];
  _components = [c decodeObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSString class], nil] forKey:@"NSComponents"];
  return self;
}
@end

// ---- Expressions ----
@implementation NSRegularExpression {
  NSString *_pattern;
  NSRegularExpressionOptions _options;
  __APXPattern *_compiled;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithPattern:(NSString *)pattern options:(NSRegularExpressionOptions)options error:(NSError **)error {
  if (!pattern) APXRaise(NSInvalidArgumentException, @"*** %@: nil argument", APXMethodName(self, _cmd));
  if (!(self = [super init])) return nil;
  _pattern = [pattern copy];
  _options = options;
  _compiled = compile(_pattern, options);
  if (_compiled) return self;
  NSDictionary *info = @{@"NSInvalidValue" : _pattern,
                         NSLocalizedDescriptionKey : [NSString stringWithFormat:@"The value “%@” is invalid.", _pattern]};
  APXSetError(error, [NSError errorWithDomain:NSCocoaErrorDomain code:2048 userInfo:info]);
  return nil;
}
- (instancetype)init { return [self initWithPattern:@"" options:0 error:NULL]; }
+ (NSRegularExpression *)regularExpressionWithPattern:(NSString *)pattern options:(NSRegularExpressionOptions)options error:(NSError **)error {
  return [[self alloc] initWithPattern:pattern options:options error:error];
}
- (NSString *)pattern { return _pattern; }
- (NSRegularExpressionOptions)options { return _options; }
- (NSUInteger)numberOfCaptureGroups { return apx_regex_groups(_compiled->_regex); }
- (NSUInteger)_apxGroupNamed:(NSString *)name {
  NSUInteger n;
  unichar *s = APXCopyChars(name, &n);
  int group = apx_regex_group_number(_compiled->_regex, s, n);
  free(s);
  return group < 0 ? NSNotFound : (NSUInteger)group;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o {
  return o == self || ([o isKindOfClass:[NSRegularExpression class]] && _options == ((NSRegularExpression *)o).options && [_pattern isEqualToString:[o pattern]]);
}
- (NSUInteger)hash { return _pattern.hash; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p> %@ 0x%lx", [self class], self, _pattern, (unsigned long)_options]; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_pattern forKey:@"NSPattern"];
  [c encodeInteger:_options forKey:@"NSOptions"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  NSString *pattern = [c decodeObjectOfClass:[NSString class] forKey:@"NSPattern"];
  return pattern ? [self initWithPattern:pattern options:[c decodeIntegerForKey:@"NSOptions"] error:NULL] : nil;
}

static NSString *quoted(NSString *s, const char *special) {
  NSMutableString *out = [NSMutableString string];
  NSUInteger from = 0, n = s.length;
  for (NSUInteger i = 0; i < n; i++) {
    unichar c = [s characterAtIndex:i];
    if (c >= 128 || !c || !strchr(special, c)) continue;
    [out appendString:[s substringWithRange:NSMakeRange(from, i - from)]];
    [out appendString:@"\\"];
    from = i;
  }
  [out appendString:[s substringFromIndex:from]];
  return out;
}
+ (NSString *)escapedPatternForString:(NSString *)s { return quoted(s, "*?+[(){}^$|\\./"); }
+ (NSString *)escapedTemplateForString:(NSString *)s { return quoted(s, "$\\"); }

- (void)enumerateMatchesInString:(NSString *)string options:(NSMatchingOptions)options range:(NSRange)range
                      usingBlock:(void(NS_NOESCAPE ^)(NSTextCheckingResult *, NSMatchingFlags, BOOL *))block {
  if (!string) APXRaise(NSInvalidArgumentException, @"*** %@: nil argument", APXMethodName(self, _cmd));
  if (range.location > string.length || range.length > string.length - range.location)
    APXRaise(NSRangeException, @"*** %@: Range or index out of bounds", APXMethodName(self, _cmd));
  int o = (options & NSMatchingAnchored ? APX_REGEX_ANCHORED : 0) |
          (options & NSMatchingWithoutAnchoringBounds ? APX_REGEX_NO_ANCHORING_BOUNDS : 0) |
          (options & NSMatchingWithTransparentBounds ? APX_REGEX_TRANSPARENT : 0);
  NSUInteger n, count = self.numberOfCaptureGroups + 1, to = NSMaxRange(range);
  unichar *s = APXCopyChars(string, &n);
  size_t *found = malloc(count * 2 * sizeof(size_t));
  NSRange *ranges = malloc(count * sizeof(NSRange));
  BOOL stop = NO;
  NSMatchingFlags flags = 0;
  for (size_t at = range.location; !stop && at <= to;) {
    int r = apx_regex_match(_compiled->_regex, s, n, range.location, to, at, o, found);
    if (r < 0) flags |= NSMatchingInternalError;
    if (r <= 0) break;
    for (NSUInteger i = 0; i < count; i++)
      ranges[i] = found[2 * i] == SIZE_MAX ? NSMakeRange(NSNotFound, 0) : NSMakeRange(found[2 * i], found[2 * i + 1] - found[2 * i]);
    at = found[1];
    if (found[0] == found[1]) at += at + 1 < to && (s[at] & 0xfc00) == 0xd800 && (s[at + 1] & 0xfc00) == 0xdc00 ? 2 : 1;
    @autoreleasepool {
      block([NSTextCheckingResult regularExpressionCheckingResultWithRanges:ranges count:count regularExpression:self], at >= to ? NSMatchingHitEnd : 0,
            &stop);
    }
  }
  free(s);
  free(found);
  free(ranges);
  if (!stop && (options & NSMatchingReportCompletion)) block(nil, flags | NSMatchingCompleted | NSMatchingHitEnd, &stop);
}
- (NSArray<NSTextCheckingResult *> *)matchesInString:(NSString *)s options:(NSMatchingOptions)o range:(NSRange)range {
  NSMutableArray *all = [NSMutableArray array];
  [self enumerateMatchesInString:s options:o & ~(NSMatchingOptions)3 range:range usingBlock:^(NSTextCheckingResult *r, NSMatchingFlags f, BOOL *stop) {
    [all addObject:r];
  }];
  return all;
}
- (NSUInteger)numberOfMatchesInString:(NSString *)s options:(NSMatchingOptions)o range:(NSRange)range {
  __block NSUInteger n = 0;
  [self enumerateMatchesInString:s options:o & ~(NSMatchingOptions)3 range:range usingBlock:^(NSTextCheckingResult *r, NSMatchingFlags f, BOOL *stop) {
    n++;
  }];
  return n;
}
- (NSTextCheckingResult *)firstMatchInString:(NSString *)s options:(NSMatchingOptions)o range:(NSRange)range {
  __block NSTextCheckingResult *first = nil;
  [self enumerateMatchesInString:s options:o & ~(NSMatchingOptions)3 range:range usingBlock:^(NSTextCheckingResult *r, NSMatchingFlags f, BOOL *stop) {
    first = r;
    *stop = YES;
  }];
  return first;
}
- (NSRange)rangeOfFirstMatchInString:(NSString *)s options:(NSMatchingOptions)o range:(NSRange)range {
  NSTextCheckingResult *r = [self firstMatchInString:s options:o range:range];
  return r ? r.range : NSMakeRange(NSNotFound, 0);
}

- (NSString *)replacementStringForResult:(NSTextCheckingResult *)r inString:(NSString *)string offset:(NSInteger)offset template:(NSString *)t {
  if (![t rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"$\\"]].length) return t;
  NSMutableString *out = [NSMutableString string];
  NSUInteger n = t.length, groups = r.numberOfRanges;
  for (NSUInteger i = 0; i < n; i++) {
    unichar c = [t characterAtIndex:i], next = i + 1 < n ? [t characterAtIndex:i + 1] : 0;
    if (c == '\\' && i + 1 < n) {
      [out appendString:[t substringWithRange:NSMakeRange(++i, 1)]];
    } else if (c == '$' && next >= '0' && next <= '9') {
      NSUInteger group = next - '0';  // and as many more digits as still name a group
      for (i++; i + 1 < n; i++) {
        unichar d = [t characterAtIndex:i + 1];
        if (d < '0' || d > '9' || group * 10 + d - '0' >= groups) break;
        group = group * 10 + d - '0';
      }
      NSRange x = group < groups ? [r rangeAtIndex:group] : NSMakeRange(NSNotFound, 0);
      if (x.location != NSNotFound) [out appendString:[string substringWithRange:NSMakeRange(x.location + offset, x.length)]];
    } else [out appendString:[t substringWithRange:NSMakeRange(i, 1)]];
  }
  return out;
}
- (NSUInteger)replaceMatchesInString:(NSMutableString *)string options:(NSMatchingOptions)o range:(NSRange)range withTemplate:(NSString *)t {
  NSString *before = [string copy];
  NSArray<NSTextCheckingResult *> *all = [self matchesInString:before options:o range:range];
  if (!all.count) return 0;
  NSMutableString *out = [NSMutableString string];
  NSUInteger from = 0;
  for (NSTextCheckingResult *r in all) {
    [out appendString:[before substringWithRange:NSMakeRange(from, r.range.location - from)]];
    [out appendString:[self replacementStringForResult:r inString:before offset:0 template:t]];
    from = NSMaxRange(r.range);
  }
  [out appendString:[before substringFromIndex:from]];
  [string setString:out];
  return all.count;
}
- (NSString *)stringByReplacingMatchesInString:(NSString *)string options:(NSMatchingOptions)o range:(NSRange)range withTemplate:(NSString *)t {
  NSMutableString *s = [string mutableCopy];
  [self replaceMatchesInString:s options:o range:range withTemplate:t];
  return s;
}
@end
