// TextKit 2: a paragraph laid out (gfx/ApxTextLayout), its lines, and the views of its attachments.
#import "TextKit2_Private.h"
#include "apx.h"
#include <objc/runtime.h>

static BOOL limited(CGFloat length) { return length > 0 && length < 1e7; }

// ---- Attachments ----------------------------------------------------------------------------------------------------
static NSMutableDictionary<NSString *, Class> *view_classes(void) {
  static NSMutableDictionary *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ all = [NSMutableDictionary dictionary]; });
  return all;
}
static BOOL overrides(NSTextAttachment *a, SEL s) {
  return a.class != NSTextAttachment.class && [a methodForSelector:s] != [NSTextAttachment instanceMethodForSelector:s];
}
@implementation NSTextAttachment (NSTextAttachmentViews)
static const char NO_VIEW;
- (BOOL)allowsTextAttachmentView { return !objc_getAssociatedObject(self, &NO_VIEW); }
- (void)setAllowsTextAttachmentView:(BOOL)allows {
  objc_setAssociatedObject(self, &NO_VIEW, allows ? nil : @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (BOOL)usesTextAttachmentView {
  return self.allowsTextAttachmentView && self.fileType && [self.class textAttachmentViewProviderClassForFileType:self.fileType];
}
+ (Class)textAttachmentViewProviderClassForFileType:(NSString *)type {
  @synchronized(view_classes()) { return type ? view_classes()[type] : nil; }
}
+ (void)registerTextAttachmentViewProviderClass:(Class)c forFileType:(NSString *)type {
  @synchronized(view_classes()) { view_classes()[type] = c; }
}
+ (BOOL)_apxMayHaveViews:(NSTextAttachment *)a {
  return a.allowsTextAttachmentView && (a.usesTextAttachmentView || overrides(a, @selector(viewProviderForParentView:location:textContainer:)));
}
- (NSTextAttachmentViewProvider *)viewProviderForParentView:(UIView *)parent location:(id<NSTextLocation>)location
                                              textContainer:(NSTextContainer *)container {
  if (!self.usesTextAttachmentView) return nil;
  Class c = [self.class textAttachmentViewProviderClassForFileType:self.fileType];
  return [[c alloc] initWithTextAttachment:self parentView:parent textLayoutManager:container.textLayoutManager location:location];
}
- (CGRect)attachmentBoundsForAttributes:(NSDictionary *)attributes location:(id<NSTextLocation>)location textContainer:(NSTextContainer *)container
                   proposedLineFragment:(CGRect)line position:(CGPoint)position {
  NSInteger at = container.textLayoutManager ? [container.textLayoutManager _apxOffset:location] : 0;
  return [self attachmentBoundsForTextContainer:container proposedLineFragment:line glyphPosition:position characterIndex:(NSUInteger)at];
}
- (UIImage *)imageForBounds:(CGRect)bounds attributes:(NSDictionary *)attributes location:(id<NSTextLocation>)location
              textContainer:(NSTextContainer *)container {
  NSInteger at = container.textLayoutManager ? [container.textLayoutManager _apxOffset:location] : 0;
  return [self imageForBounds:bounds textContainer:container characterIndex:(NSUInteger)at];
}
@end

@implementation NSTextAttachmentViewProvider {
  BOOL _loading;
}
@synthesize view = _view;
- (instancetype)initWithTextAttachment:(NSTextAttachment *)attachment parentView:(UIView *)parent textLayoutManager:(NSTextLayoutManager *)manager
                              location:(id<NSTextLocation>)location {
  if ((self = [super init])) {
    _textAttachment = attachment;
    _textLayoutManager = manager;
    _location = location;
  }
  return self;
}
- (UIView *)view {
  if (!_view && !_loading) {
    _loading = YES;
    [self loadView];
    _loading = NO;
  }
  return _view;
}
- (void)setView:(UIView *)view { _view = view; }
- (void)loadView { self.view = [[UIView alloc] init]; }
// UNDOCUMENTED: the size of the view, or the one that it asks for.
- (CGRect)attachmentBoundsForAttributes:(NSDictionary *)attributes location:(id<NSTextLocation>)location textContainer:(NSTextContainer *)container
                   proposedLineFragment:(CGRect)line position:(CGPoint)position {
  UIView *v = self.view;
  CGSize s = v.bounds.size;
  if (s.width <= 0 || s.height <= 0) s = [v systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
  if (s.width <= 0 || s.height <= 0) s = [v sizeThatFits:line.size];
  return (CGRect){CGPointZero, s};
}
@end

// UNDOCUMENTED: the place in the line is not known before it is laid out; the line that is offered is as wide as the container.
NSAttributedString *apx_fit_attachments(NSAttributedString *text, NSTextContainer *container, NSTextLayoutManager *manager, NSInteger start) {
  __block NSMutableAttributedString *shown = nil;
  [text enumerateAttribute:NSAttachmentAttributeName inRange:NSMakeRange(0, text.length) options:0 usingBlock:^(NSTextAttachment *a, NSRange range, BOOL *stop) {
    if (![a isKindOfClass:NSTextAttachment.class]) return;
    BOOL views = manager && [NSTextAttachment _apxMayHaveViews:a];
    BOOL old = overrides(a, @selector(attachmentBoundsForTextContainer:proposedLineFragment:glyphPosition:characterIndex:)) ||
               overrides(a, @selector(imageForBounds:textContainer:characterIndex:));
    BOOL new = manager && (overrides(a, @selector(attachmentBoundsForAttributes:location:textContainer:proposedLineFragment:position:)) ||
                           overrides(a, @selector(imageForBounds:attributes:location:textContainer:)));
    if (!views && !old && !new) return;
    NSDictionary *attributes = [text attributesAtIndex:range.location effectiveRange:NULL];
    UIFont *font = attributes[NSFontAttributeName] ?: [UIFont fontWithName:@"Helvetica" size:12];
    CGFloat width = limited(container.size.width) ? container.size.width - 2 * container.lineFragmentPadding : 1e7;
    CGRect line = CGRectMake(0, 0, MAX(0, width), font.lineHeight), box;
    NSUInteger index = (NSUInteger)start + range.location;
    NSTextAttachment *stand = [[NSTextAttachment alloc] init];
    stand.lineLayoutPadding = a.lineLayoutPadding;
    if (manager) {
      id<NSTextLocation> at = [manager _apxFrom:nil by:(NSInteger)index] ?: [ApxTextPlace at:(NSInteger)index];
      NSTextAttachmentViewProvider *view = views ? [manager _apxProviderFor:a at:at] : nil;
      [view view];  // loadView may say whose bounds count
      box = view.tracksTextAttachmentViewBounds
                ? [view attachmentBoundsForAttributes:attributes location:at textContainer:container proposedLineFragment:line position:CGPointZero]
                : [a attachmentBoundsForAttributes:attributes location:at textContainer:container proposedLineFragment:line position:CGPointZero];
      if (!view) stand.image = [a imageForBounds:box attributes:attributes location:at textContainer:container];
    } else {
      box = [a attachmentBoundsForTextContainer:container proposedLineFragment:line glyphPosition:CGPointZero characterIndex:index];
      stand.image = [a imageForBounds:box textContainer:container characterIndex:index];
    }
    if (!isfinite(box.size.width + box.size.height + box.origin.x + box.origin.y)) box = CGRectZero;
    stand.bounds = box;
    if (!shown) shown = [text mutableCopy];
    [shown addAttribute:NSAttachmentAttributeName value:stand range:range];
  }];
  return shown ?: text;
}

// ---- A line ---------------------------------------------------------------------------------------------------------
@interface NSTextLayoutFragment ()
- (ApxTextLayout *)_apxPainted;
@end
@interface NSTextLineFragment ()
- (instancetype)_apxInitIn:(NSTextLayoutFragment *)fragment layout:(ApxTextLayout *)layout line:(NSUInteger)index
                    string:(NSAttributedString *)string origin:(CGPoint)origin __attribute__((objc_method_family(init)));
@end
@implementation NSTextLineFragment {
  ApxTextLayout *_layout;
  NSUInteger _index;  // in its lines
  __weak NSTextLayoutFragment *_fragment;
}
- (instancetype)_apxInitIn:(NSTextLayoutFragment *)fragment layout:(ApxTextLayout *)layout line:(NSUInteger)index
                    string:(NSAttributedString *)string origin:(CGPoint)origin {
  if ((self = [super init])) {
    ApxTextLine *line = layout.lines[index];
    _fragment = fragment;
    _layout = layout;
    _index = index;
    _attributedString = string;
    _characterRange = line.range;
    _typographicBounds = CGRectMake(origin.x + line.usedRect.origin.x, origin.y + line.rect.origin.y, line.usedRect.size.width, line.rect.size.height);
    _glyphOrigin = CGPointMake(0, line.baseline - line.rect.origin.y);
  }
  return self;
}
- (instancetype)initWithAttributedString:(NSAttributedString *)string range:(NSRange)range {
  if ((self = [super init])) {
    if (range.location > string.length) range = NSMakeRange(string.length, 0);
    range.length = MIN(range.length, string.length - range.location);
    // Of all of the string on one line, so that indexes are its own; what is outside of the range is cut off at the sides.
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithAttributedString:[string attributedSubstringFromRange:range]];
    if (range.location) [text insertAttributedString:[[NSAttributedString alloc] initWithString:[@"" stringByPaddingToLength:range.location withString:@"\u200B" startingAtIndex:0]] atIndex:0];
    _layout = [[ApxTextLayout alloc] initWithAttributedString:text size:CGSizeZero];
    _attributedString = [string copy];
    _characterRange = range;
    ApxTextLine *line = _layout.lines.firstObject;
    _typographicBounds = CGRectMake(0, 0, line.usedRect.size.width, line.rect.size.height);
    _glyphOrigin = CGPointMake(0, line.baseline - line.rect.origin.y);
  }
  return self;
}
- (instancetype)initWithString:(NSString *)string attributes:(NSDictionary *)attributes range:(NSRange)range {
  return [self initWithAttributedString:[[NSAttributedString alloc] initWithString:string attributes:attributes] range:range];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c {
  NSAttributedString *s = [c decodeObjectOfClass:NSAttributedString.class forKey:@"apxText"];
  NSInteger from = MAX(0, [c decodeIntegerForKey:@"apxFrom"]), length = MAX(0, [c decodeIntegerForKey:@"apxLength"]);
  return [self initWithAttributedString:s ?: [[NSAttributedString alloc] init] range:NSMakeRange((NSUInteger)from, (NSUInteger)length)];
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_attributedString forKey:@"apxText"];
  [c encodeInteger:(NSInteger)_characterRange.location forKey:@"apxFrom"];
  [c encodeInteger:(NSInteger)_characterRange.length forKey:@"apxLength"];
}
- (ApxTextLine *)_apxLine { return _layout.lines[_index]; }
- (void)drawAtPoint:(CGPoint)point inContext:(CGContextRef)context {
  if (!context) return;
  ApxTextLayout *l = [_fragment _apxPainted] ?: _layout;
  if (_index >= l.lines.count) return;
  ApxTextLine *line = l.lines[_index];
  UIGraphicsPushContext(context);
  [l drawRange:line.range atPoint:CGPointMake(point.x - line.usedRect.origin.x, point.y - line.rect.origin.y) color:nil];
  UIGraphicsPopContext();
}
- (CGPoint)locationForCharacterAtIndex:(NSInteger)index {
  ApxTextLine *line = [self _apxLine];
  NSUInteger i = MAX((NSUInteger)MAX(0, index), line.range.location);
  if (i >= NSMaxRange(line.range)) return CGPointMake(line.usedRect.size.width, _glyphOrigin.y);
  return CGPointMake([_layout caretRectForIndex:i].origin.x - line.usedRect.origin.x, _glyphOrigin.y);
}
- (NSInteger)characterIndexForPoint:(CGPoint)point {
  ApxTextLine *line = [self _apxLine];
  if (!line.range.length) return (NSInteger)_characterRange.location;
  return (NSInteger)MAX(_characterRange.location, apx_character_at(_layout, _index, point.x + line.usedRect.origin.x, _layout.attributedString.string, 0, NULL));
}
- (CGFloat)fractionOfDistanceThroughGlyphForPoint:(CGPoint)point {
  ApxTextLine *line = [self _apxLine];
  CGFloat fraction = 0;
  if (line.range.length) apx_character_at(_layout, _index, point.x + line.usedRect.origin.x, _layout.attributedString.string, 0, &fraction);
  return fraction;
}
@end

// ---- A paragraph ----------------------------------------------------------------------------------------------------
@implementation NSTextLayoutFragment {
  __weak NSTextLayoutManager *_manager;
  NSTextElement *_element;  // kept: an app's content manager may make them anew each time
  NSAttributedString *_shown;  // the element's text; its attachments have the sizes that they get
  ApxTextLayout *_layout, *_painted;
  NSArray<NSTextLineFragment *> *_lines;
  CGFloat _y, _under;
  BOOL _first, _last, _validated;
  NSUInteger _linesBefore;
}
- (instancetype)initWithTextElement:(NSTextElement *)element range:(NSTextRange *)range {
  if ((self = [super init])) {
    _element = element;
    _rangeInElement = range ?: element.elementRange ?: [[NSTextRange alloc] initWithLocation:[ApxTextPlace at:0]];
    _first = _last = YES;
  }
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithTextElement:[[NSTextParagraph alloc] initWithAttributedString:[c decodeObjectOfClass:NSAttributedString.class forKey:@"apxText"]] range:nil];
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:[self _apxText] forKey:@"apxText"]; }
- (void)_apxPut:(NSTextLayoutManager *)manager element:(NSTextElement *)element y:(CGFloat)y first:(BOOL)first last:(BOOL)last
      linesBefore:(NSUInteger)lines {
  _manager = manager;
  _element = element;
  _y = y, _first = first, _last = last, _linesBefore = lines;
  [self _apxForget];
}
- (void)_apxForget { _layout = _painted = nil, _lines = nil, _shown = nil, _validated = NO; }
- (NSTextLayoutManager *)textLayoutManager { return _manager; }
- (NSTextElement *)textElement { return _element; }
- (NSUInteger)_apxMarker { return [self _apxPartStart] ? 0 : [_element _apxMarkerLength]; }
- (NSInteger)_apxPartStart {  // where in the element a fragment of a part of it begins
  NSTextContentManager *m = _manager.textContentManager;
  if (!_element.elementRange || ![m respondsToSelector:@selector(offsetFromLocation:toLocation:)]) return 0;
  return MAX(0, [m offsetFromLocation:_element.elementRange.location toLocation:_rangeInElement.location]);
}
- (NSAttributedString *)_apxText {
  NSAttributedString *s = [_element isKindOfClass:NSTextParagraph.class] ? ((NSTextParagraph *)_element).attributedString : nil;
  if (!s) return [[NSAttributedString alloc] init];
  NSUInteger from = (NSUInteger)[self _apxPartStart], n = s.length;
  if ([_element _apxMarkerLength] || !_element.elementRange || !_manager) return s;
  NSInteger length = [_manager.textContentManager respondsToSelector:@selector(offsetFromLocation:toLocation:)]
      ? [_manager.textContentManager offsetFromLocation:_rangeInElement.location toLocation:_rangeInElement.endLocation] : (NSInteger)n;
  // A paragraph that the delegate has made longer or shorter than its range is shown as it is.
  if (!from && [_rangeInElement isEqualToTextRange:_element.elementRange]) return s;
  if (from > n) return [[NSAttributedString alloc] init];
  return [s attributedSubstringFromRange:NSMakeRange(from, MIN((NSUInteger)MAX(0, length), n - from))];
}
- (NSParagraphStyle *)_apxStyle {
  NSAttributedString *s = [self _apxText];
  return (s.length ? [s attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL] : nil) ?: NSParagraphStyle.defaultParagraphStyle;
}
- (CGFloat)leadingPadding { return _manager.textContainer ? _manager.textContainer.lineFragmentPadding : 0; }
- (CGFloat)trailingPadding { return _manager.textContainer ? _manager.textContainer.lineFragmentPadding : 0; }
- (CGFloat)topMargin { return _first ? 0 : [self _apxStyle].paragraphSpacingBefore; }
- (CGFloat)bottomMargin { return _last ? 0 : [self _apxStyle].paragraphSpacing + [self _apxStyle].lineSpacing; }

- (ApxTextLayout *)_apxLay:(NSAttributedString *)text {
  NSTextContainer *c = _manager.textContainer;
  double room = limited(c.size.width) ? MAX(1, c.size.width - self.leadingPadding - self.trailingPadding) : 0;
  ApxTextLayout *l = [[ApxTextLayout alloc] initWithAttributedString:text size:CGSizeMake(room, 0)];
  if (c.maximumNumberOfLines) {
    l.maximumNumberOfLines = (NSInteger)(c.maximumNumberOfLines - MIN(_linesBefore, c.maximumNumberOfLines - 1));
    l.truncation = c.lineBreakMode;
  }
  l.paragraphLineBreakModes = YES;
  l.lineAfterLastNewline = _last;
  l.plainLinks = YES;
  l.defaultFont = _manager._apxEmptyFont;
  l.hyphenationFactor = _manager.usesHyphenation ? 1 : 0;
  if (room) l.spans = apx_container_spans(c, room, _y + self.topMargin);
  return l;
}
- (ApxTextLayout *)_apxLayout {
  if (_layout) return _layout;
  _shown = apx_fit_attachments([self _apxText], _manager.textContainer, _manager,
                               [_manager _apxOffset:_rangeInElement.location] - (NSInteger)self._apxMarker);
  return _layout = [self _apxLay:_shown];
}
- (NSArray<NSTextLineFragment *> *)textLineFragments {
  if (_lines) return _lines;
  ApxTextLayout *l = self._apxLayout;
  NSMutableArray *all = [NSMutableArray array];
  CGPoint origin = CGPointMake(self.leadingPadding, self.topMargin);
  NSAttributedString *text = [self _apxText];
  for (NSUInteger i = 0; i < l.lines.count; i++)
    [all addObject:[[NSTextLineFragment alloc] _apxInitIn:self layout:l line:i string:text origin:origin]];
  return _lines = all;
}
- (NSTextLayoutFragmentState)state { return _layout ? NSTextLayoutFragmentStateLayoutAvailable : NSTextLayoutFragmentStateNone; }
- (void)invalidateLayout {
  [self _apxForget];
  [_manager _apxEditedFrom:_rangeInElement.location];
}
// UNDOCUMENTED: as wide as the container, or as the text where the container has no width.
- (CGRect)layoutFragmentFrame {
  ApxTextLayout *l = self._apxLayout;
  CGFloat width = limited(_manager.textContainer.size.width) ? _manager.textContainer.size.width
                                                             : l.usedSize.width + self.leadingPadding + self.trailingPadding;
  return CGRectMake(0, _y, width, self.topMargin + CGRectGetMaxY(l.lines.lastObject.rect) + self.bottomMargin);
}
- (CGRect)renderingSurfaceBounds {
  CGRect all = CGRectNull;
  for (NSTextLineFragment *line in self.textLineFragments) all = CGRectUnion(all, line.typographicBounds);
  return CGRectIsNull(all) ? CGRectZero : CGRectInset(all, -2, 0);  // letters may lean over the edges
}
- (NSTextLineFragment *)textLineFragmentForVerticalOffset:(CGFloat)y requiresExactMatch:(BOOL)exact {
  for (NSTextLineFragment *line in self.textLineFragments) {
    if (y >= CGRectGetMaxY(line.typographicBounds)) continue;
    return exact && y < line.typographicBounds.origin.y ? nil : line;
  }
  return exact ? nil : self.textLineFragments.lastObject;
}
- (NSInteger)_apxIndexOf:(id<NSTextLocation>)location {
  NSInteger offset = [_manager _apxOffset:location] - [_manager _apxOffset:_rangeInElement.location];
  return MAX(0, MIN(offset + (NSInteger)self._apxMarker, (NSInteger)self._apxLayout.attributedString.length));
}
- (id<NSTextLocation>)_apxPlaceOf:(NSInteger)index {
  id<NSTextLocation> l = [_manager _apxFrom:_rangeInElement.location by:MAX(0, index - (NSInteger)self._apxMarker)];
  return !l || apx_text_before(_rangeInElement.endLocation, l) ? _rangeInElement.endLocation : l;
}
- (NSTextLineFragment *)textLineFragmentForTextLocation:(id<NSTextLocation>)location isUpstreamAffinity:(BOOL)upstream {
  NSArray<NSTextLineFragment *> *lines = self.textLineFragments;
  if (!lines.count || apx_text_before(location, _rangeInElement.location) || apx_text_before(_rangeInElement.endLocation, location)) return nil;
  NSUInteger index = (NSUInteger)[self _apxIndexOf:location], i = MIN([self._apxLayout lineIndexForCharacterIndex:index], lines.count - 1);
  if (upstream && i && index == lines[i].characterRange.location && index > self._apxMarker) i--;
  return lines[i];
}

// ---- Drawing
- (void)_apxRepaint { _painted = nil, _validated = NO; }
// The layout with the rendering attributes, and links as they are shown. None of these moves a letter.
- (ApxTextLayout *)_apxPainted {
  if (!_manager) return self._apxLayout;
  if (!_validated) {
    _validated = YES;
    [_manager _apxValidate:self];
  }
  if (_painted) return _painted;
  ApxTextLayout *plain = self._apxLayout;
  __block NSMutableAttributedString *text = nil;
  NSAttributedString *shown = _shown;
  NSInteger from = [_manager _apxOffset:_rangeInElement.location], marker = (NSInteger)self._apxMarker;
  [shown enumerateAttribute:NSLinkAttributeName inRange:NSMakeRange(0, shown.length) options:0 usingBlock:^(id link, NSRange range, BOOL *stop) {
    if (!link) return;
    NSDictionary *a = [self->_manager renderingAttributesForLink:link atLocation:[self _apxPlaceOf:(NSInteger)range.location]];
    if (!text) text = [shown mutableCopy];
    [text addAttributes:a range:range];
  }];
  NSInteger length = (NSInteger)shown.length - marker;
  for (NSInteger i = 0; i < length;) {
    NSRange range;
    NSDictionary *a = [_manager _apxRenderingAt:from + i range:&range];
    if (!range.length) break;
    NSInteger end = MIN((NSInteger)NSMaxRange(range) - from, length);
    if (a.count) {
      if (!text) text = [shown mutableCopy];
      NSMutableDictionary *drawn = [a mutableCopy];
      [drawn removeObjectsForKeys:@[ NSFontAttributeName, NSParagraphStyleAttributeName, NSKernAttributeName, NSAttachmentAttributeName ]];
      [text addAttributes:drawn range:NSMakeRange((NSUInteger)(marker + i), (NSUInteger)(end - i))];
    }
    i = MAX(end, i + 1);
  }
  return _painted = text ? [self _apxLay:text] : plain;
}
- (void)drawAtPoint:(CGPoint)point inContext:(CGContextRef)context {
  if (!context) return;
  UIGraphicsPushContext(context);
  [[self _apxPainted] drawAtPoint:CGPointMake(point.x + self.leadingPadding, point.y + self.topMargin)];
  UIGraphicsPopContext();
}

// ---- Views
- (NSArray<NSTextAttachmentViewProvider *> *)textAttachmentViewProviders {
  NSMutableArray *all = [NSMutableArray array];
  NSAttributedString *text = [self _apxText];
  NSTextLayoutManager *m = _manager;
  if (!m) return all;
  [text enumerateAttribute:NSAttachmentAttributeName inRange:NSMakeRange(0, text.length) options:0 usingBlock:^(NSTextAttachment *a, NSRange range, BOOL *stop) {
    if (!a || ![NSTextAttachment _apxMayHaveViews:a]) return;
    NSTextAttachmentViewProvider *p = [m _apxProviderFor:a at:[self _apxPlaceOf:(NSInteger)range.location]];
    if (p) [all addObject:p];
  }];
  return all;
}
- (CGRect)frameForTextAttachmentAtLocation:(id<NSTextLocation>)location {
  ApxTextLayout *l = self._apxLayout;
  NSUInteger i = (NSUInteger)[self _apxIndexOf:location];
  if (i >= l.attributedString.length) return CGRectZero;
  NSTextAttachment *a = [l.attributedString attribute:NSAttachmentAttributeName atIndex:i effectiveRange:NULL];
  if (!a) return CGRectZero;
  CGRect box = CGRectIsEmpty(a.bounds) ? CGRectMake(a.bounds.origin.x, 0, a.image.size.width, a.image.size.height) : a.bounds;
  ApxTextLine *line = l.lines[[l lineIndexForCharacterIndex:i]];
  CGRect at = [l rectsForRange:NSMakeRange(i, 1)].firstObject.CGRectValue;
  return CGRectMake(self.leadingPadding + at.origin.x + a.lineLayoutPadding + box.origin.x, self.topMargin + line.baseline - CGRectGetMaxY(box),
                    box.size.width, box.size.height);
}
@end
