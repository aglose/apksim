// Tracks of captions: 3GPP timed text (3GPP TS 26.245) and WebVTT in MPEG-4 (ISO/IEC 14496-30), written with an adaptor and read with one; and files
// of iTunes timed text, which is a profile of the W3C's TTML.
#import "Captions.h"
#import "MovieFile.h"
#import <UIKit/UIKit.h>

enum { MOST_SAMPLES = 1 << 18, MOST_BYTES = 16 << 20, MOST_TEXT = 1 << 15, MOST_CAPTIONS = 1 << 17 };
static void number(NSMutableData *d, uint64_t v, int bytes) {
  for (int i = bytes - 1; i >= 0; i--) {
    uint8_t b = (uint8_t)(v >> (i * 8));
    [d appendBytes:&b length:1];
  }
}
static void box(NSMutableData *d, uint32_t type, NSData *inside) {
  number(d, inside.length + 8, 4);
  number(d, type, 4);
  [d appendData:inside];
}
NSData *ApxTextEntry(uint32_t codec) {  // nil: it has none that is known here
  NSMutableData *in = [NSMutableData data], *d = [NSMutableData data];
  number(in, 1, 8);  // which place its samples are in
  if (codec == 'wvtt') {
    box(in, 'vttC', [@"WEBVTT" dataUsingEncoding:NSUTF8StringEncoding]);
  } else if (codec == 'tx3g') {
    number(in, 0, 4);
    number(in, 1, 1);     // in the middle
    number(in, 0xff, 1);  // at the bottom
    number(in, 0, 4);     // nothing behind the text
    number(in, 0, 8);     // the box is all of the track
    number(in, 0, 4);
    number(in, 1, 2);
    number(in, 0, 1);
    number(in, 18, 1);
    number(in, 0xffffffff, 4);
    NSMutableData *fonts = [NSMutableData data];
    number(fonts, 1, 2);
    number(fonts, 1, 2);
    number(fonts, 10, 1);
    [fonts appendData:[@"Sans-Serif" dataUsingEncoding:NSASCIIStringEncoding]];
    box(in, 'ftab', fonts);
  } else {
    return nil;
  }
  box(d, codec, in);
  return d;
}

// ---- A caption and the marks of WebVTT ----
static NSString *colourName(const uint8_t *p) {  // that WebVTT has a class for; nil: none
  if (p[3] < 128) return nil;
  for (int i = 0; i < 3; i++) if (p[i] > 40 && p[i] < 215) return nil;
  static NSString *const NAMES[8] = {@"black", @"blue", @"lime", @"cyan", @"red", @"magenta", @"yellow", @"white"};
  return NAMES[(p[0] > 127) << 2 | (p[1] > 127) << 1 | (p[2] > 127)];
}
static NSString *escaped(NSString *s, BOOL xml) {
  s = [[[s stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"] stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"] stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"];
  return xml ? [s stringByReplacingOccurrencesOfString:@"\"" withString:@"&quot;"] : s;
}
static void lost(NSDictionary *all) {
  if (all[ApxCaptionRuby] || all[ApxCaptionCombine] || all[ApxCaptionBack] || [all[ApxCaptionDecoration] unsignedIntegerValue] & ~AVCaptionDecorationUnderline)
    apx_gap("AVFoundation: ruby, combined digits, backgrounds and lines over or through the text of captions in a file (they are left out)");
}
static double percent(AVCaptionDimension d) { return d.units == AVCaptionUnitsTypePercent ? MAX(0, MIN(100, d.value)) : NAN; }
static NSString *plain(double v) { return [NSString stringWithFormat:@"%g", round(v * 100) / 100]; }
NSString *ApxVTTOfCaption(AVCaption *c, NSString **settings) {
  NSMutableString *out = [NSMutableString string];
  [c->_rich enumerateAttributesInRange:NSMakeRange(0, c->_rich.length) options:0 usingBlock:^(NSDictionary *all, NSRange r, BOOL *stop) {
    uint8_t p[4];
    NSString *colour = ApxCaptionColour((__bridge CGColorRef)all[ApxCaptionColor], p) ? colourName(p) : nil;
    if (all[ApxCaptionColor] && !colour) apx_gap("AVFoundation: a colour of a caption that WebVTT has no name for (it is left out)");
    lost(all);
    BOOL bold = [all[ApxCaptionWeight] integerValue] == AVCaptionFontWeightBold, italic = [all[ApxCaptionStyle] integerValue] == AVCaptionFontStyleItalic;
    BOOL line = ([all[ApxCaptionDecoration] unsignedIntegerValue] & AVCaptionDecorationUnderline) != 0;
    [out appendFormat:@"%@%@%@%@%@%@%@%@%@", colour ? [NSString stringWithFormat:@"<c.%@>", colour] : @"", bold ? @"<b>" : @"", italic ? @"<i>" : @"", line ? @"<u>" : @"",
                      escaped([c->_rich.string substringWithRange:r], NO), line ? @"</u>" : @"", italic ? @"</i>" : @"", bold ? @"</b>" : @"", colour ? @"</c>" : @""];
  }];
  // An empty line would end a cue in a file; in a sample it may be, but whoever takes it out puts it into one.
  while ([out rangeOfString:@"\n\n"].length) [out replaceOccurrencesOfString:@"\n\n" withString:@"\n" options:0 range:NSMakeRange(0, out.length)];
  NSMutableArray *how = [NSMutableArray array];
  AVCaptionRegion *g = c->_region;
  double x = g ? percent(g.origin.x) : NAN, y = g ? percent(g.origin.y) : NAN, w = g ? percent(g.size.width) : NAN, h = g ? percent(g.size.height) : NAN;
  if (g.writingMode == AVCaptionRegionWritingModeTopToBottomAndRightToLeft) {
    [how addObject:@"vertical:rl"];
  } else if (g) {
    if (g.displayAlignment == AVCaptionRegionDisplayAlignmentAfter && !isnan(y + h)) {
      if (y + h < 99) [how addObject:[NSString stringWithFormat:@"line:%@%%,end", plain(y + h)]];  // else it is where all cues are
    } else if (!isnan(y)) {
      [how addObject:[NSString stringWithFormat:@"line:%@%%", plain(y)]];
    }
    if (!isnan(x + w) && w > 0 && w < 100) {
      [how addObject:[NSString stringWithFormat:@"position:%@%%,center", plain(x + w / 2)]];
      [how addObject:[NSString stringWithFormat:@"size:%@%%", plain(w)]];
    }
  }
  static NSString *const ALIGN[5] = {@"align:start", @"align:end", nil, @"align:left", @"align:right"};
  if ((NSUInteger)c->_align < 5 && ALIGN[c->_align]) [how addObject:ALIGN[c->_align]];
  *settings = [how componentsJoinedByString:@" "];
  return out;
}
static AVCaptionRegion *regionOf(NSString *how) {  // nil: that of all cues
  double line = NAN, position = NAN, size = 100;
  BOOL end = NO, down = NO;
  for (NSString *one in [how componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet]) {
    NSRange colon = [one rangeOfString:@":"];
    if (!colon.length) continue;
    NSString *name = [one substringToIndex:colon.location], *value = [one substringFromIndex:NSMaxRange(colon)], *first = [value componentsSeparatedByString:@","].firstObject;
    double v = [first hasSuffix:@"%"] ? MAX(0, MIN(100, first.doubleValue)) : NAN;
    if ([name isEqual:@"line"]) line = v, end = [value hasSuffix:@",end"];
    if ([name isEqual:@"position"]) position = v;
    if ([name isEqual:@"size"] && !isnan(v)) size = v;
    if ([name isEqual:@"vertical"]) down = YES;
  }
  if (isnan(line) && isnan(position) && size >= 100 && !down) return nil;
  AVMutableCaptionRegion *r = [AVMutableCaptionRegion new];
  AVCaptionDimension (^of)(double) = ^(double v) { return AVCaptionDimensionMake(isnan(v) ? 0 : v, isnan(v) ? AVCaptionUnitsTypeUnspecified : AVCaptionUnitsTypePercent); };
  r.displayAlignment = end || isnan(line) ? AVCaptionRegionDisplayAlignmentAfter : AVCaptionRegionDisplayAlignmentBefore;
  r.origin = AVCaptionPointMake(of(isnan(position) ? NAN : MAX(0, position - size / 2)), of(end ? 0 : line));
  r.size = AVCaptionSizeMake(of(size), of(end ? line : NAN));
  if (down) r.writingMode = AVCaptionRegionWritingModeTopToBottomAndRightToLeft;
  return [r copy];
}
ApxCue *ApxCueOfCaption(AVCaption *c) {
  NSString *how;
  (void)ApxVTTOfCaption(c, &how);
  ApxCue *q = ApxCueWith(@"", how);
  q->_text = c->_rich.string;
  q->_from = CMTimeGetSeconds(c->_range.start);
  q->_until = CMTimeGetSeconds(CMTimeRangeGetEnd(c->_range));
  NSMutableArray *styles = [NSMutableArray array];
  [c->_rich enumerateAttributesInRange:NSMakeRange(0, c->_rich.length) options:0 usingBlock:^(NSDictionary *all, NSRange r, BOOL *stop) {
    int flags = ([all[ApxCaptionWeight] integerValue] == AVCaptionFontWeightBold ? APX_CUE_BOLD : 0) | ([all[ApxCaptionStyle] integerValue] == AVCaptionFontStyleItalic ? APX_CUE_ITALIC : 0) |
                ([all[ApxCaptionDecoration] unsignedIntegerValue] & AVCaptionDecorationUnderline ? APX_CUE_UNDERLINE : 0);
    id colour = all[ApxCaptionColor] ? [UIColor colorWithCGColor:(__bridge CGColorRef)all[ApxCaptionColor]] : NSNull.null;
    if (flags || all[ApxCaptionColor]) [styles addObject:@[ [NSValue valueWithRange:r], @(flags), colour ]];
  }];
  q->_styles = styles;
  return q;
}
AVCaption *ApxCaptionOfCue(ApxCue *q, CMTimeRange range) {
  AVMutableCaption *c = [[AVMutableCaption alloc] initWithText:q->_text ?: @"" timeRange:range];
  for (NSArray *s in q->_styles) {
    NSRange r = [s[0] rangeValue];
    int flags = [s[1] intValue];
    if (flags & APX_CUE_BOLD) [c setFontWeight:AVCaptionFontWeightBold inRange:r];
    if (flags & APX_CUE_ITALIC) [c setFontStyle:AVCaptionFontStyleItalic inRange:r];
    if (flags & APX_CUE_UNDERLINE) [c setDecoration:AVCaptionDecorationUnderline inRange:r];
    if (s[2] != NSNull.null) [c setTextColor:[s[2] CGColor] inRange:r];
  }
  c.region = regionOf(q->_how);
  c.textAlignment = [q->_how rangeOfString:@"align:start"].length ? AVCaptionTextAlignmentStart : [q->_how rangeOfString:@"align:end"].length ? AVCaptionTextAlignmentEnd
                  : q->_align == NSTextAlignmentLeft ? AVCaptionTextAlignmentLeft : q->_align == NSTextAlignmentRight ? AVCaptionTextAlignmentRight : AVCaptionTextAlignmentCenter;
  AVCaption *done = [c copy];
  done->_skipped = q->_skipped;
  return done;
}

// ---- Samples ----
static NSData *sampleOf(uint32_t codec, NSArray<AVCaption *> *captions) {  // nil: it is too long
  NSMutableData *d = [NSMutableData data];
  if (codec == 'wvtt') {
    for (AVCaption *c in captions) {
      NSMutableData *cue = [NSMutableData data];
      NSString *how, *said = ApxVTTOfCaption(c, &how);
      if (how.length) box(cue, 'sttg', [how dataUsingEncoding:NSUTF8StringEncoding]);
      box(cue, 'payl', [said dataUsingEncoding:NSUTF8StringEncoding]);
      box(d, 'vttc', cue);
    }
    if (!captions.count) box(d, 'vtte', [NSData data]);
    return d.length > MOST_TEXT ? nil : d;
  }
  // One text for all of them, each on lines of its own. Places in it are counted in characters of Unicode, not in halves of them.
  NSMutableAttributedString *all = [NSMutableAttributedString new];
  for (AVCaption *c in captions) {
    if (all.length) [all appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n"]];
    [all appendAttributedString:c->_rich];
    if (c->_region && ![c->_region isEqual:AVCaptionRegion.appleITTBottomRegion] && ![c->_region isEqual:AVCaptionRegion.subRipTextBottomRegion])
      apx_gap("AVFoundation: the region of a caption in a track of 3GPP timed text (it is at the bottom)");
  }
  NSData *text = [all.string dataUsingEncoding:NSUTF8StringEncoding];
  if (text.length > MOST_TEXT) return nil;
  number(d, text.length, 2);
  [d appendData:text];
  NSMutableData *styles = [NSMutableData data];
  __block int count = 0;
  __block uint32_t at = 0;
  [all enumerateAttributesInRange:NSMakeRange(0, all.length) options:0 usingBlock:^(NSDictionary *one, NSRange r, BOOL *stop) {
    uint32_t from = at, flags = 0;
    at += (uint32_t)[[all.string substringWithRange:r] lengthOfBytesUsingEncoding:NSUTF32StringEncoding] / 4;
    uint8_t p[4] = {255, 255, 255, 255};
    if ([one[ApxCaptionWeight] integerValue] == AVCaptionFontWeightBold) flags |= 1;
    if ([one[ApxCaptionStyle] integerValue] == AVCaptionFontStyleItalic) flags |= 2;
    if ([one[ApxCaptionDecoration] unsignedIntegerValue] & AVCaptionDecorationUnderline) flags |= 4;
    lost(one);
    if ((!ApxCaptionColour((__bridge CGColorRef)one[ApxCaptionColor], p) && !flags) || count >= 1000) return;
    count++;
    number(styles, from, 2);
    number(styles, at, 2);
    number(styles, 1, 2);
    number(styles, flags, 1);
    number(styles, 18, 1);
    [styles appendBytes:p length:4];
  }];
  if (count) {
    NSMutableData *in = [NSMutableData data];
    number(in, (uint64_t)count, 2);
    [in appendData:styles];
    box(d, 'styl', in);
  }
  return d;
}

// ---- Writing ----
// What an adaptor holds back, and how it is written. The input keeps this and not the adaptor, which may be gone before the input is marked as finished.
@interface ApxCaptionLine : NSObject {
 @package
  uint32_t _codec;
  CMFormatDescriptionRef _format;
  AVCaptionGrouper *_groups;
  CMTime _begun, _ends;
}
@end
@implementation ApxCaptionLine
- (void)dealloc {
  if (_format) CFRelease(_format);
}
- (BOOL)put:(NSData *)d at:(CMTime)time length:(CMTime)length to:(AVAssetWriterInput *)input {
  CMSampleTimingInfo when = {.duration = length, .presentationTimeStamp = time, .decodeTimeStamp = kCMTimeInvalid};
  CMSampleBufferRef b = d && _format ? ApxSampleOf(d.bytes, d.length, _format, 1, when, d.length) : NULL;
  if (!b) return NO;
  BOOL done = [input appendSampleBuffer:b];
  CFRelease(b);
  return done;
}
- (BOOL)group:(AVCaptionGroup *)group to:(AVAssetWriterInput *)input {
  CMTimeRange r = group.timeRange;
  if (!CMTIME_IS_NUMERIC(r.start) || !CMTIME_IS_NUMERIC(r.duration) || r.duration.value <= 0 || (CMTIME_IS_VALID(_ends) && CMTimeCompare(r.start, _ends) < 0)) return NO;
  NSData *d = sampleOf(_codec, group.captions);
  if (!d) return NO;
  if (CMTIME_IS_VALID(_ends) && CMTimeCompare(r.start, _ends) > 0 && ![self put:sampleOf(_codec, @[]) at:_ends length:CMTimeSubtract(r.start, _ends) to:input]) return NO;
  if (![self put:d at:r.start length:r.duration to:input]) return NO;
  _ends = CMTimeRangeGetEnd(r);
  return YES;
}
- (BOOL)flush:(CMTime)time to:(AVAssetWriterInput *)input {
  for (AVCaptionGroup *g in [_groups flushAddedCaptionsIntoGroupsUpToTime:time]) if (![self group:g to:input]) return NO;
  return YES;
}
@end
@implementation AVAssetWriterInputCaptionAdaptor {
  ApxCaptionLine *_line;
}
+ (instancetype)assetWriterInputCaptionAdaptorWithAssetWriterInput:(AVAssetWriterInput *)input { return [[self alloc] initWithAssetWriterInput:input]; }
- (instancetype)initWithAssetWriterInput:(AVAssetWriterInput *)input {
  if (![@[ AVMediaTypeText, AVMediaTypeSubtitle, AVMediaTypeClosedCaption ] containsObject:input.mediaType ?: @""])
    [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriterInputCaptionAdaptor initWithAssetWriterInput:] the input is not one for texts"];
  if ((self = [super init])) {
    _assetWriterInput = input;
    ApxCaptionLine *line = _line = [ApxCaptionLine new];
    line->_begun = line->_ends = kCMTimeInvalid;
    line->_groups = [AVCaptionGrouper new];
    uint32_t codec = ApxCaptionFormat(input.outputSettings) ?: input.sourceFormatHint ? CMFormatDescriptionGetMediaSubType(input.sourceFormatHint) : 0;
    if (!codec) codec = [input.mediaType isEqual:AVMediaTypeText] ? 'wvtt' : 'tx3g';  // UNDOCUMENTED: what it is when nobody says it
    line->_codec = codec;
    const char *kind = input.mediaType.UTF8String;
    CMFormatDescriptionCreate(NULL, (uint32_t)kind[0] << 24 | (uint32_t)kind[1] << 16 | (uint32_t)kind[2] << 8 | (uint32_t)kind[3], codec, NULL, &line->_format);
    input._apxAtEnd = ^(AVAssetWriterInput *own) { [line flush:kCMTimePositiveInfinity to:own]; };
  }
  return self;
}
- (BOOL)appendCaptionGroup:(AVCaptionGroup *)group {
  if (!group) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriterInputCaptionAdaptor appendCaptionGroup:] invalid parameter not satisfying: captionGroup != nil"];
  if (![_assetWriterInput _apxMay:_cmd]) return NO;
  if (_assetWriterInput._apxText) {  // one that goes on from the group before is there already
    for (AVCaption *c in group.captions) {
      NSArray *all = _assetWriterInput._apxTexts;
      NSUInteger late = MIN(all.count, 64);
      if (![[all subarrayWithRange:NSMakeRange(all.count - late, late)] containsObject:c] && ![_assetWriterInput _apxCaption:c]) return NO;
    }
    return YES;
  }
  return [_line group:group to:_assetWriterInput];
}
// UNDOCUMENTED: that captions come in the order of their beginnings, and that one which does not is refused with NO while the writer goes on. What of a
// caption lies beside the next one is only written when that is there.
- (BOOL)appendCaption:(AVCaption *)caption {
  if (!caption) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriterInputCaptionAdaptor appendCaption:] invalid parameter not satisfying: caption != nil"];
  if (![_assetWriterInput _apxMay:_cmd]) return NO;
  if (_assetWriterInput._apxText) return [_assetWriterInput _apxCaption:caption];
  CMTimeRange r = caption.timeRange;
  if (!CMTIME_IS_NUMERIC(r.start) || !CMTIME_IS_NUMERIC(r.duration) || r.duration.value <= 0) return NO;
  if ((CMTIME_IS_VALID(_line->_begun) && CMTimeCompare(r.start, _line->_begun) < 0) || (CMTIME_IS_VALID(_line->_ends) && CMTimeCompare(r.start, _line->_ends) < 0) || !sampleOf(_line->_codec, @[ caption ])) return NO;
  _line->_begun = r.start;
  if (![_line flush:r.start to:_assetWriterInput]) return NO;
  [_line->_groups addCaption:caption];
  return YES;
}
@end

// ---- Reading ----
@implementation AVAssetReaderOutputCaptionAdaptor {
  NSMutableArray<AVCaptionGroup *> *_all;  // that are still to be given
  NSMapTable<AVCaption *, AVCaptionGroup *> *_first;  // in which group a caption is for the first time
}
+ (instancetype)assetReaderOutputCaptionAdaptorWithAssetReaderTrackOutput:(AVAssetReaderTrackOutput *)output { return [[self alloc] initWithAssetReaderTrackOutput:output]; }
- (instancetype)initWithAssetReaderTrackOutput:(AVAssetReaderTrackOutput *)output {
  if (![@[ AVMediaTypeText, AVMediaTypeSubtitle, AVMediaTypeClosedCaption ] containsObject:output.mediaType ?: @""])
    [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetReaderOutputCaptionAdaptor initWithAssetReaderTrackOutput:] the output is not one of texts"];
  if (![output _apxAdapt])
    [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetReaderOutputCaptionAdaptor initWithAssetReaderTrackOutput:] the output has an adaptor already, or its reader has begun"];
  if ((self = [super init])) {
    _assetReaderTrackOutput = output;
    _first = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
  }
  return self;
}
// The whole track at once: how long a caption stays is only known from the samples behind it, which have it again.
- (void)_apxRead {
  _all = [NSMutableArray array];
  NSArray<AVCaption *> *before = @[];
  CMTime end = kCMTimeInvalid;
  size_t bytes = 0;
  for (CMSampleBufferRef b; _all.count < MOST_SAMPLES && bytes < MOST_BYTES && (b = [_assetReaderTrackOutput _apxCopyForAdaptor]); CFRelease(b)) @autoreleasepool {
    CMBlockBufferRef block = CMSampleBufferGetDataBuffer(b);
    CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(b);
    size_t n = block ? CMBlockBufferGetDataLength(block) : 0;
    CMTimeRange r = CMTimeRangeMake(CMSampleBufferGetPresentationTimeStamp(b), CMSampleBufferGetDuration(b));
    if (!format || !CMTIME_IS_NUMERIC(r.start) || !CMTIME_IS_NUMERIC(r.duration) || n > MOST_TEXT * 2) continue;
    uint32_t codec = CMFormatDescriptionGetMediaSubType(format);
    if (codec != 'tx3g' && codec != 'wvtt' && codec != 'text') {
      apx_gap([NSString stringWithFormat:@"AVFoundation: captions of the kind '%@' in a file", ApxMediaCode(codec)].UTF8String);
      continue;
    }
    bytes += n;
    NSMutableData *d = [NSMutableData dataWithLength:n];
    if (n && CMBlockBufferCopyDataBytes(block, 0, n, d.mutableBytes)) continue;
    NSMutableArray *now = [NSMutableArray array], *rest = [before mutableCopy];
    BOOL follows = CMTIME_IS_VALID(end) && !CMTimeCompare(end, r.start);
    for (ApxCue *q in ApxCuesOfSample(codec, d)) {
      AVCaption *c = ApxCaptionOfCue(q, r), *same = nil;
      for (AVCaption *o in rest) if (follows && !same && [o _apxSays:c]) same = o;
      if (same) {
        same->_range = CMTimeRangeFromTimeToTime(same->_range.start, CMTimeRangeGetEnd(r));
        [rest removeObjectIdenticalTo:same];
      }
      [now addObject:same ?: c];
    }
    AVCaptionGroup *g = [[AVCaptionGroup alloc] initWithCaptions:now timeRange:r];
    for (AVCaption *c in now) if (![_first objectForKey:c]) [_first setObject:g forKey:c];
    [_all addObject:g];
    before = now;
    end = CMTimeRangeGetEnd(r);
  }
}
- (AVCaptionGroup *)nextCaptionGroup {
  if (!_all) [self _apxRead];
  AVCaptionGroup *g = _all.firstObject;
  if (!g) return nil;
  [_all removeObjectAtIndex:0];
  id<AVAssetReaderCaptionValidationHandling> d = _validationDelegate;
  if ([d respondsToSelector:@selector(captionAdaptor:didVendCaption:skippingUnsupportedSourceSyntaxElements:)])
    for (AVCaption *c in [self captionsNotPresentInPreviousGroupsInCaptionGroup:g]) if (c->_skipped.count) [d captionAdaptor:self didVendCaption:c skippingUnsupportedSourceSyntaxElements:c->_skipped];
  return g;
}
- (NSArray *)captionsNotPresentInPreviousGroupsInCaptionGroup:(AVCaptionGroup *)group {
  NSMutableArray *all = [NSMutableArray array];
  for (AVCaption *c in group.captions) if ([_first objectForKey:c] == group) [all addObject:c];
  return all;
}
@end

// ---- iTunes timed text ----
// TTML 1 of the W3C, with times as "hours:minutes:seconds:frames".
static NSString *framed(double seconds, double each, int whole) {
  int64_t n = llround(MAX(0, MIN(seconds, 360000)) / each);
  return [NSString stringWithFormat:@"%02lld:%02lld:%02lld:%02lld", (long long)(n / whole / 3600), (long long)(n / whole / 60 % 60), (long long)(n / whole % 60), (long long)(n % whole)];
}
NSString *ApxTTML(NSArray<AVCaption *> *captions, NSDictionary *settings, NSString *language) {
  double each = ApxCaptionFrame(settings);
  int whole = (int)MAX(1, lround(1 / each));
  BOOL slower = fabs(whole * each - 1.001) < 1e-4;  // 29.97 and the like
  NSMutableOrderedSet<AVCaptionRegion *> *regions = [NSMutableOrderedSet orderedSet];
  for (AVCaption *c in captions) [regions addObject:c->_region ?: AVCaptionRegion.appleITTBottomRegion];
  NSMutableString *t = [NSMutableString stringWithFormat:@"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<tt xmlns=\"http://www.w3.org/ns/ttml\" xmlns:tts=\"http://www.w3.org/ns/ttml#styling\" "
    @"xmlns:ttp=\"http://www.w3.org/ns/ttml#parameter\" xml:lang=\"%@\" ttp:timeBase=\"smpte\" ttp:dropMode=\"nonDrop\" ttp:frameRate=\"%d\" ttp:frameRateMultiplier=\"%@\">\n <head>\n  <layout>\n",
    escaped(language ?: @"en", YES), whole, slower ? @"1000 1001" : @"1 1"];
  if ([settings[AVCaptionUseDropFrameTimeCodeKey] boolValue]) apx_gap("AVFoundation: drop frame time code in a file of captions (it is written without)");
  NSArray<NSString *> *(^places)(AVCaptionRegion *) = ^(AVCaptionRegion *r) {
    double v[4] = {percent(r.origin.x), percent(r.origin.y), percent(r.size.width), percent(r.size.height)};
    return @[ plain(isnan(v[0]) ? 0 : v[0]), plain(isnan(v[1]) ? 0 : v[1]), plain(isnan(v[2]) ? 100 : v[2]), plain(isnan(v[3]) ? 100 : v[3]) ];
  };
  NSUInteger n = 0;
  NSMutableArray<NSString *> *names = [NSMutableArray array];
  static NSString *const DISPLAY[3] = {@"before", @"center", @"after"}, *const ALIGN[5] = {@"start", @"end", @"center", @"left", @"right"};
  for (AVCaptionRegion *r in regions) {
    NSString *name = r.identifier.length && ![r.identifier rangeOfCharacterFromSet:NSCharacterSet.alphanumericCharacterSet.invertedSet].length && ![names containsObject:r.identifier] &&
                     [NSCharacterSet.letterCharacterSet characterIsMember:[r.identifier characterAtIndex:0]] ? r.identifier : [NSString stringWithFormat:@"region.%lu", (unsigned long)++n];
    [names addObject:name];
    NSArray<NSString *> *p = places(r);
    [t appendFormat:@"   <region xml:id=\"%@\" tts:origin=\"%@%% %@%%\" tts:extent=\"%@%% %@%%\" tts:displayAlign=\"%@\"%@/>\n", name, p[0], p[1], p[2], p[3], DISPLAY[MAX(0, MIN(2, r.displayAlignment))],
                    r.writingMode ? @" tts:writingMode=\"tbrl\"" : @""];
  }
  [t appendString:@"  </layout>\n </head>\n <body>\n  <div>\n"];
  for (AVCaption *c in captions) @autoreleasepool {
    [t appendFormat:@"   <p region=\"%@\" begin=\"%@\" end=\"%@\" tts:textAlign=\"%@\">", names[[regions indexOfObject:c->_region ?: AVCaptionRegion.appleITTBottomRegion]],
                    framed(CMTimeGetSeconds(c->_range.start), each, whole), framed(CMTimeGetSeconds(CMTimeRangeGetEnd(c->_range)), each, whole), ALIGN[MAX(0, MIN(4, c->_align))]];
    [c->_rich enumerateAttributesInRange:NSMakeRange(0, c->_rich.length) options:0 usingBlock:^(NSDictionary *all, NSRange r, BOOL *stop) {
      NSMutableString *how = [NSMutableString string];
      uint8_t p[4];
      if ([all[ApxCaptionWeight] integerValue] == AVCaptionFontWeightBold) [how appendString:@" tts:fontWeight=\"bold\""];
      if ([all[ApxCaptionStyle] integerValue] == AVCaptionFontStyleItalic) [how appendString:@" tts:fontStyle=\"italic\""];
      NSUInteger lines = [all[ApxCaptionDecoration] unsignedIntegerValue];
      NSMutableArray *kinds = [NSMutableArray array];
      if (lines & AVCaptionDecorationUnderline) [kinds addObject:@"underline"];
      if (lines & AVCaptionDecorationLineThrough) [kinds addObject:@"lineThrough"];
      if (lines & AVCaptionDecorationOverline) [kinds addObject:@"overline"];
      if (kinds.count) [how appendFormat:@" tts:textDecoration=\"%@\"", [kinds componentsJoinedByString:@" "]];
      if (ApxCaptionColour((__bridge CGColorRef)all[ApxCaptionColor], p)) [how appendFormat:@" tts:color=\"#%02x%02x%02x%02x\"", p[0], p[1], p[2], p[3]];
      if (ApxCaptionColour((__bridge CGColorRef)all[ApxCaptionBack], p)) [how appendFormat:@" tts:backgroundColor=\"#%02x%02x%02x%02x\"", p[0], p[1], p[2], p[3]];
      if (all[ApxCaptionRuby] || all[ApxCaptionCombine]) apx_gap("AVFoundation: ruby and combined digits in a file of timed text (they are left out)");
      NSMutableString *text = [NSMutableString string];  // XML has no place for most control characters
      [[c->_rich.string substringWithRange:r] enumerateSubstringsInRange:NSMakeRange(0, r.length) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *one, NSRange a, NSRange b, BOOL *halt) {
        unichar ch = [one characterAtIndex:0];
        if (ch >= 0x20 || ch == '\t' || ch == '\n') [text appendString:one];
      }];
      NSString *said = [escaped(text, YES) stringByReplacingOccurrencesOfString:@"\n" withString:@"<br/>"];
      if (how.length) [t appendFormat:@"<span%@>%@</span>", how, said];
      else [t appendString:said];
    }];
    [t appendString:@"</p>\n"];
  }
  [t appendString:@"  </div>\n </body>\n</tt>\n"];
  return t;
}
