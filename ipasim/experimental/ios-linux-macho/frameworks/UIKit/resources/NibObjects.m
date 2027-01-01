// What only nibs hold: connections, runtime attributes, size-class variants, and the parts of controls.
#import "NibDecoder_Private.h"
#import "apx.h"
#import <objc/runtime.h>

// ---- Connections ----
@implementation UIRuntimeConnection
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _label = [c decodeObjectForKey:@"UILabel"];
    _source = [c decodeObjectForKey:@"UISource"];
    _destination = [c decodeObjectForKey:@"UIDestination"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {}
- (void)connect {}
@end

@interface UIRuntimeOutletConnection : UIRuntimeConnection
@end
@implementation UIRuntimeOutletConnection
- (void)connect {
  if (_label) [_source setValue:_destination forKey:_label];
}
@end

@interface UIRuntimeOutletCollectionConnection : UIRuntimeConnection
@end
@implementation UIRuntimeOutletCollectionConnection {
  NSString *_kind;
  BOOL _adds;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _kind = [c decodeObjectForKey:@"runtimeCollectionClassName"];
    _adds = [c decodeBoolForKey:@"addsContentToExistingCollection"];
  }
  return self;
}
- (void)connect {
  if (!_label || !_source) return;
  NSArray *all = [_destination isKindOfClass:[NSArray class]] ? _destination : @[];
  // Gesture recognizers and the like join what the object already has; that may not be readable.
  if (_adds && [_source respondsToSelector:NSSelectorFromString(_label)]) {
    id old = [_source valueForKey:_label];
    if ([old isKindOfClass:[NSArray class]]) all = [old arrayByAddingObjectsFromArray:all];
  }
  id value = [_kind containsString:@"Mutable"] ? [all mutableCopy] : [all copy];
  if ([_kind hasSuffix:@"Set"])
    value = [_kind containsString:@"Mutable"] ? [NSMutableSet setWithArray:all] : [NSSet setWithArray:all];
  [_source setValue:value forKey:_label];
}
@end

@interface UIRuntimeEventConnection : UIRuntimeConnection
@end
@implementation UIRuntimeEventConnection {
  UIControlEvents _events;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) _events = (UIControlEvents)[c decodeInt64ForKey:@"UIEventMask"];
  return self;
}
- (void)connect {
  SEL action = _label ? NSSelectorFromString(_label) : NULL;
  if (!action || !_source) return;
  if ([_source isKindOfClass:[UIControl class]]) {
    [(UIControl *)_source addTarget:_destination action:action forControlEvents:_events];
  } else if ([_source isKindOfClass:[UIGestureRecognizer class]]) {
    [(UIGestureRecognizer *)_source addTarget:_destination action:action];
  } else if ([_source isKindOfClass:[UIBarButtonItem class]]) {
    ((UIBarButtonItem *)_source).target = _destination;
    ((UIBarButtonItem *)_source).action = action;
  } else {
    apx_gap([NSString stringWithFormat:@"nib: action %@ of a %@", _label, [_source class]].UTF8String);
  }
}
@end

// ---- Runtime attributes and accessibility ----
@implementation UINibKeyValuePair {
  id _object, _value;
  NSString *_path;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _object = [c decodeObjectForKey:@"UIObject"];
    _value = [c decodeObjectForKey:@"UIValue"];
    _path = [c decodeObjectForKey:@"UIKeyPath"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {}
- (void)apply {
  if (_path.length) [_object setValue:_value forKeyPath:_path];
}
@end

@implementation UIRuntimeAccessibilityConfiguration {
  NSObject *_object;
  NSString *_label, *_hint, *_value, *_identifier;
  NSNumber *_traits, *_element;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _object = [c decodeObjectForKey:@"UIAccessibileObject"];  // so spelt
    _label = [c decodeObjectForKey:@"UIAccessibilityLabel"];
    _hint = [c decodeObjectForKey:@"UIAccessibilityHint"];
    _value = [c decodeObjectForKey:@"UIAccessibilityValue"];
    _identifier = [c decodeObjectForKey:@"UIAccessibilityIdentifier"];
    _traits = [c decodeObjectForKey:@"UIAccessibilityTraits"];
    _element = [c decodeObjectForKey:@"UIIsAccessibilityElement"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {}
- (void)apply {
  if (_label) _object.accessibilityLabel = _label;
  if (_hint) _object.accessibilityHint = _hint;
  if (_value) _object.accessibilityValue = _value;
  if (_identifier && [_object respondsToSelector:@selector(setAccessibilityIdentifier:)])
    ((id<UIAccessibilityIdentification>)_object).accessibilityIdentifier = _identifier;
  if (_traits) _object.accessibilityTraits = _traits.unsignedLongLongValue;
  if (_element) _object.isAccessibilityElement = _element.boolValue;
}
@end

// ---- Size-class variants ----
@interface _UIAttributeTraitStorageRecord : NSObject <NSCoding> {
 @package
  UITraitCollection *_traits;  // nil: always
  id _value;
}
@end
@implementation _UIAttributeTraitStorageRecord
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _traits = [c decodeObjectForKey:@"UITraitCollection"];
    _value = [c decodeObjectForKey:@"UIValue"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {}
@end
@interface _UIRelationshipTraitStorageRecord : NSObject <NSCoding> {
 @package
  UITraitCollection *_traits;
  NSArray *_added, *_removed;
}
@end
@implementation _UIRelationshipTraitStorageRecord
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _traits = [c decodeObjectForKey:@"UITraitCollection"];
    id added = [c decodeObjectForKey:@"UIAddedObjects"], removed = [c decodeObjectForKey:@"UIRemovedObjects"];
    _added = [added isKindOfClass:[NSArray class]] ? added : [added allObjects];
    _removed = [removed isKindOfClass:[NSArray class]] ? removed : [removed allObjects];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {}
@end

static int particular(UITraitCollection *t) {
  return (t.horizontalSizeClass != 0) + (t.verticalSizeClass != 0) + (t.userInterfaceStyle != 0) +
         (t.userInterfaceIdiom != UIUserInterfaceIdiomUnspecified) + (t.displayScale > 0);
}
static BOOL applies(UITraitCollection *t, UITraitCollection *now) { return !t || [now containsTraitsInCollection:t]; }

@protocol ApxTraitStorage
- (void)applyTraits:(UITraitCollection *)traits;
@end
@interface _UIAttributeTraitStorage : NSObject <NSCoding, ApxTraitStorage>
@end
@implementation _UIAttributeTraitStorage {
  __weak id _object;  // the views keep it; this is kept by the top one
  NSString *_path;
  NSArray<_UIAttributeTraitStorageRecord *> *_records;
  id _plain;
  BOOL _changed;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _object = [c decodeObjectForKey:@"UIObject"];
    _path = [c decodeObjectForKey:@"UIKeyPath"];
    _records = [c decodeObjectForKey:@"UIRecords"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {}
- (void)applyTraits:(UITraitCollection *)now {
  id object = _object;
  if (!object || !_path) return;
  _UIAttributeTraitStorageRecord *best = nil;
  for (_UIAttributeTraitStorageRecord *r in _records)
    if (applies(r->_traits, now) && (!best || particular(r->_traits) > particular(best->_traits))) best = r;
  if (best) {
    if (!_changed) _plain = [object valueForKeyPath:_path];
    _changed = YES;
    [object setValue:best->_value forKeyPath:_path];
  } else if (_changed) {
    _changed = NO;
    [object setValue:_plain forKeyPath:_path];
  }
}
@end
@interface _UIRelationshipTraitStorage : NSObject <NSCoding, ApxTraitStorage>
@end
@implementation _UIRelationshipTraitStorage {
 @package
  __weak id _object;
  NSString *_path;
  NSArray<_UIRelationshipTraitStorageRecord *> *_records;
  NSArray *_candidates;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _object = [c decodeObjectForKey:@"UIObject"];
    _path = [c decodeObjectForKey:@"UIKeyPath"];
    _records = [[c decodeObjectForKey:@"UIRecords"] sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
      int x = particular(((_UIRelationshipTraitStorageRecord *)a)->_traits),
          y = particular(((_UIRelationshipTraitStorageRecord *)b)->_traits);
      return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
    }];
    id all = [c decodeObjectForKey:@"UIRelationshipCandidates"];
    _candidates = [all isKindOfClass:[NSArray class]]        ? all
                  : [all isKindOfClass:[NSOrderedSet class]] ? [all array]
                                                             : [all allObjects];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {}
- (void)applyTraits:(UITraitCollection *)now {
  UIView *view = _object;
  if (![view isKindOfClass:[UIView class]]) return;
  // From the general to the particular, each record adds and removes.
  NSMutableOrderedSet *in = [NSMutableOrderedSet orderedSetWithArray:_candidates ?: @[]];
  for (_UIRelationshipTraitStorageRecord *r in _records) {
    if (!applies(r->_traits, now)) continue;
    for (id o in r->_removed) [in removeObject:o];
    for (id o in r->_added) [in addObject:o];
  }
  if ([_path isEqualToString:@"traitStorageConstraints"]) {
    for (NSLayoutConstraint *k in _candidates) if (![in containsObject:k]) k.active = NO;
    for (NSLayoutConstraint *k in in) apx_nib_install(k, view);
  } else if ([_path isEqualToString:@"traitStorageSubviews"]) {
    for (UIView *v in _candidates) if (![in containsObject:v] && v.superview == view) [v removeFromSuperview];
    for (UIView *v in in) if (v.superview != view) [view addSubview:v];
  } else {
    apx_gap([NSString stringWithFormat:@"nib: size-class variants of %@", _path].UTF8String);
  }
}
@end

static char kTraitStorages;
@implementation _UITraitStorageList {
  NSArray<id<ApxTraitStorage>> *_storages;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _top = [c decodeObjectForKey:@"UITopLevelObject"];
    // Subviews first: a constraint needs its views in the tree.
    NSMutableArray *views = [NSMutableArray array], *rest = [NSMutableArray array];
    for (id s in [c decodeObjectForKey:@"UITraitStorages"]) {
      BOOL tree = [s isKindOfClass:[_UIRelationshipTraitStorage class]] &&
                  [((_UIRelationshipTraitStorage *)s)->_path hasSuffix:@"Subviews"];
      [tree ? views : rest addObject:s];
    }
    _storages = [views arrayByAddingObjectsFromArray:rest];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {}
- (void)applyTraits:(UITraitCollection *)traits {
  for (id<ApxTraitStorage> s in _storages) [s applyTraits:traits];
}
- (void)follow {
  UIView *top = [_top isKindOfClass:[UIView class]] ? _top : nil;
  _top = nil;
  [self applyTraits:top.traitCollection ?: [UIScreen mainScreen].traitCollection];
  if (!top) return;
  objc_setAssociatedObject(top, &kTraitStorages, self, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  [top registerForTraitChanges:@[ [UITraitHorizontalSizeClass class], [UITraitVerticalSizeClass class] ]
                   withHandler:^(id<UITraitEnvironment> view, UITraitCollection *before) {
                     _UITraitStorageList *list = objc_getAssociatedObject(view, &kTraitStorages);
                     [list applyTraits:view.traitCollection];
                   }];
}
@end

// ---- Constraints ----
void apx_nib_install(NSLayoutConstraint *k, UIView *view) {
  if (!k || k.active) return;
  // What a size class or an app's -initWithCoder: took out of the tree has no constraints to it.
  for (int i = 0; i < 2; i++) {
    id item = i ? k.secondItem : k.firstItem;
    if (!item && i) break;
    UIView *v = [item isKindOfClass:[UILayoutGuide class]] ? ((UILayoutGuide *)item).owningView : item;
    if (![v isKindOfClass:[UIView class]] || ![v isDescendantOfView:view]) return;
  }
  [k _apxInstallOn:view];
}
@interface NSIBPrototypingLayoutConstraint
    : NSLayoutConstraint  // what Interface Builder made up for a view without its own
@end
@implementation NSIBPrototypingLayoutConstraint
@end
@implementation NSLayoutConstraint (ApxNib)
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [self init])) return nil;
  Class guide = [UILayoutGuide class];
  id first = [c decodeObjectForKey:@"NSFirstItem"], second = [c decodeObjectForKey:@"NSSecondItem"];
#define ATTRIBUTE(key) [c decodeIntegerForKey:[c containsValueForKey:key "V2"] ? key "V2" : key]
  _first = first;
  _second = second;
  _guide1 = [first isKindOfClass:guide];
  _guide2 = [second isKindOfClass:guide];
  _attribute1 = ATTRIBUTE(@"NSFirstAttribute");
  _attribute2 = ATTRIBUTE(@"NSSecondAttribute");
  if (_attribute1 < 0 || _attribute1 > NSLayoutAttributeCenterYWithinMargins) _attribute1 = 0;
  if (_attribute2 < 0 || _attribute2 > NSLayoutAttributeCenterYWithinMargins) _attribute2 = 0;
  NSInteger relation = [c decodeIntegerForKey:@"NSRelation"];
  _relation = relation < 0 ? -1 : relation > 0;
  if (second && [c containsValueForKey:@"NSMultiplier"]) _multiplier = [c decodeDoubleForKey:@"NSMultiplier"];
  // Systems before margins used the keys without V2, where a constant also holds a margin of 8.
  _constant = [c decodeDoubleForKey:[c containsValueForKey:@"NSFirstAttributeV2"] ? @"NSConstantV2" : @"NSConstant"];
  if ([c containsValueForKey:@"NSPriority"]) _priority = [c decodeDoubleForKey:@"NSPriority"];
  if ([c decodeObjectForKey:@"NSSymbolicConstant"] && [c decodeDoubleForKey:@"NSConstant"] == 0) {
    // The standard distance: to the view around it, or between neighbours.
    BOOL inside = [first isKindOfClass:[UIView class]] && [second isKindOfClass:[UIView class]] &&
                  ([first isDescendantOfView:second] || [second isDescendantOfView:first]);
    _constant = inside ? 20 : 8;
  }
  if (!isfinite(_constant)) _constant = 0;
  if (!isfinite(_multiplier)) _multiplier = 1;
  self.identifier = [c decodeObjectForKey:@"NSLayoutIdentifier"];
  for (int i = 0; i < 2; i++) {  // of a distance between two anchors
    NSLayoutAnchor *minus = [c decodeObjectForKey:i ? @"ApxSecondMinus" : @"ApxFirstMinus"];
    if (![minus isKindOfClass:[NSLayoutAnchor class]] || minus->_minus) continue;
    if (i) _minus2 = minus;
    else _minus1 = minus;
  }
  self.shouldBeArchived = YES;  // as it was
  return _attribute1 ? self : nil;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:self.firstItem forKey:@"NSFirstItem"];
  if (self.secondItem) [c encodeObject:self.secondItem forKey:@"NSSecondItem"];
  [c encodeInteger:_attribute1 forKey:@"NSFirstAttribute"];
  [c encodeInteger:_attribute2 forKey:@"NSSecondAttribute"];
  [c encodeInteger:_relation forKey:@"NSRelation"];
  [c encodeDouble:_multiplier forKey:@"NSMultiplier"];
  [c encodeDouble:_constant forKey:@"NSConstant"];
  [c encodeDouble:_priority forKey:@"NSPriority"];
  if (self.identifier) [c encodeObject:self.identifier forKey:@"NSLayoutIdentifier"];
  if (_minus1) [c encodeObject:_minus1 forKey:@"ApxFirstMinus"];
  if (_minus2) [c encodeObject:_minus2 forKey:@"ApxSecondMinus"];
}
- (NSNumber *)encodedConstant { return @(_constant); }
- (void)setEncodedConstant:(NSNumber *)constant { self.constant = constant.doubleValue; }
@end

@implementation _UILayoutGuide
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [self init])) {
    self.identifier = [c decodeObjectForKey:@"_UILayoutGuideIdentifier"];
    _bottom = [self.identifier hasSuffix:@"Bottom"];
    // Where Interface Builder thought the bars would be.
    NSArray *unwanted = [c decodeObjectForKey:@"_UILayoutGuideConstraintsToRemove"];
    if (unwanted && [c isKindOfClass:[ApxNibDecoder class]]) {
      ApxNibDecoder *d = (ApxNibDecoder *)c;
      if (!d->_unwanted) d->_unwanted = [NSMutableSet set];
      [d->_unwanted addObjectsFromArray:unwanted];
    }
  }
  return self;
}
- (void)installIn:(UIView *)view {
  [view addLayoutGuide:self];
  UILayoutGuide *safe = view.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [self.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
    [self.widthAnchor constraintEqualToConstant:0],
    _bottom ? [self.bottomAnchor constraintEqualToAnchor:view.bottomAnchor]
            : [self.topAnchor constraintEqualToAnchor:view.topAnchor],
    _bottom ? [self.topAnchor constraintEqualToAnchor:safe.bottomAnchor]
            : [self.bottomAnchor constraintEqualToAnchor:safe.topAnchor],
  ]];
}
@end

// ---- Parts of controls: their classes read them with KVC ----
@interface UIButtonContent : NSObject <NSCoding>
@property(nonatomic, strong) NSString *title;
@property(nonatomic, strong) NSAttributedString *attributedTitle;
@property(nonatomic, strong) UIColor *titleColor, *shadowColor;
@property(nonatomic, strong) UIImage *image, *backgroundImage;
@property(nonatomic, strong) UIImageSymbolConfiguration *symbolConfiguration;
@end
@implementation UIButtonContent
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _title = [c decodeObjectForKey:@"UITitle"];
    _attributedTitle = [c decodeObjectForKey:@"UIAttributedTitle"];
    _titleColor = [c decodeObjectForKey:@"UITitleColor"];
    _shadowColor = [c decodeObjectForKey:@"UIShadowColor"];
    _image = [c decodeObjectForKey:@"UIImage"];
    _backgroundImage = [c decodeObjectForKey:@"UIBackgroundImage"];
    _symbolConfiguration = [c decodeObjectForKey:@"UIImageSymbolConfiguration"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  if (_title) [c encodeObject:_title forKey:@"UITitle"];
  if (_attributedTitle) [c encodeObject:_attributedTitle forKey:@"UIAttributedTitle"];
  if (_titleColor) [c encodeObject:_titleColor forKey:@"UITitleColor"];
  if (_shadowColor) [c encodeObject:_shadowColor forKey:@"UIShadowColor"];
  if (_image) [c encodeObject:_image forKey:@"UIImage"];
  if (_backgroundImage) [c encodeObject:_backgroundImage forKey:@"UIBackgroundImage"];
  if (_symbolConfiguration) [c encodeObject:_symbolConfiguration forKey:@"UIImageSymbolConfiguration"];
}
@end
@interface UISegment : NSObject <NSCoding> {  // a view in UIKit; here only what it says
  NSString *_apxNibTitle;
  UIImage *_apxNibImage;
  BOOL _apxNibDisabled;
  double _apxNibWidth;
}
@end
@implementation UISegment
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    id info = [c decodeObjectForKey:@"UISegmentInfo"];
    if ([info isKindOfClass:[NSString class]]) _apxNibTitle = info;
    if ([info isKindOfClass:[UIImage class]]) _apxNibImage = info;
    _apxNibDisabled = [c decodeBoolForKey:@"UISegmentDisabled"];
    _apxNibWidth = [c decodeDoubleForKey:@"UISegmentWidth"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  id info = _apxNibImage ?: _apxNibTitle;
  if (info) [c encodeObject:info forKey:@"UISegmentInfo"];
  [c encodeBool:_apxNibDisabled forKey:@"UISegmentDisabled"];
  [c encodeDouble:_apxNibWidth forKey:@"UISegmentWidth"];
}
@end

@implementation UIBackgroundConfiguration (ApxNib)
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [self init])) {
#define CUSTOM(key) [c decodeBoolForKey:@"hasCustomized-" key]
    if (CUSTOM("backgroundColor")) self.backgroundColor = [c decodeObjectForKey:@"backgroundColor"];
    if (CUSTOM("cornerRadius")) self.cornerRadius = [c decodeDoubleForKey:@"cornerRadius"];
    if (CUSTOM("strokeColor")) self.strokeColor = [c decodeObjectForKey:@"strokeColor"];
    if (CUSTOM("strokeWidth")) self.strokeWidth = [c decodeDoubleForKey:@"strokeWidth"];
    if (CUSTOM("strokeOutset")) self.strokeOutset = [c decodeDoubleForKey:@"strokeOutset"];
    if (CUSTOM("image")) self.image = [c decodeObjectForKey:@"image"];
  }
  return self;
}
@end
@interface UIButtonConfiguration (ApxLook)
+ (instancetype)_apxLookNamed:(NSString *)name;  // what an archive says; anything else is plain
@end
@implementation UIButtonConfiguration (ApxNib)
- (instancetype)initWithCoder:(NSCoder *)c {
  NSInteger style = [c decodeIntegerForKey:@"UIButtonConfigurationButtonStyle"];
  if (style)
    apx_gap([NSString stringWithFormat:@"nib: button configuration style %d, shown as plain", (int)style].UTF8String);
  self = [UIButtonConfiguration _apxLookNamed:[c decodeObjectForKey:@"apx.look"]];
  NSString *title = [c decodeObjectForKey:@"UIButtonConfigurationTitle"],
           *subtitle = [c decodeObjectForKey:@"UIButtonConfigurationSubtitle"];
  if ([title isKindOfClass:[NSAttributedString class]]) {
    NSAttributedString *a = (NSAttributedString *)title;
    if (a.length && [a attributesAtIndex:0 effectiveRange:NULL].count) self.attributedTitle = a;
    else if (a.length) self.title = a.string;
  } else if (title.length) {
    self.title = title;
  }
  if ([subtitle isKindOfClass:[NSAttributedString class]]) subtitle = ((NSAttributedString *)subtitle).string;
  if (subtitle.length) self.subtitle = subtitle;
  self.image = [c decodeObjectForKey:@"UIButtonConfigurationImage"];
  UIColor *front = [c decodeObjectForKey:@"UIButtonConfigurationBaseForegroundColor"],
          *back = [c decodeObjectForKey:@"UIButtonConfigurationBaseBackgroundColor"];
  if (front) self.baseForegroundColor = front;
  if (back) self.baseBackgroundColor = back;
  UIBackgroundConfiguration *background = [c decodeObjectForKey:@"UIButtonConfigurationBackground"];
  if (background.backgroundColor) self.background.backgroundColor = background.backgroundColor;
  if (background.cornerRadius > 0) self.background.cornerRadius = background.cornerRadius;
  if (background.strokeColor) self.background.strokeColor = background.strokeColor;
  if (background.strokeWidth > 0) self.background.strokeWidth = background.strokeWidth;
  if (background.image) self.background.image = background.image;
  UIImageSymbolConfiguration *symbol =
      [c decodeObjectForKey:@"UIButtonConfigurationPreferredSymbolConfigurationForImage"];
  if (symbol) self.preferredSymbolConfigurationForImage = symbol;
  self.cornerStyle = [c decodeIntegerForKey:@"UIButtonConfigurationCornerStyle"];
  self.buttonSize = [c decodeIntegerForKey:@"UIButtonConfigurationButtonSize"];
  if ([c containsValueForKey:@"UIButtonConfigurationImagePlacement"])
    self.imagePlacement = [c decodeIntegerForKey:@"UIButtonConfigurationImagePlacement"];
  self.imagePadding = [c decodeDoubleForKey:@"UIButtonConfigurationImagePadding"];
  self.titlePadding = [c decodeDoubleForKey:@"UIButtonConfigurationTitlePadding"];
  self.titleAlignment = [c decodeIntegerForKey:@"UIButtonConfigurationTitleAlignment"];
  self.showsActivityIndicator = [c decodeBoolForKey:@"UIButtonConfigurationShowsActivityIndicator"];
  if ([c containsValueForKey:@"UIButtonConfigurationContentInsets"]) {
    UIEdgeInsets i = [c decodeUIEdgeInsetsForKey:@"UIButtonConfigurationContentInsets"];
    self.contentInsets = NSDirectionalEdgeInsetsMake(i.top, i.left, i.bottom, i.right);
  }
  return self;
}
@end

// ---- Gesture recognizers ----
@interface UITapRecognizer : NSObject <NSCoding> {
 @package
  NSUInteger _taps, _touches;
}
@end
@implementation UITapRecognizer
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _taps = [c containsValueForKey:@"UITapRecognizer.numberOfTapsRequired"]
                ? [c decodeIntegerForKey:@"UITapRecognizer.numberOfTapsRequired"]
                : 1;
    _touches = [c containsValueForKey:@"UITapRecognizer.numberOfTouchesRequired"]
                   ? [c decodeIntegerForKey:@"UITapRecognizer.numberOfTouchesRequired"]
                   : 1;
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeInteger:_taps forKey:@"UITapRecognizer.numberOfTapsRequired"];
  [c encodeInteger:_touches forKey:@"UITapRecognizer.numberOfTouchesRequired"];
}
@end
void apx_nib_decode_gesture(UIGestureRecognizer *g, NSCoder *c) {
#define GESTURE(class, name) @"UI" class "GestureRecognizer." name
#define SET(property, class, how) \
  if ([c containsValueForKey:GESTURE(class, #property)]) x.property = [c decode##how##ForKey:GESTURE(class, #property)]
  {
    UIGestureRecognizer *x = g;
    if ([c decodeBoolForKey:GESTURE("", "disabled")]) g.enabled = NO;
    SET(cancelsTouchesInView, "", Bool);
    SET(delaysTouchesBegan, "", Bool);
    SET(delaysTouchesEnded, "", Bool);
  }
  if ([g isKindOfClass:[UITapGestureRecognizer class]]) {
    UITapGestureRecognizer *x = (UITapGestureRecognizer *)g;
    UITapRecognizer *imp = [c decodeObjectForKey:GESTURE("Tap", "_imp")];
    // A single tap is written as 0 by some versions, and left out by others.
    if (imp) x.numberOfTapsRequired = MAX(imp->_taps, 1), x.numberOfTouchesRequired = MAX(imp->_touches, 1);
  } else if ([g isKindOfClass:[UILongPressGestureRecognizer class]]) {
    UILongPressGestureRecognizer *x = (UILongPressGestureRecognizer *)g;
    SET(minimumPressDuration, "LongPress", Double);
    SET(allowableMovement, "LongPress", Double);
    SET(numberOfTapsRequired, "LongPress", Integer);
    SET(numberOfTouchesRequired, "LongPress", Integer);
  } else if ([g isKindOfClass:[UIScreenEdgePanGestureRecognizer class]]) {
    UIScreenEdgePanGestureRecognizer *x = (UIScreenEdgePanGestureRecognizer *)g;
    SET(edges, "ScreenEdgePan", Integer);
  } else if ([g isKindOfClass:[UIPanGestureRecognizer class]]) {
    UIPanGestureRecognizer *x = (UIPanGestureRecognizer *)g;
    SET(minimumNumberOfTouches, "Pan", Integer);
    if ([c containsValueForKey:GESTURE("Pan", "maximumNumberOfTouches")])
      x.maximumNumberOfTouches = (uint32_t)[c decodeInt64ForKey:GESTURE("Pan", "maximumNumberOfTouches")];  // -1: any
  } else if ([g isKindOfClass:[UISwipeGestureRecognizer class]]) {
    UISwipeGestureRecognizer *x = (UISwipeGestureRecognizer *)g;
    SET(direction, "Swipe", Integer);
    SET(numberOfTouchesRequired, "Swipe", Integer);
  }
}
