// Text with attributes: the characters, and an array of runs (start, attributes) that covers them, equal neighbours
// merged.
//
// NSAttributedString and NSMutableAttributedString are the storage themselves. A subclass that overrides the primitives
// (string, attributesAtIndex:effectiveRange:, replaceCharactersInRange:withString:, setAttributes:range:) is served
// through those: _reads and _writes say whether this class's own are still in place.
#import "Format_Private.h"
#import <objc/runtime.h>

NSAttributedStringKey const NSInlinePresentationIntentAttributeName = @"NSInlinePresentationIntent",
                            NSAlternateDescriptionAttributeName = @"NSAlternateDescription", NSImageURLAttributeName = @"NSImageURL",
                            NSLanguageIdentifierAttributeName = @"NSLanguage", NSReplacementIndexAttributeName = @"NSReplacementIndex",
                            NSMorphologyAttributeName = @"NSMorphology", NSInflectionRuleAttributeName = @"NSInflect",
                            NSInflectionAlternativeAttributeName = @"NSInflectionAlternative",
                            NSPresentationIntentAttributeName = @"NSPresentationIntent",
                            NSMarkdownSourcePositionAttributeName = @"NSMarkdownSourcePosition";

typedef struct {
  NSUInteger start;
  CFDictionaryRef attributes;  // retained
} Run;

@interface NSAttributedString () {
 @package
  NSString *_text;  // an NSMutableString in a mutable one
  Run *_runs, _one;  // _runs is &_one while one is enough
  NSUInteger _count, _capacity;
  BOOL _reads, _writes;
}
@end

@interface APXAttributedText : NSMutableString {
 @package
  NSMutableAttributedString *_owner;
}
@end

static NSDictionary *no_attributes(void) {
  static NSDictionary *empty;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ empty = [[NSDictionary alloc] init]; });
  return empty;
}
#define ATTRIBUTES(run) ((__bridge NSDictionary *)(run).attributes)
static CFDictionaryRef keep(CFDictionaryRef d) { return CFBridgingRetain((__bridge id)d); }
static void drop(CFDictionaryRef d) { (void)CFBridgingRelease(d); }

static BOOL same(CFDictionaryRef a, CFDictionaryRef b) {
  return a == b || [(__bridge NSDictionary *)a isEqualToDictionary:(__bridge NSDictionary *)b];
}

// What +alloc gives, by the names that apps know from iOS.
@interface NSConcreteAttributedString : NSAttributedString
@end
@implementation NSConcreteAttributedString
@end
@interface NSConcreteMutableAttributedString : NSMutableAttributedString
@end
@implementation NSConcreteMutableAttributedString
@end

static BOOL has_own(Class c, SEL s) {
  static Class base;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ base = [NSMutableAttributedString class]; });
  return class_getMethodImplementation(c, s) == class_getMethodImplementation(base, s);
}
static void look_at_class(NSAttributedString *s) {
  Class c = object_getClass(s);
  s->_reads = s->_writes = YES;
  if (c == [NSConcreteAttributedString class] || c == [NSConcreteMutableAttributedString class]) return;
  s->_reads = has_own(c, @selector(string)) && has_own(c, @selector(attributesAtIndex:effectiveRange:));
  s->_writes = s->_reads && has_own(c, @selector(replaceCharactersInRange:withString:)) &&
               has_own(c, @selector(setAttributes:range:));
}

// ---- Runs ----
static void reserve(NSAttributedString *s, NSUInteger count) {
  if (count <= s->_capacity) return;
  NSUInteger capacity = MAX(count, s->_capacity * 2);
  if (s->_runs == &s->_one) {
    Run *runs = malloc(capacity * sizeof(Run));
    runs[0] = s->_one;
    s->_runs = runs;
  } else {
    s->_runs = realloc(s->_runs, capacity * sizeof(Run));
  }
  s->_capacity = capacity;
}
// The run that holds index.
static NSUInteger find(const NSAttributedString *s, NSUInteger index) {
  NSUInteger low = 0, high = s->_count;
  while (high - low > 1) {
    NSUInteger mid = (low + high) / 2;
    if (s->_runs[mid].start <= index) low = mid;
    else high = mid;
  }
  return low;
}
static NSUInteger run_end(const NSAttributedString *s, NSUInteger run) {
  return run + 1 < s->_count ? s->_runs[run + 1].start : s->_text.length;
}
// Runs [from, to) make way for `count` empty places; those after keep their starts.
static void splice(NSAttributedString *s, NSUInteger from, NSUInteger to, NSUInteger count) {
  for (NSUInteger i = from; i < to; i++) drop(s->_runs[i].attributes);
  NSUInteger total = s->_count - (to - from) + count;
  reserve(s, total);
  memmove(s->_runs + from + count, s->_runs + to, (s->_count - to) * sizeof(Run));
  s->_count = total;
}
// Makes a run start at index and returns it; the number of runs at the end of the text.
static NSUInteger split(NSAttributedString *s, NSUInteger index, NSUInteger length) {
  if (index >= length) return s->_count;
  NSUInteger i = find(s, index);
  if (s->_runs[i].start == index) return i;
  splice(s, i + 1, i + 1, 1);
  s->_runs[i + 1] = (Run){index, keep(s->_runs[i].attributes)};
  return i + 1;
}
// Merges equal neighbours among the runs [from, to], seams with the ones before and after included.
static void merge(NSAttributedString *s, NSUInteger from, NSUInteger to) {
  if (!s->_count) return;
  NSUInteger first = from ? from : 1, last = MIN(to, s->_count - 1), out = first;
  if (first > last) return;
  for (NSUInteger i = first; i <= last; i++) {
    if (same(s->_runs[out - 1].attributes, s->_runs[i].attributes)) drop(s->_runs[i].attributes);
    else s->_runs[out++] = s->_runs[i];
  }
  if (out > last) return;
  memmove(s->_runs + out, s->_runs + last + 1, (s->_count - last - 1) * sizeof(Run));
  s->_count -= last + 1 - out;
}
static void set_single(NSAttributedString *s, NSDictionary *attributes) {
  s->_runs = &s->_one, s->_capacity = 1;
  s->_count = s->_text.length ? 1 : 0;
  if (s->_count) s->_one = (Run){0, CFBridgingRetain(attributes.count ? [attributes copy] : no_attributes())};
}
static void free_runs(NSAttributedString *s) {
  for (NSUInteger i = 0; i < s->_count; i++) drop(s->_runs[i].attributes);
  if (s->_runs != &s->_one) free(s->_runs);
  s->_runs = &s->_one, s->_capacity = 1, s->_count = 0;
}

static _Noreturn void out_of_bounds(NSString *what) {
  APXRaise(NSRangeException, @"NSMutableRLEArray %@:: Out of bounds", what);
}
static inline void check_range(NSRange range, NSUInteger length, NSString *what) {
  if (range.location > length || range.length > length - range.location) out_of_bounds(what);
}

@implementation NSAttributedString
+ (instancetype)allocWithZone:(NSZone *)zone {
  if (self == [NSAttributedString class]) return (id)[NSConcreteAttributedString allocWithZone:zone];
  if (self == [NSMutableAttributedString class]) return (id)[NSConcreteMutableAttributedString allocWithZone:zone];
  return [super allocWithZone:zone];
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)localizedAttributedStringWithFormat:(NSAttributedString *)format, ... {
  APXGap(self, _cmd, "the format's arguments are not filled in");
  return [[self alloc] initWithAttributedString:format];
}

- (instancetype)init {
  if (!(self = [super init])) return nil;
  look_at_class(self);
  _text = [self isKindOfClass:[NSMutableAttributedString class]] ? [NSMutableString string] : @"";
  set_single(self, nil);
  return self;
}
- (instancetype)initWithString:(NSString *)string attributes:(NSDictionary<NSAttributedStringKey, id> *)attributes {
  if (!string)
    APXRaise(NSInvalidArgumentException, @"NSConcrete%@ initWithString:: nil value",
             [self isKindOfClass:[NSMutableAttributedString class]] ? @"MutableAttributedString" : @"AttributedString");
  if (!(self = [super init])) return nil;
  look_at_class(self);
  _text = [self isKindOfClass:[NSMutableAttributedString class]] ? [string mutableCopy] : [string copy];
  set_single(self, attributes);
  return self;
}
- (instancetype)initWithString:(NSString *)string { return [self initWithString:string attributes:nil]; }
- (instancetype)initWithAttributedString:(NSAttributedString *)other {
  if (!(self = [self initWithString:other ? other.string : @"" attributes:nil])) return nil;
  NSUInteger length = _text.length;
  if (!length) return self;
  if (other->_reads) {
    free_runs(self);
    reserve(self, other->_count);
    memcpy(_runs, other->_runs, other->_count * sizeof(Run));
    _count = other->_count;
    for (NSUInteger i = 0; i < _count; i++) keep(_runs[i].attributes);
    return self;
  }
  free_runs(self);
  NSRange range;
  for (NSUInteger at = 0; at < length; at = MAX(NSMaxRange(range), at + 1)) {
    NSDictionary *attributes = [other attributesAtIndex:at effectiveRange:&range];
    if (_count && same(_runs[_count - 1].attributes, (__bridge CFDictionaryRef)attributes)) continue;
    reserve(self, _count + 1);
    _runs[_count++] = (Run){at, CFBridgingRetain([attributes copy] ?: no_attributes())};
  }
  return self;
}
- (void)dealloc { free_runs(self); }

// The archive holds the string, the different attributes, and pairs (length, which of them) as variable-length
// integers.
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSString *string = [coder decodeObjectOfClass:[NSString class] forKey:@"NSString"] ?: @"";
  // The values the text systems put there, and what the caller allows.
  NSMutableSet *classes = [NSMutableSet setWithArray:@[
    [NSDictionary class], [NSArray class], [NSString class], [NSNumber class], [NSURL class], [NSData class],
    [NSDate class]
  ]];
  for (NSString *name in @[@"UIFont", @"UIColor", @"NSParagraphStyle", @"NSShadow", @"NSTextAttachment"]) {
    Class c = NSClassFromString(name);
    if (c) [classes addObject:c];
  }
  if (coder.allowedClasses) [classes unionSet:coder.allowedClasses];
  id attributes = [coder decodeObjectOfClasses:classes forKey:@"NSAttributes"];
  NSData *info = [coder decodeObjectOfClass:[NSData class] forKey:@"NSAttributeInfo"];
  if (!info)
    return [self initWithString:string attributes:[attributes isKindOfClass:[NSDictionary class]] ? attributes : nil];
  if (!(self = [self initWithString:string attributes:nil])) return nil;
  free_runs(self);
  const uint8_t *p = info.bytes, *end = p + info.length;
  for (NSUInteger at = 0, length = _text.length; at < length;) {
    NSUInteger v[2] = {0, 0};
    for (int k = 0; k < 2; k++)
      for (int shift = 0; p < end && shift < 63; shift += 7) {
        v[k] |= (NSUInteger)(*p & 0x7f) << shift;
        if (!(*p++ & 0x80)) break;
      }
    BOOL known = v[0] && [attributes isKindOfClass:[NSArray class]] && v[1] < [attributes count];
    reserve(self, _count + 1);
    _runs[_count++] = (Run){at, CFBridgingRetain(known ? attributes[v[1]] : no_attributes())};
    if (!v[0]) break;
    at += MIN(v[0], length - at);
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  if (!_reads) return [[[NSAttributedString alloc] initWithAttributedString:self] encodeWithCoder:coder];
  [coder encodeObject:[_text copy] forKey:@"NSString"];
  if (_count == 1) {
    if (ATTRIBUTES(_runs[0]).count) [coder encodeObject:ATTRIBUTES(_runs[0]) forKey:@"NSAttributes"];
  } else if (_count) {
    NSMutableArray *different = [NSMutableArray array];
    NSMutableData *info = [NSMutableData data];
    for (NSUInteger i = 0; i < _count; i++) {
      NSUInteger which = [different indexOfObject:ATTRIBUTES(_runs[i])];
      if (which == NSNotFound) which = different.count, [different addObject:ATTRIBUTES(_runs[i])];
      NSUInteger v[2] = {run_end(self, i) - _runs[i].start, which};
      for (int k = 0; k < 2; k++) {
        do {
          uint8_t byte = (v[k] & 0x7f) | (v[k] > 0x7f ? 0x80 : 0);
          [info appendBytes:&byte length:1];
        } while (v[k] >>= 7);
      }
    }
    [coder encodeObject:different forKey:@"NSAttributes"];
    [coder encodeObject:info forKey:@"NSAttributeInfo"];
  }
}

- (id)copyWithZone:(NSZone *)zone {
  if (object_getClass(self) == [NSConcreteAttributedString class]) return self;
  return [[NSAttributedString alloc] initWithAttributedString:self];
}
- (id)mutableCopyWithZone:(NSZone *)zone { return [[NSMutableAttributedString alloc] initWithAttributedString:self]; }
- (Class)classForCoder {
  return [self isKindOfClass:[NSMutableAttributedString class]] ? [NSMutableAttributedString class]
                                                                : [NSAttributedString class];
}

// ---- Reading ----
- (NSString *)string { return _text; }
- (NSUInteger)length { return _reads ? _text.length : self.string.length; }
- (NSDictionary *)attributesAtIndex:(NSUInteger)index effectiveRange:(NSRangePointer)range {
  if (index >= _text.length) out_of_bounds(@"objectAtIndex:effectiveRange:");
  NSUInteger i = find(self, index);
  if (range) *range = NSMakeRange(_runs[i].start, run_end(self, i) - _runs[i].start);
  return ATTRIBUTES(_runs[i]);
}
- (id)attribute:(NSAttributedStringKey)name atIndex:(NSUInteger)index effectiveRange:(NSRangePointer)range {
  NSDictionary *attributes = [self attributesAtIndex:index effectiveRange:range];
  return name ? attributes[name] : nil;
}

- (NSDictionary *)attributesAtIndex:(NSUInteger)index
              longestEffectiveRange:(NSRangePointer)range
                            inRange:(NSRange)limit {
  check_range(limit, self.length, @"objectAtIndex:longestEffectiveRange:inRange:");
  NSRange found, next;
  NSDictionary *attributes = [self attributesAtIndex:index effectiveRange:&found];
  if (!range) return attributes;
  NSUInteger start = found.location, end = NSMaxRange(found);
  if (!_reads) {  // whose neighbours may be equal
    while (start > limit.location && [[self attributesAtIndex:start - 1
                                               effectiveRange:&next] isEqualToDictionary:attributes])
      start = next.location;
    while (end < NSMaxRange(limit) && [[self attributesAtIndex:end
                                                effectiveRange:&next] isEqualToDictionary:attributes])
      end = NSMaxRange(next);
  }
  start = MAX(start, limit.location), end = MIN(end, NSMaxRange(limit));
  *range = NSMakeRange(start, end - start);
  return attributes;
}
- (id)attribute:(NSAttributedStringKey)name
                  atIndex:(NSUInteger)index
    longestEffectiveRange:(NSRangePointer)range
                  inRange:(NSRange)limit {
  check_range(limit, self.length, @"objectAtIndex:longestEffectiveRange:inRange:");
  NSRange found, next;
  id value = [self attribute:name atIndex:index effectiveRange:&found];
  if (!range) return value;
  NSUInteger start = found.location, end = NSMaxRange(found);
#define SAME(at)                                                      \
  ({                                                                  \
    id other = [self attribute:name atIndex:at effectiveRange:&next]; \
    other == value || [other isEqual:value];                          \
  })
  while (start > limit.location && SAME(start - 1)) start = next.location;
  while (end < NSMaxRange(limit) && SAME(end)) end = NSMaxRange(next);
  start = MAX(start, limit.location), end = MIN(end, NSMaxRange(limit));
  *range = NSMakeRange(start, end - start);
  return value;
}

- (NSAttributedString *)attributedSubstringFromRange:(NSRange)range {
  check_range(range, self.length, @"objectAtIndex:effectiveRange:");
  if (!range.length) return [[NSAttributedString alloc] init];
  NSRange run;
  NSDictionary *first = [self attributesAtIndex:range.location effectiveRange:&run];
  NSAttributedString *s = [[NSAttributedString alloc] initWithString:[self.string substringWithRange:range]
                                                          attributes:first];
  for (NSUInteger at = NSMaxRange(run), end = NSMaxRange(range); at < end; at = NSMaxRange(run)) {
    NSDictionary *attributes = [self attributesAtIndex:at effectiveRange:&run];
    if (same(s->_runs[s->_count - 1].attributes, (__bridge CFDictionaryRef)attributes)) continue;
    reserve(s, s->_count + 1);
    s->_runs[s->_count++] = (Run){at - range.location, CFBridgingRetain([attributes copy])};
  }
  return s;
}

// A block may change the text it is given: what follows moves by the change in length.
#define ENUMERATE(range, options, get, call) \
  NSUInteger length = self.length; \
  check_range(range, length, @"objectAtIndex:effectiveRange:"); \
  BOOL stop = NO, reverse = (options & NSAttributedStringEnumerationReverse) != 0; \
  NSUInteger from = range.location, to = NSMaxRange(range); \
  while (from < to && !stop) { \
    @autoreleasepool { \
      NSRange run; \
      get; \
      call; \
      NSUInteger now = self.length; \
      if (reverse) to = run.location; \
      else to += now - length, from = NSMaxRange(run) + (now - length); \
      length = now; \
    } \
  }
- (void)enumerateAttributesInRange:(NSRange)range
                           options:(NSAttributedStringEnumerationOptions)options
                        usingBlock:(void(NS_NOESCAPE ^)(NSDictionary<NSAttributedStringKey, id> *, NSRange, BOOL *))
                                       block {
  ENUMERATE(range, options,
            NSDictionary *attributes = [self attributesAtIndex:reverse ? to - 1 : from
                                         longestEffectiveRange:&run
                                                       inRange:NSMakeRange(from, to - from)],
            block(attributes, run, &stop))
}
- (void)enumerateAttribute:(NSAttributedStringKey)name
                   inRange:(NSRange)range
                   options:(NSAttributedStringEnumerationOptions)options
                usingBlock:(void(NS_NOESCAPE ^)(id, NSRange, BOOL *))block {
  ENUMERATE(range, options,
            id value = [self attribute:name atIndex:reverse ? to - 1 : from longestEffectiveRange:&run
                               inRange:NSMakeRange(from, to - from)],
            block(value, run, &stop))
}

- (BOOL)isEqualToAttributedString:(NSAttributedString *)other {
  if (other == self) return YES;
  if (!other || ![self.string isEqualToString:other.string]) return NO;
  if (_reads && other->_reads) {
    if (_count != other->_count) return NO;
    for (NSUInteger i = 0; i < _count; i++)
      if (_runs[i].start != other->_runs[i].start || !same(_runs[i].attributes, other->_runs[i].attributes)) return NO;
    return YES;
  }
  NSRange a, b;
  for (NSUInteger at = 0, length = self.length; at < length; at = MIN(NSMaxRange(a), NSMaxRange(b)))
    if (![[self attributesAtIndex:at effectiveRange:&a] isEqualToDictionary:[other attributesAtIndex:at
                                                                                      effectiveRange:&b]])
      return NO;
  return YES;
}
- (BOOL)isEqual:(id)object {
  return [object isKindOfClass:[NSAttributedString class]] && [self isEqualToAttributedString:object];
}
- (NSUInteger)hash { return self.string.hash; }
- (NSString *)description {
  NSMutableString *s = [NSMutableString string];
  [self enumerateAttributesInRange:NSMakeRange(0, self.length) options:0
                        usingBlock:^(NSDictionary *attributes, NSRange range, BOOL *stop) {
                          [s appendString:[self.string substringWithRange:range]];
                          [s appendString:attributes.count ? attributes.description : @"{\n}"];
                        }];
  return s;
}
@end

@implementation NSMutableAttributedString
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)string {
  if (!string)
    APXRaise(NSInvalidArgumentException,
             @"NSConcreteMutableAttributedString replaceCharactersInRange:withString:: nil value");
  NSUInteger old = _text.length, length = string.length;
  check_range(range, old, @"replaceObjectsInRange:withObject:length:");
  if (!old) {  // nothing to take attributes from
    [(NSMutableString *)_text setString:string];
    set_single(self, nil);
    return;
  }
  if (range.length) {
    // The new text looks like the first character it replaces.
    NSUInteger from = split(self, range.location, old), to = split(self, NSMaxRange(range), old),
               keep = length ? from + 1 : from;
    if (to > keep) splice(self, keep, to, 0);
    for (NSUInteger i = keep; i < _count; i++) _runs[i].start += length - range.length;
    [(NSMutableString *)_text replaceCharactersInRange:range withString:string];
    merge(self, from, from + 1);
  } else if (length) {
    // An insertion looks like what is before it.
    NSUInteger run = find(self, range.location ? range.location - 1 : 0);
    for (NSUInteger i = run + 1; i < _count; i++) _runs[i].start += length;
    [(NSMutableString *)_text replaceCharactersInRange:range withString:string];
  }
}
- (void)setAttributes:(NSDictionary *)attributes range:(NSRange)range {
  NSUInteger length = _text.length;
  check_range(range, length, @"replaceObjectsInRange:withObject:length:");
  if (!range.length) return;
  CFDictionaryRef copy = CFBridgingRetain(attributes.count ? [attributes copy] : no_attributes());
  NSUInteger from = split(self, range.location, length), to = split(self, NSMaxRange(range), length);
  splice(self, from, to, 1);
  _runs[from] = (Run){range.location, copy};
  merge(self, from, from + 1);
}

// Puts what `change` makes of each run's attributes in their place.
- (void)apx_change:(NSRange)range with:(NSDictionary *(NS_NOESCAPE ^)(NSDictionary *))change {
  NSUInteger length = self.length;
  check_range(range, length, @"objectAtIndex:effectiveRange:");
  if (!range.length) return;
  if (_writes) {
    NSUInteger from = split(self, range.location, length), to = split(self, NSMaxRange(range), length);
    for (NSUInteger i = from; i < to; i++) {
      CFDictionaryRef old = _runs[i].attributes;
      _runs[i].attributes = CFBridgingRetain(change((__bridge NSDictionary *)old));
      drop(old);
    }
    merge(self, from, to);
    return;
  }
  [self beginEditing];
  NSRange run;
  for (NSUInteger at = range.location, end = NSMaxRange(range); at < end; at = NSMaxRange(run)) {
    NSDictionary *old = [self attributesAtIndex:at effectiveRange:&run];
    run = NSIntersectionRange(run, range);
    [self setAttributes:change(old) range:run];
  }
  [self endEditing];
}
- (void)addAttributes:(NSDictionary *)attributes range:(NSRange)range {
  if (!attributes.count) {
    check_range(range, self.length, @"objectAtIndex:effectiveRange:");
    return;
  }
  [self apx_change:range with:^NSDictionary *(NSDictionary *old) {
    if (!old.count) return [attributes copy];
    NSMutableDictionary *d = [old mutableCopy];
    [d addEntriesFromDictionary:attributes];
    return [d copy];
  }];
}
- (void)addAttribute:(NSAttributedStringKey)name value:(id)value range:(NSRange)range {
  if (!name || !value)
    APXRaise(NSInvalidArgumentException, @"NSConcreteMutableAttributedString addAttribute:value:range:: nil value");
  [self addAttributes:@{name : value} range:range];
}
- (void)removeAttribute:(NSAttributedStringKey)name range:(NSRange)range {
  [self apx_change:range with:^NSDictionary *(NSDictionary *old) {
    if (!old[name]) return old;
    NSMutableDictionary *d = [old mutableCopy];
    [d removeObjectForKey:name];
    return [d copy];
  }];
}

- (void)replaceCharactersInRange:(NSRange)range withAttributedString:(NSAttributedString *)other {
  if (!other)
    APXRaise(NSInvalidArgumentException,
             @"NSConcreteMutableAttributedString replaceCharactersInRange:withAttributedString:: nil value");
  if (other == self || !other->_reads) other = [[NSAttributedString alloc] initWithAttributedString:other];
  NSUInteger length = other->_text.length;
  if (!_writes) {
    [self beginEditing];
    [self replaceCharactersInRange:range withString:other->_text];
    for (NSUInteger i = 0; i < other->_count; i++)
      [self
          setAttributes:ATTRIBUTES(other->_runs[i])
                  range:NSMakeRange(range.location + other->_runs[i].start, run_end(other, i) - other->_runs[i].start)];
    [self endEditing];
    return;
  }
  NSUInteger old = _text.length, count = other->_count;
  check_range(range, old, @"replaceObjectsInRange:withObject:length:");
  NSUInteger from = split(self, range.location, old), to = split(self, NSMaxRange(range), old);
  splice(self, from, to, count);
  for (NSUInteger i = 0; i < count; i++)
    _runs[from + i] = (Run){range.location + other->_runs[i].start, keep(other->_runs[i].attributes)};
  for (NSUInteger i = from + count; i < _count; i++) _runs[i].start += length - range.length;
  [(NSMutableString *)_text replaceCharactersInRange:range withString:other->_text];
  merge(self, from + count, from + count);
  merge(self, from, from);
}
- (void)insertAttributedString:(NSAttributedString *)other atIndex:(NSUInteger)index {
  [self replaceCharactersInRange:NSMakeRange(index, 0) withAttributedString:other];
}
- (void)appendAttributedString:(NSAttributedString *)other {
  [self replaceCharactersInRange:NSMakeRange(self.length, 0) withAttributedString:other];
}
- (void)deleteCharactersInRange:(NSRange)range { [self replaceCharactersInRange:range withString:@""]; }
- (void)setAttributedString:(NSAttributedString *)other {
  [self replaceCharactersInRange:NSMakeRange(0, self.length) withAttributedString:other];
}
- (void)beginEditing {}
- (void)endEditing {}
- (NSMutableString *)mutableString {
  APXAttributedText *text = [[APXAttributedText alloc] init];
  text->_owner = self;
  return text;
}
@end

// mutableString: edits go to the attributed string.
@implementation APXAttributedText
- (instancetype)initWithCharactersNoCopy:(unichar *)characters
                                  length:(NSUInteger)length
                            freeWhenDone:(BOOL)freeWhenDone {
  if (freeWhenDone) free(characters);
  return [super init];
}
- (NSUInteger)length { return _owner.length; }
- (unichar)characterAtIndex:(NSUInteger)index { return [_owner.string characterAtIndex:index]; }
- (void)getCharacters:(unichar *)buffer range:(NSRange)range { [_owner.string getCharacters:buffer range:range]; }
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)string {
  [_owner replaceCharactersInRange:range withString:string];
}
// Each occurrence apart, so that what is around them keeps its attributes.
- (NSUInteger)replaceOccurrencesOfString:(NSString *)target
                              withString:(NSString *)with
                                 options:(NSStringCompareOptions)options
                                   range:(NSRange)range {
  if (!target.length || !with || options & (NSRegularExpressionSearch | NSAnchoredSearch))
    return [super replaceOccurrencesOfString:target withString:with options:options range:range];
  NSUInteger count = 0;
  [_owner beginEditing];
  for (;; count++) {
    NSRange found = [_owner.string rangeOfString:target options:options & ~(NSUInteger)NSBackwardsSearch range:range];
    if (!found.length) break;
    [_owner replaceCharactersInRange:found withString:with];
    NSUInteger end = NSMaxRange(range) - found.length;
    range.location = found.location, range.length = end - found.location;
    range.location += with.length;
  }
  [_owner endEditing];
  return count;
}
@end

// ---- CFAttributedString ----
CFAttributedStringRef CFAttributedStringCreate(CFAllocatorRef alloc, CFStringRef string, CFDictionaryRef attributes) {
  return (CFAttributedStringRef)CFBridgingRetain([[NSAttributedString alloc]
      initWithString:(__bridge NSString *)string
          attributes:(__bridge NSDictionary *)attributes]);
}
CFMutableAttributedStringRef CFAttributedStringCreateMutable(CFAllocatorRef alloc, CFIndex most) {
  return (CFMutableAttributedStringRef)CFBridgingRetain([[NSMutableAttributedString alloc] init]);
}
CFMutableAttributedStringRef CFAttributedStringCreateMutableCopy(CFAllocatorRef alloc, CFIndex most,
                                                                 CFAttributedStringRef s) {
  return (CFMutableAttributedStringRef)CFBridgingRetain([(__bridge NSAttributedString *)s mutableCopy]);
}
CFAttributedStringRef CFAttributedStringCreateCopy(CFAllocatorRef alloc, CFAttributedStringRef s) {
  return (CFAttributedStringRef)CFBridgingRetain([(__bridge NSAttributedString *)s copy]);
}
CFAttributedStringRef CFAttributedStringCreateWithSubstring(CFAllocatorRef alloc, CFAttributedStringRef s,
                                                            CFRange range) {
  return (CFAttributedStringRef)CFBridgingRetain(
      [(__bridge NSAttributedString *)s attributedSubstringFromRange:NSMakeRange(range.location, range.length)]);
}
CFStringRef CFAttributedStringGetString(CFAttributedStringRef s) {
  return (__bridge CFStringRef)((__bridge NSAttributedString *)s).string;
}
CFIndex CFAttributedStringGetLength(CFAttributedStringRef s) { return ((__bridge NSAttributedString *)s).length; }
CFDictionaryRef CFAttributedStringGetAttributes(CFAttributedStringRef s, CFIndex index, CFRange *range) {
  NSRange r;
  CFDictionaryRef d =
      (__bridge CFDictionaryRef)[(__bridge NSAttributedString *)s attributesAtIndex:index effectiveRange:&r];
  if (range) *range = CFRangeMake(r.location, r.length);
  return d;
}
CFTypeRef CFAttributedStringGetAttribute(CFAttributedStringRef s, CFIndex index, CFStringRef name, CFRange *range) {
  NSRange r;
  CFTypeRef v = (__bridge CFTypeRef)[(__bridge NSAttributedString *)s attribute:(__bridge NSString *)name atIndex:index
                                                                 effectiveRange:&r];
  if (range) *range = CFRangeMake(r.location, r.length);
  return v;
}
void CFAttributedStringReplaceString(CFMutableAttributedStringRef s, CFRange range, CFStringRef string) {
  [(__bridge NSMutableAttributedString *)s replaceCharactersInRange:NSMakeRange(range.location, range.length)
                                                         withString:(__bridge NSString *)string];
}
void CFAttributedStringReplaceAttributedString(CFMutableAttributedStringRef s, CFRange range,
                                               CFAttributedStringRef other) {
  [(__bridge NSMutableAttributedString *)s replaceCharactersInRange:NSMakeRange(range.location, range.length)
                                               withAttributedString:(__bridge NSAttributedString *)other];
}
void CFAttributedStringSetAttributes(CFMutableAttributedStringRef s, CFRange range, CFDictionaryRef attributes,
                                     Boolean clear) {
  NSMutableAttributedString *a = (__bridge NSMutableAttributedString *)s;
  NSRange r = NSMakeRange(range.location, range.length);
  if (clear) [a setAttributes:(__bridge NSDictionary *)attributes range:r];
  else [a addAttributes:(__bridge NSDictionary *)attributes range:r];
}
void CFAttributedStringSetAttribute(CFMutableAttributedStringRef s, CFRange range, CFStringRef name, CFTypeRef value) {
  [(__bridge NSMutableAttributedString *)s addAttribute:(__bridge NSString *)name
                                                  value:(__bridge id)value
                                                  range:NSMakeRange(range.location, range.length)];
}
void CFAttributedStringRemoveAttribute(CFMutableAttributedStringRef s, CFRange range, CFStringRef name) {
  [(__bridge NSMutableAttributedString *)s removeAttribute:(__bridge NSString *)name
                                                     range:NSMakeRange(range.location, range.length)];
}
void CFAttributedStringBeginEditing(CFMutableAttributedStringRef s) {
  [(__bridge NSMutableAttributedString *)s beginEditing];
}
void CFAttributedStringEndEditing(CFMutableAttributedStringRef s) {
  [(__bridge NSMutableAttributedString *)s endEditing];
}
@implementation __NSLocalizedNumberFormatRule
+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)automatic { return [[self alloc] init]; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [self init]; }
- (void)encodeWithCoder:(NSCoder *)coder {}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)other { return [other isKindOfClass:[__NSLocalizedNumberFormatRule class]]; }
- (NSUInteger)hash { return 1; }
@end
