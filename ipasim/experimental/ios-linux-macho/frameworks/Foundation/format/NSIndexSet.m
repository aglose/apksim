#import "Foundation/Foundation_Private.h"

// Sorted, disjoint, never adjacent ranges.
@interface NSIndexSet () {
 @package
  NSRange *_ranges;
  NSUInteger _n, _capacity, _total;
}
@end

@implementation NSIndexSet

static void check_range(id self, SEL cmd, NSRange r) {
  if (r.length && (r.location >= NSNotFound || r.length > NSNotFound - r.location))
    APXRaise(NSRangeException, @"*** %@: Range %@ exceeds maximum index value of NSNotFound - 1",
             APXMethodName(self, cmd), NSStringFromRange(r));
}

// The first range that ends after index.
static NSUInteger find(const NSIndexSet *s, NSUInteger index) {
  NSUInteger lo = 0, hi = s->_n;
  while (lo < hi) {
    NSUInteger mid = (lo + hi) / 2;
    if (NSMaxRange(s->_ranges[mid]) <= index) lo = mid + 1;
    else hi = mid;
  }
  return lo;
}

// Replaces count ranges at i by the given ones.
static void splice(NSIndexSet *s, NSUInteger i, NSUInteger count, const NSRange *with, NSUInteger n) {
  NSUInteger size = s->_n - count + n;
  if (size > s->_capacity) {
    s->_capacity = MAX(size, s->_capacity * 2);
    s->_ranges = realloc(s->_ranges, s->_capacity * sizeof(NSRange));
  }
  for (NSUInteger k = 0; k < count; k++) s->_total -= s->_ranges[i + k].length;
  memmove(s->_ranges + i + n, s->_ranges + i + count, (s->_n - i - count) * sizeof(NSRange));
  for (NSUInteger k = 0; k < n; k++) s->_ranges[i + k] = with[k], s->_total += with[k].length;
  s->_n = size;
}

static void add_range(NSIndexSet *s, NSRange r) {
  if (!r.length) return;
  NSUInteger i = r.location ? find(s, r.location - 1) : 0, end = i;
  while (end < s->_n && s->_ranges[end].location <= NSMaxRange(r)) {
    NSUInteger last = MAX(NSMaxRange(r), NSMaxRange(s->_ranges[end]));
    r.location = MIN(r.location, s->_ranges[end].location);
    r.length = last - r.location;
    end++;
  }
  splice(s, i, end - i, &r, 1);
}

static void remove_range(NSIndexSet *s, NSRange r) {
  if (!r.length) return;
  NSUInteger i = find(s, r.location), end = i, n = 0;
  NSRange left[2];
  while (end < s->_n && s->_ranges[end].location < NSMaxRange(r)) {
    NSRange a = s->_ranges[end++];
    if (a.location < r.location) left[n++] = NSMakeRange(a.location, r.location - a.location);
    if (NSMaxRange(a) > NSMaxRange(r)) left[n++] = NSMakeRange(NSMaxRange(r), NSMaxRange(a) - NSMaxRange(r));
  }
  if (end > i) splice(s, i, end - i, left, n);
}

+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)indexSet { return [[self alloc] init]; }
+ (instancetype)indexSetWithIndex:(NSUInteger)value { return [[self alloc] initWithIndex:value]; }
+ (instancetype)indexSetWithIndexesInRange:(NSRange)range { return [[self alloc] initWithIndexesInRange:range]; }
- (instancetype)init { return [super init]; }
- (instancetype)initWithIndexesInRange:(NSRange)range {
  if ((self = [super init])) {
    check_range(self, _cmd, range);
    add_range(self, range);
  }
  return self;
}
- (instancetype)initWithIndex:(NSUInteger)value { return [self initWithIndexesInRange:NSMakeRange(value, 1)]; }
- (instancetype)initWithIndexSet:(NSIndexSet *)other {
  if ((self = [super init]) && other) splice(self, 0, 0, other->_ranges, other->_n);
  return self;
}
- (void)dealloc { free(_ranges); }

- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [super init])) return nil;
  NSData *d = [coder decodeObjectOfClass:[NSData class] forKey:@"APXRanges"];
  const NSUInteger *p = d.bytes;
  for (NSUInteger i = 0; i + 1 < d.length / sizeof(NSUInteger); i += 2) add_range(self, NSMakeRange(p[i], p[i + 1]));
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:[NSData dataWithBytes:_ranges length:_n * sizeof(NSRange)] forKey:@"APXRanges"];
}
- (id)copyWithZone:(NSZone *)zone {
  if (![self isKindOfClass:[NSMutableIndexSet class]]) return self;
  return [[NSIndexSet alloc] initWithIndexSet:self];
}
- (id)mutableCopyWithZone:(NSZone *)zone { return [[NSMutableIndexSet alloc] initWithIndexSet:self]; }

- (BOOL)isEqualToIndexSet:(NSIndexSet *)other {
  return other && other->_n == _n && !memcmp(other->_ranges, _ranges, _n * sizeof(NSRange));
}
- (BOOL)isEqual:(id)object {
  return object == self || ([object isKindOfClass:[NSIndexSet class]] && [self isEqualToIndexSet:object]);
}
- (NSUInteger)hash { return _n ? _total + self.firstIndex * 31 + self.lastIndex * 961 : 0; }
- (NSString *)description {
  NSMutableString *s = [NSMutableString stringWithFormat:@"<%@: %p>", [self class], self];
  if (!_n) return [s stringByAppendingString:@"(no indexes)"];
  [s appendFormat:@"[number of indexes: %lu (in %lu ranges), indexes: (", _total, _n];
  for (NSUInteger i = 0; i < _n; i++) {
    if (i) [s appendString:@" "];
    if (_ranges[i].length == 1) [s appendFormat:@"%lu", _ranges[i].location];
    else [s appendFormat:@"%lu-%lu", _ranges[i].location, NSMaxRange(_ranges[i]) - 1];
  }
  [s appendString:@")]"];
  return s;
}

- (NSUInteger)count { return _total; }
// Swift's IndexSet reads the ranges with these.
- (NSUInteger)rangeCount { return _n; }
- (NSRange)rangeAtIndex:(NSUInteger)i {
  if (i >= _n) APXRaise(NSRangeException, @"*** %@: index %lu beyond bounds", APXMethodName(self, _cmd), (unsigned long)i);
  return _ranges[i];
}
- (NSUInteger)_indexOfRangeContainingIndex:(NSUInteger)value {
  NSUInteger i = find(self, value);
  return i < _n && _ranges[i].location <= value ? i : NSNotFound;
}
- (NSUInteger)firstIndex { return _n ? _ranges[0].location : NSNotFound; }
- (NSUInteger)lastIndex { return _n ? NSMaxRange(_ranges[_n - 1]) - 1 : NSNotFound; }
- (NSUInteger)indexGreaterThanOrEqualToIndex:(NSUInteger)value {
  NSUInteger i = find(self, value);
  return i == _n ? NSNotFound : MAX(value, _ranges[i].location);
}
- (NSUInteger)indexGreaterThanIndex:(NSUInteger)value {
  return value >= NSNotFound ? NSNotFound : [self indexGreaterThanOrEqualToIndex:value + 1];
}
- (NSUInteger)indexLessThanOrEqualToIndex:(NSUInteger)value {
  NSUInteger i = find(self, value);
  if (i < _n && _ranges[i].location <= value) return value;
  return i ? NSMaxRange(_ranges[i - 1]) - 1 : NSNotFound;
}
- (NSUInteger)indexLessThanIndex:(NSUInteger)value {
  return value ? [self indexLessThanOrEqualToIndex:value - 1] : NSNotFound;
}
- (NSUInteger)getIndexes:(NSUInteger *)buffer maxCount:(NSUInteger)size inIndexRange:(NSRangePointer)range {
  NSRange r = range ? *range : NSMakeRange(0, NSNotFound);
  NSUInteger got = 0, next = r.location;
  for (NSUInteger i = find(self, r.location); i < _n && got < size && _ranges[i].location < NSMaxRange(r); i++)
    for (next = MAX(next, _ranges[i].location); got < size && next < MIN(NSMaxRange(_ranges[i]), NSMaxRange(r)); next++)
      buffer[got++] = next;
  if (range) *range = NSMakeRange(next, NSMaxRange(r) > next && got == size ? NSMaxRange(r) - next : 0);
  return got;
}
- (NSUInteger)countOfIndexesInRange:(NSRange)range {
  NSUInteger count = 0;
  for (NSUInteger i = find(self, range.location); i < _n && _ranges[i].location < NSMaxRange(range); i++)
    count += NSIntersectionRange(_ranges[i], range).length;
  return count;
}
- (BOOL)containsIndex:(NSUInteger)value {
  NSUInteger i = find(self, value);
  return i < _n && _ranges[i].location <= value;
}
- (BOOL)containsIndexesInRange:(NSRange)range {
  if (!range.length) return NO;
  NSUInteger i = find(self, range.location);
  return i < _n && _ranges[i].location <= range.location && NSMaxRange(_ranges[i]) >= NSMaxRange(range);
}
- (BOOL)containsIndexes:(NSIndexSet *)other {
  for (NSUInteger i = 0; i < other->_n; i++)
    if (![self containsIndexesInRange:other->_ranges[i]]) return NO;
  return YES;
}
- (BOOL)intersectsIndexesInRange:(NSRange)range {
  NSUInteger i = find(self, range.location);
  return range.length && i < _n && _ranges[i].location < NSMaxRange(range);
}

- (void)enumerateRangesInRange:(NSRange)range
                       options:(NSEnumerationOptions)opts
                    usingBlock:(void(NS_NOESCAPE ^)(NSRange range, BOOL *stop))block {
  // The block may change a mutable set: go by a copy.
  NSIndexSet *s = [self copy];
  NSUInteger first = find(s, range.location), last = first;
  while (last < s->_n && s->_ranges[last].location < NSMaxRange(range)) last++;
  BOOL stop = NO;
  for (NSUInteger k = 0; k < last - first && !stop; k++)
    block(NSIntersectionRange(s->_ranges[opts & NSEnumerationReverse ? last - 1 - k : first + k], range), &stop);
}
- (void)enumerateRangesUsingBlock:(void(NS_NOESCAPE ^)(NSRange range, BOOL *stop))block {
  [self enumerateRangesInRange:NSMakeRange(0, NSNotFound) options:0 usingBlock:block];
}
- (void)enumerateRangesWithOptions:(NSEnumerationOptions)opts
                        usingBlock:(void(NS_NOESCAPE ^)(NSRange range, BOOL *stop))block {
  [self enumerateRangesInRange:NSMakeRange(0, NSNotFound) options:opts usingBlock:block];
}
- (void)enumerateIndexesInRange:(NSRange)range
                        options:(NSEnumerationOptions)opts
                     usingBlock:(void(NS_NOESCAPE ^)(NSUInteger idx, BOOL *stop))block {
  [self enumerateRangesInRange:range options:opts usingBlock:^(NSRange r, BOOL *stop) {
    for (NSUInteger k = 0; k < r.length && !*stop; k++)
      block(opts & NSEnumerationReverse ? NSMaxRange(r) - 1 - k : r.location + k, stop);
  }];
}
- (void)enumerateIndexesUsingBlock:(void(NS_NOESCAPE ^)(NSUInteger idx, BOOL *stop))block {
  [self enumerateIndexesInRange:NSMakeRange(0, NSNotFound) options:0 usingBlock:block];
}
- (void)enumerateIndexesWithOptions:(NSEnumerationOptions)opts
                         usingBlock:(void(NS_NOESCAPE ^)(NSUInteger idx, BOOL *stop))block {
  [self enumerateIndexesInRange:NSMakeRange(0, NSNotFound) options:opts usingBlock:block];
}

- (NSUInteger)indexInRange:(NSRange)range
                   options:(NSEnumerationOptions)opts
               passingTest:(BOOL(NS_NOESCAPE ^)(NSUInteger idx, BOOL *stop))predicate {
  __block NSUInteger found = NSNotFound;
  [self enumerateIndexesInRange:range options:opts usingBlock:^(NSUInteger i, BOOL *stop) {
    if (predicate(i, stop)) found = i, *stop = YES;
  }];
  return found;
}
- (NSUInteger)indexPassingTest:(BOOL(NS_NOESCAPE ^)(NSUInteger idx, BOOL *stop))predicate {
  return [self indexInRange:NSMakeRange(0, NSNotFound) options:0 passingTest:predicate];
}
- (NSUInteger)indexWithOptions:(NSEnumerationOptions)opts
                   passingTest:(BOOL(NS_NOESCAPE ^)(NSUInteger idx, BOOL *stop))predicate {
  return [self indexInRange:NSMakeRange(0, NSNotFound) options:opts passingTest:predicate];
}
- (NSIndexSet *)indexesInRange:(NSRange)range
                       options:(NSEnumerationOptions)opts
                   passingTest:(BOOL(NS_NOESCAPE ^)(NSUInteger idx, BOOL *stop))predicate {
  NSMutableIndexSet *out = [NSMutableIndexSet indexSet];
  [self enumerateIndexesInRange:range options:opts usingBlock:^(NSUInteger i, BOOL *stop) {
    if (predicate(i, stop)) add_range(out, NSMakeRange(i, 1));
  }];
  return [out copy];
}
- (NSIndexSet *)indexesPassingTest:(BOOL(NS_NOESCAPE ^)(NSUInteger idx, BOOL *stop))predicate {
  return [self indexesInRange:NSMakeRange(0, NSNotFound) options:0 passingTest:predicate];
}
- (NSIndexSet *)indexesWithOptions:(NSEnumerationOptions)opts
                       passingTest:(BOOL(NS_NOESCAPE ^)(NSUInteger idx, BOOL *stop))predicate {
  return [self indexesInRange:NSMakeRange(0, NSNotFound) options:opts passingTest:predicate];
}
@end

@implementation NSMutableIndexSet
- (void)addIndexes:(NSIndexSet *)other {
  if (other == self) return;
  for (NSUInteger i = 0; i < (other ? other->_n : 0); i++) add_range(self, other->_ranges[i]);
}
- (void)removeIndexes:(NSIndexSet *)other {
  if (other == self) return [self removeAllIndexes];
  for (NSUInteger i = 0; i < (other ? other->_n : 0); i++) remove_range(self, other->_ranges[i]);
}
- (void)removeAllIndexes { _n = _total = 0; }
- (void)addIndex:(NSUInteger)value { [self addIndexesInRange:NSMakeRange(value, 1)]; }
- (void)removeIndex:(NSUInteger)value { [self removeIndexesInRange:NSMakeRange(value, 1)]; }
- (void)addIndexesInRange:(NSRange)range {
  check_range(self, _cmd, range);
  add_range(self, range);
}
- (void)removeIndexesInRange:(NSRange)range {
  check_range(self, _cmd, range);
  remove_range(self, range);
}
- (void)shiftIndexesStartingAtIndex:(NSUInteger)index by:(NSInteger)delta {
  if (!delta) return;
  NSMutableIndexSet *out = [NSMutableIndexSet indexSet];
  NSUInteger down = delta < 0 ? (NSUInteger)-delta : 0;
  for (NSUInteger i = 0; i < _n; i++) {
    NSRange r = _ranges[i];
    // What lies before index stays (a shift down overwrites the last |delta| of it), the rest moves.
    NSUInteger keep = down > index ? 0 : index - down;
    if (r.location < keep) add_range(out, NSMakeRange(r.location, MIN(NSMaxRange(r), keep) - r.location));
    if (NSMaxRange(r) > index) {
      NSUInteger from = MAX(r.location, index), to = NSMaxRange(r);
      if (delta > 0) add_range(out, NSMakeRange(from + delta, to - from));
      else if (to > down) add_range(out, NSMakeRange(from > down ? from - down : 0, to - MAX(from, down)));
    }
  }
  _n = _total = 0;
  splice(self, 0, 0, out->_ranges, out->_n);
}
@end
