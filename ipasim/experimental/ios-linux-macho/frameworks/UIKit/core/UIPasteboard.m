#import "UIKitCore_Private.h"

UIPasteboardName const UIPasteboardNameGeneral = @"com.apple.UIKit.pboard.general";
NSNotificationName const UIPasteboardChangedNotification = @"UIPasteboardChangedNotification",
                         UIPasteboardRemovedNotification = @"UIPasteboardRemovedNotification";
NSString *const UIPasteboardChangedTypesAddedKey = @"UIPasteboardChangedTypesAddedKey",
                *const UIPasteboardChangedTypesRemovedKey = @"UIPasteboardChangedTypesRemovedKey";
UIPasteboardOption const UIPasteboardOptionExpirationDate = @"UIPasteboardOptionExpirationDate",
                         UIPasteboardOptionLocalOnly = @"UIPasteboardOptionLocalOnly";
NSString *const UIPasteboardTypeAutomatic = @"com.apple.uikit.type-automatic";

#define TEXT @"public.utf8-plain-text"
#define LINK @"public.url"
#define PNG @"public.png"
#define COLOR @"com.apple.uikit.color"

static NSMutableDictionary<NSString *, UIPasteboard *> *gBoards;

// Clip looks this up by name and performs the selector on the class.
// UNDOCUMENTED: the notification is opt-in, synchronous and has no payload.
// It is confined to this process's general pasteboard.
// There is no connection to the host clipboard or to other apps.
static _Atomic BOOL gListening;
@interface PBServerConnection : NSObject
+ (id)beginListeningToPasteboardChangeNotifications;
@end
@implementation PBServerConnection
+ (id)beginListeningToPasteboardChangeNotifications {
  gListening = YES;
  return nil;
}
@end

@implementation UIPasteboard {
  NSString *_name;
  NSArray<NSDictionary<NSString *, id> *> *_items;
  NSInteger _changes;
}
@synthesize name = _name, changeCount = _changes, items = _items;
+ (UIPasteboard *)generalPasteboard {
  return [self pasteboardWithName:UIPasteboardNameGeneral create:YES];
}
+ (UIPasteboard *)pasteboardWithName:(UIPasteboardName)name create:(BOOL)create {
  if (!name) return nil;
  UIPasteboard *b = gBoards[name];
  if (b || !create) return b;
  b = [self new];
  b->_name = [name copy];
  b->_items = @[];
  if (!gBoards) gBoards = [NSMutableDictionary dictionary];
  gBoards[name] = b;
  return b;
}
+ (UIPasteboard *)pasteboardWithUniqueName {
  return [self pasteboardWithName:[NSUUID UUID].UUIDString create:YES];
}
+ (void)removePasteboardWithName:(UIPasteboardName)name {
  UIPasteboard *b = name ? gBoards[name] : nil;
  if (!b || [name isEqualToString:UIPasteboardNameGeneral]) return;
  [gBoards removeObjectForKey:name];
  [[NSNotificationCenter defaultCenter] postNotificationName:UIPasteboardRemovedNotification object:b];
}
- (BOOL)isPersistent {
  return [_name isEqualToString:UIPasteboardNameGeneral];
}
- (void)setPersistent:(BOOL)persistent {}  // iOS has decided it by itself since version 10
- (void)setItems:(NSArray<NSDictionary<NSString *, id> *> *)items {
  _items = [items copy] ?: @[];
  _changes++;
  BOOL notify = gListening && [_name isEqualToString:UIPasteboardNameGeneral];
  [[NSNotificationCenter defaultCenter] postNotificationName:UIPasteboardChangedNotification object:self];
  if (notify) [[NSNotificationCenter defaultCenter] postNotificationName:@"com.apple.pasteboard.changed" object:nil];
}
- (void)addItems:(NSArray<NSDictionary<NSString *, id> *> *)items {
  self.items = [_items arrayByAddingObjectsFromArray:items ?: @[]];
}
- (void)setItems:(NSArray<NSDictionary<NSString *, id> *> *)items
         options:(NSDictionary<UIPasteboardOption, id> *)options {
  self.items = items;
}
- (NSInteger)numberOfItems {
  return _items.count;
}
- (NSArray<NSString *> *)pasteboardTypes {
  return _items.firstObject.allKeys ?: @[];
}
- (BOOL)containsPasteboardTypes:(NSArray<NSString *> *)types {
  for (NSString *t in types) {
    if (_items.firstObject[t]) return YES;
  }
  return NO;
}
- (id)valueForPasteboardType:(NSString *)type {
  return type ? _items.firstObject[type] : nil;
}
- (NSData *)dataForPasteboardType:(NSString *)type {
  id v = [self valueForPasteboardType:type];
  if ([v isKindOfClass:[NSData class]]) return v;
  if ([v isKindOfClass:[NSString class]]) return [v dataUsingEncoding:NSUTF8StringEncoding];
  if ([v isKindOfClass:[NSURL class]]) return [[v absoluteString] dataUsingEncoding:NSUTF8StringEncoding];
  if ([v isKindOfClass:[UIImage class]]) return UIImagePNGRepresentation(v);
  return nil;
}
- (void)setValue:(id)value forPasteboardType:(NSString *)type {
  if (type) self.items = value ? @[ @{type : value} ] : @[];
}
- (void)setData:(NSData *)data forPasteboardType:(NSString *)type {
  [self setValue:data forPasteboardType:type];
}

static NSString *textOf(NSDictionary *item) {
  for (NSString *type in @[ TEXT, @"public.text", @"public.plain-text", LINK ]) {
    id v = item[type];
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSData class]]) return [[NSString alloc] initWithData:v encoding:NSUTF8StringEncoding];
    if ([v isKindOfClass:[NSURL class]]) return [v absoluteString];
  }
  return nil;
}
static NSURL *linkOf(NSDictionary *item) {
  id v = item[LINK];
  return [v isKindOfClass:[NSURL class]] ? v : [v isKindOfClass:[NSString class]] ? [NSURL URLWithString:v] : nil;
}
static UIImage *imageOf(NSDictionary *item) {
  for (NSString *type in @[ PNG, @"public.jpeg", @"public.image" ]) {
    id v = item[type];
    if ([v isKindOfClass:[UIImage class]]) return v;
    if ([v isKindOfClass:[NSData class]]) return [UIImage imageWithData:v];
  }
  return nil;
}
static UIColor *colorOf(NSDictionary *item) { return item[COLOR]; }
- (NSArray *)_apxAll:(id (*)(NSDictionary *))of {
  NSMutableArray *all = [NSMutableArray array];
  for (NSDictionary *item in _items) {
    id v = of(item);
    if (v) [all addObject:v];
  }
  return all.count ? all : nil;
}
- (void)_apxSet:(NSArray *)values as:(NSString *)type {
  NSMutableArray *items = [NSMutableArray array];
  for (id v in values) [items addObject:@{type : v}];
  self.items = items;
}
- (NSString *)string {
  return [self _apxAll:textOf].firstObject;
}
- (void)setString:(NSString *)string {
  [self _apxSet:string ? @[ [string copy] ] : nil as:TEXT];
}
- (NSArray<NSString *> *)strings {
  return [self _apxAll:textOf];
}
- (void)setStrings:(NSArray<NSString *> *)strings {
  [self _apxSet:strings as:TEXT];
}
- (NSURL *)URL {
  return [self _apxAll:linkOf].firstObject;
}
- (void)setURL:(NSURL *)url {
  [self _apxSet:url ? @[ url ] : nil as:LINK];
}
- (NSArray<NSURL *> *)URLs {
  return [self _apxAll:linkOf];
}
- (void)setURLs:(NSArray<NSURL *> *)urls {
  [self _apxSet:urls as:LINK];
}
- (UIImage *)image {
  return [self _apxAll:imageOf].firstObject;
}
- (void)setImage:(UIImage *)image {
  [self _apxSet:image ? @[ image ] : nil as:PNG];
}
- (NSArray<UIImage *> *)images {
  return [self _apxAll:imageOf];
}
- (void)setImages:(NSArray<UIImage *> *)images {
  [self _apxSet:images as:PNG];
}
- (UIColor *)color {
  return [self _apxAll:colorOf].firstObject;
}
- (void)setColor:(UIColor *)color {
  [self _apxSet:color ? @[ color ] : nil as:COLOR];
}
- (NSArray<UIColor *> *)colors {
  return [self _apxAll:colorOf];
}
- (void)setColors:(NSArray<UIColor *> *)colors {
  [self _apxSet:colors as:COLOR];
}
- (BOOL)hasStrings {
  return self.string != nil;
}
- (BOOL)hasURLs {
  return self.URL != nil;
}
- (BOOL)hasImages {
  return [self _apxAll:imageOf] != nil;
}
- (BOOL)hasColors {
  return self.color != nil;
}
@end

// ---- Haptics: a container has nothing to shake ----
@implementation UIFeedbackGenerator
- (void)prepare {
}
@end
@implementation UIImpactFeedbackGenerator
- (instancetype)initWithStyle:(UIImpactFeedbackStyle)style {
  return [super init];
}
- (void)impactOccurred {
}
- (void)impactOccurredWithIntensity:(CGFloat)intensity {
}
@end
@implementation UISelectionFeedbackGenerator
- (void)selectionChanged {
}
@end
@implementation UINotificationFeedbackGenerator
- (void)notificationOccurred:(UINotificationFeedbackType)type {
}
@end

@implementation UICanvasFeedbackGenerator
- (void)alignmentOccurredAtLocation:(CGPoint)location {
}
- (void)pathCompletedAtLocation:(CGPoint)location {
}
@end

// ---- Motion effects: the device lies still, which is the resting value of every effect ----
@implementation UIMotionEffect
- (NSDictionary<NSString *, id> *)keyPathsAndRelativeValuesForViewerOffset:(UIOffset)offset {
  return nil;
}
- (id)copyWithZone:(NSZone *)zone {
  return self;
}
@end
@implementation UIInterpolatingMotionEffect
@synthesize keyPath = _keyPath, type = _type, minimumRelativeValue = _least, maximumRelativeValue = _most;
- (instancetype)initWithKeyPath:(NSString *)keyPath type:(UIInterpolatingMotionEffectType)type {
  if ((self = [super init])) {
    _keyPath = [keyPath copy];
    _type = type;
  }
  return self;
}
@end
@implementation UIMotionEffectGroup
@synthesize motionEffects = _effects;
@end
