// What a nib says about views, controls, scroll views, text input, and lists.
#import "NibDecoder_Private.h"
#import "apx.h"
#import <objc/runtime.h>

static void priorities(UIView *v, NSCoder *c, NSString *key, BOOL hugging) {
  NSString *s = [c decodeObjectForKey:key];  // "{250, 750}"
  if (![s isKindOfClass:[NSString class]]) return;
  CGSize p = CGSizeFromString(s);
  for (int axis = 0; axis < 2; axis++) {
    double value = axis ? p.height : p.width;
    if (!(value > 0 && value <= 1000)) continue;
    if (hugging) [v setContentHuggingPriority:value forAxis:axis];
    else [v setContentCompressionResistancePriority:value forAxis:axis];
  }
}

void apx_nib_decode_view(UIView *v, NSCoder *c) {
#define HAS(key) [c containsValueForKey:key]
  if (HAS(@"UIBounds")) v.bounds = [c decodeCGRectForKey:@"UIBounds"];
  if (HAS(@"UICenter")) v.center = [c decodeCGPointForKey:@"UICenter"];
  if (HAS(@"UITransform")) v.transform = [c decodeCGAffineTransformForKey:@"UITransform"];
  if (HAS(@"UIFrame") && !HAS(@"UIBounds")) v.frame = [c decodeCGRectForKey:@"UIFrame"];
  if (HAS(@"UITag")) v.tag = [c decodeIntegerForKey:@"UITag"];
  if (HAS(@"UIAutoresizingMask")) v.autoresizingMask = [c decodeIntegerForKey:@"UIAutoresizingMask"];
  if (HAS(@"UIAutoresizeSubviews")) v.autoresizesSubviews = [c decodeBoolForKey:@"UIAutoresizeSubviews"];
  if (HAS(@"UIContentMode")) v.contentMode = [c decodeIntegerForKey:@"UIContentMode"];
  v.opaque = [c decodeBoolForKey:@"UIOpaque"];  // left out when it is not
  if (HAS(@"UIClearsContextBeforeDrawing"))
    v.clearsContextBeforeDrawing = [c decodeBoolForKey:@"UIClearsContextBeforeDrawing"];
  v.clipsToBounds = [c decodeBoolForKey:@"UIClipsToBounds"];
  if ([c decodeBoolForKey:@"UIHidden"]) v.hidden = YES;
  if (HAS(@"UIAlpha")) v.alpha = [c decodeDoubleForKey:@"UIAlpha"];
  v.userInteractionEnabled = ![c decodeBoolForKey:@"UIUserInteractionDisabled"];
  if ([c decodeBoolForKey:@"UIMultipleTouchEnabled"]) v.multipleTouchEnabled = YES;
  if ([c decodeBoolForKey:@"UIExclusiveTouch"]) v.exclusiveTouch = YES;
  UIColor *color = [c decodeObjectForKey:@"UIBackgroundColor"], *tint = [c decodeObjectForKey:@"UITintColor"];
  if (color) v.backgroundColor = color;
  if (tint) v.tintColor = tint;
  if (HAS(@"UIViewSemanticContentAttribute"))
    v.semanticContentAttribute = [c decodeIntegerForKey:@"UIViewSemanticContentAttribute"];
  if (HAS(@"UIViewLayoutMargins")) {
    UIEdgeInsets m = [c decodeUIEdgeInsetsForKey:@"UIViewLayoutMargins"];
    if ([c decodeBoolForKey:@"UIViewLayoutMarginsAreDirectional"])
      v.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(m.top, m.left, m.bottom, m.right);
    else v.layoutMargins = m;
  }
  if (HAS(@"UIViewInsetsLayoutMarginsFromSafeArea"))
    v.insetsLayoutMarginsFromSafeArea = [c decodeBoolForKey:@"UIViewInsetsLayoutMarginsFromSafeArea"];
  if ([c decodeBoolForKey:@"UIViewPreservesSuperviewMargins"]) v.preservesSuperviewLayoutMargins = YES;
  NSString *name = [c decodeObjectForKey:@"UIRestorationIdentifier"];
  if (name) v.restorationIdentifier = name;
  priorities(v, c, @"UIViewContentHuggingPriority", YES);
  priorities(v, c, @"UIViewContentCompressionResistancePriority", NO);
  if ([c decodeBoolForKey:@"UIViewDoesNotTranslateAutoresizingMaskIntoConstraints"])
    v.translatesAutoresizingMaskIntoConstraints = NO;
  for (id sub in [c decodeObjectForKey:@"UISubviews"]) {
    if ([sub isKindOfClass:[UIView class]]) [v addSubview:sub];
    else if ([sub isKindOfClass:[_UILayoutGuide class]]) [sub installIn:v];
  }
  for (UILayoutGuide *g in [c decodeObjectForKey:@"UIViewLayoutGuides"])
    if ([g isKindOfClass:[UILayoutGuide class]] && !g.owningView) [v addLayoutGuide:g];
  for (id g in [c decodeObjectForKey:@"UIGestureRecognizers"])
    if ([g isKindOfClass:[UIGestureRecognizer class]]) [v addGestureRecognizer:g];
  NSArray *constraints = [c decodeObjectForKey:@"UIViewAutolayoutConstraints"];
  NSSet *unwanted = [c isKindOfClass:[ApxNibDecoder class]] ? ((ApxNibDecoder *)c)->_unwanted : nil;
  for (NSLayoutConstraint *k in constraints)
    if ([k isKindOfClass:[NSLayoutConstraint class]] && ![unwanted containsObject:k]) apx_nib_install(k, v);
}

@implementation UIControl (ApxNib)
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) apx_nib_decode_control(self, c);
  return self;
}
@end
void apx_nib_decode_control(UIControl *v, NSCoder *c) {
  if ([c decodeBoolForKey:@"UIDisabled"]) v.enabled = NO;
  if ([c decodeBoolForKey:@"UISelected"]) v.selected = YES;
  if ([c decodeBoolForKey:@"UIHighlighted"]) v.highlighted = YES;
  if (HAS(@"UIContentHorizontalAlignment"))
    v.contentHorizontalAlignment = [c decodeIntegerForKey:@"UIContentHorizontalAlignment"];
  if (HAS(@"UIContentVerticalAlignment"))
    v.contentVerticalAlignment = [c decodeIntegerForKey:@"UIContentVerticalAlignment"];
}

void apx_nib_decode_scroll_view(UIScrollView *v, NSCoder *c) {
#define FLAG(property, key) if (HAS(key)) v.property = [c decodeBoolForKey:key]
#define NUMBER(property, key) if (HAS(key)) v.property = [c decodeIntegerForKey:key]
#define REAL(property, key) if (HAS(key)) v.property = [c decodeDoubleForKey:key]
  FLAG(bounces, @"UIBounceEnabled");
  FLAG(alwaysBounceVertical, @"UIAlwaysBounceVertical");
  FLAG(alwaysBounceHorizontal, @"UIAlwaysBounceHorizontal");
  FLAG(bouncesZoom, @"UIBouncesZoom");
  FLAG(pagingEnabled, @"UIPagingEnabled");
  FLAG(directionalLockEnabled, @"UIDirectionalLockEnabled");
  FLAG(showsHorizontalScrollIndicator, @"UIShowsHorizontalScrollIndicator");
  FLAG(showsVerticalScrollIndicator, @"UIShowsVerticalScrollIndicator");
  FLAG(delaysContentTouches, @"UIDelaysContentTouches");
  FLAG(canCancelContentTouches, @"UICanCancelContentTouches");
  FLAG(scrollsToTop, @"UIScrollsToTop");
  if ([c decodeBoolForKey:@"UIScrollDisabled"]) v.scrollEnabled = NO;
  NUMBER(indicatorStyle, @"UIIndicatorStyle");
  NUMBER(keyboardDismissMode, @"UIKeyboardDismissMode");
  NUMBER(contentInsetAdjustmentBehavior, @"UIScrollViewContentInsetAdjustmentBehavior");
  REAL(minimumZoomScale, @"UIMinimumZoomScale");
  REAL(maximumZoomScale, @"UIMaximumZoomScale");
  if (HAS(@"UIContentInset")) v.contentInset = [c decodeUIEdgeInsetsForKey:@"UIContentInset"];
  if (HAS(@"UIScrollIndicatorInsets"))
    v.scrollIndicatorInsets = [c decodeUIEdgeInsetsForKey:@"UIScrollIndicatorInsets"];
  if (HAS(@"UIContentSize")) v.contentSize = [c decodeCGSizeForKey:@"UIContentSize"];
}

void apx_nib_decode_text_traits(NSObject<UITextInputTraits> *v, NSCoder *c) {
  NUMBER(autocapitalizationType, @"UIAutocapitalizationType");
  NUMBER(autocorrectionType, @"UIAutocorrectionType");
  NUMBER(spellCheckingType, @"UISpellCheckingType");
  NUMBER(smartQuotesType, @"UITextSmartQuotesType");
  NUMBER(smartDashesType, @"UITextSmartDashesType");
  NUMBER(smartInsertDeleteType, @"UITextSmartInsertDeleteType");
  NUMBER(keyboardType, @"UIKeyboardType");
  NUMBER(keyboardAppearance, @"UIKeyboardAppearance");
  NUMBER(returnKeyType, @"UIReturnKeyType");
  FLAG(enablesReturnKeyAutomatically, @"UIEnablesReturnKeyAutomatically");
  if ([c decodeBoolForKey:@"UISecureTextEntry"]) v.secureTextEntry = YES;
  NSString *kind = [c decodeObjectForKey:@"UITextContentType"];
  if (kind) v.textContentType = kind;
}

// ---- Lists: prototype cells, and the rows of a static table ----
static void each_object(NSCoder *c, void (^block)(NSString *key, id object)) {
  if ([c isKindOfClass:[ApxNibDecoder class]]) [(ApxNibDecoder *)c eachObject:block];
}
// No nib at hand had prototype cells, so they are found by what they are: names to nibs, and names to dictionaries.
void apx_nib_decode_prototypes(UIView *list, NSCoder *c) {
  NSMutableDictionary<NSString *, UINib *> *nibs = [NSMutableDictionary dictionary];
  NSMutableDictionary<NSString *, NSDictionary *> *objects = [NSMutableDictionary dictionary];
  each_object(c, ^(NSString *key, id value) {
    if (![value isKindOfClass:[NSDictionary class]]) return;
    for (NSString *name in value) {
      if ([name containsString:@"/"]) continue;  // a header or footer of a collection view, which reads those itself
      id o = value[name];
      if ([o isKindOfClass:[UINib class]]) nibs[name] = o;
      else if ([o isKindOfClass:[NSDictionary class]]) objects[name] = o;
    }
  });
  for (NSString *name in nibs) {
    [nibs[name] _apxKeepObjects:objects[name]];
    if ([list isKindOfClass:[UITableView class]])
      [(UITableView *)list registerNib:nibs[name] forCellReuseIdentifier:name];
    else if ([list isKindOfClass:[UICollectionView class]])
      [(UICollectionView *)list registerNib:nibs[name] forCellWithReuseIdentifier:name];
  }
}

@interface UITableViewRow : NSObject <NSCoding> {
 @package
  UITableViewCell *_cell;
  double _height;
}
@end
@implementation UITableViewRow
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    each_object(c, ^(NSString *key, id value) {
      if ([value isKindOfClass:[UITableViewCell class]]) _cell = value;
    });
    _height = UITableViewAutomaticDimension;
    for (NSString *key in @[ @"UIRowHeight", @"UITableViewRowHeight", @"UIHeight" ])
      if (HAS(key)) _height = [c decodeDoubleForKey:key];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {}
@end
@interface UITableViewSection : NSObject <NSCoding> {
 @package
  NSArray<UITableViewRow *> *_rows;
  NSString *_header, *_footer;
  UIView *_headerView, *_footerView;
}
@end
@implementation UITableViewSection
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    each_object(c, ^(NSString *key, id value) {
      BOOL header = [key containsString:@"eader"], footer = [key containsString:@"ooter"];
      if ([value isKindOfClass:[NSArray class]]) _rows = value;
      else if ([value isKindOfClass:[NSString class]] && header) _header = value;
      else if ([value isKindOfClass:[NSString class]] && footer) _footer = value;
      else if ([value isKindOfClass:[UIView class]] && header) _headerView = value;
      else if ([value isKindOfClass:[UIView class]] && footer) _footerView = value;
    });
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {}
@end
// UIKit's private class of this name; the protocol has it too.
@interface UITableViewDataSource : NSObject <NSCoding, ApxStaticTable> {
  NSArray<UITableViewSection *> *_sections;
}
@end
@implementation UITableViewDataSource
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    each_object(c, ^(NSString *key, id value) {
      if ([value isKindOfClass:[NSArray class]] && [[value firstObject] isKindOfClass:[UITableViewSection class]])
        _sections = value;
    });
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {}
- (UITableViewSection *)section:(NSInteger)i { return i >= 0 && i < (NSInteger)_sections.count ? _sections[i] : nil; }
- (UITableViewRow *)row:(NSIndexPath *)path {
  NSArray *rows = [self section:path.section]->_rows;
  return path.row >= 0 && path.row < (NSInteger)rows.count ? rows[path.row] : nil;
}
- (NSInteger)sections { return _sections.count; }
- (NSInteger)rowsInSection:(NSInteger)i {
  UITableViewSection *s = [self section:i];
  return s ? s->_rows.count : 0;
}
- (UITableViewCell *)cellAt:(NSIndexPath *)path {
  UITableViewRow *r = [self row:path];
  return r ? r->_cell : nil;
}
- (double)heightAt:(NSIndexPath *)path {
  UITableViewRow *r = [self row:path];
  return r ? r->_height : UITableViewAutomaticDimension;
}
- (NSString *)titleOfSection:(NSInteger)i footer:(BOOL)footer {
  UITableViewSection *s = [self section:i];
  return s ? footer ? s->_footer : s->_header : nil;
}
@end
