// Subtitles, by the W3C's WebVTT, by 3GPP TS 26.245 (tx3g) and ISO/IEC 14496-30 (wvtt), and as RFC 8216 puts WebVTT into streams. Of the settings of a
// cue its line and its alignment count, of its marks bold, italics, underlining and the eight colours that have names.
#import "Subtitles.h"
#import <UIKit/UIKit.h>

enum { MOST_CUES = 50000, MOST_BYTES = 16 << 20, MOST_ONE = 1 << 16, MOST_SAMPLES = 1 << 18, MOST_MARKS = 64 };

@implementation ApxCue
@end

static void skip(ApxCue *c, NSString *what) {
  if (c->_skipped.count < 16 && ![c->_skipped containsObject:what]) c->_skipped = [c->_skipped ?: @[] arrayByAddingObject:what];
}

// ---- WebVTT ----
static double timeOf(NSString *s) {  // "hh:mm:ss.ttt", the hours may be left out; NAN: it is none
  NSArray<NSString *> *parts = [s componentsSeparatedByString:@":"];
  if (parts.count < 2 || parts.count > 3) return NAN;
  double v = 0;
  for (NSString *p in parts) {
    if (!p.length || p.length > 9 || [p rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789."].invertedSet].length) return NAN;
    v = v * 60 + p.doubleValue;
  }
  return v;
}
static NSDictionary<NSString *, UIColor *> *colours(void) {  // the names that WebVTT gives classes of its own
  static NSDictionary *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    all = @{@"white" : UIColor.whiteColor, @"lime" : UIColor.greenColor, @"cyan" : UIColor.cyanColor, @"red" : UIColor.redColor, @"yellow" : UIColor.yellowColor,
             @"magenta" : UIColor.magentaColor, @"blue" : UIColor.blueColor, @"black" : UIColor.blackColor};
  });
  return all;
}
static void mark(ApxCue *c, NSString *text) {  // takes the marks out of a cue's text
  NSMutableString *out = [NSMutableString string];
  NSMutableArray *open = [NSMutableArray array], *styles = [NSMutableArray array];  // open: name, where it began, colour
  NSDictionary *names = @{@"amp" : @"&", @"lt" : @"<", @"gt" : @">", @"nbsp" : @"\u00a0", @"lrm" : @"\u200e", @"rlm" : @"\u200f"};
  void (^close)(NSArray *) = ^(NSArray *one) {
    NSRange r = NSMakeRange([one[1] unsignedIntegerValue], out.length - [one[1] unsignedIntegerValue]);
    int flags = [one[0] isEqual:@"b"] ? APX_CUE_BOLD : [one[0] isEqual:@"i"] ? APX_CUE_ITALIC : [one[0] isEqual:@"u"] ? APX_CUE_UNDERLINE : 0;
    if (r.length && (flags || one[2] != NSNull.null)) [styles addObject:@[ [NSValue valueWithRange:r], @(flags), one[2] ]];
  };
  NSUInteger last = [text rangeOfString:@">" options:NSBackwardsSearch].location;  // behind it nothing is looked for: a cue may be full of beginnings
  for (NSUInteger i = 0; i < text.length;) {
    NSUInteger from = i;
    unichar ch = 0;
    for (; i < text.length; i++) if ((ch = [text characterAtIndex:i]) == '&' || (ch == '<' && last != NSNotFound && i < last)) break;
    [out appendString:[text substringWithRange:NSMakeRange(from, i - from)]];
    if (i == text.length) break;
    NSRange end = ch == '<' ? [text rangeOfString:@">" options:0 range:NSMakeRange(i, text.length - i)] : [text rangeOfString:@";" options:0 range:NSMakeRange(i, MIN(8, text.length - i))];
    if (!end.length) {
      [out appendString:@"&"];
      i++;
      continue;
    }
    NSString *inside = [text substringWithRange:NSMakeRange(i + 1, end.location - i - 1)];
    i = end.location + 1;
    if (ch == '&') {
      [out appendString:names[inside] ?: [NSString stringWithFormat:@"&%@;", inside]];
    } else if ([inside hasPrefix:@"/"]) {
      NSString *name = [inside substringFromIndex:1];
      for (NSUInteger k = open.count; k-- > 0;) {
        if (![open[k][0] isEqual:name]) continue;
        while (open.count > k) close(open.lastObject), [open removeLastObject];
        break;
      }
    } else if (inside.length && [NSCharacterSet.decimalDigitCharacterSet characterIsMember:[inside characterAtIndex:0]]) {
      skip(c, @"timestamp");
    } else if (inside.length && ![NSCharacterSet.decimalDigitCharacterSet characterIsMember:[inside characterAtIndex:0]] && open.count < MOST_MARKS) {
      NSArray *classes = [[inside componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet].firstObject componentsSeparatedByString:@"."];
      if (![@[ @"b", @"i", @"u", @"c" ] containsObject:classes[0]]) skip(c, classes[0]);
      id colour = NSNull.null;
      for (NSUInteger k = 1; k < classes.count; k++) colour = colours()[classes[k]] ?: colour;
      [open addObject:@[ classes[0], @(out.length), colour ]];
    }
  }
  while (open.count) close(open.lastObject), [open removeLastObject];
  c->_text = [out stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
  // The trimming takes nothing from the beginning: a cue's text begins with its first line.
  NSMutableArray *kept = [NSMutableArray array];
  for (NSArray *s in styles) {
    NSRange r = NSIntersectionRange([s[0] rangeValue], NSMakeRange(0, c->_text.length));
    if (r.length) [kept addObject:@[ [NSValue valueWithRange:r], s[1], s[2] ]];
  }
  c->_styles = kept;
}
static void settings(ApxCue *c, NSString *text) {
  c->_line = c->_lines = NAN;
  c->_align = NSTextAlignmentCenter;
  c->_how = text;
  for (NSString *one in [text componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet]) {
    NSRange colon = [one rangeOfString:@":"];
    if (!colon.length) continue;
    NSString *name = [one substringToIndex:colon.location], *value = [[one substringFromIndex:NSMaxRange(colon)] componentsSeparatedByString:@","].firstObject;
    if ([name isEqual:@"line"]) {
      if ([value hasSuffix:@"%"]) c->_line = MAX(0, MIN(1, value.doubleValue / 100));
      else if (value.length) c->_lines = MAX(-100, MIN(100, value.intValue));
      c->_above = [one hasSuffix:@",end"];
      if (!isnan(c->_lines)) skip(c, @"line");
    } else if ([name isEqual:@"align"]) {
      c->_align = [@[ @"left", @"start" ] containsObject:value] ? NSTextAlignmentLeft : [@[ @"right", @"end" ] containsObject:value] ? NSTextAlignmentRight : NSTextAlignmentCenter;
    } else if ([name isEqual:@"region"]) {
      skip(c, name);
    }
  }
}
ApxCue *ApxCueWith(NSString *marked, NSString *how) {
  ApxCue *c = [ApxCue new];
  settings(c, how);
  mark(c, marked);
  return c;
}
NSArray<ApxCue *> *ApxCuesOfVTT(NSString *text, double *local, double *clock) {
  if ([text hasPrefix:@"\ufeff"]) text = [text substringFromIndex:1];
  if (![text hasPrefix:@"WEBVTT"]) return nil;
  text = [[text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"] stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
  NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
  NSMutableArray *all = [NSMutableArray array];
  BOOL head = YES;
  for (NSUInteger i = 0; i < lines.count && all.count < MOST_CUES;) @autoreleasepool {
    NSString *line = lines[i++];
    if (!line.length) head = NO;
    if (head && [line hasPrefix:@"X-TIMESTAMP-MAP="]) {
      for (NSString *part in [[line substringFromIndex:16] componentsSeparatedByString:@","]) {
        if ([part hasPrefix:@"LOCAL:"]) *local = timeOf([part substringFromIndex:6]);
        if ([part hasPrefix:@"MPEGTS:"]) *clock = [part substringFromIndex:7].longLongValue / 90000.0;
      }
    }
    NSRange arrow = [line rangeOfString:@"-->"];
    if (!arrow.length) continue;  // a name, a note, a style: none of them has an arrow
    NSCharacterSet *space = NSCharacterSet.whitespaceCharacterSet;
    NSString *behind = [[line substringFromIndex:NSMaxRange(arrow)] stringByTrimmingCharactersInSet:space];
    NSRange gap = [behind rangeOfCharacterFromSet:space];
    ApxCue *c = [ApxCue new];
    c->_from = timeOf([[line substringToIndex:arrow.location] stringByTrimmingCharactersInSet:space]);
    c->_until = timeOf(gap.length ? [behind substringToIndex:gap.location] : behind);
    settings(c, gap.length ? [behind substringFromIndex:gap.location] : @"");
    NSMutableArray *own = [NSMutableArray array];
    while (i < lines.count && lines[i].length && own.count < 100) [own addObject:lines[i++]];
    NSString *said = [own componentsJoinedByString:@"\n"];
    if (!(c->_until > c->_from) || said.length > MOST_ONE) continue;
    mark(c, said);
    if (c->_text.length) [all addObject:c];
  }
  return all;
}

// ---- What a file's samples say ----
static uint32_t four(const uint8_t *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }
static void styled(ApxCue *c, const uint8_t *p, size_t n) {  // 'styl': from which character to which, a font, bold, italic and underlined, its size, a colour
  NSUInteger length = c->_text.length, count = n >= 2 ? (NSUInteger)p[0] << 8 | p[1] : 0, at = 0;
  uint32_t character = 0;
  NSMutableArray *all = [NSMutableArray array];
  for (NSUInteger i = 0; i < count && 2 + (i + 1) * 12 <= n; i++) {
    const uint8_t *s = p + 2 + i * 12;
    uint32_t ends[2] = {(uint32_t)s[0] << 8 | s[1], (uint32_t)s[2] << 8 | s[3]};
    if (ends[0] < character) break;  // they are in order
    NSUInteger units[2];
    for (int k = 0; k < 2; k++) {
      for (; character < ends[k] && at < length; character++) at += at + 1 < length && ([c->_text characterAtIndex:at] & 0xfc00) == 0xd800 ? 2 : 1;
      units[k] = at;
    }
    int flags = (s[6] & 1 ? APX_CUE_BOLD : 0) | (s[6] & 2 ? APX_CUE_ITALIC : 0) | (s[6] & 4 ? APX_CUE_UNDERLINE : 0);
    BOOL white = s[8] == 255 && s[9] == 255 && s[10] == 255 && s[11] == 255;
    if (units[1] <= units[0] || (!flags && white)) continue;
    id colour = white ? NSNull.null : [UIColor colorWithRed:s[8] / 255.0 green:s[9] / 255.0 blue:s[10] / 255.0 alpha:s[11] / 255.0];
    [all addObject:@[ [NSValue valueWithRange:NSMakeRange(units[0], units[1] - units[0])], @(flags), colour ]];
  }
  c->_styles = all;
}
NSArray<ApxCue *> *ApxCuesOfSample(uint32_t codec, NSData *d) {
  const uint8_t *p = d.bytes;
  size_t n = d.length;
  if (codec == 'tx3g' || codec == 'text') {  // its length, the text, and boxes with styles, of which one is known
    size_t length = n >= 2 ? (size_t)p[0] << 8 | p[1] : 0;
    if (!length || length > n - 2) return @[];
    BOOL wide = length >= 2 && ((p[2] == 0xfe && p[3] == 0xff) || (p[2] == 0xff && p[3] == 0xfe));
    ApxCue *c = ApxCueWith(@"", @"");
    c->_text = [[NSString alloc] initWithData:[d subdataWithRange:NSMakeRange(2, length)] encoding:wide ? NSUTF16StringEncoding : NSUTF8StringEncoding];
    for (size_t at = 2 + length; at + 8 <= n && codec == 'tx3g';) {
      size_t size = four(p + at);
      if (size < 8 || size > n - at) break;
      if (four(p + at + 4) == 'styl') styled(c, p + at + 8, size - 8);
      else skip(c, ApxMediaCode(four(p + at + 4)));
      at += size;
    }
    return c->_text.length ? @[ c ] : @[];
  }
  NSMutableArray *all = [NSMutableArray array];
  for (size_t at = 0; at + 8 <= n;) {  // 'vttc' for each cue, with 'sttg' and 'payl' in it
    size_t size = four(p + at);
    if (size < 8 || size > n - at) break;
    if (four(p + at + 4) == 'vttc') {
      NSString *said = nil, *how = @"";
      for (size_t in = at + 8; in + 8 <= at + size;) {
        size_t own = four(p + in);
        if (own < 8 || own > at + size - in) break;
        uint32_t kind = four(p + in + 4);
        NSString *text = kind == 'payl' || kind == 'sttg' ? [[NSString alloc] initWithBytes:p + in + 8 length:own - 8 encoding:NSUTF8StringEncoding] : nil;
        if (kind == 'payl') said = text;
        if (kind == 'sttg') how = text ?: @"";
        in += own;
      }
      ApxCue *c = ApxCueWith(said ?: @"", how);
      if (c->_text.length && all.count < 100) [all addObject:c];
    }
    at += size;
  }
  return all;
}

// ---- Loading ----
@implementation ApxTexts {
  ApxTrackSamples *_file;  // or
  ApxStream *_texts, *_film;
  ApxStreamLoader *_loader;
  uint32_t _codec;
  dispatch_block_t _changed;
  NSMutableArray<ApxCue *> *_cues;           // under @synchronized(self), as the rest
  NSMutableIndexSet *_loaded;                // the numbers of the segments that were read
  double _place;                             // that is wanted
  BOOL _works, _asked, _done, _stopped;      // _done: there is nothing more to load
  NSArray<ApxCue *> *_now;
}
- (instancetype)_apxInitChanged:(dispatch_block_t)changed __attribute__((objc_method_family(init))) {
  if ((self = [super init])) {
    _changed = [changed copy];
    _cues = [NSMutableArray array];
    _loaded = [NSMutableIndexSet indexSet];
  }
  return self;
}
- (instancetype)initWithAsset:(AVAsset *)asset track:(AVAssetTrack *)track changed:(dispatch_block_t)changed {
  uint32_t codec = track._apxMedia->codec;
  if (codec != 'tx3g' && codec != 'text' && codec != 'wvtt') {
    apx_gap([NSString stringWithFormat:@"AVFoundation: subtitles of the kind '%@' are not drawn", ApxMediaCode(codec)].UTF8String);
    return nil;
  }
  if ((self = [self _apxInitChanged:changed])) {
    _codec = codec;
    _file = [[ApxTrackSamples alloc] initWithAsset:asset track:track];
  }
  return _file ? self : nil;
}
- (instancetype)initWithRendition:(ApxStream *)texts of:(ApxStream *)film asset:(AVAsset *)asset changed:(dispatch_block_t)changed {
  if (!texts) {
    apx_gap("AVFoundation: captions that lie in the pictures of a stream are not drawn");
    return nil;
  }
  if ((self = [self _apxInitChanged:changed])) {
    _texts = texts;
    _film = film;
    _loader = [[ApxStreamLoader alloc] initWithStream:texts asset:asset];
  }
  return self;
}
- (void)dealloc { [self stop]; }
- (void)stop {
  @synchronized(self) {
    _stopped = YES;
    _changed = nil;
  }
  [_file cancel];
  [_loader cancel];
}
- (NSArray<ApxCue *> *)readFile {
  if (![_file open]) return @[];
  NSMutableArray *all = [NSMutableArray array];
  uint32_t scale = _file->_t->timescale;
  size_t bytes = 0;
  for (uint32_t i = 0; i < _file->_samples->count && i < MOST_SAMPLES && all.count < MOST_CUES && !_stopped; i++) @autoreleasepool {
    const ApxSample *s = _file->_samples->sample + i;
    if (s->size > MOST_ONE || (bytes += s->size) > MOST_BYTES) continue;
    NSData *d = [_file bytesOf:i];
    if (!d) break;
    double from = CMTimeGetSeconds([_file timeOf:i]);
    for (ApxCue *c in ApxCuesOfSample(_codec, d)) {
      c->_from = from;
      c->_until = from + s->length / (double)MAX(1, scale);
      [all addObject:c];
    }
  }
  return all;
}
// Where a cue lies in the film: its own time, by the map to the clock of the segments (RFC 8216, 3.5).
- (NSArray<ApxCue *> *)readSegment:(ApxStreamSegment *)s {
  NSError *wrong;
  NSData *d = [_loader raw:s error:&wrong];
  NSString *text = d.length && d.length < MOST_BYTES ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
  double local = 0, clock = 0;
  NSArray<ApxCue *> *all = text ? ApxCuesOfVTT(text, &local, &clock) : nil;
  if (!all) {
    if (d) apx_gap("AVFoundation: a segment of subtitles that is not WebVTT");
    else apx_log("a segment of subtitles cannot be read");
    return @[];
  }
  double more = clock - local - (isnan(_film->_zero) ? 0 : _film->_zero), wrap = (double)(1ll << 33) / 90000;
  if (!isfinite(more)) more = 0;
  if (all.count) more += wrap * round((s->_start - all[0]->_from - more) / wrap);  // the clock of a transport stream begins anew after a day
  for (ApxCue *c in all) c->_from += more, c->_until += more;
  return all;
}
- (ApxStreamSegment *)wanted {  // locked: the segment of now, and then the next one
  ApxStreamSegment *s = [_texts segmentAt:_place];
  for (int i = 0; i < 2 && s; i++) {
    if (!s->_missing && ![_loaded containsIndex:(NSUInteger)MAX(0, s->_number)]) return s;
    s = [_texts behind:s->_number];
  }
  return nil;
}
static void work(void *context) {
  ApxTexts *t = CFBridgingRelease(context);
  BOOL fine = !t->_texts || t->_texts.ready;
  for (BOOL more = YES; more;) @autoreleasepool {
    ApxStreamSegment *s = nil;
    NSArray<ApxCue *> *got = nil;
    if (fine && t->_texts) {
      [t->_texts renew];
      @synchronized(t) { s = [t wanted]; }
    }
    @try {
      got = !fine ? nil : t->_file ? [t readFile] : s ? [t readSegment:s] : nil;
    } @catch (NSException *e) {
      ApxMediaRaised(e);
    }
    dispatch_block_t changed;
    @synchronized(t) {
      if (t->_cues.count > MOST_CUES) {  // of a film that goes on for ever
        [t->_cues removeAllObjects];
        [t->_loaded removeAllIndexes];
      }
      for (ApxCue *c in got) {
        BOOL known = NO;  // a cue that lasts longer than its segment is in the next one, too
        for (NSUInteger i = t->_cues.count, k = 0; t->_texts && i-- > 0 && k < 200 && !known; k++) known = fabs(t->_cues[i]->_from - c->_from) < 1e-3 && [t->_cues[i]->_text isEqual:c->_text];
        if (!known) [t->_cues addObject:c];
      }
      if (s) [t->_loaded addIndex:(NSUInteger)MAX(0, s->_number)];
      t->_done = !fine || !t->_texts;
      more = !t->_stopped && !t->_done && [t wanted];
      t->_works = more;
      changed = t->_changed;
    }
    if (changed) changed();
  }
}
- (NSArray<ApxCue *> *)cuesAt:(double)seconds {
  @synchronized(self) {
    _place = seconds;
    BOOL grows = _texts && _asked && !_done;
    if (!_works && !_stopped && !_done && (!_asked || (grows && [self wanted]))) {
      _works = _asked = YES;
      apx_worker(work, (void *)CFBridgingRetain(self));
    }
    NSMutableArray *all = nil;
    for (ApxCue *c in _cues) {
      if (seconds < c->_from - 1e-6 || seconds >= c->_until - 1e-6) continue;
      if (!all) all = [NSMutableArray array];
      if (all.count < 20) [all addObject:c];
    }
    if (!all.count) _now = nil;
    else if (![all isEqual:_now]) _now = all;
    return _now;
  }
}
- (BOOL)works {
  @synchronized(self) {
    return _works && !_stopped;
  }
}
@end

// ---- Drawing ----
// UNDOCUMENTED: how a phone writes them. Here white on black that lets a little through, a twentieth of the picture high as WebVTT has it.
void ApxCuesDraw(NSArray<ApxCue *> *cues, CGRect film, CGRect part, double alpha) {
  CGRect room = CGRectInset(part, part.size.width * 0.05, part.size.height * 0.05);
  double size = MAX(9, MIN(48, film.size.height * 0.055)), bottom = CGRectGetMaxY(room);
  if (room.size.width < 20 || room.size.height < size) return;
  for (ApxCue *c in cues.reverseObjectEnumerator) {  // the last one is the lowest
    NSMutableParagraphStyle *how = [NSMutableParagraphStyle new];
    how.alignment = c->_align;
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:c->_text attributes:@{
      NSFontAttributeName : [UIFont systemFontOfSize:size], NSForegroundColorAttributeName : [UIColor colorWithWhite:1 alpha:alpha], NSParagraphStyleAttributeName : how}];
    for (NSArray *s in c->_styles) {
      [text enumerateAttribute:NSFontAttributeName inRange:[s[0] rangeValue] options:0 usingBlock:^(UIFont *font, NSRange r, BOOL *stop) {
        int flags = [s[1] intValue];
        UIFontDescriptorSymbolicTraits traits = font.fontDescriptor.symbolicTraits | (flags & APX_CUE_BOLD ? UIFontDescriptorTraitBold : 0) | (flags & APX_CUE_ITALIC ? UIFontDescriptorTraitItalic : 0);
        UIFontDescriptor *d = [font.fontDescriptor fontDescriptorWithSymbolicTraits:traits];
        if (d) [text addAttribute:NSFontAttributeName value:[UIFont fontWithDescriptor:d size:size] range:r];
        if (flags & APX_CUE_UNDERLINE) [text addAttribute:NSUnderlineStyleAttributeName value:@(NSUnderlineStyleSingle) range:r];
        if (s[2] != NSNull.null) [text addAttribute:NSForegroundColorAttributeName value:[s[2] colorWithAlphaComponent:alpha] range:r];
      }];
    }
    CGSize needs = [text boundingRectWithSize:CGSizeMake(room.size.width - size, room.size.height) options:NSStringDrawingUsesLineFragmentOrigin context:nil].size;
    needs = CGSizeMake(ceil(needs.width), MIN(ceil(needs.height), room.size.height));
    double x = c->_align == NSTextAlignmentLeft ? room.origin.x + size / 2 : c->_align == NSTextAlignmentRight ? CGRectGetMaxX(room) - size / 2 - needs.width : CGRectGetMidX(room) - needs.width / 2;
    double y = bottom - needs.height, line = [UIFont systemFontOfSize:size].lineHeight;
    BOOL placed = !isnan(c->_line) || !isnan(c->_lines);
    if (!isnan(c->_line)) y = film.origin.y + c->_line * film.size.height - (c->_above ? needs.height : 0);
    else if (!isnan(c->_lines)) y = c->_lines >= 0 ? room.origin.y + c->_lines * line : CGRectGetMaxY(room) + (c->_lines + 1) * line - needs.height;
    y = MAX(room.origin.y, MIN(y, CGRectGetMaxY(room) - needs.height));
    CGRect box = CGRectMake(round(x), round(y), needs.width, needs.height);
    [[UIColor colorWithWhite:0 alpha:0.7 * alpha] setFill];
    UIRectFillUsingBlendMode(CGRectInset(box, -size / 3, 0), kCGBlendModeNormal);
    [text drawWithRect:box options:NSStringDrawingUsesLineFragmentOrigin context:nil];
    if (!placed) bottom = y - 2;
  }
}
