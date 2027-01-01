// The page that says what the user wants done to the look of text. UNDOCUMENTED: how it looks, and the values of its names.
#import "Pickers_Private.h"
#import <UIKit/UIKit.h>
#include "apx.h"

#define NAME(kind, name) UITextFormattingViewController##kind const UITextFormattingViewController##name = @#name;
NAME(ComponentKey, FontAttributesComponentKey)
NAME(ComponentKey, FontPickerComponentKey)
NAME(ComponentKey, FontPointSizeComponentKey)
NAME(ComponentKey, FontSizeComponentKey)
NAME(ComponentKey, FormattingStylesComponentKey)
NAME(ComponentKey, HighlightComponentKey)
NAME(ComponentKey, HighlightPickerComponentKey)
NAME(ComponentKey, LineHeightComponentKey)
NAME(ComponentKey, ListStylesComponentKey)
NAME(ComponentKey, TextAlignmentComponentKey)
NAME(ComponentKey, TextAlignmentAndJustificationComponentKey)
NAME(ComponentKey, TextColorComponentKey)
NAME(ComponentKey, TextIndentationComponentKey)
NAME(Highlight, HighlightDefault)
NAME(Highlight, HighlightPurple)
NAME(Highlight, HighlightPink)
NAME(Highlight, HighlightOrange)
NAME(Highlight, HighlightMint)
NAME(Highlight, HighlightBlue)
NAME(TextAlignment, TextAlignmentLeft)
NAME(TextAlignment, TextAlignmentCenter)
NAME(TextAlignment, TextAlignmentRight)
NAME(TextAlignment, TextAlignmentJustified)
NAME(TextAlignment, TextAlignmentNatural)
NAME(TextList, TextListDisc)
NAME(TextList, TextListHyphen)
NAME(TextList, TextListDecimal)
NAME(TextList, TextListOther)
NAME(ChangeType, UndefinedChangeType)
NAME(ChangeType, SetBoldChangeType)
NAME(ChangeType, RemoveBoldChangeType)
NAME(ChangeType, SetItalicChangeType)
NAME(ChangeType, RemoveItalicChangeType)
NAME(ChangeType, SetUnderlineChangeType)
NAME(ChangeType, RemoveUnderlineChangeType)
NAME(ChangeType, SetStrikethroughChangeType)
NAME(ChangeType, RemoveStrikethroughChangeType)
NAME(ChangeType, FontChangeType)
NAME(ChangeType, FontSizeChangeType)
NAME(ChangeType, IncreaseFontSizeChangeType)
NAME(ChangeType, DecreaseFontSizeChangeType)
NAME(ChangeType, TextColorChangeType)
NAME(ChangeType, TextAlignmentChangeType)
NAME(ChangeType, TextListChangeType)
NAME(ChangeType, HighlightChangeType)
NAME(ChangeType, LineHeightPointSizeChangeType)
NAME(ChangeType, IncreaseIndentationChangeType)
NAME(ChangeType, DecreaseIndentationChangeType)
NAME(ChangeType, FormattingStyleChangeType)
#undef NAME
typedef UITextFormattingViewControllerChangeValue Change;

@implementation UITextFormattingViewControllerComponent
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithComponentKey:(UITextFormattingViewControllerComponentKey)key preferredSize:(UITextFormattingViewControllerComponentSize)size {
  if ((self = [super init])) _componentKey = [key copy], _preferredSize = size;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  NSString *key = [c decodeObjectOfClass:NSString.class forKey:@"componentKey"];
  return key ? [self initWithComponentKey:key preferredSize:[c decodeIntegerForKey:@"preferredSize"]] : nil;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_componentKey forKey:@"componentKey"];
  [c encodeInteger:_preferredSize forKey:@"preferredSize"];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation UITextFormattingViewControllerComponentGroup
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithComponents:(NSArray<UITextFormattingViewControllerComponent *> *)components {
  if ((self = [super init])) _components = [components copy] ?: @[];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithComponents:[c decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, UITextFormattingViewControllerComponent.class, nil] forKey:@"components"]];
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_components forKey:@"components"]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation UITextFormattingViewControllerFormattingStyle
- (instancetype)initWithStyleKey:(NSString *)key title:(NSString *)title attributes:(NSDictionary<NSString *, id> *)attributes {
  if ((self = [super init])) _styleKey = [key copy], _title = [title copy], _attributes = [attributes copy] ?: @{};
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

@implementation UITextFormattingViewControllerConfiguration
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  NSMutableArray *groups = [NSMutableArray array];
  for (NSString *key in @[ UITextFormattingViewControllerFontAttributesComponentKey, UITextFormattingViewControllerFontPointSizeComponentKey,
                           UITextFormattingViewControllerTextAlignmentComponentKey, UITextFormattingViewControllerTextColorComponentKey ])
    [groups addObject:[[UITextFormattingViewControllerComponentGroup alloc]
                          initWithComponents:@[ [[UITextFormattingViewControllerComponent alloc] initWithComponentKey:key preferredSize:UITextFormattingViewControllerComponentSizeAutomatic] ]]];
  return [self initWithGroups:groups];
}
- (instancetype)initWithGroups:(NSArray<UITextFormattingViewControllerComponentGroup *> *)groups {
  if ((self = [super init])) _groups = [groups copy] ?: @[];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithGroups:[c decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, UITextFormattingViewControllerComponentGroup.class, nil] forKey:@"groups"]];
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_groups forKey:@"groups"]; }
- (id)copyWithZone:(NSZone *)zone {
  UITextFormattingViewControllerConfiguration *c = [[[self class] alloc] initWithGroups:_groups];
  c.formattingStyles = _formattingStyles;
  c.fontPickerConfiguration = _fontPickerConfiguration;
  return c;
}
@end

@implementation UITextFormattingViewControllerFormattingDescriptor
static NSString *name_of(NSTextAlignment a) {
  switch (a) {
    case NSTextAlignmentLeft: return UITextFormattingViewControllerTextAlignmentLeft;
    case NSTextAlignmentCenter: return UITextFormattingViewControllerTextAlignmentCenter;
    case NSTextAlignmentRight: return UITextFormattingViewControllerTextAlignmentRight;
    case NSTextAlignmentJustified: return UITextFormattingViewControllerTextAlignmentJustified;
    default: return UITextFormattingViewControllerTextAlignmentNatural;
  }
}
- (instancetype)init {
  if ((self = [super init])) _textAlignments = _textLists = _highlights = [NSSet set];
  return self;
}
- (instancetype)initWithAttributes:(NSDictionary<NSString *, id> *)a {
  if ((self = [self init])) [self _apxAdd:a];
  return self;
}
- (instancetype)initWithString:(NSAttributedString *)string range:(NSRange)range {
  if (!(self = [self init])) return nil;
  range.location = MIN(range.location, string.length), range.length = MIN(range.length, string.length - range.location);
  if (range.length) [string enumerateAttributesInRange:range options:0 usingBlock:^(NSDictionary *a, NSRange r, BOOL *stop) { [self _apxAdd:a]; }];
  else if (string.length) [self _apxAdd:[string attributesAtIndex:range.location ? range.location - 1 : 0 effectiveRange:NULL]];  // what is typed there looks so
  return self;
}
- (void)_apxAdd:(NSDictionary<NSString *, id> *)a {
  UIFont *font = a[NSFontAttributeName];
  UIColor *color = a[NSForegroundColorAttributeName];
  NSParagraphStyle *p = a[NSParagraphStyleAttributeName];
  if (font && ![_fonts containsObject:font]) _fonts = [_fonts ?: @[] arrayByAddingObject:font];
  if (color && ![_textColors containsObject:color]) _textColors = [_textColors ?: @[] arrayByAddingObject:color];
  if ([a[NSUnderlineStyleAttributeName] integerValue]) _underlinePresent = YES;
  if ([a[NSStrikethroughStyleAttributeName] integerValue]) _strikethroughPresent = YES;
  _textAlignments = [_textAlignments setByAddingObject:name_of(p ? p.alignment : NSTextAlignmentNatural)];
  if (p.minimumLineHeight > 0) _lineHeight = p.minimumLineHeight;
}
- (id)copyWithZone:(NSZone *)zone {
  UITextFormattingViewControllerFormattingDescriptor *d = [[[self class] alloc] init];
  d.fonts = _fonts, d.textColors = _textColors, d.lineHeight = _lineHeight, d.underlinePresent = _underlinePresent, d.strikethroughPresent = _strikethroughPresent;
  d.textAlignments = _textAlignments, d.textLists = _textLists, d.highlights = _highlights, d.formattingStyleKey = _formattingStyleKey;
  return d;
}
@end

@implementation UITextFormattingViewControllerChangeValue
static Change *change(UITextFormattingViewControllerChangeType type, void (^fill)(Change *c)) {
  Change *c = [[Change alloc] _apxInitWithType:type];
  if (fill) fill(c);
  return c;
}
- (instancetype)_apxInitWithType:(UITextFormattingViewControllerChangeType)type __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _changeType = type, _textAlignment = NSTextAlignmentNatural;
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
static Change *number(UITextFormattingViewControllerChangeType type, double n) { return change(type, ^(Change *c) { c->_numberValue = @(n); }); }
static Change *colored(UIColor *color) { return change(UITextFormattingViewControllerTextColorChangeType, ^(Change *c) { c->_color = color; }); }
static Change *lettered(UIFont *font) { return change(UITextFormattingViewControllerFontChangeType, ^(Change *c) { c->_font = font; }); }
static Change *aligned(NSTextAlignment a) { return change(UITextFormattingViewControllerTextAlignmentChangeType, ^(Change *c) { c->_textAlignment = a; }); }
static Change *listed(NSString *list) { return change(UITextFormattingViewControllerTextListChangeType, ^(Change *c) { c->_textList = list; }); }
static Change *highlighted(NSString *h) { return change(UITextFormattingViewControllerHighlightChangeType, ^(Change *c) { c->_highlight = h; }); }
static Change *styled(NSString *key) { return change(UITextFormattingViewControllerFormattingStyleChangeType, ^(Change *c) { c->_formattingStyleKey = key; }); }
@end

@interface UITextFormattingViewController () <UIColorPickerViewControllerDelegate, UIFontPickerViewControllerDelegate>
@end
@implementation UITextFormattingViewController {
  UIStackView *_all;
  UITextFormattingViewControllerFormattingDescriptor *_now;  // as the app said it, with what the user has changed since
  BOOL _told;
}
- (instancetype)init { return [self initWithConfiguration:[[UITextFormattingViewControllerConfiguration alloc] init]]; }
- (instancetype)initWithConfiguration:(UITextFormattingViewControllerConfiguration *)configuration {
  if ((self = [super initWithNibName:nil bundle:nil])) {
    _configuration = [configuration copy];
    _now = [[UITextFormattingViewControllerFormattingDescriptor alloc] init];
    self.preferredContentSize = CGSizeMake(360, 300);
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _configuration = [[UITextFormattingViewControllerConfiguration alloc] init];
    _now = [[UITextFormattingViewControllerFormattingDescriptor alloc] init];
  }
  return self;
}
- (void)setFormattingDescriptor:(UITextFormattingViewControllerFormattingDescriptor *)descriptor {
  _formattingDescriptor = [descriptor copy];
  _now = [descriptor copy] ?: [[UITextFormattingViewControllerFormattingDescriptor alloc] init];
  [self _apxFill];
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  UILabel *title = [[UILabel alloc] init];
  title.text = apx_kit_string(@"Format");
  title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
  title.accessibilityTraits = UIAccessibilityTraitHeader;
  __weak UITextFormattingViewController *me = self;
  UIButton *close = [UIButton buttonWithType:UIButtonTypeClose primaryAction:[UIAction actionWithHandler:^(UIAction *a) { [me dismissViewControllerAnimated:YES completion:nil]; }]];
  UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[ title, close ]];
  head.distribution = UIStackViewDistributionEqualSpacing;
  head.alignment = UIStackViewAlignmentCenter;
  _all = [[UIStackView alloc] init];
  _all.axis = UILayoutConstraintAxisVertical;
  _all.spacing = 12;
  UIScrollView *scroll = [[UIScrollView alloc] init];
  UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
  for (UIView *v in @[ head, scroll ]) v.translatesAutoresizingMaskIntoConstraints = NO, [self.view addSubview:v];
  _all.translatesAutoresizingMaskIntoConstraints = NO;
  [scroll addSubview:_all];
  [NSLayoutConstraint activateConstraints:@[
    [head.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12], [head.heightAnchor constraintEqualToConstant:36],
    [head.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16], [head.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
    [scroll.topAnchor constraintEqualToAnchor:head.bottomAnchor constant:12], [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    [scroll.leadingAnchor constraintEqualToAnchor:head.leadingAnchor], [scroll.trailingAnchor constraintEqualToAnchor:head.trailingAnchor],
    [_all.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor], [_all.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
    [_all.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor], [_all.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
    [_all.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
  ]];
  [self _apxFill];
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  _told = NO;
}
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  id<UITextFormattingViewControllerDelegate> d = _delegate;
  if (_told || self.presentedViewController || (self.presentingViewController && !self.beingDismissed)) return;
  _told = YES;
  if ([d respondsToSelector:@selector(textFormattingDidFinish:)]) [d textFormattingDidFinish:self];
}
- (void)_apxSay:(Change *)c {
  [self _apxFill];
  [_delegate textFormattingViewController:self didChangeValue:c];
}

// ---- The controls ----

- (UIButton *)_apxButton:(NSString *)title label:(NSString *)label on:(BOOL)on attributes:(NSDictionary *)a does:(void (^)(void))action {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem primaryAction:[UIAction actionWithHandler:^(UIAction *x) { action(); }]];
  NSMutableDictionary *look = [@{ NSFontAttributeName : [UIFont systemFontOfSize:17], NSForegroundColorAttributeName : on ? UIColor.whiteColor : UIColor.labelColor } mutableCopy];
  [look addEntriesFromDictionary:a ?: @{}];
  [b setAttributedTitle:[[NSAttributedString alloc] initWithString:title attributes:look] forState:UIControlStateNormal];
  b.backgroundColor = on ? self.view.tintColor : UIColor.secondarySystemFillColor;
  b.layer.cornerRadius = 8;
  b.accessibilityLabel = label;
  if (on) b.accessibilityTraits |= UIAccessibilityTraitSelected;
  [b.heightAnchor constraintEqualToConstant:44].active = YES;
  return b;
}
static UIStackView *row(NSArray<UIView *> *views) {
  UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:views];
  s.spacing = 8;
  s.distribution = UIStackViewDistributionFillEqually;
  return s;
}
// A name with its value, and a button on each side of it.
- (UIView *)_apxStep:(NSString *)name value:(NSString *)value less:(void (^)(void))less more:(void (^)(void))more {
  UILabel *l = [[UILabel alloc] init];
  l.text = value.length ? [NSString stringWithFormat:@"%@: %@", name, value] : name;
  l.textAlignment = NSTextAlignmentCenter;
  l.adjustsFontSizeToFitWidth = YES;
  return row(@[ [self _apxButton:@"−" label:[name stringByAppendingString:@" −"] on:NO attributes:nil does:less], l,
                [self _apxButton:@"+" label:[name stringByAppendingString:@" +"] on:NO attributes:nil does:more] ]);
}
- (UIButton *)_apxToggle:(NSString *)letter label:(NSString *)label on:(BOOL)on attributes:(NSDictionary *)a set:(NSString *)set remove:(NSString *)remove then:(void (^)(BOOL on))then {
  __weak UITextFormattingViewController *me = self;
  return [self _apxButton:letter label:apx_kit_string(label) on:on attributes:a does:^{
    then(!on);
    [me _apxSay:change(on ? remove : set, nil)];
  }];
}
- (void)_apxTrait:(UIFontDescriptorSymbolicTraits)trait on:(BOOL)on {
  NSMutableArray *fonts = [NSMutableArray array];
  for (UIFont *f in _now.fonts ?: @[ [UIFont systemFontOfSize:17] ]) {
    UIFontDescriptorSymbolicTraits t = f.fontDescriptor.symbolicTraits;
    UIFontDescriptor *d = [f.fontDescriptor fontDescriptorWithSymbolicTraits:on ? t | trait : t & ~trait];
    [fonts addObject:d ? [UIFont fontWithDescriptor:d size:f.pointSize] : f];
  }
  _now.fonts = fonts;
}
- (void)_apxSize:(double (^)(double))size {
  NSMutableArray *fonts = [NSMutableArray array];
  for (UIFont *f in _now.fonts ?: @[ [UIFont systemFontOfSize:17] ]) [fonts addObject:[f fontWithSize:size(f.pointSize)]];
  _now.fonts = fonts;
}
- (UIView *)_apxControl:(NSString *)key {
  __weak UITextFormattingViewController *me = self;
  UITextFormattingViewControllerFormattingDescriptor *now = _now;
  UIFont *font = now.fonts.firstObject;
  if ([key isEqual:UITextFormattingViewControllerFontAttributesComponentKey]) {
    UIFontDescriptorSymbolicTraits t = font.fontDescriptor.symbolicTraits;
    return row(@[
      [self _apxToggle:@"B" label:@"Bold" on:(t & UIFontDescriptorTraitBold) != 0 attributes:@{ NSFontAttributeName : [UIFont boldSystemFontOfSize:17] }
                   set:UITextFormattingViewControllerSetBoldChangeType remove:UITextFormattingViewControllerRemoveBoldChangeType
                  then:^(BOOL on) { [me _apxTrait:UIFontDescriptorTraitBold on:on]; }],
      [self _apxToggle:@"I" label:@"Italic" on:(t & UIFontDescriptorTraitItalic) != 0 attributes:@{ NSFontAttributeName : [UIFont italicSystemFontOfSize:17] }
                   set:UITextFormattingViewControllerSetItalicChangeType remove:UITextFormattingViewControllerRemoveItalicChangeType
                  then:^(BOOL on) { [me _apxTrait:UIFontDescriptorTraitItalic on:on]; }],
      [self _apxToggle:@"U" label:@"Underline" on:now.underlinePresent attributes:@{ NSUnderlineStyleAttributeName : @(NSUnderlineStyleSingle) }
                   set:UITextFormattingViewControllerSetUnderlineChangeType remove:UITextFormattingViewControllerRemoveUnderlineChangeType
                  then:^(BOOL on) { now.underlinePresent = on; }],
      [self _apxToggle:@"S" label:@"Strikethrough" on:now.strikethroughPresent attributes:@{ NSStrikethroughStyleAttributeName : @(NSUnderlineStyleSingle) }
                   set:UITextFormattingViewControllerSetStrikethroughChangeType remove:UITextFormattingViewControllerRemoveStrikethroughChangeType
                  then:^(BOOL on) { now.strikethroughPresent = on; }],
    ]);
  }
  if ([key isEqual:UITextFormattingViewControllerFontPointSizeComponentKey]) {
    double size = font ? font.pointSize : 17;
    void (^to)(double) = ^(double s) {
      s = MAX(1, MIN(s, 999));
      [me _apxSize:^(double old) { return s; }];
      [me _apxSay:number(UITextFormattingViewControllerFontSizeChangeType, s)];
    };
    return [self _apxStep:apx_kit_string(@"Font Size") value:[NSString stringWithFormat:@"%g", size] less:^{ to(size - 1); } more:^{ to(size + 1); }];
  }
  if ([key isEqual:UITextFormattingViewControllerFontSizeComponentKey])
    return [self _apxStep:apx_kit_string(@"Font Size") value:nil
        less:^{ [me _apxSize:^(double s) { return MAX(1, s - 1); }], [me _apxSay:change(UITextFormattingViewControllerDecreaseFontSizeChangeType, nil)]; }
        more:^{ [me _apxSize:^(double s) { return s + 1; }], [me _apxSay:change(UITextFormattingViewControllerIncreaseFontSizeChangeType, nil)]; }];
  if ([key isEqual:UITextFormattingViewControllerLineHeightComponentKey]) {
    double h = now.lineHeight > 0 ? now.lineHeight : ceil((font ?: [UIFont systemFontOfSize:17]).lineHeight);
    void (^to)(double) = ^(double n) {
      now.lineHeight = MAX(1, n);
      [me _apxSay:number(UITextFormattingViewControllerLineHeightPointSizeChangeType, now.lineHeight)];
    };
    return [self _apxStep:apx_kit_string(@"Line Height") value:[NSString stringWithFormat:@"%g", h] less:^{ to(h - 1); } more:^{ to(h + 1); }];
  }
  if ([key isEqual:UITextFormattingViewControllerTextIndentationComponentKey])
    return [self _apxStep:apx_kit_string(@"Indentation") value:nil less:^{ [me _apxSay:change(UITextFormattingViewControllerDecreaseIndentationChangeType, nil)]; }
                     more:^{ [me _apxSay:change(UITextFormattingViewControllerIncreaseIndentationChangeType, nil)]; }];
  BOOL both = [key isEqual:UITextFormattingViewControllerTextAlignmentAndJustificationComponentKey];
  if (both || [key isEqual:UITextFormattingViewControllerTextAlignmentComponentKey]) {
    static const NSTextAlignment kinds[] = {NSTextAlignmentLeft, NSTextAlignmentCenter, NSTextAlignmentRight, NSTextAlignmentJustified};
    NSArray *pictures = @[ @"text.alignleft", @"text.aligncenter", @"text.alignright", @"text.justify" ];
    NSMutableArray *views = [NSMutableArray array];
    for (int i = 0; i < 3 + both; i++) {
      NSTextAlignment a = kinds[i];
      BOOL on = [now.textAlignments containsObject:name_of(a)];
      UIImage *image = [UIImage systemImageNamed:pictures[i]];
      UIButton *b = [self _apxButton:image ? @"" : name_of(a) label:name_of(a) on:on attributes:nil does:^{
        now.textAlignments = [NSSet setWithObject:name_of(a)];
        [me _apxSay:aligned(a)];
      }];
      if (image) [b setImage:image forState:UIControlStateNormal], b.tintColor = on ? UIColor.whiteColor : UIColor.labelColor;
      [views addObject:b];
    }
    return row(views);
  }
  if ([key isEqual:UITextFormattingViewControllerListStylesComponentKey]) {
    NSMutableArray *views = [NSMutableArray array];
    NSArray *all = @[ UITextFormattingViewControllerTextListDisc, UITextFormattingViewControllerTextListHyphen, UITextFormattingViewControllerTextListDecimal ], *signs = @[ @"•", @"–", @"1." ];
    for (NSUInteger i = 0; i < all.count; i++) {
      BOOL on = [now.textLists containsObject:all[i]];
      [views addObject:[self _apxButton:signs[i] label:all[i] on:on attributes:nil does:^{  // documented: nil is a list taken away
        now.textLists = on ? [NSSet set] : [NSSet setWithObject:all[i]];
        [me _apxSay:listed(on ? nil : all[i])];
      }]];
    }
    return row(views);
  }
  if ([key isEqual:UITextFormattingViewControllerHighlightComponentKey] || [key isEqual:UITextFormattingViewControllerHighlightPickerComponentKey]) {
    NSArray *all = @[ UITextFormattingViewControllerHighlightDefault, UITextFormattingViewControllerHighlightPurple, UITextFormattingViewControllerHighlightPink,
                      UITextFormattingViewControllerHighlightOrange, UITextFormattingViewControllerHighlightMint, UITextFormattingViewControllerHighlightBlue ];
    NSArray *colors = @[ UIColor.systemYellowColor, UIColor.systemPurpleColor, UIColor.systemPinkColor, UIColor.systemOrangeColor, UIColor.systemMintColor, UIColor.systemBlueColor ];
    NSMutableArray *views = [NSMutableArray array];
    for (NSUInteger i = 0; i < all.count; i++) {
      BOOL on = [now.highlights containsObject:all[i]];
      UIButton *b = [self _apxButton:on ? @"✓" : @"" label:all[i] on:on attributes:nil does:^{
        now.highlights = on ? [NSSet set] : [NSSet setWithObject:all[i]];
        [me _apxSay:highlighted(on ? nil : all[i])];
      }];
      b.backgroundColor = colors[i];
      [views addObject:b];
    }
    return row(views);
  }
  if ([key isEqual:UITextFormattingViewControllerTextColorComponentKey]) {
    NSString *name = apx_kit_string(@"Text Color");
    UIButton *b = [self _apxButton:name label:name on:NO attributes:nil does:^{ [me _apxPickColor]; }];
    UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(12, 10, 24, 24)];
    dot.backgroundColor = now.textColors.firstObject ?: UIColor.labelColor;
    dot.layer.cornerRadius = 12;
    dot.userInteractionEnabled = NO;
    [b addSubview:dot];
    return b;
  }
  if ([key isEqual:UITextFormattingViewControllerFormattingStylesComponentKey]) {
    NSMutableArray *views = [NSMutableArray array];
    for (UITextFormattingViewControllerFormattingStyle *s in _configuration.formattingStyles) {
      BOOL on = [now.formattingStyleKey isEqual:s.styleKey];
      NSMutableDictionary *a = [s.attributes mutableCopy];
      if (on) [a removeObjectForKey:NSForegroundColorAttributeName];
      [views addObject:[self _apxButton:s.title label:s.title on:on attributes:a does:^{
        now.formattingStyleKey = s.styleKey;
        [me _apxSay:styled(s.styleKey)];
      }]];
    }
    return views.count ? row(views) : nil;
  }
  if ([key isEqual:UITextFormattingViewControllerFontPickerComponentKey]) {
    NSString *name = font.familyName ?: apx_kit_string(@"Font");
    return [self _apxButton:name label:apx_kit_string(@"Font") on:NO attributes:font ? @{ NSFontAttributeName : [font fontWithSize:17] } : nil does:^{ [me _apxPickFont]; }];
  }
  return nil;
}
- (void)_apxFill {
  if (!_all) return;
  for (UIView *v in _all.arrangedSubviews) [v removeFromSuperview];
  for (UITextFormattingViewControllerComponentGroup *g in _configuration.groups)
    for (UITextFormattingViewControllerComponent *c in g.components) {
      UIView *v = [self _apxControl:c.componentKey];
      if (v) [_all addArrangedSubview:v];
    }
}
- (void)_apxPickFont {
  UIFontPickerViewController *picker = [[UIFontPickerViewController alloc] initWithConfiguration:_configuration.fontPickerConfiguration ?: [[UIFontPickerViewControllerConfiguration alloc] init]];
  picker.selectedFontDescriptor = _now.fonts.firstObject.fontDescriptor;
  picker.delegate = self;
  id<UITextFormattingViewControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(textFormattingViewController:shouldPresentFontPicker:)] && ![d textFormattingViewController:self shouldPresentFontPicker:picker]) return;
  [self presentViewController:picker animated:YES completion:nil];
}
- (void)fontPickerViewControllerDidPickFont:(UIFontPickerViewController *)picker {
  UIFont *was = _now.fonts.firstObject, *font = [UIFont fontWithDescriptor:picker.selectedFontDescriptor size:was.pointSize ?: 17];
  _now.fonts = @[ font ];
  [self _apxSay:lettered(font)];
}
- (void)_apxPickColor {
  UIColorPickerViewController *picker = [[UIColorPickerViewController alloc] init];
  picker.selectedColor = _now.textColors.firstObject ?: UIColor.labelColor;
  picker.delegate = self;
  id<UITextFormattingViewControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(textFormattingViewController:shouldPresentColorPicker:)] && ![d textFormattingViewController:self shouldPresentColorPicker:picker]) return;
  [self presentViewController:picker animated:YES completion:nil];
}
- (void)colorPickerViewController:(UIColorPickerViewController *)picker didSelectColor:(UIColor *)color continuously:(BOOL)continuously {
  if (continuously) return;
  _now.textColors = @[ color ];
  [self _apxSay:colored(color)];
}
@end
