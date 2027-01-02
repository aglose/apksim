// Captions as objects: a text with styles in ranges of it, a time, a region; groups of those that are there at the same time; and what formats keep.
#import "Captions.h"
#import <UIKit/UIKit.h>

NSString *const ApxCaptionWeight = @"weight", *const ApxCaptionStyle = @"style", *const ApxCaptionDecoration = @"decoration", *const ApxCaptionColor = @"color", *const ApxCaptionBack = @"back",
               *const ApxCaptionRuby = @"ruby", *const ApxCaptionCombine = @"combine";
#define K(type, name) type const name = @ #name;
K(AVCaptionSettingsKey, AVCaptionMediaTypeKey)
K(AVCaptionSettingsKey, AVCaptionMediaSubTypeKey)
K(AVCaptionSettingsKey, AVCaptionTimeCodeFrameDurationKey)
K(AVCaptionSettingsKey, AVCaptionUseDropFrameTimeCodeKey)
K(AVCaptionConversionWarningType, AVCaptionConversionWarningTypeExcessMediaData)
K(AVCaptionConversionAdjustmentType, AVCaptionConversionAdjustmentTypeTimeRange)

AVCaptionDimension AVCaptionDimensionMake(CGFloat value, AVCaptionUnitsType units) { return (AVCaptionDimension){value, units}; }
AVCaptionPoint AVCaptionPointMake(AVCaptionDimension x, AVCaptionDimension y) { return (AVCaptionPoint){x, y}; }
AVCaptionSize AVCaptionSizeMake(AVCaptionDimension width, AVCaptionDimension height) { return (AVCaptionSize){width, height}; }

// ---- Regions ----
@implementation AVCaptionRegion {
 @package
  NSString *_identifier;
  AVCaptionDimension _place[4];  // x, y, width, height
  AVCaptionRegionScroll _scroll;
  AVCaptionRegionDisplayAlignment _displayAlignment;
  AVCaptionRegionWritingMode _writingMode;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)_initApx:(NSString *)name x:(double)x y:(double)y w:(double)w h:(double)h align:(AVCaptionRegionDisplayAlignment)align mode:(AVCaptionRegionWritingMode)mode __attribute__((objc_method_family(init))) {
  if ((self = [super init])) {
    _identifier = [name copy];
    double all[4] = {x, y, w, h};
    for (int i = 0; i < 4; i++) _place[i] = AVCaptionDimensionMake(all[i], AVCaptionUnitsTypePercent);
    _displayAlignment = align;
    _writingMode = mode;
  }
  return self;
}
// UNDOCUMENTED: where they are and what they are called. Here a strip of 15 per cent along each side.
#define REGION(method, name, x_, y_, w_, h_, side, how)                                                                       \
  + (AVCaptionRegion *)method {                                                                                               \
    static AVCaptionRegion *r;                                                                                                \
    static dispatch_once_t once;                                                                                              \
    dispatch_once(&once, ^{ r = [[AVCaptionRegion alloc] _initApx:name x:x_ y:y_ w:w_ h:h_ align:AVCaptionRegionDisplayAlignment##side mode:how]; }); \
    return r;                                                                                                                 \
  }
REGION(appleITTTopRegion, @"top", 0, 0, 100, 15, Before, 0)
REGION(appleITTBottomRegion, @"bottom", 0, 85, 100, 15, After, 0)
REGION(appleITTLeftRegion, @"left", 0, 0, 15, 100, After, AVCaptionRegionWritingModeTopToBottomAndRightToLeft)
REGION(appleITTRightRegion, @"right", 85, 0, 15, 100, Before, AVCaptionRegionWritingModeTopToBottomAndRightToLeft)
REGION(subRipTextBottomRegion, @"SubRipText", 0, 85, 100, 15, After, 0)
- (NSString *)identifier { return _identifier; }
- (AVCaptionPoint)origin { return AVCaptionPointMake(_place[0], _place[1]); }
- (AVCaptionSize)size { return AVCaptionSizeMake(_place[2], _place[3]); }
- (AVCaptionRegionScroll)scroll { return _scroll; }
- (AVCaptionRegionDisplayAlignment)displayAlignment { return _displayAlignment; }
- (AVCaptionRegionWritingMode)writingMode { return _writingMode; }
- (id)_apxAs:(Class)kind {
  AVCaptionRegion *r = [[kind alloc] init];
  r->_identifier = _identifier;
  memcpy(r->_place, _place, sizeof _place);
  r->_scroll = _scroll, r->_displayAlignment = _displayAlignment, r->_writingMode = _writingMode;
  return r;
}
- (id)copyWithZone:(NSZone *)zone { return self.class == AVCaptionRegion.class ? self : [self _apxAs:AVCaptionRegion.class]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [self _apxAs:AVMutableCaptionRegion.class]; }
- (BOOL)isEqual:(AVCaptionRegion *)o {
  if (o == self) return YES;
  if (![o isKindOfClass:AVCaptionRegion.class] || !(_identifier == o->_identifier || [_identifier isEqual:o->_identifier])) return NO;
  for (int i = 0; i < 4; i++) if (_place[i].units != o->_place[i].units || (_place[i].units && _place[i].value != o->_place[i].value)) return NO;
  return _scroll == o->_scroll && _displayAlignment == o->_displayAlignment && _writingMode == o->_writingMode;
}
- (NSUInteger)hash { return _identifier.hash ^ (NSUInteger)(_place[1].value * 7 + _place[0].value); }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_identifier forKey:@"identifier"];
  for (int i = 0; i < 4; i++) {
    [c encodeDouble:_place[i].value forKey:[NSString stringWithFormat:@"value%d", i]];
    [c encodeInteger:_place[i].units forKey:[NSString stringWithFormat:@"units%d", i]];
  }
  [c encodeInteger:_scroll forKey:@"scroll"];
  [c encodeInteger:_displayAlignment forKey:@"align"];
  [c encodeInteger:_writingMode forKey:@"mode"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _identifier = [c decodeObjectOfClass:NSString.class forKey:@"identifier"];
    for (int i = 0; i < 4; i++)
      _place[i] = AVCaptionDimensionMake([c decodeDoubleForKey:[NSString stringWithFormat:@"value%d", i]], [c decodeIntegerForKey:[NSString stringWithFormat:@"units%d", i]]);
    _scroll = [c decodeIntegerForKey:@"scroll"];
    _displayAlignment = [c decodeIntegerForKey:@"align"];
    _writingMode = [c decodeIntegerForKey:@"mode"];
  }
  return self;
}
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p, %@: %g %g %g %g>", self.class, self, _identifier, _place[0].value, _place[1].value, _place[2].value, _place[3].value]; }
@end
@implementation AVMutableCaptionRegion
@dynamic scroll, displayAlignment, writingMode;
- (instancetype)init { return [super init]; }
- (instancetype)initWithIdentifier:(NSString *)identifier {
  if ((self = [super init])) _identifier = [identifier copy];
  return self;
}
- (AVCaptionPoint)origin { return super.origin; }
- (void)setOrigin:(AVCaptionPoint)p { _place[0] = p.x, _place[1] = p.y; }
- (AVCaptionSize)size { return super.size; }
- (void)setSize:(AVCaptionSize)s { _place[2] = s.width, _place[3] = s.height; }
- (void)setScroll:(AVCaptionRegionScroll)v { _scroll = v; }
- (void)setDisplayAlignment:(AVCaptionRegionDisplayAlignment)v { _displayAlignment = v; }
- (void)setWritingMode:(AVCaptionRegionWritingMode)v { _writingMode = v; }
@end
@implementation AVCaptionRuby
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithText:(NSString *)text { return [self initWithText:text position:AVCaptionRubyPositionBefore alignment:AVCaptionRubyAlignmentCenter]; }  // UNDOCUMENTED: both
- (instancetype)initWithText:(NSString *)text position:(AVCaptionRubyPosition)position alignment:(AVCaptionRubyAlignment)alignment {
  if ((self = [super init])) {
    _text = [text copy] ?: @"";
    _position = position;
    _alignment = alignment;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(AVCaptionRuby *)o { return o == self || ([o isKindOfClass:AVCaptionRuby.class] && [_text isEqual:o.text] && _position == o.position && _alignment == o.alignment); }
- (NSUInteger)hash { return _text.hash; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_text forKey:@"text"];
  [c encodeInteger:_position forKey:@"position"];
  [c encodeInteger:_alignment forKey:@"alignment"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithText:[c decodeObjectOfClass:NSString.class forKey:@"text"] position:[c decodeIntegerForKey:@"position"] alignment:[c decodeIntegerForKey:@"alignment"]];
}
@end

// ---- Captions ----
BOOL ApxCaptionColour(CGColorRef c, uint8_t to[4]) {
  size_t n = c ? CGColorGetNumberOfComponents(c) : 0;
  const CGFloat *v = n ? CGColorGetComponents(c) : NULL;
  if (!v || (n != 2 && n != 4)) return NO;
  for (int i = 0; i < 4; i++) to[i] = (uint8_t)lround(MAX(0, MIN(1, n == 4 ? v[i] : v[i == 3])) * 255);
  return YES;
}
@implementation AVCaption
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithText:(NSString *)text timeRange:(CMTimeRange)range {
  if (!text) [NSException raise:NSInvalidArgumentException format:@"*** -[%@ initWithText:timeRange:]: invalid parameter not satisfying: text != nil", self.class];
  if ((self = [super init])) {
    _rich = [[NSMutableAttributedString alloc] initWithString:text];
    _range = range;
  }
  return self;
}
- (NSString *)text { return [_rich.string copy]; }
- (CMTimeRange)timeRange { return _range; }
- (AVCaptionRegion *)region { return _region; }
- (AVCaptionTextAlignment)textAlignment { return _align; }
- (AVCaptionAnimation)animation { return _animation; }
- (id)_apxValue:(NSString *)name at:(NSInteger)index range:(NSRange *)range {
  if (index < 0 || (NSUInteger)index >= _rich.length) [NSException raise:NSRangeException format:@"*** -[%@]: index %ld beyond the text of the caption", self.class, (long)index];
  return [_rich attribute:name atIndex:(NSUInteger)index longestEffectiveRange:range inRange:NSMakeRange(0, _rich.length)];
}
- (CGColorRef)textColorAtIndex:(NSInteger)i range:(NSRange *)r { return (__bridge CGColorRef)[self _apxValue:ApxCaptionColor at:i range:r]; }
- (CGColorRef)backgroundColorAtIndex:(NSInteger)i range:(NSRange *)r { return (__bridge CGColorRef)[self _apxValue:ApxCaptionBack at:i range:r]; }
- (AVCaptionFontWeight)fontWeightAtIndex:(NSInteger)i range:(NSRange *)r { return [[self _apxValue:ApxCaptionWeight at:i range:r] integerValue]; }
- (AVCaptionFontStyle)fontStyleAtIndex:(NSInteger)i range:(NSRange *)r { return [[self _apxValue:ApxCaptionStyle at:i range:r] integerValue]; }
- (AVCaptionDecoration)decorationAtIndex:(NSInteger)i range:(NSRange *)r { return [[self _apxValue:ApxCaptionDecoration at:i range:r] unsignedIntegerValue]; }
- (AVCaptionTextCombine)textCombineAtIndex:(NSInteger)i range:(NSRange *)r { return [[self _apxValue:ApxCaptionCombine at:i range:r] integerValue]; }
- (AVCaptionRuby *)rubyAtIndex:(NSInteger)i range:(NSRange *)r { return [self _apxValue:ApxCaptionRuby at:i range:r]; }
- (id)_apxAs:(Class)kind {
  AVCaption *c = [[kind alloc] initWithText:@"" timeRange:_range];
  c->_rich = [_rich mutableCopy];
  c->_region = _region;
  c->_align = _align;
  c->_animation = _animation;
  return c;
}
- (id)copyWithZone:(NSZone *)zone { return self.class == AVCaption.class ? self : [self _apxAs:AVCaption.class]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [self _apxAs:AVMutableCaption.class]; }
- (BOOL)_apxSays:(AVCaption *)o { return [_rich isEqualToAttributedString:o->_rich] && (_region == o->_region || [_region isEqual:o->_region]) && _align == o->_align && _animation == o->_animation; }
- (BOOL)isEqual:(AVCaption *)o { return o == self || ([o isKindOfClass:AVCaption.class] && CMTimeRangeEqual(_range, o->_range) && [self _apxSays:o]); }
- (NSUInteger)hash { return _rich.string.hash; }
static NSArray<NSString *> *numbered(void) { return @[ ApxCaptionWeight, ApxCaptionStyle, ApxCaptionDecoration, ApxCaptionCombine, ApxCaptionRuby ]; }
- (void)encodeWithCoder:(NSCoder *)c {
  NSMutableArray *runs = [NSMutableArray array];  // where, how long, name, value: colours as four numbers
  [_rich enumerateAttributesInRange:NSMakeRange(0, _rich.length) options:0 usingBlock:^(NSDictionary *all, NSRange r, BOOL *stop) {
    for (NSString *name in all) {
      id value = all[name];
      uint8_t rgba[4];
      if (![numbered() containsObject:name]) value = ApxCaptionColour((__bridge CGColorRef)value, rgba) ? [NSData dataWithBytes:rgba length:4] : nil;
      if (value) [runs addObjectsFromArray:@[ @(r.location), @(r.length), name, value ]];
    }
  }];
  [c encodeObject:_rich.string forKey:@"text"];
  [c encodeObject:runs forKey:@"runs"];
  CMTime times[2] = {_range.start, _range.duration};
  NSMutableArray *numbers = [NSMutableArray array];
  for (int i = 0; i < 2; i++) [numbers addObjectsFromArray:@[ @(times[i].value), @(times[i].timescale), @(times[i].flags), @(times[i].epoch) ]];
  [c encodeObject:numbers forKey:@"range"];
  [c encodeObject:_region forKey:@"region"];
  [c encodeInteger:_align forKey:@"align"];
  [c encodeInteger:_animation forKey:@"animation"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [self initWithText:[c decodeObjectOfClass:NSString.class forKey:@"text"] ?: @"" timeRange:kCMTimeRangeInvalid])) return nil;
  NSArray<NSNumber *> *numbers = [c decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, NSNumber.class, nil] forKey:@"range"];
  if (numbers.count == 8) {
    CMTime times[2];
    for (NSUInteger i = 0; i < 8; i++) if (![numbers[i] isKindOfClass:NSNumber.class]) return nil;
    for (NSUInteger i = 0; i < 2; i++)
      times[i] = (CMTime){numbers[i * 4].longLongValue, numbers[i * 4 + 1].intValue, numbers[i * 4 + 2].unsignedIntValue, numbers[i * 4 + 3].longLongValue};
    _range = (CMTimeRange){times[0], times[1]};
  }
  NSArray *runs = [c decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, NSNumber.class, NSString.class, NSData.class, AVCaptionRuby.class, nil] forKey:@"runs"];
  for (NSUInteger i = 0; i + 4 <= runs.count; i += 4) {
    if (![runs[i] isKindOfClass:NSNumber.class] || ![runs[i + 1] isKindOfClass:NSNumber.class] || ![runs[i + 2] isKindOfClass:NSString.class]) continue;
    NSUInteger from = [runs[i] unsignedIntegerValue], length = [runs[i + 1] unsignedIntegerValue];
    if (from > _rich.length || length > _rich.length - from) continue;
    id value = runs[i + 3];
    NSString *name = runs[i + 2];
    BOOL colour = [name isEqual:ApxCaptionColor] || [name isEqual:ApxCaptionBack];
    if (colour ? ![value isKindOfClass:NSData.class] || [value length] != 4 : [name isEqual:ApxCaptionRuby] ? ![value isKindOfClass:AVCaptionRuby.class] : ![value isKindOfClass:NSNumber.class]) continue;
    if (colour) {
      const uint8_t *p = [value bytes];
      value = (__bridge id)[UIColor colorWithRed:p[0] / 255.0 green:p[1] / 255.0 blue:p[2] / 255.0 alpha:p[3] / 255.0].CGColor;
    }
    [_rich addAttribute:name value:value range:NSMakeRange(from, length)];
  }
  _region = [c decodeObjectOfClass:AVCaptionRegion.class forKey:@"region"];
  _align = [c decodeIntegerForKey:@"align"];
  _animation = [c decodeIntegerForKey:@"animation"];
  return self;
}
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p, %g + %g: %@>", self.class, self, CMTimeGetSeconds(_range.start), CMTimeGetSeconds(_range.duration), _rich.string]; }
@end
@implementation AVMutableCaption
- (NSString *)text { return super.text; }
- (void)setText:(NSString *)text { _rich = [[NSMutableAttributedString alloc] initWithString:text ?: @""]; }  // UNDOCUMENTED: that the styles go with the old one
- (CMTimeRange)timeRange { return _range; }
- (void)setTimeRange:(CMTimeRange)range { _range = range; }
- (AVCaptionRegion *)region { return _region; }
- (void)setRegion:(AVCaptionRegion *)region { _region = [region copy]; }
- (AVCaptionTextAlignment)textAlignment { return _align; }
- (void)setTextAlignment:(AVCaptionTextAlignment)align { _align = align; }
- (AVCaptionAnimation)animation { return _animation; }
- (void)setAnimation:(AVCaptionAnimation)animation { _animation = animation; }
- (void)_apxSet:(NSString *)name to:(id)value in:(NSRange)range {
  if (range.location > _rich.length || range.length > _rich.length - range.location) [NSException raise:NSRangeException format:@"*** -[%@]: range %@ beyond the text of the caption", self.class, NSStringFromRange(range)];
  if (range.length) range = [_rich.string rangeOfComposedCharacterSequencesForRange:range];  // half a character is no text that could be written
  if (value) [_rich addAttribute:name value:value range:range];
  else [_rich removeAttribute:name range:range];
}
- (void)setTextColor:(CGColorRef)c inRange:(NSRange)r { [self _apxSet:ApxCaptionColor to:(__bridge id)c in:r]; }
- (void)setBackgroundColor:(CGColorRef)c inRange:(NSRange)r { [self _apxSet:ApxCaptionBack to:(__bridge id)c in:r]; }
- (void)setFontWeight:(AVCaptionFontWeight)v inRange:(NSRange)r { [self _apxSet:ApxCaptionWeight to:@(v) in:r]; }
- (void)setFontStyle:(AVCaptionFontStyle)v inRange:(NSRange)r { [self _apxSet:ApxCaptionStyle to:@(v) in:r]; }
- (void)setDecoration:(AVCaptionDecoration)v inRange:(NSRange)r { [self _apxSet:ApxCaptionDecoration to:@(v) in:r]; }
- (void)setTextCombine:(AVCaptionTextCombine)v inRange:(NSRange)r { [self _apxSet:ApxCaptionCombine to:@(v) in:r]; }
- (void)setRuby:(AVCaptionRuby *)v inRange:(NSRange)r { [self _apxSet:ApxCaptionRuby to:v in:r]; }
- (void)removeTextColorInRange:(NSRange)r { [self _apxSet:ApxCaptionColor to:nil in:r]; }
- (void)removeBackgroundColorInRange:(NSRange)r { [self _apxSet:ApxCaptionBack to:nil in:r]; }
- (void)removeFontWeightInRange:(NSRange)r { [self _apxSet:ApxCaptionWeight to:nil in:r]; }
- (void)removeFontStyleInRange:(NSRange)r { [self _apxSet:ApxCaptionStyle to:nil in:r]; }
- (void)removeDecorationInRange:(NSRange)r { [self _apxSet:ApxCaptionDecoration to:nil in:r]; }
- (void)removeTextCombineInRange:(NSRange)r { [self _apxSet:ApxCaptionCombine to:nil in:r]; }
- (void)removeRubyInRange:(NSRange)r { [self _apxSet:ApxCaptionRuby to:nil in:r]; }
@end

// ---- Groups ----
@implementation AVCaptionGroup
- (instancetype)initWithCaptions:(NSArray<AVCaption *> *)captions timeRange:(CMTimeRange)range {
  if ((self = [super init])) {
    _captions = [captions copy] ?: @[];
    _timeRange = range;
  }
  return self;
}
- (instancetype)initWithTimeRange:(CMTimeRange)range { return [self initWithCaptions:@[] timeRange:range]; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p, %g + %g: %@>", self.class, self, CMTimeGetSeconds(_timeRange.start), CMTimeGetSeconds(_timeRange.duration), _captions]; }
@end
static NSArray<NSValue *> *edges(NSArray<AVCaption *> *captions, CMTime from, CMTime to) {  // where captions begin or end between the two, which are among them, in order
  NSMutableArray<NSValue *> *all = [NSMutableArray arrayWithObjects:[NSValue valueWithCMTime:from], [NSValue valueWithCMTime:to], nil];
  for (AVCaption *c in captions) {
    CMTime two[2] = {c->_range.start, CMTimeRangeGetEnd(c->_range)};
    for (int i = 0; i < 2; i++) if (CMTimeCompare(two[i], from) > 0 && CMTimeCompare(two[i], to) < 0) [all addObject:[NSValue valueWithCMTime:two[i]]];
  }
  [all sortUsingComparator:^NSComparisonResult(NSValue *a, NSValue *b) { return (NSComparisonResult)CMTimeCompare(a.CMTimeValue, b.CMTimeValue); }];
  for (NSUInteger i = all.count; i-- > 1;) if (!CMTimeCompare(all[i].CMTimeValue, all[i - 1].CMTimeValue)) [all removeObjectAtIndex:i];
  return all;
}
static NSArray<AVCaption *> *during(NSArray<AVCaption *> *captions, CMTime from, CMTime to) {
  NSMutableArray *all = [NSMutableArray array];
  for (AVCaption *c in captions) if (CMTimeCompare(c->_range.start, to) < 0 && CMTimeCompare(CMTimeRangeGetEnd(c->_range), from) > 0) [all addObject:c];
  return all;
}
static BOOL timed(AVCaption *c) { return CMTIME_IS_NUMERIC(c->_range.start) && CMTIME_IS_NUMERIC(c->_range.duration) && c->_range.duration.value > 0; }
@implementation AVCaptionGrouper {
  NSMutableArray<AVCaption *> *_all;
  CMTime _from;  // up to there all is given
}
- (instancetype)init {
  if ((self = [super init])) {
    _all = [NSMutableArray array];
    _from = kCMTimeInvalid;
  }
  return self;
}
- (void)addCaption:(AVCaption *)c {
  if (c && timed(c)) [_all addObject:[c copy]];
}
// UNDOCUMENTED: that a time without captions between others has a group as well, without any; and that one which goes on behind `time` stays for the next call.
- (NSArray *)flushAddedCaptionsIntoGroupsUpToTime:(CMTime)time {
  CMTime first = kCMTimePositiveInfinity, last = kCMTimeNegativeInfinity;
  for (AVCaption *c in _all) first = CMTimeMinimum(first, c->_range.start), last = CMTimeMaximum(last, CMTimeRangeGetEnd(c->_range));
  if (!_all.count || CMTIME_IS_INVALID(time)) return @[];
  CMTime from = CMTIME_IS_VALID(_from) ? _from : first, to = CMTimeMinimum(time, last);
  if (CMTimeCompare(from, to) >= 0) return @[];
  NSMutableArray *groups = [NSMutableArray array];
  NSArray<NSValue *> *all = edges(_all, from, to);
  NSArray<AVCaption *> *sorted = [_all sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(AVCaption *a, AVCaption *b) { return (NSComparisonResult)CMTimeCompare(a->_range.start, b->_range.start); }];
  NSMutableArray<AVCaption *> *now = [NSMutableArray array];
  NSUInteger next = 0;
  for (NSUInteger i = 0; i + 1 < all.count; i++) {
    CMTimeRange r = CMTimeRangeFromTimeToTime(all[i].CMTimeValue, all[i + 1].CMTimeValue);
    [now filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(AVCaption *c, NSDictionary *b) { return CMTimeCompare(CMTimeRangeGetEnd(c->_range), r.start) > 0; }]];
    for (; next < sorted.count && CMTimeCompare(sorted[next]->_range.start, r.start) <= 0; next++)
      if (CMTimeCompare(CMTimeRangeGetEnd(sorted[next]->_range), r.start) > 0) [now addObject:sorted[next]];
    [groups addObject:[[AVCaptionGroup alloc] initWithCaptions:now timeRange:r]];
  }
  _from = to;
  [_all filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(AVCaption *c, NSDictionary *b) { return CMTimeCompare(CMTimeRangeGetEnd(c->_range), to) > 0; }]];
  return groups;
}
@end

// ---- Settings ----
uint32_t ApxCaptionFormat(NSDictionary *settings) {
  id v = settings[AVCaptionMediaSubTypeKey];
  if ([v isKindOfClass:NSNumber.class]) return [v unsignedIntValue];
  NSData *d = [v isKindOfClass:NSString.class] ? [v dataUsingEncoding:NSASCIIStringEncoding] : nil;
  if (d.length == 4) return CFSwapInt32BigToHost(*(const uint32_t *)d.bytes);
  return [settings[AVCaptionMediaTypeKey] isEqual:AVMediaTypeClosedCaption] ? 'c608' : 0;
}
double ApxCaptionFrame(NSDictionary *settings) {
  id v = settings[AVCaptionTimeCodeFrameDurationKey];
  CMTime t = [v isKindOfClass:NSDictionary.class] ? CMTimeMakeFromDictionary((__bridge CFDictionaryRef)v) : [v isKindOfClass:NSValue.class] && ![v isKindOfClass:NSNumber.class] ? [v CMTimeValue] : kCMTimeInvalid;
  double s = CMTIME_IS_NUMERIC(t) ? CMTimeGetSeconds(t) : 0;
  return s > 0.001 && s < 1 ? s : 1001 / 30000.0;
}

// ---- What formats keep ----
static BOOL refuse(NSError **error, NSString *why) {
  if (error) *error = ApxMediaError(AVErrorOperationNotSupportedForAsset, @"The operation could not be completed", why);
  return NO;
}
// Captions of CEA-608 as 47 CFR 15.119 describes them: 15 rows of 32 columns, two bytes in every frame, control codes sent twice. A caption that is made
// out of sight and then shown needs: resume loading, erase what is hidden, a place for each row, its characters, and the end that shows it.
enum { ROWS = 4, COLUMNS = 32 };
static int64_t frames608(AVCaption *c) {
  int64_t n = 2 + 2 + 2;
  for (NSString *row in [c->_rich.string componentsSeparatedByString:@"\n"]) n += 2 + (int64_t)(row.length + 1) / 2;
  return n;
}
static BOOL fits608(NSString *text) {
  static NSCharacterSet *not;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableCharacterSet *all = [NSMutableCharacterSet characterSetWithRange:NSMakeRange(0x20, 0x5f)];
    [all removeCharactersInString:@"*\\^_`{|}~"];  // these places have other letters there
    [all addCharactersInString:@"\náéíóúç÷Ññ®°½¿™¢£♪àèâêîôû"];
    not = all.invertedSet;
  });
  NSArray<NSString *> *rows = [text componentsSeparatedByString:@"\n"];
  for (NSString *r in rows) if (r.length > COLUMNS) return NO;
  return rows.count <= ROWS && ![text rangeOfCharacterFromSet:not].length;
}
@implementation AVCaptionFormatConformer {
  NSDictionary *_settings;
}
+ (instancetype)captionFormatConformerWithConversionSettings:(NSDictionary *)settings { return [[self alloc] initWithConversionSettings:settings]; }
- (instancetype)initWithConversionSettings:(NSDictionary *)settings {
  if ((self = [super init])) _settings = [settings copy];
  return self;
}
// UNDOCUMENTED: what each format loses without an error, and what is one.
- (AVCaption *)conformedCaptionForCaption:(AVCaption *)caption error:(NSError **)error {
  if (error) *error = nil;
  if (!caption) return refuse(error, @"There is no caption."), nil;
  uint32_t format = ApxCaptionFormat(_settings);
  if (format != 'c608' && format != 'tx3g' && format != 'wvtt') {
    apx_gap([NSString stringWithFormat:@"AVFoundation: captions that conform to the kind '%@'", ApxMediaCode(format)].UTF8String);
    return refuse(error, @"Captions of this format cannot be made."), nil;
  }
  AVMutableCaption *c = [caption mutableCopy];
  NSRange all = NSMakeRange(0, c->_rich.length);
  [c removeRubyInRange:all];
  [c removeTextCombineInRange:all];
  [c removeBackgroundColorInRange:all];
  c.animation = AVCaptionAnimationNone;
  [caption->_rich enumerateAttribute:ApxCaptionDecoration inRange:all options:0 usingBlock:^(NSNumber *v, NSRange r, BOOL *stop) {
    if (v.unsignedIntegerValue & ~AVCaptionDecorationUnderline) [c setDecoration:v.unsignedIntegerValue & AVCaptionDecorationUnderline inRange:r];
  }];
  if (format == 'c608') {
    [c removeFontWeightInRange:all];
    if (!fits608(c.text)) return refuse(error, @"The text has more rows or columns than this format takes, or characters that it does not have."), nil;
  }
  if (format != 'tx3g')  // seven or eight colours: the next one
    [caption->_rich enumerateAttribute:ApxCaptionColor inRange:all options:0 usingBlock:^(id v, NSRange r, BOOL *stop) {
      uint8_t p[4];
      if (!ApxCaptionColour((__bridge CGColorRef)v, p)) return;
      BOOL dark = format == 'c608' && p[0] < 128 && p[1] < 128 && p[2] < 128;  // it has no black
      [c setTextColor:(dark ? UIColor.whiteColor : [UIColor colorWithRed:p[0] >= 128 green:p[1] >= 128 blue:p[2] >= 128 alpha:1]).CGColor inRange:r];
    }];
  if (_conformsCaptionsToTimeRange && timed(c) && format == 'c608') {
    double each = ApxCaptionFrame(_settings);
    int32_t scale = 30000, one = (int32_t)MAX(1, lround(each * scale));
    int64_t from = llround(CMTimeGetSeconds(c->_range.start) / each), lasts = llround(CMTimeGetSeconds(c->_range.duration) / each);
    c.timeRange = CMTimeRangeMake(CMTimeMake(from * one, scale), CMTimeMake(MAX(lasts, frames608(c)) * one, scale));
  }
  return [c copy];
}
@end
@interface AVCaptionConversionTimeRangeAdjustment () {
 @package
  CMTime _start, _more;
}
@end
@implementation AVCaptionConversionAdjustment
- (AVCaptionConversionAdjustmentType)adjustmentType { return AVCaptionConversionAdjustmentTypeTimeRange; }
@end
@implementation AVCaptionConversionTimeRangeAdjustment
- (CMTime)startTimeOffset { return _start; }
- (CMTime)durationOffset { return _more; }
@end
@implementation AVCaptionConversionWarning
- (instancetype)_initApx:(NSRange)range late:(CMTime)late __attribute__((objc_method_family(init))) {
  if ((self = [super init])) {
    _warningType = AVCaptionConversionWarningTypeExcessMediaData;
    _rangeOfCaptions = range;
    AVCaptionConversionTimeRangeAdjustment *a = [(id)AVCaptionConversionTimeRangeAdjustment.alloc init];
    a->_start = late;
    a->_more = CMTimeSubtract(kCMTimeZero, late);  // its end stays
    _adjustment = a;
  }
  return self;
}
@end
@implementation AVCaptionConversionValidator {
  NSDictionary *_settings;
  AVCaptionConversionValidatorStatus _status;
  NSMutableArray *_found;
}
+ (instancetype)captionConversionValidatorWithCaptions:(NSArray *)captions timeRange:(CMTimeRange)range conversionSettings:(NSDictionary *)settings {
  return [[self alloc] initWithCaptions:captions timeRange:range conversionSettings:settings];
}
- (instancetype)initWithCaptions:(NSArray *)captions timeRange:(CMTimeRange)range conversionSettings:(NSDictionary *)settings {
  if ((self = [super init])) {
    _captions = [captions copy] ?: @[];
    _timeRange = range;
    _settings = [settings copy];
    _found = [NSMutableArray array];
  }
  return self;
}
- (AVCaptionConversionValidatorStatus)status {
  @synchronized(self) {
    return _status;
  }
}
- (NSArray *)warnings {
  @synchronized(self) {
    return [_found copy];
  }
}
- (void)stopValidating {
  @synchronized(self) {
    if (_status != AVCaptionConversionValidatorStatusCompleted) _status = AVCaptionConversionValidatorStatusStopped;
  }
}
// UNDOCUMENTED: the queue, and that nil says the end. Only CEA-608 has so little room that captions may come too fast for it.
- (void)validateCaptionConversionWithWarningHandler:(void (^)(AVCaptionConversionWarning *))handler {
  @synchronized(self) {
    if (_status != AVCaptionConversionValidatorStatusUnknown) [NSException raise:NSInternalInconsistencyException format:@"*** -[%@ validateCaptionConversionWithWarningHandler:]: it has validated already", self.class];
    _status = AVCaptionConversionValidatorStatusValidating;
  }
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    double each = ApxCaptionFrame(self->_settings), free = CMTIMERANGE_IS_VALID(self->_timeRange) ? CMTimeGetSeconds(self->_timeRange.start) : 0;
    BOOL few = ApxCaptionFormat(self->_settings) == 'c608';
    NSUInteger number = 0;
    for (AVCaption *c in self->_captions) {
      if (self.status != AVCaptionConversionValidatorStatusValidating) break;
      NSUInteger i = number++;
      if (!few || !timed(c)) continue;
      double begins = CMTimeGetSeconds(c->_range.start), earliest = free + (double)frames608(c) * each;  // when all of it has come
      if (earliest > begins + 1e-6) {
        AVCaptionConversionWarning *w = [(id)AVCaptionConversionWarning.alloc _initApx:NSMakeRange(i, 1) late:CMTimeMakeWithSeconds(earliest - begins, 30000)];
        @synchronized(self) {
          [self->_found addObject:w];
        }
        handler(w);
      }
      free = MAX(begins, earliest);
    }
    @synchronized(self) {
      if (self->_status == AVCaptionConversionValidatorStatusValidating) self->_status = AVCaptionConversionValidatorStatusCompleted;
    }
    handler(nil);
  });
}
@end

// ---- Drawing: as the subtitles of a film ----
@implementation AVCaptionRendererScene {
 @package
  CMTimeRange _range;
  BOOL _any, _moves;
}
- (CMTimeRange)timeRange { return _range; }
- (BOOL)hasActiveCaptions { return _any; }
- (BOOL)needsPeriodicRefresh { return _moves; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation AVCaptionRenderer
- (instancetype)init {
  if ((self = [super init])) _captions = @[];
  return self;
}
- (NSArray *)captionSceneChangesInRange:(CMTimeRange)range {
  if (!CMTIME_IS_NUMERIC(range.start) || !(CMTIME_IS_NUMERIC(range.duration) && range.duration.value > 0)) return @[];
  NSMutableArray *all = [NSMutableArray array], *own = [NSMutableArray array];
  for (AVCaption *c in _captions) if (timed(c)) [own addObject:c];
  NSArray<NSValue *> *times = edges(own, range.start, CMTimeRangeGetEnd(range));
  for (NSUInteger i = 0; i + 1 < times.count; i++) {
    AVCaptionRendererScene *s = [AVCaptionRendererScene new];
    s->_range = CMTimeRangeFromTimeToTime(times[i].CMTimeValue, times[i + 1].CMTimeValue);
    NSArray<AVCaption *> *here = during(own, times[i].CMTimeValue, times[i + 1].CMTimeValue);
    s->_any = here.count > 0;
    for (AVCaption *c in here) s->_moves |= c->_animation == AVCaptionAnimationCharacterReveal;
    [all addObject:s];
  }
  return all;
}
// UNDOCUMENTED: how the context lies. The texts are upright in one of UIKit, whose y goes down, and in a plain one of Core Graphics.
- (void)renderInContext:(CGContextRef)context forTime:(CMTime)time {
  if (!context || !CMTIME_IS_NUMERIC(time) || CGRectIsEmpty(_bounds)) return;
  NSMutableArray *cues = [NSMutableArray array];
  for (AVCaption *c in _captions) {
    if (!timed(c) || !CMTimeRangeContainsTime(c->_range, time) || cues.count >= 20) continue;
    AVCaption *shown = c;
    if (c->_animation == AVCaptionAnimationCharacterReveal) {
      double part = CMTimeGetSeconds(CMTimeSubtract(time, c->_range.start)) / CMTimeGetSeconds(c->_range.duration);
      shown = [c mutableCopy];
      NSUInteger n = (NSUInteger)MIN(c->_rich.length, ceil(part * (double)c->_rich.length));
      if (n < c->_rich.length) n = [c->_rich.string rangeOfComposedCharacterSequenceAtIndex:n].location;
      shown->_rich = [[c->_rich attributedSubstringFromRange:NSMakeRange(0, n)] mutableCopy];
    }
    if (shown->_rich.length) [cues addObject:ApxCueOfCaption(shown)];
  }
  if (!cues.count) return;
  CGContextSaveGState(context);
  CGAffineTransform t = CGContextGetCTM(context);
  if (t.a * t.d - t.b * t.c > 0) {
    CGContextTranslateCTM(context, 0, CGRectGetMinY(_bounds) + CGRectGetMaxY(_bounds));
    CGContextScaleCTM(context, 1, -1);
  }
  UIGraphicsPushContext(context);
  ApxCuesDraw(cues, _bounds, _bounds, 1);
  UIGraphicsPopContext();
  CGContextRestoreGState(context);
}
@end
