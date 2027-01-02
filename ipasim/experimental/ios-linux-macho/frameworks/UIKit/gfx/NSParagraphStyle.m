// NSParagraphStyle, NSTextTab, NSShadow, NSTextAttachment, and the attribute names.
#import <UIKit/NSAttributedString.h>
#import <UIKit/NSShadow.h>
#import <UIKit/NSTextAttachment.h>
#import <UIKit/UIColor.h>
#import "ApxTextLayout.h"

#define KEY(name, value) NSAttributedStringKey const name = @value
KEY(NSFontAttributeName, "NSFont");
KEY(NSParagraphStyleAttributeName, "NSParagraphStyle");
KEY(NSForegroundColorAttributeName, "NSColor");
KEY(NSBackgroundColorAttributeName, "NSBackgroundColor");
KEY(NSLigatureAttributeName, "NSLigature");
KEY(NSKernAttributeName, "NSKern");
KEY(NSTrackingAttributeName, "CTTracking");
KEY(NSStrikethroughStyleAttributeName, "NSStrikethrough");
KEY(NSUnderlineStyleAttributeName, "NSUnderline");
KEY(NSStrokeColorAttributeName, "NSStrokeColor");
KEY(NSStrokeWidthAttributeName, "NSStrokeWidth");
KEY(NSShadowAttributeName, "NSShadow");
KEY(NSTextEffectAttributeName, "NSTextEffect");
KEY(NSAttachmentAttributeName, "NSAttachment");
KEY(NSLinkAttributeName, "NSLink");
KEY(NSBaselineOffsetAttributeName, "NSBaselineOffset");
KEY(NSUnderlineColorAttributeName, "NSUnderlineColor");
KEY(NSStrikethroughColorAttributeName, "NSStrikethroughColor");
KEY(NSObliquenessAttributeName, "NSObliqueness");
KEY(NSExpansionAttributeName, "NSExpansion");
KEY(NSWritingDirectionAttributeName, "NSWritingDirection");
KEY(NSVerticalGlyphFormAttributeName, "CTVerticalForms");
NSTextEffectStyle const NSTextEffectLetterpressStyle = @"_UIKitNewLetterpressStyle";
NSTextTabOptionKey const NSTabColumnTerminatorsAttributeName = @"NSTabColumnTerminatorsAttributeName";

@implementation NSTextTab
+ (NSCharacterSet *)columnTerminatorsForLocale:(NSLocale *)locale {
  return [NSCharacterSet characterSetWithCharactersInString:[locale objectForKey:NSLocaleDecimalSeparator] ?: @"."];
}
- (instancetype)initWithTextAlignment:(NSTextAlignment)alignment
                             location:(CGFloat)location
                              options:(NSDictionary *)options {
  if ((self = [super init])) {
    _alignment = alignment;
    _location = location;
    _options = options ? [options copy] : @{};
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o {
  return [o isKindOfClass:[NSTextTab class]] && ((NSTextTab *)o).location == _location &&
         ((NSTextTab *)o).alignment == _alignment;
}
- (NSUInteger)hash { return (NSUInteger)_location; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeInteger:_alignment forKey:@"NSAlignment"];
  [coder encodeDouble:_location forKey:@"NSLocation"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  return [self initWithTextAlignment:[coder decodeIntegerForKey:@"NSAlignment"]
                            location:[coder decodeDoubleForKey:@"NSLocation"]
                             options:nil];
}
@end

// Every scalar: type, name, setter, NSCoder's method pair.
#define SCALARS(X) \
  X(CGFloat, lineSpacing, setLineSpacing, Double) \
  X(CGFloat, paragraphSpacing, setParagraphSpacing, Double) \
  X(NSTextAlignment, alignment, setAlignment, Integer) \
  X(CGFloat, headIndent, setHeadIndent, Double) \
  X(CGFloat, tailIndent, setTailIndent, Double) \
  X(CGFloat, firstLineHeadIndent, setFirstLineHeadIndent, Double) \
  X(CGFloat, minimumLineHeight, setMinimumLineHeight, Double) \
  X(CGFloat, maximumLineHeight, setMaximumLineHeight, Double) \
  X(NSLineBreakMode, lineBreakMode, setLineBreakMode, Integer) \
  X(NSWritingDirection, baseWritingDirection, setBaseWritingDirection, Integer) \
  X(CGFloat, lineHeightMultiple, setLineHeightMultiple, Double) \
  X(CGFloat, paragraphSpacingBefore, setParagraphSpacingBefore, Double) \
  X(float, hyphenationFactor, setHyphenationFactor, Double) \
  X(BOOL, usesDefaultHyphenation, setUsesDefaultHyphenation, Bool) \
  X(CGFloat, defaultTabInterval, setDefaultTabInterval, Double) \
  X(BOOL, allowsDefaultTighteningForTruncation, setAllowsDefaultTighteningForTruncation, Bool) \
  X(NSLineBreakStrategy, lineBreakStrategy, setLineBreakStrategy, Integer) \
  X(NSUInteger, _apxLineBounds, set_apxLineBounds, Integer)

@interface NSParagraphStyle () {
 @protected
#define X(type, name, setter, coding) type _##name;
  SCALARS(X)
#undef X
  NSArray<NSTextTab *> *_tabStops;
  ApxTextCells *_cells;  // not kept in archives
  NSArray<NSTextList *> *_textLists;
  NSArray<NSTextBlock *> *_textBlocks;
}
@end

@implementation NSParagraphStyle
#define X(type, name, setter, coding) \
  -(type)name { return _##name; }
SCALARS(X)
#undef X
- (NSArray<NSTextTab *> *)tabStops { return _tabStops; }
- (ApxTextCells *)_apxCells { return _cells; }
- (NSArray<NSTextList *> *)textLists { return _textLists ?: @[]; }
- (NSArray<NSTextBlock *> *)textBlocks { return _textBlocks ?: @[]; }

- (instancetype)init {
  if ((self = [super init])) {
    _alignment = NSTextAlignmentNatural;
    _baseWritingDirection = NSWritingDirectionNatural;
    static NSArray *stops;  // twelve, 28 points apart
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      NSMutableArray *all = [NSMutableArray array];
      for (int i = 1; i <= 12; i++)
        [all addObject:[[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:28 * i options:nil]];
      stops = [all copy];
    });
    _tabStops = stops;
  }
  return self;
}
+ (NSParagraphStyle *)defaultParagraphStyle {
  static NSParagraphStyle *style;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ style = [[NSParagraphStyle alloc] init]; });
  return style;
}
+ (NSWritingDirection)defaultWritingDirectionForLanguage:(NSString *)language {
  for (NSString *rtl in @[ @"ar", @"he", @"fa", @"ur", @"yi" ])
    if ([language hasPrefix:rtl]) return NSWritingDirectionRightToLeft;
  return NSWritingDirectionLeftToRight;
}
- (void)_apxTake:(NSParagraphStyle *)o {
#define X(type, name, setter, coding) _##name = o->_##name;
  SCALARS(X)
#undef X
  _tabStops = o->_tabStops;
  _cells = o->_cells;
  _textLists = o->_textLists;
  _textBlocks = o->_textBlocks;
}
- (id)copyWithZone:(NSZone *)zone {
  if ([self class] == [NSParagraphStyle class]) return self;
  NSParagraphStyle *p = [[NSParagraphStyle alloc] init];
  [p _apxTake:self];
  return p;
}
- (id)mutableCopyWithZone:(NSZone *)zone {
  NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
  [p _apxTake:self];
  return p;
}
- (BOOL)isEqual:(id)object {
  if (object == self) return YES;
  if (![object isKindOfClass:[NSParagraphStyle class]]) return NO;
  NSParagraphStyle *o = object;
#define X(type, name, setter, coding) \
  if (_##name != o->_##name) return NO;
  SCALARS(X)
#undef X
  return _cells == o->_cells && (_tabStops == o->_tabStops || [_tabStops isEqual:o->_tabStops]) &&
         (_textLists == o->_textLists || [self.textLists isEqual:o.textLists]) &&
         (_textBlocks == o->_textBlocks || [self.textBlocks isEqual:o.textBlocks]);
}
- (NSUInteger)hash {
  return _alignment + 7 * _lineBreakMode + 31 * (NSUInteger)(long)_lineSpacing +
         127 * (NSUInteger)(long)_paragraphSpacing;
}
- (NSString *)description {
  return
      [NSString stringWithFormat:@"Alignment %d, LineSpacing %g, ParagraphSpacing %g, ParagraphSpacingBefore %g, "
                                 @"HeadIndent %g, TailIndent %g, "
                                 @"FirstLineHeadIndent %g, LineHeight %g/%g, LineHeightMultiple %g, LineBreakMode %d",
                                 (int)_alignment, _lineSpacing, _paragraphSpacing, _paragraphSpacingBefore, _headIndent,
                                 _tailIndent, _firstLineHeadIndent, _minimumLineHeight, _maximumLineHeight,
                                 _lineHeightMultiple, (int)_lineBreakMode];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
#define X(type, name, setter, coding) [coder encode##coding:_##name forKey:@"" #name];
  SCALARS(X)
#undef X
  if (_tabStops) [coder encodeObject:_tabStops forKey:@"NSTabStops"];
  if (_textLists.count) [coder encodeObject:_textLists forKey:@"NSTextLists"];
  if (_textBlocks.count) [coder encodeObject:_textBlocks forKey:@"NSTextBlocks"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [self init])) return nil;
#define X(type, name, setter, coding) _##name = (type)[coder decode##coding##ForKey:@"" #name];
  SCALARS(X)
#undef X
  _tabStops = [coder decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [NSTextTab class], nil]
                                    forKey:@"NSTabStops"];
  _textLists = [coder decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [NSTextList class], nil] forKey:@"NSTextLists"];
  _textBlocks = [coder decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [NSTextBlock class], [NSTextTableBlock class], [NSTextTable class], nil]
                                      forKey:@"NSTextBlocks"];
  return self;
}
@end

@implementation NSMutableParagraphStyle
@dynamic lineSpacing, paragraphSpacing, alignment, headIndent, tailIndent, firstLineHeadIndent, minimumLineHeight,
    maximumLineHeight, lineBreakMode, baseWritingDirection, lineHeightMultiple, paragraphSpacingBefore,
    hyphenationFactor, usesDefaultHyphenation, tabStops, defaultTabInterval, allowsDefaultTighteningForTruncation,
    lineBreakStrategy, textLists, textBlocks;
#define X(type, name, setter, coding) \
  -(void)setter : (type)v { _##name = v; }
SCALARS(X)
#undef X
- (void)set_apxCells:(ApxTextCells *)cells { _cells = cells; }
- (void)setTabStops:(NSArray<NSTextTab *> *)stops { _tabStops = [stops copy]; }
- (void)setTextLists:(NSArray<NSTextList *> *)lists { _textLists = [lists copy]; }
- (void)setTextBlocks:(NSArray<NSTextBlock *> *)blocks { _textBlocks = [blocks copy]; }
- (void)addTabStop:(NSTextTab *)stop {
  _tabStops = [[(_tabStops ?: @[]) arrayByAddingObject:stop] sortedArrayUsingComparator:^NSComparisonResult(
                                                                 NSTextTab *a, NSTextTab *b) {
    return a.location < b.location ? NSOrderedAscending : a.location > b.location ? NSOrderedDescending : NSOrderedSame;
  }];
}
- (void)removeTabStop:(NSTextTab *)stop {
  NSMutableArray *rest = [_tabStops mutableCopy];
  [rest removeObject:stop];
  _tabStops = [rest copy];
}
- (void)setParagraphStyle:(NSParagraphStyle *)style {
  if (style) [self _apxTake:style];
}
@end

@implementation NSShadow
- (instancetype)init {
  if ((self = [super init])) _shadowColor = [UIColor colorWithWhite:0 alpha:1.0 / 3];
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  NSShadow *s = [[NSShadow alloc] init];
  s.shadowOffset = _shadowOffset;
  s.shadowBlurRadius = _shadowBlurRadius;
  s.shadowColor = _shadowColor;
  return s;
}
- (BOOL)isEqual:(id)object {
  if (![object isKindOfClass:[NSShadow class]]) return NO;
  NSShadow *o = object;
  return CGSizeEqualToSize(o.shadowOffset, _shadowOffset) && o.shadowBlurRadius == _shadowBlurRadius &&
         (o.shadowColor == _shadowColor || [o.shadowColor isEqual:_shadowColor]);
}
- (NSUInteger)hash { return (NSUInteger)(_shadowBlurRadius * 8); }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeDouble:_shadowOffset.width forKey:@"NSShadowHoriz"];
  [coder encodeDouble:_shadowOffset.height forKey:@"NSShadowVert"];
  [coder encodeDouble:_shadowBlurRadius forKey:@"NSShadowBlurRadius"];
  if ([_shadowColor isKindOfClass:[UIColor class]]) [coder encodeObject:_shadowColor forKey:@"NSShadowColor"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super init])) {
    _shadowOffset = CGSizeMake([coder decodeDoubleForKey:@"NSShadowHoriz"], [coder decodeDoubleForKey:@"NSShadowVert"]);
    _shadowBlurRadius = [coder decodeDoubleForKey:@"NSShadowBlurRadius"];
    _shadowColor = [coder decodeObjectOfClass:[UIColor class] forKey:@"NSShadowColor"];
  }
  return self;
}
@end

@implementation NSTextAttachment
- (instancetype)initWithData:(NSData *)data ofType:(NSString *)uti {
  if ((self = [super init])) {
    _contents = [data copy];
    _fileType = [uti copy];
  }
  return self;
}
// Documented: a file of the attachment takes the place of its image, contents and type.
- (void)setFileWrapper:(NSFileWrapper *)file {
  _fileWrapper = file;
  _image = nil, _fileType = nil;
  _contents = file.isRegularFile ? file.regularFileContents : nil;
}
+ (NSTextAttachment *)textAttachmentWithImage:(UIImage *)image {
  NSTextAttachment *a = [[self alloc] init];
  a.image = image;
  return a;
}
- (UIImage *)image {
  if (!_image && _contents) _image = [UIImage imageWithData:_contents];
  return _image;
}
- (CGRect)_apxOwnBounds {
  if (!CGRectIsEmpty(_bounds) || !self.image) return _bounds;
  CGSize s = self.image.size;
  return CGRectMake(_bounds.origin.x, -self.image.baselineOffsetFromBottom, s.width, s.height);
}
- (CGRect)attachmentBoundsForTextContainer:(NSTextContainer *)container proposedLineFragment:(CGRect)line
                             glyphPosition:(CGPoint)position characterIndex:(NSUInteger)index {
  return [self _apxOwnBounds];
}
- (UIImage *)imageForBounds:(CGRect)bounds textContainer:(NSTextContainer *)container characterIndex:(NSUInteger)index {
  return self.image;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_contents forKey:@"NSContents"];
  [coder encodeObject:_image forKey:@"NSImage"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self initWithData:[coder decodeObjectOfClass:[NSData class] forKey:@"NSContents"] ofType:nil]))
    _image = [coder decodeObjectOfClass:[UIImage class] forKey:@"NSImage"];
  return self;
}
@end
@implementation NSAttributedString (NSAttributedStringAttachmentConveniences)
+ (NSAttributedString *)attributedStringWithAttachment:(NSTextAttachment *)attachment {
  return [[NSAttributedString alloc] initWithString:@"\uFFFC" attributes:@{NSAttachmentAttributeName : attachment}];
}
@end
