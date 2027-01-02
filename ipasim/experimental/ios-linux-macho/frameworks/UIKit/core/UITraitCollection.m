#import "UIKitCore_Private.h"
#import "UITraits_Private.h"
#include <pthread.h>
#include <stddef.h>
#include <string.h>

#define CATEGORY(name, value) UIContentSizeCategory const UIContentSizeCategory##name = @"UICTContentSizeCategory" value
CATEGORY(ExtraSmall, "XS");
CATEGORY(Small, "S");
CATEGORY(Medium, "M");
CATEGORY(Large, "L");
CATEGORY(ExtraLarge, "XL");
CATEGORY(ExtraExtraLarge, "XXL");
CATEGORY(ExtraExtraExtraLarge, "XXXL");
CATEGORY(AccessibilityMedium, "AccessibilityM");
CATEGORY(AccessibilityLarge, "AccessibilityL");
CATEGORY(AccessibilityExtraLarge, "AccessibilityXL");
CATEGORY(AccessibilityExtraExtraLarge, "AccessibilityXXL");
CATEGORY(AccessibilityExtraExtraExtraLarge, "AccessibilityXXXL");
UIContentSizeCategory const UIContentSizeCategoryUnspecified = @"_UICTContentSizeCategoryUnspecified";
NSNotificationName const UIContentSizeCategoryDidChangeNotification = @"UIContentSizeCategoryDidChangeNotification";
NSString *const UIContentSizeCategoryNewValueKey = @"UIContentSizeCategoryNewValueKey";

static NSInteger rank(NSString *category) {
  static NSArray *all;
  if (!all) {
    all = @[
      UIContentSizeCategoryExtraSmall, UIContentSizeCategorySmall, UIContentSizeCategoryMedium,
      UIContentSizeCategoryLarge, UIContentSizeCategoryExtraLarge, UIContentSizeCategoryExtraExtraLarge,
      UIContentSizeCategoryExtraExtraExtraLarge, UIContentSizeCategoryAccessibilityMedium,
      UIContentSizeCategoryAccessibilityLarge, UIContentSizeCategoryAccessibilityExtraLarge,
      UIContentSizeCategoryAccessibilityExtraExtraLarge, UIContentSizeCategoryAccessibilityExtraExtraExtraLarge
    ];
  }
  NSUInteger i = category ? [all indexOfObject:category] : NSNotFound;
  return i == NSNotFound ? -1 : (NSInteger)i;
}
BOOL UIContentSizeCategoryIsAccessibilityCategory(UIContentSizeCategory category) { return rank(category) >= 7; }
NSComparisonResult UIContentSizeCategoryCompareToCategory(UIContentSizeCategory a, UIContentSizeCategory b) {
  NSInteger x = rank(a), y = rank(b);
  if (x < 0 || y < 0) {
    [NSException raise:NSInvalidArgumentException format:@"Cannot compare the content size categories %@ and %@", a, b];
  }
  return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
}

typedef struct {
  NSInteger idiom, style, direction, gamut, contrast, level, legibility, active, horizontal, vertical, force;
  CGFloat scale;
} Values;
static const Values kUnspecified = {-1, 0, -1, -1, -1, -1, -1, -1, 0, 0, 0, 0};

// Mutable while a trait block runs; never after it was handed out.
@interface UITraitCollection () <UIMutableTraits> {
 @package
  Values _v;
  NSString *_category;
  NSDictionary<NSString *, id> *_more;  // by identifier: what an app defines, and NSNull where it has set nil
}
@end

// ---- Traits by name ----
// UNDOCUMENTED: the identifiers of the system's own, here the names of their classes; and which decide what image is found, here all that the
// variants of an asset catalog can be for.
enum { COLOR = 1, IMAGE = 2 };
static const struct {
  const char *name;
  size_t at;
  int affects;
} kSystem[] = {
#define SYSTEM(name, field, affects) {"UITrait" name, offsetof(Values, field), affects}
    SYSTEM("UserInterfaceIdiom", idiom, IMAGE),
    SYSTEM("UserInterfaceStyle", style, COLOR | IMAGE),
    SYSTEM("LayoutDirection", direction, IMAGE),
    SYSTEM("DisplayGamut", gamut, COLOR | IMAGE),
    SYSTEM("AccessibilityContrast", contrast, COLOR | IMAGE),
    SYSTEM("UserInterfaceLevel", level, COLOR),
    SYSTEM("LegibilityWeight", legibility, 0),
    SYSTEM("ActiveAppearance", active, COLOR),
    SYSTEM("HorizontalSizeClass", horizontal, IMAGE),
    SYSTEM("VerticalSizeClass", vertical, IMAGE),
    SYSTEM("ForceTouchCapability", force, 0),
};
static NSString *const kScale = @"UITraitDisplayScale", *const kCategory = @"UITraitPreferredContentSizeCategory",
                       *const kLanguage = @"UITraitTypesettingLanguage";
enum { SYSTEM_COUNT = sizeof kSystem / sizeof *kSystem };
static int systemTrait(NSString *identifier) {
  static NSDictionary<NSString *, NSNumber *> *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (int i = 0; i < SYSTEM_COUNT; i++) d[@(kSystem[i].name)] = @(i);
    all = d;
  });
  NSNumber *n = all[identifier];
  return n ? n.intValue : -1;
}
int ApxTraitBitForIdentifier(NSString *identifier) {
  int i = systemTrait(identifier);
  if (i >= 0) return i;
  if ([identifier isEqualToString:kScale]) return SYSTEM_COUNT;
  if ([identifier isEqualToString:kCategory]) return SYSTEM_COUNT + 1;
  if ([identifier isEqualToString:kLanguage]) return SYSTEM_COUNT + 2;
  return -1;
}
NSString *ApxTraitIdentifierForBit(int bit) {
  if (bit >= 0 && bit < SYSTEM_COUNT) return @(kSystem[bit].name);
  if (bit == SYSTEM_COUNT) return kScale;
  if (bit == SYSTEM_COUNT + 1) return kCategory;
  if (bit == SYSTEM_COUNT + 2) return kLanguage;
  return nil;
}
static NSInteger *slot(Values *v, int i) { return (NSInteger *)((char *)v + kSystem[i].at); }

// What an app's own are: seen when one is named, so that changes can be told as classes, a value that is set to what it would be anyway is no
// change, and those that change colors are known.
static NSMutableDictionary<NSString *, Class> *gClasses;
static NSMutableDictionary<NSString *, id> *gDefaults;
static NSSet<NSString *> *gColors;
static pthread_mutex_t gSeen = PTHREAD_MUTEX_INITIALIZER;
void ApxTraitDefine(NSString *identifier, id value, BOOL affectsColor) {
  pthread_mutex_lock(&gSeen);
  if (!gDefaults) gDefaults = [NSMutableDictionary dictionary];
  gDefaults[identifier] = value ?: [NSNull null];
  if (affectsColor && ![gColors containsObject:identifier]) gColors = [(gColors ?: [NSSet set]) setByAddingObject:identifier];
  pthread_mutex_unlock(&gSeen);
}
static id defaultOf(NSString *identifier) {
  pthread_mutex_lock(&gSeen);
  id v = gDefaults[identifier];
  pthread_mutex_unlock(&gSeen);
  return v;
}
NSString *ApxTraitIdentifier(UITrait trait) {
  Class c = trait;
  NSString *name = NSStringFromClass(c);
  if ([name hasPrefix:@"UITrait"] && [NSBundle bundleForClass:c] == [NSBundle bundleForClass:[UIView class]]) return name;
  NSString *identifier = [c respondsToSelector:@selector(identifier)] ? [trait identifier] : name;
  pthread_mutex_lock(&gSeen);
  BOOL known = gClasses[identifier] != nil;
  if (!known) {
    if (!gClasses) gClasses = [NSMutableDictionary dictionary];
    gClasses[identifier] = c;
  }
  pthread_mutex_unlock(&gSeen);
  if (known) return identifier;
  id value = [c conformsToProtocol:@protocol(UINSIntegerTraitDefinition)]  ? @([(UINSIntegerTrait)c defaultValue])
             : [c conformsToProtocol:@protocol(UICGFloatTraitDefinition)] ? @([(UICGFloatTrait)c defaultValue])
             : [c conformsToProtocol:@protocol(UIObjectTraitDefinition)]  ? [(UIObjectTrait)c defaultValue]
                                                                         : nil;
  ApxTraitDefine(identifier, value, [c respondsToSelector:@selector(affectsColorAppearance)] && [trait affectsColorAppearance]);
  return identifier;
}
NSArray<NSString *> *ApxTraitIdentifiers(NSArray<UITrait> *traits) {
  NSMutableArray *all = [NSMutableArray array];
  for (UITrait t in traits) [all addObject:ApxTraitIdentifier(t)];
  return all;
}
static NSArray<UITrait> *systemTraits(int affects) {
  NSMutableArray *all = [NSMutableArray array];
  for (int i = 0; i < SYSTEM_COUNT; i++)
    if (kSystem[i].affects & affects) [all addObject:NSClassFromString(@(kSystem[i].name))];
  if (affects & IMAGE) [all addObject:[UITraitDisplayScale class]];
  return all;
}

// Every thread has a current one of its own.
static void releaseTraits(void *t) { (void)(__bridge_transfer id)t; }
static pthread_key_t currentKey(void) {
  static pthread_key_t key;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ pthread_key_create(&key, releaseTraits); });
  return key;
}
UITraitCollection *ApxSwapTraits(UITraitCollection *t) {
  UITraitCollection *before = (__bridge_transfer id)pthread_getspecific(currentKey());
  pthread_setspecific(currentKey(), (__bridge_retained void *)t);
  return before;
}

@interface NSObject (ApxShownTrait)
+ (NSInteger)_apxShown;
@end
@implementation UITraitCollection
#define TRAIT(type, name, Name, field, argument, bit)                      \
  -(type)name {                                                            \
    ApxTraitDidReadBit(self, bit);                                         \
    return (type)_v.field;                                                 \
  }                                                                        \
  -(void)set##Name : (type)value {                                         \
    _v.field = value;                                                      \
    [self _apxChanged];                                                    \
  }                                                                        \
  +(UITraitCollection *)traitCollectionWith##argument : (type)value {      \
    UITraitCollection *t = [UITraitCollection new];                        \
    t->_v.field = value;                                                   \
    return t;                                                              \
  }
TRAIT(UIUserInterfaceIdiom, userInterfaceIdiom, UserInterfaceIdiom, idiom, UserInterfaceIdiom, 0)
TRAIT(UIUserInterfaceStyle, userInterfaceStyle, UserInterfaceStyle, style, UserInterfaceStyle, 1)
TRAIT(UITraitEnvironmentLayoutDirection, layoutDirection, LayoutDirection, direction, LayoutDirection, 2)
TRAIT(CGFloat, displayScale, DisplayScale, scale, DisplayScale, 11)
TRAIT(UIUserInterfaceSizeClass, horizontalSizeClass, HorizontalSizeClass, horizontal, HorizontalSizeClass, 8)
TRAIT(UIUserInterfaceSizeClass, verticalSizeClass, VerticalSizeClass, vertical, VerticalSizeClass, 9)
TRAIT(UIForceTouchCapability, forceTouchCapability, ForceTouchCapability, force, ForceTouchCapability, 10)
TRAIT(UIDisplayGamut, displayGamut, DisplayGamut, gamut, DisplayGamut, 3)
TRAIT(UIAccessibilityContrast, accessibilityContrast, AccessibilityContrast, contrast, AccessibilityContrast, 4)
TRAIT(UIUserInterfaceLevel, userInterfaceLevel, UserInterfaceLevel, level, UserInterfaceLevel, 5)
TRAIT(UILegibilityWeight, legibilityWeight, LegibilityWeight, legibility, LegibilityWeight, 6)
TRAIT(UIUserInterfaceActiveAppearance, activeAppearance, ActiveAppearance, active, ActiveAppearance, 7)
// Those that few apps ask for are among the app's own.
#define MORE(type, name, Name, Trait)                                                                   \
  -(type)name { return (type)[self valueForNSIntegerTrait:UITrait##Trait.class]; }                      \
  -(void)set##Name : (type)value { [self setNSIntegerValue:value forTrait:UITrait##Trait.class]; }
#define WITH(type, Name, name)                                                                          \
  +(UITraitCollection *)traitCollectionWith##Name : (type)value {                                       \
    return [self traitCollectionWithTraits:^(id<UIMutableTraits> t) { t.name = value; }];               \
  }
MORE(UIListEnvironment, listEnvironment, ListEnvironment, ListEnvironment)
WITH(UIListEnvironment, ListEnvironment, listEnvironment)
MORE(UIImageDynamicRange, imageDynamicRange, ImageDynamicRange, ImageDynamicRange)
WITH(UIImageDynamicRange, ImageDynamicRange, imageDynamicRange)
MORE(UISceneCaptureState, sceneCaptureState, SceneCaptureState, SceneCaptureState)
WITH(UISceneCaptureState, SceneCaptureState, sceneCaptureState)
MORE(UIHDRHeadroomUsageLimit, hdrHeadroomUsageLimit, HdrHeadroomUsageLimit, HDRHeadroomUsageLimit)
WITH(UIHDRHeadroomUsageLimit, HDRHeadroomUsageLimit, hdrHeadroomUsageLimit)
MORE(UINSToolbarItemPresentationSize, toolbarItemPresentationSize, ToolbarItemPresentationSize, ToolbarItemPresentationSize)
WITH(UINSToolbarItemPresentationSize, ToolbarItemPresentationSize, toolbarItemPresentationSize)
MORE(UISplitViewControllerLayoutEnvironment, splitViewControllerLayoutEnvironment, SplitViewControllerLayoutEnvironment, SplitViewControllerLayoutEnvironment)
MORE(UITabAccessoryEnvironment, tabAccessoryEnvironment, TabAccessoryEnvironment, TabAccessoryEnvironment)
WITH(UITabAccessoryEnvironment, TabAccessoryEnvironment, tabAccessoryEnvironment)
MORE(BOOL, resolvesNaturalAlignmentWithBaseWritingDirection, ResolvesNaturalAlignmentWithBaseWritingDirection, ResolvesNaturalAlignmentWithBaseWritingDirection)
WITH(BOOL, ResolvesNaturalAlignmentWithBaseWritingDirection, resolvesNaturalAlignmentWithBaseWritingDirection)
MORE(BOOL, systemPrefersReducedResourceUsage, SystemPrefersReducedResourceUsage, SystemPrefersReducedResourceUsage)
WITH(BOOL, SystemPrefersReducedResourceUsage, systemPrefersReducedResourceUsage)
- (UIVerticalBarEdge)verticalBarEdge { return UIVerticalBarEdgeUnspecified; }
+ (NSArray<UITrait> *)systemTraitsAffectingVerticalBarEdge { return @[ UITraitHorizontalSizeClass.class, UITraitVerticalSizeClass.class ]; }
- (UIContentSizeCategory)preferredContentSizeCategory {
  ApxTraitDidReadBit(self, 12);
  return _category ?: UIContentSizeCategoryUnspecified;
}
- (void)setPreferredContentSizeCategory:(UIContentSizeCategory)category {
  _category = [category isEqualToString:UIContentSizeCategoryUnspecified] ? nil : [category copy];
  [self _apxChanged];
}
+ (UITraitCollection *)traitCollectionWithPreferredContentSizeCategory:(UIContentSizeCategory)category {
  UITraitCollection *t = [UITraitCollection new];
  t.preferredContentSizeCategory = category;
  return t;
}
- (instancetype)init {
  if ((self = [super init])) _v = kUnspecified;
  return self;
}
+ (BOOL)supportsSecureCoding {
  return YES;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self init])) {
    _v.style = [coder decodeIntegerForKey:@"style"];
    _v.horizontal = [coder decodeIntegerForKey:@"horizontal"];
    _v.vertical = [coder decodeIntegerForKey:@"vertical"];
    _v.scale = [coder decodeDoubleForKey:@"scale"];
    _category = [[coder decodeObjectOfClass:[NSString class] forKey:@"category"] copy];
    _more = [[coder decodeObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSString class], [NSNumber class], nil]
                                   forKey:@"more"] copy];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeInteger:_v.style forKey:@"style"];
  [coder encodeInteger:_v.horizontal forKey:@"horizontal"];
  [coder encodeInteger:_v.vertical forKey:@"vertical"];
  [coder encodeDouble:_v.scale forKey:@"scale"];
  [coder encodeObject:_category forKey:@"category"];
  NSMutableDictionary *more = [NSMutableDictionary dictionary];  // numbers and strings: other objects are not read back unasked
  for (NSString *n in _more)
    if ([_more[n] isKindOfClass:[NSNumber class]] || [_more[n] isKindOfClass:[NSString class]]) more[n] = _more[n];
  if (more.count) [coder encodeObject:more forKey:@"more"];
}
- (id)copyWithZone:(NSZone *)zone {
  return self;
}
- (UITraitCollection *)_apxMutable {
  UITraitCollection *t = [UITraitCollection new];
  t->_v = _v;
  t->_category = _category;
  t->_more = _more;
  return t;
}
- (void)_apxChanged {
}
- (void)_apxTake:(UITraitCollection *)o {
  _v = o->_v;
  _category = o->_category;
  _more = o->_more;
  [self _apxChanged];
}
static id rawValueOf(UITraitCollection *self, NSString *identifier) {
  int i = systemTrait(identifier);
  if (i >= 0) {
    NSInteger n = *slot(&self->_v, i);
    return n == *slot((Values *)&kUnspecified, i) ? nil : @(n);
  }
  if ([identifier isEqualToString:kScale]) return self->_v.scale ? @(self->_v.scale) : nil;
  if ([identifier isEqualToString:kCategory]) return self->_category;
  return self->_more[identifier];
}
- (id)_apxValueOf:(NSString *)identifier {
  ApxTraitDidReadIdentifier(self, identifier);
  return rawValueOf(self, identifier);
}
- (BOOL)_apxDiffers:(UITraitCollection *)o in:(NSString *)identifier {
  id a = rawValueOf(self, identifier), b = rawValueOf(o, identifier);
  if (a == b) return NO;
  a = a ?: defaultOf(identifier) ?: [NSNull null], b = b ?: defaultOf(identifier) ?: [NSNull null];
  return ![a isEqual:b];
}
- (void)_apxSet:(id)value of:(NSString *)identifier {
  int i = systemTrait(identifier);
  if (i >= 0) *slot(&_v, i) = value ? [value integerValue] : *slot((Values *)&kUnspecified, i);
  else if ([identifier isEqualToString:kScale]) _v.scale = value ? [value doubleValue] : 0;
  else if ([identifier isEqualToString:kCategory]) {
    self.preferredContentSizeCategory = [value isKindOfClass:[NSString class]] ? value : UIContentSizeCategoryUnspecified;
    return;
  } else {
    NSMutableDictionary *more = [NSMutableDictionary dictionaryWithDictionary:_more ?: @{}];
    more[identifier] = value;
    _more = more.count ? [more copy] : nil;
  }
  [self _apxChanged];
}
- (NSString *)typesettingLanguage {
  ApxTraitDidReadBit(self, 13);
  id l = _more[kLanguage];
  return l == [NSNull null] ? nil : l;
}
- (void)setTypesettingLanguage:(NSString *)language {
  [self _apxSet:[language copy] of:kLanguage];
}
+ (UITraitCollection *)traitCollectionWithTypesettingLanguage:(NSString *)language {
  UITraitCollection *t = [UITraitCollection new];
  t.typesettingLanguage = language;
  return t;
}
- (NSInteger)valueForNSIntegerTrait:(UINSIntegerTrait)trait {
  id v = [self _apxValueOf:ApxTraitIdentifier(trait)];
  if (v) return [v integerValue];
  // The traits of something on the screen say more than nothing, though nobody has set it.
  Class c = trait;
  return _v.idiom != kUnspecified.idiom && [c respondsToSelector:@selector(_apxShown)] ? [c _apxShown] : [trait defaultValue];
}
- (CGFloat)valueForCGFloatTrait:(UICGFloatTrait)trait {
  id v = [self _apxValueOf:ApxTraitIdentifier(trait)];
  return v ? [v doubleValue] : [trait defaultValue];
}
- (id<NSObject>)objectForTrait:(UIObjectTrait)trait {
  id v = [self _apxValueOf:ApxTraitIdentifier(trait)];
  return v == [NSNull null] ? nil : v ?: [trait defaultValue];
}
- (void)setNSIntegerValue:(NSInteger)value forTrait:(UINSIntegerTrait)trait {
  [self _apxSet:@(value) of:ApxTraitIdentifier(trait)];
}
- (void)setCGFloatValue:(CGFloat)value forTrait:(UICGFloatTrait)trait {
  [self _apxSet:@(value) of:ApxTraitIdentifier(trait)];
}
- (void)setObject:(id<NSObject>)object forTrait:(UIObjectTrait)trait {
  [self _apxSet:object ?: [NSNull null] of:ApxTraitIdentifier(trait)];
}
- (UITraitCollection *)traitCollectionByReplacingNSIntegerValue:(NSInteger)value forTrait:(UINSIntegerTrait)trait {
  return [self traitCollectionByModifyingTraits:^(id<UIMutableTraits> t) { [t setNSIntegerValue:value forTrait:trait]; }];
}
- (UITraitCollection *)traitCollectionByReplacingCGFloatValue:(CGFloat)value forTrait:(UICGFloatTrait)trait {
  return [self traitCollectionByModifyingTraits:^(id<UIMutableTraits> t) { [t setCGFloatValue:value forTrait:trait]; }];
}
- (UITraitCollection *)traitCollectionByReplacingObject:(id<NSObject>)object forTrait:(UIObjectTrait)trait {
  return [self traitCollectionByModifyingTraits:^(id<UIMutableTraits> t) { [t setObject:object forTrait:trait]; }];
}
+ (UITraitCollection *)traitCollectionWithNSIntegerValue:(NSInteger)value forTrait:(UINSIntegerTrait)trait {
  return [[UITraitCollection new] traitCollectionByReplacingNSIntegerValue:value forTrait:trait];
}
+ (UITraitCollection *)traitCollectionWithCGFloatValue:(CGFloat)value forTrait:(UICGFloatTrait)trait {
  return [[UITraitCollection new] traitCollectionByReplacingCGFloatValue:value forTrait:trait];
}
+ (UITraitCollection *)traitCollectionWithObject:(id<NSObject>)object forTrait:(UIObjectTrait)trait {
  return [[UITraitCollection new] traitCollectionByReplacingObject:object forTrait:trait];
}
+ (NSArray<UITrait> *)systemTraitsAffectingColorAppearance {
  return systemTraits(COLOR);
}
+ (NSArray<UITrait> *)systemTraitsAffectingImageLookup {
  return systemTraits(IMAGE);
}
// UNDOCUMENTED: from nil, which are here all that are set.
- (NSArray<NSString *> *)_apxChangesFrom:(UITraitCollection *)o {
  NSMutableSet *names = [NSMutableSet setWithObjects:kScale, kCategory, nil];
  for (int i = 0; i < SYSTEM_COUNT; i++) [names addObject:@(kSystem[i].name)];
  if (_more) [names addObjectsFromArray:_more.allKeys];
  if (o->_more) [names addObjectsFromArray:o->_more.allKeys];
  NSMutableArray *changed = [NSMutableArray array];
  for (NSString *n in names)
    if ([self _apxDiffers:o in:n]) [changed addObject:n];
  return changed;
}
- (NSSet<UITrait> *)changedTraitsFromTraitCollection:(UITraitCollection *)o {
  NSMutableSet *all = [NSMutableSet set];
  for (NSString *n in [self _apxChangesFrom:o]) {
    pthread_mutex_lock(&gSeen);
    Class c = gClasses[n];
    pthread_mutex_unlock(&gSeen);
    if (c || (c = [n hasPrefix:@"UITrait"] ? NSClassFromString(n) : nil)) [all addObject:c];
  }
  return all;
}
+ (UITraitCollection *)traitCollectionWithTraits:(void (^)(id<UIMutableTraits>))mutations {
  UITraitCollection *t = [UITraitCollection new];
  if (mutations) mutations(t);
  return t;
}
- (UITraitCollection *)traitCollectionByModifyingTraits:(void (^)(id<UIMutableTraits>))mutations {
  UITraitCollection *t = [self _apxMutable];
  if (mutations) mutations(t);
  return t;
}
+ (UITraitCollection *)traitCollectionWithTraitsFromCollections:(NSArray<UITraitCollection *> *)list {
  UITraitCollection *t = [UITraitCollection new];
  const Values *none = &kUnspecified;
  for (UITraitCollection *o in list) {
#define TAKE(field) \
  if (o->_v.field != none->field) t->_v.field = o->_v.field
    TAKE(idiom);
    TAKE(style);
    TAKE(direction);
    TAKE(gamut);
    TAKE(contrast);
    TAKE(level);
    TAKE(legibility);
    TAKE(active);
    TAKE(horizontal);
    TAKE(vertical);
    TAKE(force);
    TAKE(scale);
    if (o->_category) t->_category = o->_category;
    if (!o->_more) continue;
    NSMutableDictionary *more = [NSMutableDictionary dictionaryWithDictionary:t->_more ?: @{}];
    [more addEntriesFromDictionary:o->_more];
    t->_more = [more copy];
  }
  return t;
}
- (BOOL)containsTraitsInCollection:(UITraitCollection *)o {
  if (!o) return YES;
#define HAS(field) \
  if (o->_v.field != kUnspecified.field && o->_v.field != _v.field) return NO
  HAS(idiom);
  HAS(style);
  HAS(direction);
  HAS(gamut);
  HAS(contrast);
  HAS(level);
  HAS(legibility);
  HAS(active);
  HAS(horizontal);
  HAS(vertical);
  HAS(force);
  HAS(scale);
  for (NSString *n in o->_more)
    if (![o->_more[n] isEqual:_more[n]]) return NO;
  return !o->_category || [o->_category isEqualToString:_category];
}
- (BOOL)isEqual:(id)other {
  if (other == self) return YES;
  if (![other isKindOfClass:[UITraitCollection class]]) return NO;
  UITraitCollection *o = other;
  return memcmp(&o->_v, &_v, sizeof _v) == 0 && (o->_more == _more || [o->_more isEqual:_more]) && (o->_category == _category || [o->_category isEqualToString:_category]);
}
- (NSUInteger)hash {
  return _v.style * 31 + _v.horizontal * 7 + _v.vertical * 3 + (NSUInteger)_v.scale + _category.hash;
}
- (BOOL)hasDifferentColorAppearanceComparedToTraitCollection:(UITraitCollection *)o {
  if (!o) return YES;
  if (_more || o->_more) {
    pthread_mutex_lock(&gSeen);
    NSSet *colors = gColors;
    pthread_mutex_unlock(&gSeen);
    for (NSString *n in colors)
      if ([self _apxDiffers:o in:n]) return YES;
  }
  return o->_v.style != _v.style || o->_v.contrast != _v.contrast || o->_v.level != _v.level ||
         o->_v.gamut != _v.gamut || o->_v.active != _v.active;
}
+ (UITraitCollection *)currentTraitCollection {
  UITraitCollection *t = (__bridge id)pthread_getspecific(currentKey()) ?: ApxMainTraits();
  ApxTraitsReadCollection(t);
  return t;
}
+ (void)setCurrentTraitCollection:(UITraitCollection *)t {
  ApxSwapTraits(t);
}
- (void)performAsCurrentTraitCollection:(NS_NOESCAPE void (^)(void))actions {
  UITraitCollection *before = ApxSwapTraits(self);
  actions();
  ApxSwapTraits(before);
}
- (NSString *)description {
  static NSString *const styles[] = {@"Unspecified", @"Light", @"Dark"}, *const sizes[] = {@"Unspecified", @"Compact",
                                                                                           @"Regular"};
  return [NSString stringWithFormat:@"<UITraitCollection: %p; UserInterfaceIdiom = %@, DisplayScale = %g, "
                                    @"HorizontalSizeClass = %@, VerticalSizeClass = %@, UserInterfaceStyle = %@, "
                                    @"PreferredContentSizeCategory = %@>",
                                    self,
                                    _v.idiom == 0   ? @"Phone"
                                    : _v.idiom == 1 ? @"Pad"
                                                    : @"Unspecified",
                                    _v.scale, sizes[_v.horizontal], sizes[_v.vertical], styles[_v.style],
                                    [self.preferredContentSizeCategory
                                        stringByReplacingOccurrencesOfString:@"UICTContentSizeCategory"
                                                                  withString:@""]];
}
@end

#define DEFINITION(name, type, value)  \
  @implementation name                 \
  +(type)defaultValue {                \
    return value;                      \
  }                                    \
  @end
DEFINITION(UITraitUserInterfaceIdiom, NSInteger, UIUserInterfaceIdiomUnspecified)
DEFINITION(UITraitUserInterfaceStyle, NSInteger, UIUserInterfaceStyleUnspecified)
DEFINITION(UITraitLayoutDirection, NSInteger, UITraitEnvironmentLayoutDirectionUnspecified)
DEFINITION(UITraitDisplayGamut, NSInteger, UIDisplayGamutUnspecified)
DEFINITION(UITraitAccessibilityContrast, NSInteger, UIAccessibilityContrastUnspecified)
DEFINITION(UITraitUserInterfaceLevel, NSInteger, UIUserInterfaceLevelUnspecified)
DEFINITION(UITraitLegibilityWeight, NSInteger, UILegibilityWeightUnspecified)
DEFINITION(UITraitActiveAppearance, NSInteger, UIUserInterfaceActiveAppearanceUnspecified)
DEFINITION(UITraitHorizontalSizeClass, NSInteger, UIUserInterfaceSizeClassUnspecified)
DEFINITION(UITraitVerticalSizeClass, NSInteger, UIUserInterfaceSizeClassUnspecified)
DEFINITION(UITraitForceTouchCapability, NSInteger, UIForceTouchCapabilityUnknown)
DEFINITION(UITraitDisplayScale, CGFloat, 0)
DEFINITION(UITraitPreferredContentSizeCategory, id<NSObject>, UIContentSizeCategoryUnspecified)
DEFINITION(UITraitTypesettingLanguage, id<NSObject>, nil)
// The default is known from the start, so that a trait which is set to it is no change.
#define MORE_DEFINITION(Name, value, shown)                                 \
  @implementation UITrait##Name                                             \
  +(void)load { ApxTraitDefine(@"UITrait" #Name, @(value), NO); }           \
  +(NSInteger)defaultValue { return value; }                                \
  +(NSInteger)_apxShown { return shown; }                                   \
  @end
// UNDOCUMENTED: what each is where nothing is set. Lists do not say here that they are around a cell: as if there was no word of it.
MORE_DEFINITION(ListEnvironment, UIListEnvironmentUnspecified, UIListEnvironmentUnspecified)
MORE_DEFINITION(ImageDynamicRange, UIImageDynamicRangeUnspecified, UIImageDynamicRangeStandard)
MORE_DEFINITION(SceneCaptureState, UISceneCaptureStateUnspecified, UIScreen.mainScreen.captured ? UISceneCaptureStateActive : UISceneCaptureStateInactive)
MORE_DEFINITION(HDRHeadroomUsageLimit, UIHDRHeadroomUsageLimitUnspecified, UIHDRHeadroomUsageLimitActive)
MORE_DEFINITION(ToolbarItemPresentationSize, UINSToolbarItemPresentationSizeUnspecified, UINSToolbarItemPresentationSizeUnspecified)
MORE_DEFINITION(SplitViewControllerLayoutEnvironment, UISplitViewControllerLayoutEnvironmentNone, UISplitViewControllerLayoutEnvironmentNone)
MORE_DEFINITION(TabAccessoryEnvironment, UITabAccessoryEnvironmentUnspecified, UITabAccessoryEnvironmentUnspecified)
MORE_DEFINITION(NavigationTitleAlignment, UINavigationItemTitleAlignmentAutomatic, UINavigationItemTitleAlignmentAutomatic)
MORE_DEFINITION(ResolvesNaturalAlignmentWithBaseWritingDirection, NO, NO)
MORE_DEFINITION(SystemPrefersReducedResourceUsage, NO, NSProcessInfo.processInfo.lowPowerModeEnabled)
@implementation UITraitCollection (UINavigationTitleAlignment)
- (UINavigationItemTitleAlignment)navigationTitleAlignment { return [self valueForNSIntegerTrait:UITraitNavigationTitleAlignment.class]; }
@end
