// Films that are edited as files (AVMovie, AVMutableMovie): what a file's header says of its samples is changed or written anew, while the samples stay
// where they are, or go to the end of a file that the app names (AVMediaDataStorage). A film that is edited is a composition inside: each of its tracks has
// one of a composition behind it, from which it is played, read and written.
#import "Movies.h"
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

NSString *const AVMovieReferenceRestrictionsKey = @"AVMovieReferenceRestrictionsKey";
enum { MOST_BOXES = 1 << 17, MOST_HEADER = 256 << 20 };

static BOOL refuse(NSError **error, NSInteger code, NSString *why) {
  if (error) *error = ApxMediaError(code, @"The operation could not be completed", why);
  return NO;
}
static BOOL fails(NSError **error, NSError *e) {
  if (error) *error = e;
  return NO;
}
static NSError *systemError(int number) {
  if (number == ENOSPC || number == EDQUOT) return ApxMediaError(AVErrorDiskFull, @"Cannot Save", @"There is no more space on the disk.");
  return ApxMediaError(AVErrorUnknown, @"Cannot Save", [NSString stringWithFormat:@"The file could not be written (%s).", strerror(number)]);
}
static NSString *pathOf(NSURL *url) { return url.isFileURL ? url.URLByStandardizingPath.URLByResolvingSymlinksInPath.path : nil; }
static int put(int fd, const void *bytes, size_t n, int64_t at) {  // 0, or errno
  for (size_t done = 0; done < n;) {
    ssize_t some = pwrite(fd, (const uint8_t *)bytes + done, n - done, (off_t)(at + (int64_t)done));
    if (some < 0 && errno == EINTR) continue;
    if (some <= 0) return some ? errno : EIO;
    done += (size_t)some;
  }
  return 0;
}
static uint32_t word(const uint8_t *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }

// ---- The boxes of a file, one after the other ----
typedef struct { uint32_t type; int64_t at, size; int head; } Box;
static NSData *boxes(int fd, int64_t length, BOOL *open) {  // nil: it is no such file. open: what is written behind it would not be found
  NSMutableData *all = [NSMutableData data];
  int64_t at = 0;
  *open = NO;
  while (length - at >= 8) {
    uint8_t h[16];
    ssize_t got = pread(fd, h, sizeof h, (off_t)at);
    if (got < 8) return nil;
    Box b = {word(h + 4), at, word(h), 8};
    static const uint32_t FIRST[] = {'ftyp', 'moov', 'mdat', 'wide', 'free', 'skip', 'pnot'};
    BOOL known = at > 0;
    for (size_t i = 0; i < sizeof FIRST / sizeof *FIRST; i++) known |= FIRST[i] == b.type;
    if (!known) return nil;
    if (b.size == 1 && got == 16) b.size = (int64_t)((uint64_t)word(h + 8) << 32 | word(h + 12)), b.head = 16;
    if (b.size == 0) b.size = length - at, *open = YES;
    if (b.size < b.head || b.size > length - at) *open = YES, b.size = length - at;  // it was cut off, or is being written
    [all appendBytes:&b length:sizeof b];
    if (all.length > MOST_BOXES * sizeof b) return nil;
    at += b.size;
  }
  if (at != length) *open = YES;  // a few bytes that are no box
  return all;
}

// ---- A file as it was, though its header has been written anew since, or with a header that it does not have ----
@implementation ApxHeadedSource {
  ApxMediaSource *_file;  // nil: there are only the bytes of _tail
  int64_t _limit;
  NSArray<NSArray *> *_over;
  NSData *_tail;
}
- (instancetype)initWithSource:(ApxMediaSource *)file limit:(int64_t)limit over:(NSArray<NSArray *> *)over tail:(NSData *)tail {
  if ((self = [super init])) {
    _file = file;
    if (file) _url = file->_url;
    _limit = file ? limit : 0;
    _over = over;
    _tail = tail;
  }
  return self;
}
- (BOOL)open {
  if (_file && (![_file open] || _file->_length < _limit)) {
    _error = _file->_error ?: ApxMediaError(AVErrorFileFailedToParse, @"Cannot Open", @"The file is shorter than it was.");
    return NO;
  }
  _length = _limit + (int64_t)_tail.length;
  return YES;
}
- (int64_t)readAt:(int64_t)at into:(void *)to length:(size_t)n {
  if (at < 0 || at >= _length) return at < 0 ? -1 : 0;
  n = (size_t)MIN((int64_t)MIN(n, (size_t)INT64_MAX), _length - at);
  size_t first = at < _limit ? (size_t)MIN((int64_t)n, _limit - at) : 0;
  if (first) {
    int64_t got = [_file readAt:at into:to length:first];
    if (got < 0) _error = _file->_error;
    if (got != (int64_t)first) return got;
    NSUInteger low = 0, high = _over.count;  // the first that may reach behind `at`: they are in order, and at most 16 long
    while (low < high) {
      NSUInteger middle = (low + high) / 2;
      if ([_over[middle][0] longLongValue] + 16 <= at) low = middle + 1;
      else high = middle;
    }
    for (; low < _over.count; low++) {
      int64_t where = [_over[low][0] longLongValue];
      NSData *d = _over[low][1];
      if (where >= at + (int64_t)first) break;
      for (NSUInteger i = 0; i < d.length; i++)
        if (where + (int64_t)i >= at && where + (int64_t)i < at + (int64_t)first) ((uint8_t *)to)[where + (int64_t)i - at] = ((const uint8_t *)d.bytes)[i];
    }
  }
  if (n > first) memcpy((uint8_t *)to + first, (const uint8_t *)_tail.bytes + (at + (int64_t)first - _limit), n - first);
  return (int64_t)n;
}
- (NSData *)whole {
  if (_length > MOST_HEADER) return nil;
  NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)_length];
  return [self readAt:0 into:d.mutableBytes length:d.length] == _length ? d : nil;
}
- (void)cancel {
  [super cancel];
  [_file cancel];
}
- (void)close { [_file close]; }
@end
@implementation ApxMovieAsset {
  BOOL _headed, _alone;  // _alone: all that it needs is in _tail
  BOOL _data;
  int64_t _limit;
  NSArray<NSArray *> *_over;
  NSData *_tail;
}
// What is in front of `limit` is one box that nobody looks into. Samples may begin right behind a header of 8 bytes, so it is no longer than it has to be.
static NSArray *covered(int64_t limit) {
  BOOL large = limit > UINT32_MAX;
  uint8_t h[16] = {0, 0, 0, 1, 'f', 'r', 'e', 'e'};
  for (int i = 0; i < 4 && !large; i++) h[i] = (uint8_t)(limit >> (24 - i * 8));
  for (int i = 0; i < 8; i++) h[8 + i] = (uint8_t)((uint64_t)limit >> (56 - i * 8));
  return @[ @[ @0, [NSData dataWithBytes:h length:large ? 16 : 8] ] ];
}
- (instancetype)initWithURL:(NSURL *)url options:(NSDictionary *)options {
  if ((self = [super initWithURL:url options:options]) && url.isFileURL) [self keep:url];
  return self;
}
- (void)keep:(NSURL *)url {  // its header. What this does not find out is told when the asset loads, by whoever reads it then
  int fd = open(url.fileSystemRepresentation, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
  struct stat st;
  if (fd < 0) return;
  BOOL last = NO;
  NSData *all = !fstat(fd, &st) && S_ISREG(st.st_mode) ? boxes(fd, st.st_size, &last) : nil;
  const Box *b = all.bytes, *moov = NULL;
  NSUInteger n = all.length / sizeof *b;
  BOOL fragments = NO, samples = NO;
  for (NSUInteger i = 0; i < n; i++) {
    samples |= b[i].type == 'mdat';
    if (b[i].type == 'moov' && !moov) moov = b + i;
    fragments |= b[i].type == 'moof';
  }
  _limit = st.st_size;
  if (moov && fragments) {
    NSMutableArray *over = [NSMutableArray array];
    for (NSUInteger i = 0; i < n; i++) {
      if (b[i].type != 'moov' && b[i].type != 'moof' && b[i].type != 'mdat') continue;
      uint8_t h[16];
      if (pread(fd, h, (size_t)b[i].head, (off_t)b[i].at) == b[i].head) [over addObject:@[ @(b[i].at), [NSData dataWithBytes:h length:(NSUInteger)b[i].head] ]];
    }
    _over = over;
    _headed = YES;
  } else if (moov && moov->size <= MOST_HEADER && _limit >= 16 && (_limit <= UINT32_MAX || b->type != 'mdat' || b->head == 16)) {
    // The last: over 4 GiB the header that covers it has 16 bytes, and samples would be among them.
    NSMutableData *head = [NSMutableData dataWithLength:(NSUInteger)moov->size];
    if (pread(fd, head.mutableBytes, head.length, (off_t)moov->at) == (ssize_t)head.length) {
      _tail = head;
      _over = covered(_limit);
      _headed = YES;
      _alone = !samples;  // it may be written anew, and shorter, while this one is open
    }
  }
  close(fd);
}
- (instancetype)initWithFile:(NSURL *)url limit:(int64_t)limit header:(NSData *)moov {
  if ((self = [super initWithURL:url options:nil])) {
    _headed = YES;
    _limit = limit;
    _over = covered(limit);
    _tail = moov;
  }
  return self;
}
- (instancetype)initWithData:(NSData *)data options:(NSDictionary *)options {
  if ((self = [super initWithURL:[NSURL fileURLWithPath:@"/dev/null"] options:options])) {
    _headed = _data = YES;
    _tail = [data copy];
  }
  return self;
}
- (NSURL *)_apxFile { return _data ? nil : super._apxFile; }
- (ApxMediaSource *)_apxOpen {
  if (!_headed) return super._apxOpen;
  return [[ApxHeadedSource alloc] initWithSource:_data || _alone ? nil : ApxMediaSourceOf(self.URL, nil, nil) limit:_limit over:_over tail:_tail];
}
@end
AVAsset *ApxSteady(AVAsset *asset) {
  if (![asset isMemberOfClass:AVURLAsset.class] || !asset._apxFile) return asset;
  AVAsset *a = [[ApxMovieAsset alloc] initWithURL:asset._apxFile options:((AVURLAsset *)asset)._apxOptions];
  return [a _apxWait] && a.tracks.count == asset.tracks.count ? a : asset;
}

// ---- Where the samples go ----
@implementation AVMediaDataStorage {
  NSURL *_url;
  int _fd;
  int64_t _box, _end;  // the box that they are in at present, and where it ends; 0: there is none so far
}
- (instancetype)initWithURL:(NSURL *)url options:(NSDictionary *)options {
  if ((self = [super init])) {
    _url = [url copy];
    _fd = -1;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSURL *)URL { return _url; }
- (void)dealloc {
  if (_fd >= 0) close(_fd);
}
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p, URL = %@>", self.class, self, _url]; }
- (NSError *)_apxWrite:(NSError * (^)(int file, int64_t *place))block {
  @synchronized(self) {
    if (!_url.isFileURL) return ApxMediaError(AVErrorOperationNotSupportedForAsset, @"Cannot Save", @"Media data can only be written to a file.");
    struct stat own, now;  // a header that stands alone takes the place of the whole file
    if (_fd >= 0 && !fstat(_fd, &own) && !stat(_url.fileSystemRepresentation, &now) && (own.st_ino != now.st_ino || own.st_dev != now.st_dev)) close(_fd), _fd = -1, _box = 0;
    if (_fd < 0) _fd = open(_url.fileSystemRepresentation, O_RDWR | O_CREAT | O_CLOEXEC | O_NONBLOCK, 0644);
    struct stat st;
    if (_fd < 0 || fstat(_fd, &st)) return systemError(errno);
    if (!S_ISREG(st.st_mode)) return systemError(EINVAL);
    int64_t place = st.st_size;
    int wrong = 0;
    if (!_box || _end != place) {  // somebody else has written behind it
      BOOL open;
      NSData *all = boxes(_fd, place, &open);
      if (place && (!all.length || open)) return ApxMediaError(AVErrorFileFormatNotRecognized, @"Cannot Save", @"Nothing can be added to this file.");
      NSMutableData *d = place ? [NSMutableData data] : [[ApxMovieFile alloc] initOfType:AVFileTypeQuickTimeMovie].beginning;
      int64_t box = place + (int64_t)d.length;
      static const uint8_t MDAT[16] = {0, 0, 0, 1, 'm', 'd', 'a', 't', 0, 0, 0, 0, 0, 0, 0, 16};
      [d appendBytes:MDAT length:sizeof MDAT];
      if ((wrong = put(_fd, d.bytes, d.length, place))) {
        ftruncate(_fd, (off_t)place);
        return systemError(wrong);
      }
      _box = box;
      place = box + 16;
    }
    int64_t before = place;
    NSError *e = block(_fd, &place);
    if (e) {
      ftruncate(_fd, (off_t)before);
      _end = before;
      return e;
    }
    uint8_t size[8];
    for (int i = 0; i < 8; i++) size[i] = (uint8_t)((uint64_t)(place - _box) >> (56 - i * 8));
    _end = place;
    wrong = put(_fd, size, 8, _box + 8);
    return wrong ? systemError(wrong) : nil;
  }
}
@end

// Samples of tracks, written there one behind the other, `period` seconds of each track at a time, and a film made of them alone. ranges: of each track.
static AVAsset *copied(NSArray<AVAssetTrack *> *tracks, CMTimeRange range, AVMediaDataStorage *storage, double period, int64_t each, NSError **error) {
  if (!storage) return refuse(error, AVErrorUnknown, @"There is no storage that the media data could be copied to (defaultMediaDataStorage)."), nil;
  if (each < 0) return refuse(error, AVErrorUnknown, @"The alignment of chunks is negative."), nil;
  AVMutableComposition *c = [AVMutableComposition composition];
  NSMutableArray<ApxComposedSamples *> *all = [NSMutableArray array];
  NSMutableArray<NSMutableData *> *places = [NSMutableArray array];
  for (AVAssetTrack *t in tracks) {
    AVMutableCompositionTrack *one = [c addMutableTrackWithMediaType:t.mediaType preferredTrackID:t.trackID];
    if (![one insertTimeRange:range ofTrack:t atTime:kCMTimeZero error:error]) return nil;
    ApxComposedSamples *s = [[ApxComposedSamples alloc] initWithAsset:c track:one];
    if (![s open]) return fails(error, s->_error ?: ApxMediaError(AVErrorInvalidSourceMedia, @"Cannot Save", @"The track has no samples.")), nil;
    NSError *e = [[[ApxMovieFile alloc] initOfType:AVFileTypeQuickTimeMovie] refer:ApxMovieTrackLike(one, s, YES) to:s places:NULL scale:600];  // before anything is written
    if (e) return fails(error, e), nil;
    [all addObject:s];
    [places addObject:[NSMutableData dataWithLength:s->_samples->count * sizeof(int64_t)]];
  }
  __block int64_t end = 0;
  NSError *wrong = [storage _apxWrite:^NSError *(int file, int64_t *place) {
    uint32_t *next = calloc(MAX(1, all.count), sizeof *next);
    NSError *e = next ? nil : systemError(ENOMEM);
    for (BOOL more = YES; more && !e;) {
      more = NO;
      double now = INFINITY;  // the earliest one that waits
      for (NSUInteger i = 0; i < all.count; i++)
        if (next[i] < all[i]->_samples->count) now = MIN(now, all[i]->_samples->sample[next[i]].ticks / (double)all[i]->_t->timescale);
      for (NSUInteger i = 0; i < all.count && !e; i++) {
        ApxComposedSamples *s = all[i];
        const ApxSamples *from = s->_samples;
        int64_t *to = places[i].mutableBytes;
        BOOL first = YES;
        for (; next[i] < from->count && from->sample[next[i]].ticks / (double)s->_t->timescale < now + period; next[i]++) {
          @autoreleasepool {
            if (first && each > 1 && *place % each) *place += each - *place % each;
            first = NO;
            NSData *d = [s bytesOf:next[i]];
            int failed = d ? put(file, d.bytes, d.length, *place) : 0;
            if (!d || failed) {
              e = d ? systemError(failed) : s->_error ?: systemError(EIO);
              break;
            }
            to[next[i]] = *place;
            *place += (int64_t)d.length;
          }
        }
        more |= next[i] < from->count;
      }
    }
    free(next);
    end = *place;
    return e;
  }];
  if (wrong) return fails(error, wrong), nil;
  ApxMovieFile *f = [[ApxMovieFile alloc] initOfType:AVFileTypeQuickTimeMovie];
  f->_scale = 90000;
  for (NSUInteger i = 0; i < all.count; i++)
    if ((wrong = [f refer:ApxMovieTrackLike(all[i]->_track, all[i], YES) to:all[i] places:places[i].bytes scale:90000])) return fails(error, wrong), nil;
  AVAsset *a = [[ApxMovieAsset alloc] initWithFile:storage.URL limit:end header:[f description:@[] scale:90000]];
  if ([a _apxWait]) return a;
  return fails(error, a->_error), nil;
}

// ---- Headers ----
#pragma clang diagnostic ignored "-Wincomplete-implementation"  // what only has narrower types here is AVAsset's, and headers are written in a category
#pragma clang diagnostic ignored "-Wobjc-protocol-method-implementation"
ApxMovieTrack *ApxMovieTrackLike(AVAssetTrack *track, ApxComposedSamples *samples, BOOL movie) {
  ApxMovieTrack *t = [ApxMovieTrack new];
  const ApxMediaTrack *m = track._apxMedia;
  t->_kind = m->kind;
  t->_id = m->id;
  t->_turn = track.preferredTransform;
  t->_size = track.naturalSize;
  t->_volume = track.preferredVolume;
  t->_enabled = track.isEnabled;
  t->_group = (int)m->group;
  t->_language = track.languageCode;
  t->_tag = track.extendedLanguageTag;
  t->_metadata = track.metadata;
  memcpy(t->_aperture, m->aperture, sizeof t->_aperture);
  if ([track isKindOfClass:AVMutableMovieTrack.class]) t->_layer = (int)MAX(INT16_MIN, MIN(INT16_MAX, ((AVMutableMovieTrack *)track).layer));
  if (movie || m->kind != 'soun') {  // sounds have entries that differ between the two kinds of files
    for (ApxTrackSamples *f in samples->_files) {
      if (f == (id)NSNull.null || !f->_entry) continue;
      if (![track._apxComposed formatDescriptionReplacements].count) t->_entry = f->_entry;
      break;
    }
  }
  return t;
}
static BOOL takes(AVFileType type, AVAssetTrack *track) {
  if ([type isEqual:AVFileTypeQuickTimeMovie]) return YES;
  const ApxMediaTrack *m = track._apxMedia;
  if (m->kind == 'soun') {
    uint32_t f = ApxAudioFormatOf(m);
    return f != kAudioFormatLinearPCM && f != 0;
  }
  if ([type isEqual:AVFileTypeAppleM4A]) return NO;
  return m->kind == 'vide' ? m->codec == 'avc1' || m->codec == 'avc3' || m->codec == 'hvc1' || m->codec == 'hev1' || m->codec == 'mp4v' : m->kind == 'meta' || m->kind == 'sbtl' || m->kind == 'text';
}
static NSString *locationOf(NSURL *file, NSURL *base) {
  NSString *b = pathOf(base), *p = pathOf(file);
  if (b && ![b hasSuffix:@"/"]) b = [b stringByAppendingString:@"/"];
  if (b && [p hasPrefix:b]) return [[p substringFromIndex:b.length] stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
  return [NSURL fileURLWithPath:p].absoluteString;
}
// Takes the place of a file at once, or leaves it as it is.
static int instead(NSURL *url, NSData *d, mode_t mode) {
  char *real = realpath(url.fileSystemRepresentation, NULL), *new = NULL;  // not of a link to it
  if (!real) return errno;
  int wrong = asprintf(&new, "%.*s/.header.XXXXXX", (int)(strrchr(real, '/') - real), real) < 0 ? ENOMEM : 0, fd = wrong ? -1 : mkstemp(new);
  if (!wrong && fd < 0) wrong = errno;
  if (fd >= 0) {
    wrong = put(fd, d.bytes, d.length, 0);
    if (!wrong && fchmod(fd, mode & 07777)) wrong = errno;
    if (close(fd) && !wrong) wrong = errno;
    if (!wrong && rename(new, real)) wrong = errno;
    if (wrong) unlink(new);
  }
  free(real);
  free(new);
  return wrong;
}
@interface AVMovie ()
- (CMTimeScale)_apxScale;
@end
@implementation AVMovie (ApxHeader)
// self: the file that the header will be in; nil: it stands alone.
- (ApxMovieFile *)_apxFileOf:(AVFileType)type in:(NSURL *)destination alone:(BOOL)alone error:(NSError **)error {
  if (![self _apxWait]) return fails(error, self->_error), nil;
  if (![AVMovie.movieTypes containsObject:type]) return refuse(error, AVErrorFileFormatNotRecognized, @"A movie header of this type cannot be written."), nil;
  NSString *own = pathOf(destination);
  ApxMovieFile *f = [[ApxMovieFile alloc] initOfType:type];
  f->_rate = self.preferredRate;
  f->_loud = self.preferredVolume;
  f->_turn = self.preferredTransform;
  NSMutableDictionary<NSNumber *, ApxMovieTrack *> *written = [NSMutableDictionary dictionary];
  for (AVAssetTrack *t in self.tracks) {
    if (CMTimeCompare(t.timeRange.duration, kCMTimeZero) <= 0) continue;  // there is nothing to say of it
    if (!takes(type, t)) return refuse(error, AVErrorOperationNotSupportedForAsset, @"The file type does not take the format of a track."), nil;
    ApxComposedSamples *s = [[ApxComposedSamples alloc] initWithAsset:self track:t];
    if (![s open]) {
      if (s->_empty) continue;
      return fails(error, s->_error ?: ApxMediaError(AVErrorInvalidSourceMedia, @"Cannot Save", @"The samples of a track cannot be read.")), nil;
    }
    NSURL *where = nil;
    for (ApxTrackSamples *one in s->_files) {
      if (one == (id)NSNull.null || !one->_samples) continue;
      if (!one->_where) {
        apx_gap("AVFoundation: a movie header for samples that are on a server, in memory, or come from the app");
        return refuse(error, AVErrorOperationNotSupportedForAsset, @"The samples are not in a file."), nil;
      }
      if (where && ![pathOf(where) isEqual:pathOf(one->_where)]) {
        apx_gap("AVFoundation: a movie header for a track whose samples are in several files (copySampleData puts them into one)");
        return refuse(error, AVErrorOperationNotSupportedForAsset, @"The samples of a track are in several files."), nil;
      }
      where = one->_where;
    }
    ApxMovieTrack *to = ApxMovieTrackLike(t, s, [type isEqual:AVFileTypeQuickTimeMovie]);
    BOOL inside = own && [pathOf(where) isEqual:own];
    if (inside && alone) return refuse(error, AVErrorOperationNotAllowed, @"The file has samples of this movie, which would be lost."), nil;
    if (!inside) to->_elsewhere = locationOf(where, [t isKindOfClass:AVMutableMovieTrack.class] ? ((AVMutableMovieTrack *)t).sampleReferenceBaseURL : nil);
    NSError *e = [f refer:to to:s places:NULL scale:self._apxScale];
    if (e) return fails(error, e), nil;
    written[@(t.trackID)] = to;
  }
  NSDictionary *codes = ApxTrackReferences();
  for (AVAssetTrack *t in self.tracks) {
    ApxMovieTrack *one = written[@(t.trackID)];
    if (!one) continue;  // it has nothing that is played
    NSMutableArray *beside = [NSMutableArray array];
    for (NSString *kind in t.availableTrackAssociationTypes)
      for (AVAssetTrack *o in [t associatedTracksOfType:kind]) if (codes[kind] && written[@(o.trackID)]) [beside addObject:@[ written[@(o.trackID)], codes[kind] ]];
    one->_beside = beside;
  }
  return f;
}
- (NSData *)movieHeaderWithFileType:(AVFileType)type error:(NSError **)error {
  if (error) *error = nil;
  ApxMovieFile *f = [self _apxFileOf:type in:nil alone:YES error:error];
  if (!f) return nil;
  NSMutableData *d = f.beginning;
  [d appendData:[f description:self.metadata scale:self._apxScale]];
  return d;
}
- (BOOL)isCompatibleWithFileType:(AVFileType)type {
  if (![AVMovie.movieTypes containsObject:type]) return NO;
  for (AVAssetTrack *t in self.tracks) if (!takes(type, t)) return NO;
  return YES;
}
// UNDOCUMENTED: that no option means the first one. The new header goes to the end; only when it is there does the old one lose its name, so that the file
// has one at every moment.
- (BOOL)writeMovieHeaderToURL:(NSURL *)url fileType:(AVFileType)type options:(AVMovieWritingOptions)options error:(NSError **)error {
  if (error) *error = nil;
  if (!url.isFileURL) return refuse(error, AVErrorUnknown, @"A movie header can only be written to a file.");
  BOOL alone = (options & AVMovieWritingTruncateDestinationToMovieHeaderOnly) != 0;
  ApxMovieFile *f = [self _apxFileOf:type in:url alone:alone error:error];
  if (!f) return NO;
  NSData *moov = [f description:self.metadata scale:self._apxScale];
  int fd = open(url.fileSystemRepresentation, O_RDWR | O_CREAT | O_CLOEXEC | O_NONBLOCK, 0644), wrong = 0;
  struct stat st;
  if (fd < 0) return fails(error, systemError(errno));
  if (fstat(fd, &st) || !S_ISREG(st.st_mode)) {
    close(fd);
    return fails(error, systemError(EINVAL));
  }
  int64_t end = st.st_size;
  if (alone || !end) {
    NSMutableData *d = f.beginning;
    [d appendData:moov];
    wrong = end ? instead(url, d, st.st_mode) : put(fd, d.bytes, d.length, 0);
    if (wrong && !end) ftruncate(fd, 0);
  } else {
    BOOL last;
    NSData *all = boxes(fd, end, &last);
    if (!all.length || last) {
      close(fd);
      return refuse(error, AVErrorFileFormatNotRecognized, @"Nothing can be added to this file.");
    }
    wrong = put(fd, moov.bytes, moov.length, end);
    const Box *b = all.bytes;
    for (NSUInteger i = 0; i < all.length / sizeof *b && !wrong; i++)
      if (b[i].type == 'moov' || b[i].type == 'moof' || b[i].type == 'mfra' || b[i].type == 'sidx') wrong = put(fd, "free", 4, b[i].at + 4);
    if (wrong) ftruncate(fd, (off_t)end);
  }
  close(fd);
  if (wrong) return fails(error, systemError(wrong));
  [self _apxSaved];
  return YES;
}
@end

// ---- Films as they are ----
@implementation AVMovie
@dynamic tracks;
+ (NSArray *)movieTypes { return @[ AVFileTypeQuickTimeMovie, AVFileTypeMPEG4, AVFileTypeAppleM4V, AVFileTypeAppleM4A, AVFileType3GPP ]; }
+ (instancetype)movieWithURL:(NSURL *)url options:(NSDictionary *)options { return [[self alloc] initWithURL:url options:options]; }
+ (instancetype)movieWithData:(NSData *)data options:(NSDictionary *)options { return [[self alloc] initWithData:data options:options]; }
- (instancetype)initWithURL:(NSURL *)url options:(NSDictionary *)options {
  if (!url) [NSException raise:NSInvalidArgumentException format:@"*** -[%@ initWithURL:options:]: invalid parameter not satisfying: URL", self.class];
  if ((self = [super init])) {
    _URL = [url copy];
    _home = [self _apxHomeAt:url options:options];
  }
  return self;
}
- (instancetype)initWithData:(NSData *)data options:(NSDictionary *)options {
  if (!data) [NSException raise:NSInvalidArgumentException format:@"*** -[%@ initWithData:options:]: invalid parameter not satisfying: data", self.class];
  if ((self = [super init])) {
    _data = [data copy];
    _home = [[ApxMovieAsset alloc] initWithData:data options:options];
  }
  return self;
}
- (AVURLAsset *)_apxHomeAt:(NSURL *)url options:(NSDictionary *)options { return [[ApxMovieAsset alloc] initWithURL:url options:options]; }
- (Class)_apxKind { return AVMovieTrack.class; }
- (AVMediaDataStorage *)defaultMediaDataStorage { return nil; }
- (void)_apxBegin {
  AVURLAsset *home = _home;
  if (!home) return [super _apxBegin];
  [home _apxLoad:^{
    if (home._apxStream) {
      [self _apxEnd:AVKeyValueStatusFailed error:ApxMediaError(AVErrorFileFormatNotRecognized, @"Cannot Open", @"This is no movie file.")];
      return;
    }
    if (home->_state == AVKeyValueStatusLoaded) [self _apxLike:home];
    [self _apxEnd:home->_state error:home->_error];
  }];
}
- (void)_apxLike:(AVAsset *)home {
  NSMutableArray *all = [NSMutableArray array];
  for (AVAssetTrack *t in home->_tracks) {
    AVMovieTrack *one = [[self._apxKind alloc] _initApxLike:t in:self];
    one->_home = home;
    if (!home._apxFile) one->_url = nil;
    [all addObject:one];
  }
  _tracks = all;
  _duration = home->_duration;
  _metadata = home->_metadata;
  _problem = home->_problem;
  _extends = home->_extends, _pieces = home->_pieces;
  _rate = home->_rate, _volume = home->_volume, _turn = home->_turn;
}
- (void)_apxSaved {}
- (CMTimeScale)_apxScale { return self.duration.timescale > 0 ? self.duration.timescale : 600; }
- (BOOL)canContainMovieFragments { return self.canContainFragments; }
- (BOOL)containsMovieFragments { return self.containsFragments; }
- (ApxMediaSource *)_apxSource { return _home._apxSource; }
- (NSURL *)_apxFile { return _home._apxFile; }
- (BOOL)_apxServes { return _home._apxServes; }
- (BOOL)_apxNeedsMain { return _home._apxNeedsMain; }
- (NSArray *)_apxRequestsFrom:(uint64_t *)number { return [_home _apxRequestsFrom:number]; }
- (void)_apxTells:(AVPlayerItem *)item { [_home _apxTells:item]; }
- (void)cancelLoading { [_home cancelLoading]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [[AVMutableMovie alloc] _initApxLike:self error:NULL]; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p, URL = %@>", self.class, self, _URL]; }
@end
@implementation AVMovieTrack {
  CMTimeRange _shown, _decoded;
  BOOL _ranged;
}
- (AVAsset *)_apxHome { return self.asset ?: _home; }
- (NSInteger)alternateGroupID { return self._apxGroup; }
- (AVMediaDataStorage *)mediaDataStorage { return nil; }
- (AVAssetTrack *)_apxOrigin { return self; }  // whose samples are the media of this one
- (void)_apxRanges:(CMTimeRange *)shown decoded:(CMTimeRange *)decoded {  // UNDOCUMENTED: that they are those of the whole file, whatever is played of it
  @synchronized(self) {
    if (!_ranged) {
      _shown = _decoded = kCMTimeRangeZero;
      AVAssetTrack *t = self._apxOrigin;
      ApxTrackSamples *s = t && !t._apxComposed ? [[ApxTrackSamples alloc] initWithAsset:t._apxHome track:t] : nil;
      if ([s open] && s->_samples->count) {
        const ApxSample *a = s->_samples->sample, *last = a + s->_samples->count - 1;
        int64_t from = INT64_MAX, to = INT64_MIN;
        for (const ApxSample *one = a; one <= last; one++) from = MIN(from, ApxSampleShown(one)), to = MAX(to, ApxSampleShown(one) + one->length);
        CMTimeScale scale = (CMTimeScale)s->_t->timescale;
        _shown = CMTimeRangeFromTimeToTime(CMTimeMake(from, scale), CMTimeMake(to, scale));
        _decoded = CMTimeRangeFromTimeToTime(CMTimeMake(a->ticks, scale), CMTimeMake(last->ticks + last->length, scale));
      }
      _ranged = YES;
    }
    *shown = _shown;
    *decoded = _decoded;
  }
}
- (CMTimeRange)mediaPresentationTimeRange {
  CMTimeRange a, b;
  [self _apxRanges:&a decoded:&b];
  return a;
}
- (CMTimeRange)mediaDecodeTimeRange {
  CMTimeRange a, b;
  [self _apxRanges:&a decoded:&b];
  return b;
}
@end

// ---- Films that are edited ----
@implementation AVMutableMovieTrack {
  AVMutableCompositionTrack *_line;
  AVAssetTrack *_origin;  // of the file that the film was opened from, or nil
  ApxMovieTrack *_added;  // what was appended, once there is something
  ApxMovieFile *_adds;
  AVMediaDataStorage *_into;
  int64_t _until;         // where that ends there
  CMTime _before;         // how long the media of _origin is: what was appended comes behind it
  CGSize _natural;        // that was set, or zero
  NSArray *_texts;
}
@synthesize mediaDataStorage = _storage;
- (instancetype)_initApxLine:(AVMutableCompositionTrack *)line in:(AVMutableMovie *)movie like:(AVAssetTrack *)other {
  if ((self = [super _initApxLike:line in:movie])) {
    _line = line;
    _before = kCMTimeZero;
    _preferredMediaChunkDuration = kCMTimeInvalid;
    if (other) [self _apxSettingsOf:other];
    [self _apxFollow];
    _modified = NO;
  }
  return self;
}
- (void)_apxSettingsOf:(AVAssetTrack *)other {
  const ApxMediaTrack *m = other._apxMedia;
  _t.enabled = m->enabled, _t.volume = m->volume, _t.group = m->group;
  memcpy(_t.matrix, m->matrix, sizeof _t.matrix);
  memcpy(_t.language, m->language, sizeof _t.language);
  memcpy(_t.aperture, m->aperture, sizeof _t.aperture);
  _tag = other.extendedLanguageTag;
  if (_t.kind == 'vide') _natural = other.naturalSize;
  _texts = other.metadata;
  if ([other isKindOfClass:AVMutableMovieTrack.class]) _layer = ((AVMutableMovieTrack *)other).layer;
}
- (void)_apxOrigin:(AVAssetTrack *)track {
  _origin = track;
  _home = track._apxHome;  // which a track does not keep
}
- (AVAssetTrack *)_apxOrigin { return _origin; }
- (AVMutableCompositionTrack *)_apxLine { return _line; }
- (AVCompositionTrack *)_apxComposed { return _line; }
- (void)_apxFollow {  // what the composition's track says of its samples; the rest is this one's own
  @synchronized(self) {
    ApxMediaTrack t = *_line._apxMedia;
    t.enabled = _t.enabled, t.volume = _t.volume, t.group = _t.group;
    memcpy(t.matrix, _t.matrix, sizeof t.matrix);
    memcpy(t.language, _t.language, sizeof t.language);
    memcpy(t.aperture, _t.aperture, sizeof t.aperture);
    if (_natural.width > 0) t.width = _natural.width, t.height = _natural.height;
    _t = t;
    _length = _line->_length;
    _formats = nil;
  }
  [self setModified:YES];
}
- (void)setModified:(BOOL)modified {
  _modified = modified;
  if (modified) ((AVMutableMovie *)self.asset).modified = YES;
}
- (NSArray *)formatDescriptions { return _line.formatDescriptions; }
- (NSArray *)segments { return _line.segments; }
- (BOOL)isPlayable { return _line.isPlayable; }
- (BOOL)isDecodable { return _line.isDecodable; }
- (BOOL)hasProtectedContent { return _t.encrypted; }
- (BOOL)isSelfContained {  // UNDOCUMENTED: what that means before the header is written. Here that all samples are in the file that the film was opened from
  NSString *own = pathOf(((AVMovie *)self.asset).URL);
  for (AVCompositionTrackSegment *s in _line.segments) if (!s.empty && !(own && s.sourceURL && s._apxTrack.isSelfContained && [pathOf(s.sourceURL) isEqual:own])) return NO;
  return YES;
}
- (NSArray *)availableTrackAssociationTypes { return _line.availableTrackAssociationTypes; }
- (NSArray *)associatedTracksOfType:(AVTrackAssociationType)type {
  NSMutableArray *all = [NSMutableArray array];
  for (AVAssetTrack *t in [_line associatedTracksOfType:type]) {
    AVAssetTrack *own = [self.asset trackWithTrackID:t.trackID];
    if (own) [all addObject:own];
  }
  return all;
}
#define SET(set, name, type, change) \
  - (type)name { return super.name; } \
  - (void)set:(type)value { \
    change; \
    [self setModified:YES]; \
  }
SET(setEnabled, isEnabled, BOOL, _t.enabled = value)
SET(setPreferredVolume, preferredVolume, float, _t.volume = value)
SET(setAlternateGroupID, alternateGroupID, NSInteger, _t.group = (uint32_t)MAX(0, MIN(INT16_MAX, value)))
SET(setExtendedLanguageTag, extendedLanguageTag, NSString *, _tag = [value copy])
SET(setLanguageCode, languageCode, NSString *, memset(_t.language, 0, 4); if (value.length == 3) strlcpy(_t.language, value.UTF8String ?: "", 4))
SET(setPreferredTransform, preferredTransform, CGAffineTransform, _t.matrix[0] = value.a; _t.matrix[1] = value.b; _t.matrix[2] = value.c; _t.matrix[3] = value.d; _t.matrix[4] = value.tx; _t.matrix[5] = value.ty)
- (CGSize)naturalSize { return super.naturalSize; }
- (void)setNaturalSize:(CGSize)size {
  if (!(size.width >= 0 && size.height >= 0 && size.width < 32768 && size.height < 32768)) return;
  _natural = size;
  [self _apxFollow];
}
- (void)setLayer:(NSInteger)layer {
  _layer = layer;
  [self setModified:YES];
}
- (CMTimeScale)timescale { return self.naturalTimeScale; }
- (void)setTimescale:(CMTimeScale)scale {
  _line.naturalTimeScale = MAX(0, scale);
  [self _apxFollow];
}
- (NSArray *)metadata { return _texts ?: @[]; }
- (void)setMetadata:(NSArray *)items {
  _texts = [items copy];
  [self setModified:YES];
}
- (CGSize)_apxAperture:(int)number { return _t.aperture[0] > 0 ? CGSizeMake(_t.aperture[number * 2], _t.aperture[number * 2 + 1]) : self.naturalSize; }
- (void)_apxAperture:(int)number to:(CGSize)size {
  if (!(size.width > 0 && size.height > 0 && size.width < 32768 && size.height < 32768)) return;
  CGSize own = self.naturalSize;
  for (int i = 0; i < 3 && !(_t.aperture[0] > 0); i++) _t.aperture[i * 2 + 1] = own.height, _t.aperture[i * 2] = i ? own.width : 0;
  if (!(_t.aperture[0] > 0)) _t.aperture[0] = own.width;
  _t.aperture[number * 2] = size.width, _t.aperture[number * 2 + 1] = size.height;
  [self setModified:YES];
}
- (CGSize)cleanApertureDimensions { return [self _apxAperture:0]; }
- (CGSize)productionApertureDimensions { return [self _apxAperture:1]; }
- (CGSize)encodedPixelsDimensions { return [self _apxAperture:2]; }
- (void)setCleanApertureDimensions:(CGSize)size { [self _apxAperture:0 to:size]; }
- (void)setProductionApertureDimensions:(CGSize)size { [self _apxAperture:1 to:size]; }
- (void)setEncodedPixelsDimensions:(CGSize)size { [self _apxAperture:2 to:size]; }
- (void)setPreferredMediaChunkSize:(NSInteger)size {
  _preferredMediaChunkSize = size;
  if (size) apx_gap("AVFoundation: preferredMediaChunkSize of a movie's track (runs are as long as the movie's interleavingPeriod)");
}

- (BOOL)insertTimeRange:(CMTimeRange)range ofTrack:(AVAssetTrack *)track atTime:(CMTime)start copySampleData:(BOOL)copy error:(NSError **)error {
  if (error) *error = nil;
  AVAsset *home = track._apxHome, *steady = track._apxComposed ? home : ApxSteady(home);
  if (steady != home) track = [steady trackWithTrackID:track.trackID] ?: track;
  if (copy && track) {
    AVMutableMovie *m = (AVMutableMovie *)self.asset;
    range = CMTimeRangeGetIntersection(range, track.timeRange);
    if (!CMTIMERANGE_IS_VALID(range) || CMTIMERANGE_IS_EMPTY(range)) return refuse(error, AVErrorInvalidSourceMedia, @"The track has nothing in this time range.");
    if (track._apxMedia->kind != _t.kind) return refuse(error, AVErrorInvalidSourceMedia, @"The track has media of another type.");
    steady = copied(@[ track ], range, _storage ?: m.defaultMediaDataStorage, [self _apxPeriod:m], _preferredMediaChunkAlignment, error);
    if (!steady) return NO;
    track = steady.tracks.firstObject;
    range = track.timeRange;
  }
  BOOL fine = [_line insertTimeRange:range ofTrack:track atTime:start error:error];
  if (fine) [self _apxFollow];
  return fine;
}
- (double)_apxPeriod:(AVMutableMovie *)movie {
  double period = CMTIME_IS_NUMERIC(movie.interleavingPeriod) ? CMTimeGetSeconds(movie.interleavingPeriod) : 0.5;
  if (CMTIME_IS_NUMERIC(_preferredMediaChunkDuration) && _preferredMediaChunkDuration.value > 0) period = MIN(period, CMTimeGetSeconds(_preferredMediaChunkDuration));
  return MAX(0.001, period);
}
- (void)insertEmptyTimeRange:(CMTimeRange)range {
  [_line insertEmptyTimeRange:range];
  [self _apxFollow];
}
- (void)removeTimeRange:(CMTimeRange)range {
  [_line removeTimeRange:range];
  [self _apxFollow];
}
- (void)scaleTimeRange:(CMTimeRange)range toDuration:(CMTime)duration {
  [_line scaleTimeRange:range toDuration:duration];
  [self _apxFollow];
}
- (void)replaceFormatDescription:(CMFormatDescriptionRef)original withFormatDescription:(CMFormatDescriptionRef)other {
  [_line replaceFormatDescription:original withFormatDescription:other];
  [self _apxFollow];
}
- (void)addTrackAssociationToTrack:(AVMovieTrack *)track type:(AVTrackAssociationType)type {
  if (track.asset != self.asset || !track) return;
  [_line addTrackAssociationToTrack:(id)track type:type];
  [self setModified:YES];
}
- (void)removeTrackAssociationToTrack:(AVMovieTrack *)track type:(AVTrackAssociationType)type {
  [_line removeTrackAssociationToTrack:(id)track type:type];
  [self setModified:YES];
}

// ---- Samples that are appended: first they are only media, and part of the film once a range of that is inserted ----
- (CMTime)_apxStep:(int64_t)ticks { return CMTimeAdd(_before, CMTimeMake(ticks, _added->_scale)); }
- (BOOL)appendSampleBuffer:(CMSampleBufferRef)buffer decodeTime:(CMTime *)decoded presentationTime:(CMTime *)shown error:(NSError **)error {
  if (error) *error = nil;
  if (decoded) *decoded = kCMTimeInvalid;
  if (shown) *shown = kCMTimeInvalid;
  AVMediaDataStorage *storage = _storage ?: ((AVMutableMovie *)self.asset).defaultMediaDataStorage;
  if (!storage) return refuse(error, AVErrorUnknown, @"There is no storage that the samples could be written to (mediaDataStorage).");
  if (!buffer || !CMSampleBufferDataIsReady(buffer) || !CMSampleBufferGetNumSamples(buffer)) return refuse(error, AVErrorInvalidSourceMedia, @"The buffer has no samples.");
  if (!CMSampleBufferGetDataBuffer(buffer)) {
    if (!CMSampleBufferGetImageBuffer(buffer)) apx_gap("AVFoundation: samples that a buffer only refers to, for a movie's track");
    return refuse(error, AVErrorInvalidSourceMedia, @"The buffer has no samples as they are in a file.");
  }
  @synchronized(self) {
    if (_into && ![pathOf(_into.URL) isEqual:pathOf(storage.URL)]) {
      apx_gap("AVFoundation: samples of one movie track that go to one storage first and then to another");
      return refuse(error, AVErrorOperationNotSupportedForAsset, @"The track's samples go to another storage already.");
    }
    if (!_added) {
      CMTimeRange a, b;
      [self _apxRanges:&a decoded:&b];
      _before = CMTimeMaximum(CMTimeRangeGetEnd(a), CMTimeRangeGetEnd(b));
      _added = [ApxMovieTrack new];
      _added->_kind = _t.kind;
      _added->_turn = CGAffineTransformIdentity;
      _added->_volume = 1;
      _added->_enabled = YES;
      if (_t.kind != 'soun' && _t.samples) _added->_scale = self.naturalTimeScale;
      _adds = [[ApxMovieFile alloc] initOfType:AVFileTypeQuickTimeMovie];
    }
    ApxMovieTrack *t = _added;
    NSError *wrong = [storage _apxWrite:^NSError *(int file, int64_t *place) {
      NSError *e = [self->_adds add:t sample:buffer to:file at:(uint64_t)*place];
      if (!e) *place = self->_adds.length;
      self->_until = *place;
      return e;
    }];
    if (wrong) return fails(error, wrong);
    _into = storage;
    CMTime at = kCMTimeInvalid, seen = kCMTimeInvalid;
    [t first:&at shown:&seen of:buffer];
    if (decoded) *decoded = CMTimeAdd(_before, at);
    if (shown) *shown = CMTimeAdd(_before, seen);
  }
  [self setModified:YES];
  return YES;
}
- (CMTimeRange)_apxMedia:(CMTimeRange)own with:(CMTimeRange (^)(void))more {
  @synchronized(self) {
    if (!_added || !_added->_count) return own;
    CMTimeRange added = more();
    added.start = CMTimeAdd(added.start, _before);
    return CMTIMERANGE_IS_EMPTY(own) ? added : CMTimeRangeGetUnion(own, added);
  }
}
- (CMTimeRange)mediaPresentationTimeRange {
  return [self _apxMedia:super.mediaPresentationTimeRange with:^{ return [self->_added media:YES]; }];
}
- (CMTimeRange)mediaDecodeTimeRange {
  return [self _apxMedia:super.mediaDecodeTimeRange with:^{ return [self->_added media:NO]; }];
}
- (BOOL)insertMediaTimeRange:(CMTimeRange)media intoTimeRange:(CMTimeRange)range {
  if (!CMTIME_IS_NUMERIC(media.start) || !CMTIME_IS_NUMERIC(media.duration) || media.duration.value <= 0 || !CMTIME_IS_NUMERIC(range.duration) || range.duration.value <= 0) return NO;
  @synchronized(self) {
    AVAssetTrack *from = _origin;
    AVAsset *a __attribute__((objc_precise_lifetime)) = from._apxHome;  // a track does not keep it
    CMTime off = kCMTimeZero;  // the time of the samples that is 0 in `from`
    if (_added && _added->_count && CMTimeCompare(media.start, _before) >= 0) {
      a = [[ApxMovieAsset alloc] initWithFile:_into.URL limit:_until header:[_adds description:@[] scale:90000]];
      if (![a _apxWait]) return NO;
      from = a.tracks.firstObject;
      off = CMTimeAdd(_before, [_added media:YES].start);
    } else if (from) {
      const ApxMediaTrack *m = from._apxMedia;
      off = CMTimeSubtract(CMTimeMake(m->from, from.naturalTimeScale), CMTimeMakeWithSeconds(m->start, from.naturalTimeScale));
    }
    CMTimeRange there = CMTimeRangeMake(CMTimeSubtract(media.start, off), media.duration), all = from.timeRange;
    if (!from || CMTimeCompare(there.start, all.start) < 0 || CMTimeCompare(there.start, CMTimeRangeGetEnd(all)) >= 0) return NO;
    CMTime start = CMTIME_IS_INVALID(range.start) ? _line->_length : range.start;
    CMTimeRange inside = CMTimeRangeGetIntersection(there, all);
    CMTime lasts = CMTimeCompare(there.duration, range.duration) ? CMTimeMapDurationFromRangeToRange(inside.duration, there, CMTimeRangeMake(kCMTimeZero, range.duration)) : inside.duration;
    if (![_line insertTimeRange:inside ofTrack:from atTime:start error:NULL]) return NO;
    if (CMTimeCompare(lasts, inside.duration)) [_line scaleTimeRange:CMTimeRangeMake(start, inside.duration) toDuration:lasts];
  }
  [self _apxFollow];
  return YES;
}
@end

@implementation AVMutableMovie {
  AVMutableComposition *_line;
  CMTimeScale _scale;
}
@dynamic tracks;
@synthesize defaultMediaDataStorage = _storage;
+ (instancetype)movieWithURL:(NSURL *)url options:(NSDictionary *)options error:(NSError **)error { return [[self alloc] initWithURL:url options:options error:error]; }
+ (instancetype)movieWithData:(NSData *)data options:(NSDictionary *)options error:(NSError **)error { return [[self alloc] initWithData:data options:options error:error]; }
+ (instancetype)movieWithSettingsFromMovie:(AVMovie *)movie options:(NSDictionary *)options error:(NSError **)error { return [[self alloc] initWithSettingsFromMovie:movie options:options error:error]; }
- (instancetype)_apxEmpty {
  _line = [AVMutableComposition composition];
  _interleavingPeriod = CMTimeMake(1, 2);
  _state = AVKeyValueStatusLoaded;  // there is nothing to wait for from now on
  _waiting = nil;
  _scale = 600;
  return self;
}
- (instancetype)initWithURL:(NSURL *)url options:(NSDictionary *)options { return [self initWithURL:url options:options error:NULL]; }
- (instancetype)initWithData:(NSData *)data options:(NSDictionary *)options { return [self initWithData:data options:options error:NULL]; }
- (instancetype)initWithURL:(NSURL *)url options:(NSDictionary *)options error:(NSError **)error {
  if (error) *error = nil;
  return (self = [super initWithURL:url options:options]) ? [self _apxTake:_home error:error] : nil;
}
- (instancetype)initWithData:(NSData *)data options:(NSDictionary *)options error:(NSError **)error {
  if (error) *error = nil;
  return (self = [super initWithData:data options:options]) ? [self _apxTake:_home error:error] : nil;
}
- (instancetype)initWithSettingsFromMovie:(AVMovie *)movie options:(NSDictionary *)options error:(NSError **)error {
  if (error) *error = nil;
  if (movie && ![movie _apxWait]) return fails(error, movie->_error), nil;
  if ((self = [super init])) {
    [self _apxEmpty];
    if (movie) [self _apxSettingsOf:movie];
  }
  return self;
}
- (instancetype)_initApxLike:(AVMovie *)other error:(NSError **)error {
  if (!(self = [super init])) return nil;
  _URL = other->_URL;
  _data = other->_data;
  _home = other->_home;
  if (!(self = [self _apxTake:other error:error])) return nil;
  _storage = other.defaultMediaDataStorage;
  return self;
}
- (void)_apxSettingsOf:(AVAsset *)other {
  _rate = other.preferredRate, _volume = other.preferredVolume, _turn = other.preferredTransform;
  _metadata = other.metadata;
  _scale = [other isKindOfClass:AVMovie.class] ? ((AVMovie *)other)._apxScale : other.duration.timescale > 0 ? other.duration.timescale : 600;
}
- (instancetype)_apxTake:(AVAsset *)home error:(NSError **)error {
  if (![home _apxWait] || home._apxStream) return fails(error, home->_error ?: ApxMediaError(AVErrorFileFormatNotRecognized, @"Cannot Open", @"This is no movie file.")), nil;
  [self _apxEmpty];
  [self _apxSettingsOf:home];
  _extends = home->_extends, _pieces = home->_pieces;
  NSMutableArray *all = [NSMutableArray array];
  for (AVAssetTrack *t in home.tracks) {
    AVMutableCompositionTrack *line = [_line addMutableTrackWithMediaType:t.mediaType preferredTrackID:t.trackID];
    if (!line || (CMTimeCompare(t.timeRange.duration, kCMTimeZero) > 0 && ![line insertTimeRange:t.timeRange ofTrack:t atTime:kCMTimeZero error:error])) return nil;
    AVMutableMovieTrack *own = [[AVMutableMovieTrack alloc] _initApxLine:line in:self like:t];
    [own _apxOrigin:[t isKindOfClass:AVMovieTrack.class] ? ((AVMovieTrack *)t)._apxOrigin : t];
    [all addObject:own];
  }
  for (AVAssetTrack *t in home.tracks)
    for (NSString *kind in t.availableTrackAssociationTypes)
      for (AVAssetTrack *o in [t associatedTracksOfType:kind]) [[_line trackWithTrackID:t.trackID] addTrackAssociationToTrack:(id)o type:kind];
  _tracks = all;
  _modified = NO;
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return [[AVMutableMovie alloc] _initApxLike:self error:NULL]; }  // which nobody edits
- (void)_apxSaved {
  self.modified = NO;
  for (AVMutableMovieTrack *t in self.tracks) t.modified = NO;
}
- (BOOL)_apxComposed { return YES; }
- (ApxMediaSource *)_apxSource { return nil; }
- (NSArray *)tracks {
  @synchronized(self) {
    return _tracks;
  }
}
- (CMTime)duration { return CMTimeConvertScale(_line.duration, _scale, kCMTimeRoundingMethod_RoundHalfAwayFromZero); }
- (CGSize)_apxNatural {
  CGSize all = CGSizeZero;
  for (AVAssetTrack *t in [self tracksWithMediaType:AVMediaTypeVideo]) all = CGSizeMake(MAX(all.width, t.naturalSize.width), MAX(all.height, t.naturalSize.height));
  return all;
}
- (BOOL)isPlayable { return _line.isPlayable; }
- (BOOL)isReadable { return _line.isPlayable; }
- (BOOL)_apxNeedsMain { return _line._apxNeedsMain; }
- (CMTimeScale)_apxScale { return _scale; }
- (CMTimeScale)timescale { return _scale; }
- (void)setTimescale:(CMTimeScale)scale {
  if (scale <= 0) return;
  _scale = scale;
  _modified = YES;
}
SET(setPreferredRate, preferredRate, float, _rate = value)
SET(setPreferredVolume, preferredVolume, float, _volume = value)
SET(setPreferredTransform, preferredTransform, CGAffineTransform, _turn = value)
SET(setMetadata, metadata, NSArray *, _metadata = [value copy])
- (void)_apxFollow {
  for (AVMutableMovieTrack *t in self.tracks) [t _apxFollow];
  _modified = YES;
}
- (AVMutableMovieTrack *)addMutableTrackWithMediaType:(AVMediaType)type copySettingsFromTrack:(AVAssetTrack *)track options:(NSDictionary *)options {
  @synchronized(self) {
    AVMutableCompositionTrack *line = [_line addMutableTrackWithMediaType:type preferredTrackID:kCMPersistentTrackID_Invalid];
    if (!line) return nil;
    AVMutableMovieTrack *t = [[AVMutableMovieTrack alloc] _initApxLine:line in:self like:[track.mediaType isEqual:type] ? track : nil];
    _tracks = [_tracks arrayByAddingObject:t];
    _modified = YES;
    return t;
  }
}
- (NSArray *)addMutableTracksCopyingSettingsFromTracks:(NSArray<AVAssetTrack *> *)tracks options:(NSDictionary *)options {
  NSMutableArray *all = [NSMutableArray array];
  NSMutableDictionary *new = [NSMutableDictionary dictionary];
  for (AVAssetTrack *t in tracks) {
    AVMutableMovieTrack *one = [self addMutableTrackWithMediaType:t.mediaType copySettingsFromTrack:t options:options];
    if (!one) continue;
    [all addObject:one];
    new[@(t.trackID)] = one;
  }
  for (AVAssetTrack *t in tracks)  // what they are for each other they are here as well
    for (NSString *kind in t.availableTrackAssociationTypes)
      for (AVAssetTrack *o in [t associatedTracksOfType:kind]) if (new[@(o.trackID)]) [new[@(t.trackID)] addTrackAssociationToTrack:new[@(o.trackID)] type:kind];
  return all;
}
- (void)removeTrack:(AVMovieTrack *)track {
  @synchronized(self) {
    if (![_tracks containsObject:track]) return;
    [_line removeTrack:((AVMutableMovieTrack *)track)._apxLine];
    NSMutableArray *rest = [_tracks mutableCopy];
    [rest removeObjectIdenticalTo:track];
    _tracks = rest;
    _modified = YES;
  }
}
- (AVMutableMovieTrack *)mutableTrackCompatibleWithTrack:(AVAssetTrack *)track {
  for (AVMutableMovieTrack *t in self.tracks) if ([t._apxLine _apxTakes:track]) return t;
  return nil;
}
- (BOOL)insertTimeRange:(CMTimeRange)range ofAsset:(AVAsset *)asset atTime:(CMTime)start copySampleData:(BOOL)copy error:(NSError **)error {
  if (error) *error = nil;
  if (![asset _apxWait]) return fails(error, asset ? asset->_error : ApxMediaError(AVErrorNoSourceTrack, @"The operation could not be completed", @"There is no asset."));
  AVAsset *from = ApxSteady(asset);
  if (copy) {
    range = CMTimeRangeGetIntersection(range, CMTimeRangeMake(kCMTimeZero, from.duration));
    NSMutableArray *some = [NSMutableArray array];
    int64_t each = 0;
    for (AVAssetTrack *t in from.tracks) {
      CMTimeRange part = CMTimeRangeGetIntersection(range, t.timeRange);
      if ([@[ AVMediaTypeVideo, AVMediaTypeAudio, AVMediaTypeMetadata ] containsObject:t.mediaType] && CMTIMERANGE_IS_VALID(part) && !CMTIMERANGE_IS_EMPTY(part)) [some addObject:t];
    }
    if (!some.count) return refuse(error, AVErrorInvalidSourceMedia, @"The asset has nothing in this time range.");
    for (AVMutableMovieTrack *t in self.tracks) each = MAX(each, t.preferredMediaChunkAlignment);
    AVAsset *own = copied(some, range, _storage, CMTIME_IS_NUMERIC(_interleavingPeriod) ? MAX(0.001, CMTimeGetSeconds(_interleavingPeriod)) : 0.5, each, error);
    if (!own) return NO;
    range = CMTimeRangeMake(kCMTimeZero, range.duration);
    from = own;
  }
  @synchronized(self) {
    if (![_line insertTimeRange:range ofAsset:from atTime:start error:error]) return NO;
    NSMutableArray *all = [_tracks mutableCopy];
    for (AVMutableCompositionTrack *line in _line.tracks) {
      BOOL known = NO;
      for (AVMutableMovieTrack *t in _tracks) known |= t._apxLine == line;
      if (known) continue;
      AVAssetTrack *like = nil;
      for (AVCompositionTrackSegment *s in line.segments) if (!like && !s.empty) like = [asset trackWithTrackID:s.sourceTrackID] ?: s._apxTrack;
      [all addObject:[[AVMutableMovieTrack alloc] _initApxLine:line in:self like:like]];
    }
    _tracks = all;
  }
  [self _apxFollow];
  return YES;
}
- (void)insertEmptyTimeRange:(CMTimeRange)range {
  [_line insertEmptyTimeRange:range];
  [self _apxFollow];
}
- (void)removeTimeRange:(CMTimeRange)range {
  [_line removeTimeRange:range];
  [self _apxFollow];
}
- (void)scaleTimeRange:(CMTimeRange)range toDuration:(CMTime)duration {
  [_line scaleTimeRange:range toDuration:duration];
  [self _apxFollow];
}
@end
