#import "Stream.h"
#import "SoundOutput.h"
#import "SoundReader.h"
#import "AudioFile_Private.h"
#import <CommonCrypto/CommonCrypto.h>

static NSError *unreadable(void) { return ApxMediaError(AVErrorFileFailedToParse, @"Cannot Open", @"This media may be damaged."); }
// More than these is no playlist, key, header or segment, but an attack on the memory or the disk.
static const size_t MOST_NAMES = 512 << 20;
static NSError *lockedError(void) { return ApxMediaError(AVErrorContentIsProtected, @"Cannot Open", @"This content is protected."); }

@implementation ApxStreamSegment
@end
@implementation ApxStreamDates
- (BOOL)isEqual:(ApxStreamDates *)o {
  return [o isKindOfClass:ApxStreamDates.class] && [_id isEqual:o->_id] && [_says isEqual:o->_says] && (_until == o->_until || (isnan(_until) && isnan(o->_until)));
}
- (NSUInteger)hash { return _id.hash; }
@end
@implementation ApxStreamNote
@end
@implementation ApxRendition
@end

// ---- Variants: what the first playlist says of them ----
@interface AVAssetVariantVideoAttributes ()
- (instancetype)_initApx;
@property (nonatomic, readwrite) CGSize presentationSize;
@property (nonatomic, readwrite) double nominalFrameRate;
@property (nonatomic, readwrite) NSArray<NSNumber *> *codecTypes;
@end
@interface AVAssetVariant ()
- (instancetype)_initApx;
@property (nonatomic, readwrite) double peakBitRate, averageBitRate;
@property (nonatomic, readwrite) AVAssetVariantVideoAttributes *videoAttributes;
@end
@implementation AVAssetVariantVideoAttributes
- (instancetype)_initApx { return [super init]; }
@end
@implementation AVAssetVariant
- (instancetype)_initApx { return [super init]; }
@end
static BOOL isPicture(uint32_t code) { return code == 'avc1' || code == 'avc3' || code == 'hvc1' || code == 'hev1' || code == 'dvh1' || code == 'dvhe'; }
static AVAssetVariant *variantOf(const ApxVariant *v) {
  AVAssetVariant *a = [[AVAssetVariant alloc] _initApx];
  a.peakBitRate = v->peak;
  a.averageBitRate = v->average;
  NSMutableArray *codecs = [NSMutableArray array];
  for (NSString *one in [@(v->codecs ?: "") componentsSeparatedByString:@","]) {
    const char *c = [one stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].UTF8String;
    uint32_t code = strlen(c) >= 4 ? (uint32_t)(uint8_t)c[0] << 24 | (uint32_t)(uint8_t)c[1] << 16 | (uint32_t)(uint8_t)c[2] << 8 | (uint8_t)c[3] : 0;
    if (isPicture(code)) [codecs addObject:@(code)];
  }
  if (codecs.count || v->width) {
    a.videoAttributes = [[AVAssetVariantVideoAttributes alloc] _initApx];
    a.videoAttributes.presentationSize = CGSizeMake(v->width, v->height);
    a.videoAttributes.nominalFrameRate = v->rate;
    a.videoAttributes.codecTypes = codecs;
  }
  return a;
}

// ---- Playlists ----
@interface ApxStream ()
- (ApxMediaSource *)sourceOf:(NSURL *)url most:(int64_t)most;
- (void)count:(int)requests bytes:(int64_t)bytes;
- (ApxRequest *)about:(uint32_t)kind for:(ApxStreamSegment *)segment;
@end
@implementation ApxStream {
  double _begin;    // as EXT-X-START has it: from the beginning, or from the end when it is negative; NAN: it is not there
  NSArray<ApxStreamSegment *> *_segments;  // with _ended and the counters under @synchronized(self)
  NSArray<ApxStreamDates *> *_dates;  // as _segments
  BOOL _ended, _cancelled;
  ApxMediaSource *(^_source)(NSURL *);
  ApxMediaSource *_now;
  int _requests;
  int64_t _transferred;
  ApxPlaylist *_master;  // the first playlist, when it has variants
  NSURL *_masterURL;
  NSArray<ApxRendition *> *_renditions;  // all of them
  int _variant;          // of _master; -1: none so far
  double _wishPeak;
  CGSize _wishSize;
  uint32_t _own;         // of a rendition: its kind
  __weak ApxStream *_parent;  // of a rendition: the stream that it belongs to
  NSLock *_opening;           // of a rendition, for the next two
  int _opened;                // 1: fine, -1: not
  double _renewed;
}
- (void)dealloc { ApxPlaylistFree(_master); }
- (instancetype)initWithURL:(NSURL *)url source:(ApxMediaSource *(^)(NSURL *))source {
  if ((self = [super init])) {
    _url = url;
    _source = [source copy];
    _begin = _zero = NAN;
    _variant = -1;
    _peak = _average = -1;
    _variants = @[];
  }
  return self;
}
- (ApxMediaSource *)sourceOf:(NSURL *)url most:(int64_t)most {
  ApxMediaSource *s = _source(url);
  s->_most = most;
  return s;
}
// UNDOCUMENTED: what kind of media the segments of a variant have. Here "muxed", unless its sound has a playlist of its own.
- (ApxRequest *)about:(uint32_t)kind for:(ApxStreamSegment *)s {
  ApxRequest *r = [ApxRequest new];
  r->_kind = kind;
  r->_index = _url;
  r->_seconds = s ? s->_seconds : 0;
  r->_rate = _peak;
  r->_grows = !self.ended;
  r->_media = _own;
  if (!_own) for (ApxRendition *one in [self renditionsOf:'soun']) if (one->_stream) r->_media = 'vide';
  return r;
}
- (AVAssetVariant *)present {
  @synchronized(self) {
    return _variant >= 0 && (NSUInteger)_variant < _variants.count ? _variants[(NSUInteger)_variant] : nil;
  }
}
- (void)count:(int)requests bytes:(int64_t)bytes {
  @synchronized(self) {
    _requests += requests;
    _transferred += bytes;
  }
}
- (int)requests:(int64_t *)bytes {
  @synchronized(self) {
    int all = _requests;
    *bytes = _transferred;
    for (ApxRendition *r in _renditions) {
      int64_t more = 0;
      all += [r->_stream requests:&more];
      *bytes += more;
    }
    return all;
  }
}
- (void)cancel {
  ApxMediaSource *s;
  @synchronized(self) {
    _cancelled = YES;
    s = _now;
  }
  [s cancel];
  for (ApxRendition *r in _renditions) [r->_stream cancel];
}
- (BOOL)ended {
  @synchronized(self) {
    return _ended;
  }
}
- (double)from {
  @synchronized(self) {
    return _segments.count ? _segments[0]->_start : 0;
  }
}
- (double)until {
  @synchronized(self) {
    return _segments.count ? _segments.lastObject->_start + _segments.lastObject->_seconds : 0;
  }
}
- (ApxStreamSegment *)segmentAt:(double)seconds {
  @synchronized(self) {
    NSUInteger low = 0, high = _segments.count;  // the last one that is not later
    if (!high) return nil;
    while (high - low > 1) {
      NSUInteger middle = low + (high - low) / 2;
      if (_segments[middle]->_start <= seconds + 1e-6) low = middle;
      else high = middle;
    }
    return _segments[low];
  }
}
- (ApxStreamSegment *)behind:(int64_t)number {
  @synchronized(self) {
    NSUInteger i = _segments.count ? (NSUInteger)MAX(0, number + 1 - _segments[0]->_number) : 0;  // the numbers go on without a hole
    while (i < _segments.count && _segments[i]->_missing) i++;
    return i < _segments.count ? _segments[i] : nil;
  }
}
- (ApxStreamSegment *)before:(int64_t)number {
  @synchronized(self) {
    if (!_segments.count) return nil;
    for (int64_t i = MIN(number - _segments[0]->_number, (int64_t)_segments.count) - 1; i >= 0; i--)
      if (!_segments[(NSUInteger)i]->_missing) return _segments[(NSUInteger)i];
    return nil;
  }
}
- (NSArray<ApxStreamDates *> *)dates {
  @synchronized(self) {
    return _dates ?: @[];
  }
}
- (double)dateAt:(double)seconds {
  ApxStreamSegment *s = [self segmentAt:seconds];
  return s ? s->_date + seconds - s->_start : NAN;
}
- (double)placeOf:(double)date {
  @synchronized(self) {
    ApxStreamSegment *best = nil;  // the last one that is not later; dates may jump back
    for (ApxStreamSegment *s in _segments) if (s->_date <= date + 1e-6 && (!best || s->_date >= best->_date)) best = s;
    if (!best || (best == _segments.lastObject && date > best->_date + best->_seconds + 1e-6)) return NAN;
    return best->_start + MAX(0, MIN(best->_seconds, date - best->_date));
  }
}
static id valueOf(const ApxPlaylistAttribute *a) {
  if (a->quoted) return @(a->value) ?: @"";
  if (a->value[0] == '0' && (a->value[1] == 'x' || a->value[1] == 'X')) {
    NSMutableData *d = [NSMutableData data];
    unsigned byte;
    const char *s = a->value + 2;
    if (strlen(s) % 2) return @(a->value);
    for (; *s; s += 2) {
      if (!isxdigit((uint8_t)s[0]) || !isxdigit((uint8_t)s[1]) || sscanf(s, "%2x", &byte) != 1) return @(a->value) ?: @"";
      uint8_t b = (uint8_t)byte;
      [d appendBytes:&b length:1];
    }
    return [d copy];
  }
  char *end = NULL;
  double v = strtod(a->value, &end);
  return end != a->value && !*end && isfinite(v) ? @(v) : (id)(@(a->value) ?: @"");
}
// The date ranges of a playlist. Those of an earlier one stay as long as they say something about what can still be played. Locked.
- (void)takeDates:(const ApxPlaylist *)p {
  if (!p->rangeCount && !_dates.count) return;
  NSMutableArray<ApxStreamDates *> *all = [NSMutableArray array];
  NSMutableDictionary<NSString *, ApxStreamDates *> *known = [NSMutableDictionary dictionary];
  for (int i = 0; i < p->rangeCount && known.count < 10000; i++) @autoreleasepool {
    const ApxDateRange *r = p->ranges + i;
    NSString *name = @(r->id);
    ApxStreamDates *one = name ? known[name] : nil;
    if (!name || (!one && isnan(r->from))) continue;  // the first one of an ID has to say when it begins
    if (!one) {
      one = [ApxStreamDates new];
      one->_id = name;
      one->_from = r->from;
      one->_until = one->_planned = NAN;
      one->_says = [NSMutableDictionary dictionary];
      known[name] = one;
      [all addObject:one];
    }
    if (r->label) one->_label = @(r->label);
    if (!isnan(r->until)) one->_until = r->until;
    if (!isnan(r->planned)) one->_planned = r->planned;
    one->_onNext |= r->onNext;
    for (int k = 0; k < r->count; k++) {
      const ApxPlaylistAttribute *a = p->attributes + r->first + k;
      NSString *key = @(a->name);
      if (key) one->_says[key] = valueOf(a);
    }
    if (isnan(r->until) && isnan(one->_until)) {  // DURATION in a tag of its own, without the beginning
      NSNumber *seconds = one->_says[@"DURATION"];
      if ([seconds isKindOfClass:NSNumber.class] && seconds.doubleValue >= 0) one->_until = one->_from + seconds.doubleValue;
    }
  }
  double begins = _segments.count ? _segments[0]->_date : NAN;
  NSMutableArray *old = [NSMutableArray array];
  for (ApxStreamDates *d in _dates) if (!known[d->_id] && !((isnan(d->_until) ? d->_from : d->_until) < begins)) [old addObject:d];
  NSArray *both = [old arrayByAddingObjectsFromArray:all];
  if (both.count > 10000) both = [both subarrayWithRange:NSMakeRange(both.count - 10000, 10000)];  // without dates of segments nothing says which are over
  // Those that end with the next one of their class, from the last one to the first.
  NSMutableDictionary<NSString *, ApxStreamDates *> *last = [NSMutableDictionary dictionary], *beyond = [NSMutableDictionary dictionary];
  for (ApxStreamDates *d in [both sortedArrayUsingComparator:^NSComparisonResult(ApxStreamDates *a, ApxStreamDates *b) { return a->_from < b->_from ? NSOrderedDescending : a->_from > b->_from ? NSOrderedAscending : NSOrderedSame; }]) {
    NSString *label = d->_label;
    if (!label) continue;
    ApxStreamDates *l = last[label];
    if (l && l->_from > d->_from) beyond[label] = l;
    last[label] = d;
    if (d->_onNext && known[d->_id] == d) d->_until = beyond[label] ? beyond[label]->_from : NAN;
  }
  _dates = both;
}
static NSURL *urlOf(const char *text, NSURL *base) {  // nil: it is none, or none that this playlist may name
  NSString *name = text ? @(text) : nil;
  NSURL *url = name ? [NSURL URLWithString:name relativeToURL:base].absoluteURL : nil;
  if (!url.isFileURL || base.isFileURL) return url;
  apx_gap("AVFoundation: a file of the device that a playlist from elsewhere names (it is not read)");
  return nil;
}
// All names of one list, each made once, however many segments share it. nil: they are too much for anybody's memory.
static NSArray *urlsOf(int count, NSURL *base, size_t *room, const char *(^name)(int)) {
  NSMutableArray *all = [NSMutableArray array];
  for (int i = 0; i < count; i++) @autoreleasepool {
    const char *text = name(i);
    size_t size = 2 * ((text ? strlen(text) : 0) + base.absoluteString.length) + 200;
    if (size > *room) return nil;
    *room -= size;
    [all addObject:urlOf(text, base) ?: (id)NSNull.null];
  }
  return all;
}
static NSURL *urlAt(NSArray *all, int i) { return i < 0 || all[(NSUInteger)i] == NSNull.null ? nil : all[(NSUInteger)i]; }
static NSData *ivOf(const ApxPlaylistKey *k, int64_t number) {
  uint8_t iv[16] = {0};
  if (k->hasIV) memcpy(iv, k->iv, 16);
  else for (int b = 0; b < 8; b++) iv[15 - b] = (uint8_t)((uint64_t)number >> b * 8);
  return [NSData dataWithBytes:iv length:16];
}

- (void)lockedBy:(const ApxPlaylistKey *)k {
  _locked = YES;
  if (!_lockedBy && k->uri) _lockedBy = @(k->uri);
}
// Takes over a playlist of segments. Those that are known already keep their places in the film.
- (NSError *)take:(const ApxPlaylist *)p base:(NSURL *)base {
  if (!p->segmentCount) return unreadable();
  size_t room = MOST_NAMES;
  NSArray *places = urlsOf(p->segmentCount, base, &room, ^(int i) { return p->segments[i].place.uri; });
  NSArray *maps = urlsOf(p->mapCount, base, &room, ^(int i) { return p->maps[i].place.uri; });
  NSArray *keys = urlsOf(p->keyCount, base, &room, ^(int i) { return p->keys[i].uri; });
  if (!places || !maps || !keys) return unreadable();
  NSMutableArray<ApxStreamSegment *> *all = [NSMutableArray array];
  ApxStream *parent = _parent;
  double end = parent.until;  // before the lock: this one is asked for its numbers under the parent's
  @synchronized(self) {
    double start = 0, dates = NAN;
    if (parent && !_segments && !p->ended) start = MAX(0, end - p->seconds);  // what still grows is taken to end together with the film
    ApxStreamSegment *old = _segments.firstObject, *last = _segments.lastObject;
    int64_t first = p->segments[0].number, end = p->segments[p->segmentCount - 1].number;
    BOOL same = old && first <= last->_number && end >= old->_number;  // there are segments in both
    if (same) {
      // One that knows less than the last one is older: a server may have several copies, and answers may overtake each other.
      if (!p->ended && (end < last->_number || (end == last->_number && first < old->_number))) return nil;
      int64_t both = MAX(first, old->_number);
      ApxStreamSegment *there = _segments[(NSUInteger)(both - old->_number)];
      start = there->_start - p->segments[both - first].start;
      dates = there->_date - there->_start;  // the tag that says it may be gone from the playlist by now
    } else if (old) {
      start = last->_start + last->_seconds + MAX(0, first - last->_number - 1) * _target;  // others, or some were missed
    }
    for (int i = 0; i < p->segmentCount; i++) @autoreleasepool {
      const ApxSegment *s = p->segments + i;
      if (start + s->start < -1e-6 && i + 1 < p->segmentCount) continue;  // before the beginning of the film, as it was when somebody came
      ApxStreamSegment *one = [ApxStreamSegment new];
      one->_number = s->number;
      one->_turn = s->turn;
      one->_start = MAX(0, start + s->start);
      one->_seconds = s->seconds;
      one->_date = isnan(s->date) ? dates + one->_start : s->date + (one->_start - start - s->start);
      one->_url = urlAt(places, i);
      one->_at = s->place.at;
      one->_length = s->place.length;
      one->_missing = s->missing || !one->_url;
      if (s->map >= 0) {
        const ApxPlaylistMap *m = p->maps + s->map;
        one->_map = urlAt(maps, s->map);
        one->_mapAt = m->place.at;
        one->_mapLength = m->place.length;
        if (!one->_map) one->_missing = YES;
        if (m->key >= 0) {
          const ApxPlaylistKey *k = p->keys + m->key;
          if (k->method != ApxKeyWhole) [self lockedBy:k];
          one->_mapKey = urlAt(keys, m->key);
          one->_mapIV = ivOf(k, s->number);
          if (!one->_mapKey) one->_missing = YES;
          if (!k->hasIV) apx_gap("AVFoundation: a locked EXT-X-MAP without an IV (RFC 8216 wants one; the segment's number is taken)");
        }
      }
      if (s->key >= 0) {
        const ApxPlaylistKey *k = p->keys + s->key;
        if (k->method != ApxKeyWhole) [self lockedBy:k];
        one->_key = urlAt(keys, s->key);
        one->_iv = ivOf(k, s->number);
        if (!one->_key) one->_missing = YES;
      }
      [all addObject:one];
    }
    _segments = all;
    [self takeDates:p];
    _target = p->target > 0 ? p->target : 1;
    _ended = p->ended;
  }
  return nil;
}
// Where to play from when nobody says it, by what is there now.
- (double)begin {
  double from = self.from, until = self.until;
  if (!isnan(_begin)) return MAX(from, MIN(until, _begin < 0 ? until + _begin : from + _begin));
  return self.ended ? from : self.live;
}
// RFC 8216, 6.3.3: no nearer to the end of what is still growing than three times the longest segment.
- (double)live {
  ApxStreamSegment *s = [self segmentAt:MAX(self.from, self.until - 3 * _target)];
  return s ? s->_start : 0;
}
- (NSData *)read:(NSURL **)url error:(NSError **)error {  // a whole playlist; the url is where it was in the end
  ApxMediaSource *s = [self sourceOf:*url most:ApxStreamMostText];
  s->_about = [self about:'list' for:nil];
  s->_hears = _hears;
  @synchronized(self) {
    _now = s;
    if (_cancelled) [s cancel];
  }
  NSData *all = [s open] && !s->_live ? [[s whole] copy] : nil;
  if (!all) *error = s->_error ?: unreadable();
  if (s->_final) *url = s->_final;
  [self count:s->_requests bytes:s->_transferred];
  [s close];
  return all;
}
- (ApxPlaylist *)parse:(NSData *)text from:(NSURL *)url {  // NULL: it is none
  ApxStream *parent = _parent;
  const ApxPlaylist *names = _master ?: parent ? parent->_master : NULL;
  ApxPlaylist *p = NULL;
  ApxPlaylistReadWith(text.bytes, text.length, names ? names->names : NULL, names ? names->nameCount : 0, url.query.UTF8String, &p);
  return p;
}
- (NSError *)takeText:(NSData *)text base:(NSURL *)base {
  ApxPlaylist *p = [self parse:text from:base];
  if (!p) return unreadable();
  NSError *wrong = p->master ? unreadable() : [self take:p base:base];
  if (!wrong) _begin = p->begin;
  ApxPlaylistFree(p);
  return wrong;
}
// Whether a variant's CODECS name only pictures that are played here, and that there is a decoder for, if there is one at all.
static BOOL plays(const ApxVariant *v) {
  const ApxMediaDecoder *d = apx_media_decoder();
  BOOL seen = NO, fine = NO;
  for (NSString *one in [@(v->codecs ?: "") componentsSeparatedByString:@","]) {
    NSString *code = [[one stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] componentsSeparatedByString:@"."].firstObject;
    // Pictures of kinds that are not played: AV1, VP8 and VP9, VVC, Dolby Vision on other ways than HEVC. What is not a picture does not decide.
    if ([@[ @"av01", @"vp08", @"vp09", @"vvc1", @"vvi1", @"dav1", @"dva1", @"dvav" ] containsObject:code]) return NO;
    if (code.length != 4) continue;
    const char *c = code.UTF8String;
    uint32_t number = strlen(c) == 4 ? (uint32_t)(uint8_t)c[0] << 24 | (uint32_t)(uint8_t)c[1] << 16 | (uint32_t)(uint8_t)c[2] << 8 | (uint8_t)c[3] : 0;
    if (!isPicture(number)) continue;
    seen = YES;
    fine = !d || d->can(number);
    if (!fine) return NO;
  }
  return !seen || fine;
}
// In which order variants are tried. The first one is what a phone begins with, as Apple's rules for authors say; the next one is for when that cannot
// be read. Limits are the app's: when the first one is beyond them it is the best within, and when none is, the smallest. Those that say themselves
// that their pictures are of a kind which is not played here come last.
- (NSArray<NSNumber *> *)order {
  double peak;
  CGSize size;
  @synchronized(self) {
    peak = _wishPeak;
    size = _wishSize;
  }
  const ApxPlaylist *p = _master;
  BOOL (^fits)(int) = ^BOOL(int i) {
    const ApxVariant *v = p->variants + i;
    return (peak <= 0 || v->peak <= peak) && (size.width <= 0 || v->width <= size.width) && (size.height <= 0 || v->height <= size.height);
  };
  NSMutableArray *all = [NSMutableArray array];
  for (int i = 0; i < p->variantCount; i++) [all addObject:@(i)];
  int (^class)(int) = ^int(int i) { return !plays(p->variants + i) ? 3 : !fits(i) ? 2 : i && !fits(0) ? 1 : 0; };
  NSMutableArray *classes = [NSMutableArray array];
  for (int i = 0; i < p->variantCount; i++) [classes addObject:@(class(i))];
  [all sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
    int x = a.intValue, y = b.intValue, first = [classes[(NSUInteger)x] intValue], second = [classes[(NSUInteger)y] intValue];
    if (first != second) return first < second ? NSOrderedAscending : NSOrderedDescending;
    double one = p->variants[x].peak, other = p->variants[y].peak;
    if (first == 1) return one > other ? NSOrderedAscending : one < other ? NSOrderedDescending : NSOrderedSame;
    if (first == 2) return one < other ? NSOrderedAscending : one > other ? NSOrderedDescending : NSOrderedSame;
    return NSOrderedSame;
  }];
  return all;
}
- (const ApxPlaylist *)master { return _master; }
- (int)variant { return _variant; }
- (BOOL)plays:(int)i { return plays(_master->variants + i); }
- (NSArray<ApxRendition *> *)renditions { @synchronized(self) { return _renditions; } }
- (NSArray<ApxStreamSegment *> *)segments { @synchronized(self) { return _segments; } }
- (NSError *)takeVariant:(int)i afresh:(BOOL)afresh {
  const ApxVariant *v = _master->variants + i;
  NSURL *url = urlOf(v->uri, _masterURL);
  NSError *wrong = url ? nil : unreadable();
  NSData *own = url ? [self read:&url error:&wrong] : nil;
  if (!own) return wrong ?: unreadable();
  ApxPlaylist *p = [self parse:own from:url];
  wrong = !p || p->master || !p->segmentCount ? unreadable() : nil;
  if (!wrong) {
    // A film that is whole has its beginning in each variant. What still grows keeps the places of the segments that both have.
    if (afresh && p->ended) @synchronized(self) { _segments = nil; }
    wrong = [self take:p base:url];
  }
  if (!wrong) {
    _begin = p->begin;
    @synchronized(self) {
      _url = url;
      _peak = v->peak;
      _average = v->average;
      _size = CGSizeMake(v->width, v->height);
      _variant = i;
    }
  }
  ApxPlaylistFree(p);
  return wrong;
}
static NSString *stringOf(const char *s) { return s ? @(s) : nil; }
- (void)readRenditions {
  NSMutableArray *all = [NSMutableArray array];
  for (int i = 0; i < _master->choiceCount && i < 1000; i++) {
    const ApxMediaChoice *c = _master->choices + i;
    if (!c->kind || !c->group) continue;
    ApxRendition *r = [ApxRendition new];
    r->_kind = c->kind;
    r->_group = stringOf(c->group);
    r->_name = stringOf(c->name);
    r->_language = stringOf(c->language);
    r->_characteristics = [stringOf(c->characteristics) componentsSeparatedByString:@","] ?: @[];
    r->_preferred = c->preferred;
    r->_automatic = c->automatic || c->preferred;
    r->_forced = c->forced;
    NSURL *url = c->uri ? urlOf(c->uri, _masterURL) : nil;
    if (url) {
      r->_stream = [[ApxStream alloc] initWithURL:url source:_source];
      r->_stream->_parent = self;
      r->_stream->_own = c->kind;
      r->_stream->_hears = _hears;
      r->_stream->_opening = [NSLock new];
    } else if (c->uri) {
      continue;
    }
    [all addObject:r];
  }
  @synchronized(self) {
    _renditions = all;
  }
}
- (NSArray<ApxRendition *> *)renditionsOf:(uint32_t)kind {
  NSMutableArray *all = [NSMutableArray array];
  @synchronized(self) {
    if (_variant < 0) return all;
    const ApxVariant *v = _master->variants + _variant;
    const char *group = kind == 'soun' ? v->audio : kind == 'sbtl' ? v->subtitles : v->captions;
    for (ApxRendition *r in _renditions) if (group && r->_kind == kind && [r->_group isEqual:@(group)]) [all addObject:r];
  }
  return all;
}
- (NSError *)open:(NSData *)text {
  if ((int64_t)text.length > ApxStreamMostText) return unreadable();
  ApxPlaylist *p = [self parse:text from:_url];
  if (!p) return unreadable();
  if (!p->master || _parent) {
    ApxPlaylistFree(p);
    return [self takeText:text base:_url];
  }
  _master = p;
  _masterURL = _url;
  [self readRenditions];
  NSMutableArray *variants = [NSMutableArray array];
  for (int i = 0; i < p->variantCount; i++) [variants addObject:variantOf(p->variants + i)];
  _variants = variants;
  NSError *wrong = nil;
  for (NSNumber *i in self.order) {
    NSError *its = [self takeVariant:i.intValue afresh:NO];
    if (!its) return nil;
    if (!wrong) wrong = its;
    if (_cancelled) break;
  }
  return wrong;
}
- (BOOL)within:(double)peak size:(CGSize)size {
  BOOL open, same;
  @synchronized(self) {
    same = _wishPeak == peak && CGSizeEqualToSize(_wishSize, size);
    _wishPeak = peak;
    _wishSize = size;
    open = _variant >= 0;
  }
  if (!open || same) return NO;
  int wanted = self.order.firstObject.intValue;
  return wanted != _variant && ![self takeVariant:wanted afresh:YES];
}
- (BOOL)ready {
  [_opening lock];
  if (!_opened) {
    NSError *wrong = nil;
    NSURL *url = _url;
    NSData *text = [self read:&url error:&wrong];
    _url = url;
    if (text) wrong = [self open:text];
    _opened = wrong || !text ? -1 : 1;
    _renewed = apx_now();
    if (_opened < 0) apx_log("a sound or a text of a stream cannot be read");
  }
  BOOL fine = _opened > 0;
  [_opening unlock];
  return fine;
}
- (void)renew {
  [_opening lock];
  BOOL due = _opened > 0 && !self.ended && apx_now() - _renewed > MAX(0.5, _target);
  if (due) _renewed = apx_now();
  [_opening unlock];
  if (due) [self refresh];
}
- (BOOL)refresh {
  if (self.ended) return YES;
  NSError *error;
  @try {
    NSURL *url = _url;
    NSData *text = [self read:&url error:&error];
    ApxPlaylist *p = text ? [self parse:text from:url] : NULL;
    if (!p) return NO;
    if (!p->master) [self take:p base:url];
    ApxPlaylistFree(p);
    return YES;
  } @catch (NSException *e) {
    ApxMediaRaised(e);
    return NO;
  }
}
@end

// ---- Segments ----
static int64_t readData(void *data, int64_t at, void *to, size_t n) {
  NSData *d = (__bridge NSData *)data;
  if (at < 0 || (NSUInteger)at >= d.length) return 0;
  n = MIN(n, d.length - (NSUInteger)at);
  memcpy(to, (const uint8_t *)d.bytes + at, n);
  return (int64_t)n;
}
@implementation ApxStreamPart
- (instancetype)init {
  if ((self = [super init])) _soundFirst = NAN;
  return self;
}
- (void)dealloc {
  free(_units);
  ApxMediaSamplesClose(_sound);
}
// The frames of a sound that has no container around them: AAC with ADTS headers, or MP3.
- (void)gather:(NSData *)bytes track:(AVAssetTrack *)track {
  if (ApxAudioSamples(bytes, &_sound)) _soundBytes = bytes, _soundTrack = track;
}
// Tags of the clock of the segment become places in the film: as far from its start as from its first picture, or its first sound.
- (void)note:(NSData *)tag at:(double)at length:(double)length {
  if (!tag.length || (_notes.count && _notes.count >= 10000)) return;
  ApxStreamNote *n = [ApxStreamNote new];
  n->_tag = tag;
  n->_place = at;
  n->_length = length;
  _notes = [_notes ?: @[] arrayByAddingObject:n];
}
- (void)placeNotes {
  double first = _count ? _first : _soundFirst;
  for (ApxStreamNote *n in _notes) {
    double from = isnan(first) ? 0 : n->_place - first;
    if (_wraps) from -= _wraps * round(from / _wraps);
    if (!(fabs(from) <= 3600)) from = 0;  // a clock of its own
    n->_place = _segment->_start + from;
  }
}
// How long each picture is to be seen: until the next one.
- (void)measure {
  uint32_t *order = malloc(MAX(1, _count) * sizeof *order);
  for (uint32_t i = 0; i < _count; i++) order[i] = i;
  struct ApxStreamUnit *u = _units;
  qsort_b(order, _count, sizeof *order, ^int(const void *a, const void *b) {
    double x = u[*(const uint32_t *)a].shown, y = u[*(const uint32_t *)b].shown;
    return (x > y) - (x < y);
  });
  double usual = 0.04;
  for (uint32_t i = 0; i < _count; i++) {
    if (i + 1 < _count) usual = u[order[i + 1]].shown - u[order[i]].shown;
    u[order[i]].length = usual;
  }
  _first = _count ? u[order[0]].shown : 0;
  _last = _count ? u[order[_count - 1]].shown + usual : 0;
  free(order);
}
- (NSError *)readTransport:(NSData *)data asset:(AVAsset *)asset {
  ApxTransport *t;
  if (ApxTransportRead(data.bytes, data.length, &t)) return unreadable();
  NSMutableArray *tracks = [NSMutableArray array];
  double seconds = _segment->_seconds;
  for (int i = 0; i < t->count; i++) {
    const ApxTransportStream *s = t->stream + i;
    if (!s->codec) continue;
    BOOL seen = isPicture(s->codec);
    ApxMediaTrack one = {.id = (uint32_t)(s->pid ?: 1), .kind = seen ? 'vide' : 'soun', .codec = s->codec, .enabled = 1, .encrypted = s->encrypted, .volume = 1,
                         .matrix = {1, 0, 0, 1}, .timescale = 90000, .ticks = llround(seconds * 90000), .seconds = seconds, .samples = seen ? t->unitCount : s->packets,
                         .codedWidth = s->width, .codedHeight = s->height, .rate = s->rate, .channels = s->channels};
    AVAssetTrack *track = [[AVAssetTrack alloc] _initApxWithAsset:asset track:&one scale:90000];
    [tracks addObject:track];
    if (i == t->picture) _picture = track;
    if (i != t->sound || !t->heardSize) continue;
    [self gather:[NSData dataWithBytes:t->heard length:t->heardSize] track:track];
    if (s->first >= 0) _soundFirst = s->first / 90000.0;
  }
  _tracks = tracks;
  _startCodes = YES;
  _wraps = (double)(1ll << 33) / 90000;
  _count = t->unitCount;
  _units = calloc(MAX(1, _count), sizeof *_units);
  for (uint32_t i = 0; i < _count; i++) {
    const ApxTransportUnit *u = t->units + i;
    int64_t shown = u->shown, first = t->units[0].shown;
    if (shown - first > 1ll << 32) shown -= 1ll << 33;  // the clock began anew within the segment
    if (first - shown > 1ll << 32) shown += 1ll << 33;
    _units[i] = (struct ApxStreamUnit){shown / 90000.0, 0, u->at, u->size, u->key};
  }
  _bytes = [NSData dataWithBytes:t->bytes length:t->size];
  for (uint32_t i = 0; i < t->noteCount; i++)
    [self note:[NSData dataWithBytes:t->noted + t->notes[i].at length:t->notes[i].size] at:t->notes[i].shown / 90000.0 length:NAN];
  ApxTransportFree(t);
  return nil;
}
// The boxes 'emsg' of a segment (ISO/IEC 23009-1, 5.10.3.3) whose scheme says that an ID3 tag is in them.
- (void)readMessages:(NSData *)data {
  const uint8_t *p = data.bytes;
  size_t n = data.length, at = 0;
  uint32_t (^be)(const uint8_t *) = ^(const uint8_t *q) { return (uint32_t)q[0] << 24 | (uint32_t)q[1] << 16 | (uint32_t)q[2] << 8 | q[3]; };
  while (n - at >= 8) {
    uint64_t size = be(p + at);
    size_t head = 8;
    if (size == 1 && n - at >= 16) size = (uint64_t)be(p + at + 8) << 32 | be(p + at + 12), head = 16;
    if (!size) size = n - at;
    if (size < head || size > n - at) return;
    if (!memcmp(p + at + 4, "emsg", 4) && size >= head + 24) {
      const uint8_t *q = p + at + head, *end = p + at + size;
      int version = q[0];
      q += 4;
      const uint8_t *texts = version == 1 ? q + 20 : q, *zero[2] = {NULL, NULL}, *r = texts;
      for (int i = 0; i < 2 && r && r < end; i++) if ((zero[i] = memchr(r, 0, (size_t)(end - r)))) r = zero[i] + 1; else r = NULL;
      const uint8_t *numbers = version == 1 ? q : r, *body = version == 1 ? r : r ? r + 16 : NULL;
      if (version <= 1 && zero[1] && body && body <= end) {
        uint32_t scale = be(numbers);
        double time = version == 1 ? (double)((uint64_t)be(numbers + 4) << 32 | be(numbers + 8)) : be(numbers + 4);
        uint32_t lasts = be(numbers + (version == 1 ? 12 : 8));
        BOOL id3 = !strcmp((const char *)texts, "https://aomedia.org/emsg/ID3");
        if (scale && id3) {
          double from = time / scale + (version ? 0 : _count ? _first : isnan(_soundFirst) ? 0 : _soundFirst);
          [self note:[NSData dataWithBytes:body length:(size_t)(end - body)] at:from length:lasts && lasts != UINT32_MAX ? (double)lasts / scale : NAN];
        }
      }
    }
    at += (size_t)size;
  }
}
- (NSError *)readFragments:(NSData *)data asset:(AVAsset *)asset {
  ApxMedia *m;
  if (ApxMediaOpen(readData, (__bridge void *)data, (int64_t)data.length, &m)) return unreadable();
  NSMutableArray *tracks = [NSMutableArray array];
  int number = -1;
  for (int i = 0; i < m->count; i++) {
    AVAssetTrack *track = [[AVAssetTrack alloc] _initApxWithAsset:asset track:m->tracks + i scale:(int32_t)MIN(m->tracks[i].timescale, INT32_MAX)];
    [tracks addObject:track];
    if (_picture || m->tracks[i].kind != 'vide') continue;
    _picture = track;
    number = i;
  }
  _tracks = tracks;
  _bytes = data;
  ApxSamples *s = NULL;
  int wrong = number >= 0 && m->tracks[number].timescale ? ApxMediaSamples(readData, (__bridge void *)data, (int64_t)data.length, m, number, &s) : ApxMediaEmpty;
  if (!wrong) {
    double scale = m->tracks[number].timescale;
    _units = calloc(MAX(1, s->count), sizeof *_units);
    for (uint32_t i = 0; i < s->count; i++) {
      const ApxSample *one = s->sample + i;
      if (one->at < 0 || (uint64_t)one->at > data.length || one->size > data.length - (uint64_t)one->at) continue;  // of a segment that was cut off
      _units[_count++] = (struct ApxStreamUnit){ApxSampleShown(one) / scale, 0, (size_t)one->at, one->size, one->key};
    }
  }
  ApxMediaSamplesClose(s);
  for (int i = 0; i < m->count; i++) {
    if (m->tracks[i].kind != 'soun' || !m->tracks[i].timescale) continue;
    ApxSamples *heard = NULL;
    if (!ApxMediaSamples(readData, (__bridge void *)data, (int64_t)data.length, m, i, &heard) && heard->count) {
      uint32_t n = 0;  // without what a segment that was cut off does not have
      for (uint32_t k = 0; k < heard->count; k++) {
        const ApxSample *one = heard->sample + k;
        if (one->at >= 0 && (uint64_t)one->at <= data.length && one->size <= data.length - (uint64_t)one->at) heard->sample[n++] = *one;
      }
      heard->count = n;
      if (n) {
        _sound = heard, _soundBytes = data, _soundTrack = tracks[i];
        _soundFirst = ApxSampleShown(heard->sample) / (double)m->tracks[i].timescale;
        heard = NULL;
      }
    }
    ApxMediaSamplesClose(heard);
    break;
  }
  ApxMediaClose(m);
  return wrong && wrong != ApxMediaEmpty ? unreadable() : nil;
}
- (NSError *)read:(NSData *)data map:(NSData *)map asset:(AVAsset *)asset {
  NSError *wrong = nil;
  const uint8_t *p = data.bytes;
  if (ApxIsTransport(p, data.length)) {
    wrong = [self readTransport:data asset:asset];
  } else if (map || (data.length >= 8 && (!memcmp(p + 4, "ftyp", 4) || !memcmp(p + 4, "styp", 4) || !memcmp(p + 4, "moov", 4)))) {
    NSMutableData *all = map ? [map mutableCopy] : [NSMutableData data];
    [all appendData:data];
    wrong = [self readFragments:all asset:asset];
  } else {  // a sound without a container (RFC 8216, 3.4), with ID3 tags before it
    size_t at = 0;
    while (data.length - at >= 10 && !memcmp(p + at, "ID3", 3)) {
      at += 10 + ((size_t)(p[at + 6] & 127) << 21 | (size_t)(p[at + 7] & 127) << 14 | (size_t)(p[at + 8] & 127) << 7 | (size_t)(p[at + 9] & 127));
      if (at > data.length) at = data.length;
    }
    BOOL aac = data.length - at >= 2 && p[at] == 0xff && (p[at + 1] & 0xf6) == 0xf0, mp3 = data.length - at >= 2 && p[at] == 0xff && (p[at + 1] & 0xe0) == 0xe0;
    if (!aac && !mp3) return ApxMediaError(AVErrorFileFormatNotRecognized, @"Cannot Open", @"This media format is not supported.");
    ApxMediaTrack one = {.id = 1, .kind = 'soun', .codec = aac ? 'mp4a' : '.mp3', .enabled = 1, .volume = 1, .matrix = {1, 0, 0, 1}, .timescale = 44100, .rate = 44100,
                         .channels = 2, .seconds = _segment->_seconds};
    _tracks = @[ [[AVAssetTrack alloc] _initApxWithAsset:asset track:&one scale:44100] ];
    [self gather:data track:_tracks[0]];
    if (!memcmp(p, "ID3", MIN(3, data.length))) [self note:data at:0 length:NAN];
  }
  if (!wrong) [self measure];
  if (!wrong && !_startCodes && _bytes) [self readMessages:_bytes];
  [self placeNotes];
  return wrong;
}
@end

enum { SMALL = 6 };  // keys and maps that are kept
enum { PARTS = 3 };  // that are kept: the one that is played, the next one, and the one before for a small step back
@implementation ApxStreamLoader {
  ApxStream *_stream;
  __weak AVAsset *_asset;
  NSCondition *_change;  // guards what follows
  NSMutableDictionary<NSNumber *, id> *_parts;  // or an NSError, for the one who waits
  NSMutableArray<NSNumber *> *_order;
  NSMutableArray<ApxStreamSegment *> *_wanted;
  ApxStreamSegment *_now;
  BOOL _works, _cancelled;
  ApxMediaSource *_source;  // the last one: a file may have all segments
  int _requests;            // of it, that are counted already
  int64_t _transferred;
  ApxRequest *_asks;        // what it reads next
  NSMutableDictionary<NSURL *, NSData *> *_small;  // keys and maps; the worker's, as the next one
  NSMutableArray<NSURL *> *_names;  // of them, the oldest first
}
- (instancetype)initWithStream:(ApxStream *)stream asset:(AVAsset *)asset {
  if ((self = [super init])) {
    _stream = stream;
    _asset = asset;
    _change = [NSCondition new];
    _parts = [NSMutableDictionary dictionary];
    _order = [NSMutableArray array];
    _wanted = [NSMutableArray array];
    _small = [NSMutableDictionary dictionary];
    _names = [NSMutableArray array];
  }
  return self;
}
- (void)dealloc { [_source close]; }
- (void)cancel {
  [_change lock];
  _cancelled = YES;
  [_wanted removeAllObjects];
  ApxMediaSource *s = _source;
  [_change broadcast];
  [_change unlock];
  [s cancel];
}
- (void)want:(ApxStreamSegment *)segment first:(BOOL)first {  // locked
  if (_cancelled || (_now && _now->_number == segment->_number) || [_parts[@(segment->_number)] isKindOfClass:ApxStreamPart.class]) return;
  for (ApxStreamSegment *s in [_wanted copy]) if (s->_number == segment->_number) [_wanted removeObject:s];
  if (first) [_wanted insertObject:segment atIndex:0];
  else [_wanted addObject:segment];
  if (_works) return;
  _works = YES;
  apx_worker(loadParts, (void *)CFBridgingRetain(self));
}
- (void)ahead:(ApxStreamSegment *)segment {
  if (!segment) return;
  [_change lock];
  if (!_now || _now->_number != segment->_number) [self want:segment first:NO];
  [_change unlock];
}
- (ApxStreamPart *)part:(ApxStreamSegment *)segment error:(NSError **)error {
  NSNumber *number = @(segment->_number);
  [_change lock];
  // Somebody has jumped away from what is on its way. Under the lock, as the same source may be the one for this segment a moment later.
  if (_now && _now->_number != segment->_number && !_parts[number]) [_source cancel];
  if (!_now || _now->_number != segment->_number) {
    if ([_parts[number] isKindOfClass:NSError.class]) [_parts removeObjectForKey:number];  // from an earlier time: once more
    [_wanted removeAllObjects];
    [self want:segment first:YES];
  }
  while (!_parts[number] && !_cancelled) [_change wait];
  id got = _parts[number];
  if (!got) *error = ApxMediaError(AVErrorOperationCancelled, @"Operation Cancelled", @"The loading was cancelled.");
  if ([got isKindOfClass:NSError.class]) {
    *error = got;
    [_parts removeObjectForKey:number];
    got = nil;
  }
  [_change unlock];
  return got;
}
- (void)asks:(uint32_t)kind for:(ApxStreamSegment *)segment { _asks = [_stream about:kind for:segment]; }
- (NSData *)bytesOf:(NSURL *)url at:(int64_t)at length:(int64_t)n most:(int64_t)most error:(NSError **)error {
  if (n > most) {
    *error = unreadable();
    return nil;
  }
  ApxMediaSource *s = _source;
  if (!s || s->_cancelled || ![s->_url isEqual:url]) {
    [s close];
    s = [_stream sourceOf:url most:at || n ? 0 : most];  // a part may be of a file of any size
    s->_hears = _stream->_hears;
    s->_about = _asks;
    [_change lock];
    _source = s;
    _requests = 0;
    _transferred = 0;
    BOOL cancelled = _cancelled;
    [_change unlock];
    if (cancelled) [s cancel];
    if (![s open]) {
      *error = s->_error ?: unreadable();
      [s cancel];  // it is not used again
      return nil;
    }
  }
  NSData *got = nil;
  s->_about = _asks;
  if (s->_live || at > s->_length || n > s->_length - at || (n ?: s->_length - at) > most) {
    *error = unreadable();
  } else if (!n && !at) {
    got = [s whole];
  } else {
    NSMutableData *part = [NSMutableData dataWithLength:(NSUInteger)(n ?: s->_length - at)];
    if ([s readAt:at into:part.mutableBytes length:part.length] == (int64_t)part.length) got = part;
  }
  if (!got && !*error) *error = s->_error ?: unreadable();
  [_stream count:s->_requests - _requests bytes:s->_transferred - _transferred];
  _requests = s->_requests;
  _transferred = s->_transferred;
  if (!got) [s cancel];
  return [got copy];
}
// Keys and maps, which many segments have in common.
- (NSData *)small:(NSURL *)url at:(int64_t)at length:(int64_t)n most:(int64_t)most error:(NSError **)error {
  NSURL *name = at || n ? [NSURL URLWithString:[NSString stringWithFormat:@"#%lld+%lld", (long long)at, (long long)n] relativeToURL:url].absoluteURL : url;
  NSData *d = _small[name];
  if (d) return d;
  d = [self bytesOf:url at:at length:n most:most error:error];
  if (!d || !name) return d;
  if (_names.count >= SMALL) {
    [_small removeObjectForKey:_names[0]];
    [_names removeObjectAtIndex:0];
  }
  _small[name] = d;
  [_names addObject:name];
  return d;
}
- (NSData *)open:(NSData *)bytes with:(NSURL *)place iv:(NSData *)iv error:(NSError **)error {  // place: of the key; nil: it is not locked
  if (!bytes || !place) return bytes;
  [self asks:'keyy' for:nil];
  NSData *key = [self small:place at:0 length:0 most:ApxStreamMostKey error:error];
  if (!key) return nil;
  if (key.length != kCCKeySizeAES128) {
    *error = lockedError();
    return nil;
  }
  NSMutableData *open = [NSMutableData dataWithLength:bytes.length + kCCBlockSizeAES128];
  size_t n = 0;
  if (CCCrypt(kCCDecrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding, key.bytes, key.length, iv.bytes, bytes.bytes, bytes.length, open.mutableBytes, open.length, &n)) {
    *error = unreadable();
    return nil;
  }
  open.length = n;
  return open;
}
- (NSData *)raw:(ApxStreamSegment *)s error:(NSError **)error {
  [self asks:'segm' for:s];
  return [self open:[self bytesOf:s->_url at:s->_at length:s->_length most:ApxStreamMostSegment error:error] with:s->_key iv:s->_iv error:error];
}
- (ApxStreamPart *)load:(ApxStreamSegment *)s error:(NSError **)error {
  [self asks:'mapp' for:nil];
  NSData *map = s->_map ? [self small:s->_map at:s->_mapAt length:s->_mapLength most:ApxStreamMostMap error:error] : nil;
  if (s->_map && !(map = [self open:map with:s->_mapKey iv:s->_mapIV error:error])) return nil;
  NSData *bytes = [self raw:s error:error];
  if (!bytes) return nil;
  ApxStreamPart *part = [ApxStreamPart new];
  part->_segment = s;
  *error = [part read:bytes map:map asset:_asset];
  return *error ? nil : part;
}
static void loadParts(void *context) {
  ApxStreamLoader *l = CFBridgingRelease(context);
  for (;;) @autoreleasepool {
    [l->_change lock];
    ApxStreamSegment *s = l->_now = l->_wanted.firstObject;
    if (s) [l->_wanted removeObjectAtIndex:0];
    else l->_works = NO;
    [l->_change unlock];
    if (!s) return;
    NSError *error = nil;
    id got = nil;
    @try {
      got = [l load:s error:&error];
    } @catch (NSException *e) {
      error = ApxMediaRaised(e);
    }
    got = got ?: error ?: unreadable();
    [l->_change lock];
    NSNumber *number = @(s->_number);
    if (l->_order.count >= PARTS && ![l->_order containsObject:number]) {
      [l->_parts removeObjectForKey:l->_order[0]];
      [l->_order removeObjectAtIndex:0];
    }
    [l->_order removeObject:number];
    [l->_order addObject:number];
    l->_parts[number] = got;
    l->_now = nil;
    [l->_change broadcast];
    [l->_change unlock];
  }
}
@end

// ---- Sound ----
static const double SOUND_HOLE = 10;  // seconds: more silence than that is not put in
@implementation ApxStreamSound {
  ApxStream *_stream;
  ApxStreamLoader *_loader;
  ApxSoundMix *_mix;
  ApxStreamSegment *_segment;  // whose sound is decoded
  ApxStreamPart *_part;
  uint32_t _next;              // of _part's packets
  const ApxMediaDecoder *_table;
  ApxDecoder *_decoder;
  uint32_t _codec;             // that the decoder was made for, as the next ones
  NSData *_config;
  int _rate, _channels;
  double _cursor;              // where in the film the next decoded frame lies; NAN: nothing was decoded
  double _fed, _until;         // up to where the mix has sound
  int64_t _turn;
  BOOL _ended, _failed;
  _Atomic int _cancelled;
}
- (instancetype)initWithStream:(ApxStream *)stream asset:(AVAsset *)asset from:(double)from until:(double)until speed:(double)speed {
  if ((self = [super init])) {
    _stream = stream;
    _loader = [[ApxStreamLoader alloc] initWithStream:stream asset:asset];
    _mix = [[ApxSoundMix alloc] initWithSpeed:speed];
    _fed = from;
    _until = until;
    _cursor = NAN;
  }
  return self;
}
- (void)dealloc {
  [_loader cancel];
  if (_decoder) _table->close(_decoder);
}
- (void)cancel {
  _cancelled = 1;
  [_loader cancel];
}
- (void)put:(const float *)from frames:(int64_t)n channels:(int)channels rate:(double)rate {
  if (n <= 0 || [_mix put:from frames:n channels:channels rate:rate]) return;
  _failed = _ended = YES;
}
- (void)take:(const ApxSound *)s {  // one that the decoder gave
  if (_ended || s->rate <= 0 || s->channels <= 0 || s->frames <= 0) return;
  double rate = s->rate, begins = _cursor, ends = begins + s->frames / rate;
  _cursor = ends;
  if (ends <= _fed + 1e-9) return;  // before where the sound is wanted from
  int64_t skip = begins < _fed ? llround((_fed - begins) * rate) : 0;
  if (begins > _fed + 0.0005) {
    if (begins - _fed > SOUND_HOLE) _fed = begins - SOUND_HOLE;
    int64_t quiet = llround((MIN(begins, _until) - _fed) * rate);
    for (int64_t left = quiet; left > 0 && !_ended; left -= 1 << 14) [self put:NULL frames:MIN(left, 1 << 14) channels:s->channels rate:rate];
    _fed += MAX(0, quiet) / rate;
  }
  int64_t n = s->frames - skip;
  if (isfinite(_until)) n = MIN(n, llround((_until - _fed) * rate));
  if (n > 0) {
    [self put:s->samples + skip * s->channels frames:n channels:s->channels rate:rate];
    _fed += n / rate;
  }
  if (_fed >= _until - 1 / rate) [self end];
}
- (void)end {
  _ended = YES;
  [_mix end];
}
- (void)drain {
  ApxSound s;
  while (_decoder && !_ended && !_cancelled && _table->sound(_decoder, &s)) [self take:&s];
}
- (void)finish {  // the last frames are still in the decoder
  if (_decoder && !_failed) {
    _table->send(_decoder, NULL, 0, 0, 0);
    [self drain];
  }
  [self end];
}
- (void)decoderFor:(ApxStreamPart *)p turn:(BOOL)turned {
  const ApxMediaTrack *t = p->_soundTrack._apxMedia;
  uint32_t codec = ApxDecoderCodec(t);
  NSData *atom = p->_soundTrack._apxConfig;
  int rate = (int)MIN(t->rate, 1e6), channels = t->channels;
  if (_decoder && !turned && codec == _codec && rate == _rate && channels == _channels && (atom == _config || [atom isEqual:_config])) return;
  if (_decoder) _table->close(_decoder);
  _decoder = NULL;
  _codec = codec, _config = atom, _rate = rate, _channels = channels;
  if (!ApxSoundCanDecode(t) || !(_table = apx_media_decoder())) return;  // the gap is told
  ApxDecoderSetup s = {.codec = codec, .rate = rate, .channels = channels};
  if (codec == 'mp4a' && atom) s.config = ApxMediaDecoderConfig(atom.bytes, atom.length, &s.configSize);
  _decoder = _table->can(codec) ? _table->open(&s) : NULL;
}
- (void)advance {  // to the next segment with sound
  ApxStreamSegment *s = _segment ? [_stream behind:_segment->_number] : [_stream segmentAt:_fed];
  if (!_segment && s && s->_missing) s = [_stream behind:s->_number];
  if (!s) {
    if (_stream.ended) [self finish];
    else [NSThread sleepForTimeInterval:0.05], [_stream renew];  // the next segment of what still grows is late
    return;
  }
  if (s->_start >= _until) {
    [self finish];
    return;
  }
  NSError *error = nil;
  ApxStreamPart *part = [_loader part:s error:&error];
  if (!part) {
    if (!_cancelled) {
      apx_gap("AVPlayer: the sound of a segment of a stream cannot be read");
      [self finish];
    }
    return;
  }
  BOOL turned = _segment && s->_turn != _turn;
  _segment = s;
  _turn = s->_turn;
  _part = nil;
  if (!part->_sound) {
    if (!part->_soundTrack) [self finish];
    return;
  }
  [self decoderFor:part turn:turned];
  if (!_decoder) {
    if (!apx_media_decoder()) apx_gap("AVPlayer: compressed stream sound needs the plugin \"video\" (PLUGINS.md)");
    [self finish];
    return;
  }
  [_loader ahead:[_stream behind:s->_number]];
  _part = part;
  _next = 0;
  // Where it lies: its first packet as far from the segment's start as from its first picture. A sound that goes on is not moved for the
  // rounded lengths of a playlist.
  double lead = 0;
  if (!isnan(part->_soundFirst) && part->_count) {
    lead = part->_soundFirst - part->_first;
    if (part->_wraps) lead -= part->_wraps * round(lead / part->_wraps);
    lead = MAX(-1, MIN(1, lead));
  }
  if (isnan(_cursor) || turned || fabs(s->_start + lead - _cursor) > 0.1) _cursor = s->_start + lead;
}
- (void)more {
  if (!_part || _next >= _part->_sound->count) {
    [self advance];
    return;
  }
  const ApxSample *one = _part->_sound->sample + _next++;
  if (one->size) _table->send(_decoder, (const uint8_t *)_part->_soundBytes.bytes + one->at, one->size, _next, 0);  // a damaged one is left out
  [self drain];
}
- (UInt32)give:(int16_t *)out most:(UInt32)most failed:(BOOL *)failed {
  UInt32 n = 0;
  while (n < most && !_cancelled) @autoreleasepool {
    n += [_mix give:out + 2 * n most:most - n];
    if (n == most || _ended) break;
    [self more];
  }
  *failed = _failed;
  return n;
}
@end

// ---- Pictures ----
// The segment that was looked at last between two discontinuities.
@interface ApxStreamPlace : NSObject {
 @package
  int64_t _number;
  double _start, _first;  // in the playlist, and by the stream's clock
  double _zero;           // where that clock stands when the film is at 0
  double _end;            // of its last picture, in the film
}
@end
@implementation ApxStreamPlace
@end
static const double EARLY_SECONDS = 0.3;  // as Film.m
static const double NEAR = 1e-4;          // a clock of 90000 a second, and lengths that are rounded in playlists
enum { SENT = 64 };                       // more than a decoder keeps back
@implementation ApxStreamFilm {
  ApxStream *_stream;
  ApxStreamLoader *_loader;
  const ApxMediaDecoder *_table;
  ApxDecoder *_decoder;
  AVAssetTrack *_track;     // that the decoder was made for
  ApxStreamPart *_part, *_after;  // _part: which the decoder gets; _after: another film's, when it has given all of this one's
  uint32_t _next;           // of _part
  BOOL _drained;
  int64_t _tag;
  struct { int64_t tag; double shown, length; } _sent[SENT];
  NSMutableDictionary<NSNumber *, ApxStreamPlace *> *_places;  // by the discontinuity's number
  ApxFilmPicture *_last, *_ahead;
  double _lastShown, _lastEnd, _aheadShown, _aheadEnd;
  double _from, _until;
  NSError *_error;
  BOOL _unread;
  int _cancelled;
}
- (instancetype)initWithStream:(ApxStream *)stream asset:(AVAsset *)asset track:(AVAssetTrack *)track {
  if (!(self = [super init])) return nil;
  _table = apx_media_decoder();
  if (!_table) return nil;
  if (!_table->can(track._apxMedia->codec)) {
    apx_gap([NSString stringWithFormat:@"AVFoundation: pictures in %@ (the plugin \"video\" was built without: VIDEO_DECODERS)", track._apxCodec].UTF8String);
    return nil;
  }
  _stream = stream;
  _loader = [[ApxStreamLoader alloc] initWithStream:stream asset:asset];
  _places = [NSMutableDictionary dictionary];
  return self;
}
- (void)dealloc {
  [_loader cancel];
  if (_decoder) _table->close(_decoder);
}
- (NSError *)error { return _error; }
- (BOOL)unread { return _unread; }
- (BOOL)opened { return YES; }
- (void)cancel {
  __atomic_store_n(&_cancelled, 1, __ATOMIC_SEQ_CST);
  [_loader cancel];
}
- (double)lost:(double)seconds {
  ApxStreamSegment *here = [_stream segmentAt:seconds], *s = here ? [_stream behind:here->_number] : nil;  // none while a playlist is read afresh
  return s ? s->_start : INFINITY;
}
- (void)from:(double *)from until:(double *)until of:(double)seconds {
  *from = _from;
  *until = _until;
}
// Finds out where in the film a segment's pictures are, before they are asked for. Where the clock stands at the beginning of the film follows from the
// first segment that is seen between two discontinuities, so that they join without a hole although playlists round: whole seconds are usual in old ones,
// and that adds up. So a segment is compared with the one that was looked at before it, and not with the sum of all lengths; only who jumps (jumped) goes
// by the playlist again, when the two are far apart. UNDOCUMENTED: what a phone goes by. It is the pictures' clock here.
- (void)place:(ApxStreamPart *)p jumped:(BOOL)jumped {
  if (!p->_count) return;
  NSNumber *turn = @(p->_segment->_turn);
  ApxStreamPlace *old = _places[turn], *now = [ApxStreamPlace new];
  double start = p->_segment->_start, seconds = p->_segment->_seconds, first = p->_first;
  now->_zero = first - start;
  if (old) {
    int64_t between = p->_segment->_number - old->_number;
    double wanted = old->_first + start - old->_start;
    if (p->_wraps) first += p->_wraps * round((wanted - first) / p->_wraps);
    now->_zero = old->_zero;
    if (fabs(first - wanted) > 5 + seconds + fabs((double)between) / 2) now->_zero = first - (between == 1 ? old->_end : start);  // a clock that jumps, though the playlist does not say it
    else if (jumped && fabs(first - old->_zero - start) > 1 + seconds / 2) now->_zero = first - start;
  }
  now->_number = p->_segment->_number;
  now->_start = start;
  now->_first = first;
  p->_moved = first - p->_first - now->_zero;
  p->_end = now->_end = p->_last + p->_moved;
  if (_places.count > 64) [_places removeAllObjects];
  _places[turn] = now;
}
- (double)shown:(const struct ApxStreamUnit *)u of:(ApxStreamPart *)p { return u->shown + p->_moved; }
- (BOOL)begin:(ApxStreamPart *)p at:(uint32_t)number {  // with an empty decoder
  _part = p;
  _next = number;
  _after = nil;
  _drained = NO;
  if (!p->_picture) return YES;
  NSData *config = p->_startCodes ? nil : p->_picture._apxConfig, *old = _track._apxConfig;
  uint32_t codec = p->_picture._apxMedia->codec;
  if (_decoder && _track._apxMedia->codec == codec && (config == old || [config isEqual:old])) {
    _table->reset(_decoder);
  } else {
    if (_decoder) _table->close(_decoder);
    ApxDecoderSetup s = {.codec = codec, .config = config.bytes, .configSize = config.length};
    _decoder = _table->can(codec) ? _table->open(&s) : NULL;
  }
  _track = p->_picture;
  return _decoder != NULL;
}
- (ApxFilmPicture *)take:(double *)shown end:(double *)end {
  ApxPictureInfo info;
  ApxPicture *p = _decoder ? _table->picture(_decoder, &info) : NULL;
  if (!p) return nil;
  ApxFilmPicture *made = [[ApxFilmPicture alloc] initWithPicture:p info:info track:_track._apxMedia];
  typeof(_sent[0]) *s = _sent + (uint64_t)info.tag % SENT;
  *shown = s->tag == info.tag ? s->shown : _lastEnd;
  *end = *shown + (s->tag == info.tag ? s->length : 0);
  made->_time = CMTimeMakeWithSeconds(*shown, 90000);
  made->_length = CMTimeMakeWithSeconds(*end - *shown, 90000);
  return made;
}
- (ApxFilmPicture *)failed:(NSError *)error best:(ApxFilmPicture *)best at:(double)seconds {
  _error = error;
  _unread = YES;
  _from = seconds;
  _until = INFINITY;
  return best ?: _last;
}
// The segment in which a picture is that a decoder can begin with, so that it comes to that time.
- (BOOL)jumpTo:(double)seconds {
  ApxStreamSegment *s = [_stream segmentAt:seconds];
  if (s && s->_missing) s = [_stream behind:s->_number] ?: [_stream before:s->_number];
  if (!s) {
    _error = unreadable();
    return NO;
  }
  ApxStreamPart *best = nil;
  uint32_t number = 0;
  for (int back = 0; back < 4 && s; back++) {
    NSError *error = nil;
    ApxStreamPart *p = [_loader part:s error:&error];
    if (!p) {
      _error = error;
      return NO;
    }
    BOOL found = NO;
    [self place:p jumped:!back];
    for (uint32_t i = 0; i < p->_count; i++) {
      if (!p->_units[i].key) continue;
      BOOL before = [self shown:p->_units + i of:p] <= seconds + NEAR;
      if (!best || before) {
        best = p;
        number = i;
      }
      found |= before;
    }
    if (!best) best = p;
    if (found || !p->_count) break;
    s = [_stream before:s->_number];
  }
  [_loader ahead:[_stream behind:best->_segment->_number]];
  _last = _ahead = nil;
  if ([self begin:best at:number]) return YES;
  _part = nil;
  _error = ApxMediaError(AVErrorDecodeFailed, @"Cannot Decode", @"The media data could not be decoded. It may be damaged.");
  return NO;
}
- (ApxFilmPicture *)pictureAt:(double)seconds early:(void (^)(ApxFilmPicture *))early {
  _error = nil;
  _unread = NO;
  if (_last && seconds >= _lastShown - NEAR && seconds < _lastEnd - NEAR) {
    _from = _lastShown - NEAR;
    _until = _lastEnd - NEAR;
    return _last;
  }
  // It goes on when that place is in what the decoder gets now, or in the next segment: by the pictures' own times, as those of a playlist may be others.
  ApxStreamPart *at = _after ?: _part;
  ApxStreamSegment *behind = at ? [_stream behind:at->_segment->_number] : nil;
  BOOL goesOn = at && _last && seconds >= _lastShown - NEAR;
  if (goesOn && at->_count) goesOn = seconds < at->_end + (behind ? behind->_seconds : 0) + NEAR;
  else if (goesOn) {
    ApxStreamSegment *there = [_stream segmentAt:seconds];
    goesOn = there && there->_number <= at->_segment->_number + 1;
  }
  ApxFilmPicture *best = goesOn ? _last : nil, *was = _last;
  if (!goesOn && ![self jumpTo:seconds]) {
    _last = was;
    return [self failed:_error best:nil at:seconds] ? nil : nil;
  }
  double bestShown = goesOn ? _lastShown : NAN, bestEnd = goesOn ? _lastEnd : NAN, shown, end, told = apx_now();
  BOOL over = NO;  // there are no more pictures
  if (_ahead) {
    if (_aheadShown > seconds + NEAR) goto done;
    best = _ahead, bestShown = _aheadShown, bestEnd = _aheadEnd;
    _ahead = nil;
  }
  while (!(best && bestEnd > seconds + NEAR && bestShown <= seconds + NEAR)) {
    if (__atomic_load_n(&_cancelled, __ATOMIC_SEQ_CST)) return nil;
    ApxFilmPicture *p = [self take:&shown end:&end];
    if (p && shown > seconds + NEAR) {
      _ahead = p, _aheadShown = shown, _aheadEnd = end;
      break;
    }
    if (p) {
      best = p, bestShown = shown, bestEnd = end;
      if (early && end <= seconds && apx_now() - told > EARLY_SECONDS) {
        early(p);
        told = apx_now();
      }
      continue;
    }
    if (_drained) {
      if (!_after) {
        over = YES;
        break;
      }
      ApxStreamPart *after = _after;
      uint32_t first = 0;
      while (first < after->_count && !after->_units[first].key) first++;
      if (![self begin:after at:first < after->_count ? first : 0]) apx_log("a stream's pictures cannot be decoded from here on");
      continue;
    }
    if (_next >= _part->_count) {
      ApxStreamSegment *s = [_stream behind:_part->_segment->_number];
      if (!s && _stream.ended) {
        _drained = YES;
        if (_decoder) _table->send(_decoder, NULL, 0, 0, 0);
        continue;
      }
      NSError *wrong = s ? nil : ApxMediaError(AVErrorUnknown, @"Cannot Open", @"The stream has no more segments so far.");
      ApxStreamPart *part = s ? [_loader part:s error:&wrong] : nil;
      if (!part) {
        if (best) _last = best, _lastShown = bestShown, _lastEnd = bestEnd;
        return [self failed:wrong best:best at:seconds];
      }
      [_loader ahead:[_stream behind:s->_number]];
      [self place:part jumped:NO];
      NSData *config = part->_picture._apxConfig, *old = _track._apxConfig;
      if (!part->_picture || (_track && part->_segment->_turn == _part->_segment->_turn && part->_picture._apxMedia->codec == _track._apxMedia->codec && (config == old || [config isEqual:old]))) {
        _part = part;
        _next = 0;
        continue;
      }
      _after = part;
      _drained = YES;
      if (_decoder) _table->send(_decoder, NULL, 0, 0, 0);
      continue;
    }
    const struct ApxStreamUnit *u = _part->_units + _next++;
    if (!u->size || !_decoder) continue;
    int64_t tag = _tag++;
    double from = [self shown:u of:_part];
    _sent[tag % SENT].tag = tag;
    _sent[tag % SENT].shown = from;
    _sent[tag % SENT].length = u->length;
    _table->send(_decoder, (const uint8_t *)_part->_bytes.bytes + u->at, u->size, tag, from + u->length <= seconds);
  }
done:
  if (!best && _ahead) {  // the nearest there is
    best = _ahead, bestShown = _aheadShown, bestEnd = _aheadEnd;
    _ahead = nil;
  }
  if (!best) {
    _error = ApxMediaError(AVErrorDecodeFailed, @"Cannot Decode", @"The media data could not be decoded. It may be damaged.");
    return nil;
  }
  _last = best, _lastShown = bestShown, _lastEnd = bestEnd;
  if (_ahead) _lastEnd = _aheadShown;
  else if (over) _lastEnd = INFINITY;
  _from = MIN(seconds, bestShown) - NEAR;
  _until = _lastEnd - NEAR;
  return best;
}
@end
