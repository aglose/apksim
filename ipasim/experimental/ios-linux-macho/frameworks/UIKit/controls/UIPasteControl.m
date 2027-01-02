// UIPasteControl: the button that pastes without a question, with what a responder says it accepts. UNDOCUMENTED: the sizes, and that the
// button without a target, or with one that says nothing of what it accepts, is not enabled.
#import "Controls_Private.h"
#import <UIKit/UIPasteControl.h>
#import <objc/runtime.h>

@implementation UIPasteConfiguration
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init { return [self initWithAcceptableTypeIdentifiers:@[]]; }
- (instancetype)initWithAcceptableTypeIdentifiers:(NSArray<NSString *> *)types {
  if ((self = [super init])) _acceptableTypeIdentifiers = [types copy];
  return self;
}
- (instancetype)initWithTypeIdentifiersForAcceptingClass:(Class<NSItemProviderReading>)kind {
  return [self initWithAcceptableTypeIdentifiers:[kind readableTypeIdentifiersForItemProvider]];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSSet *classes = [NSSet setWithObjects:[NSArray class], [NSString class], nil];
  return [self initWithAcceptableTypeIdentifiers:[coder decodeObjectOfClasses:classes forKey:@"types"] ?: @[]];
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_acceptableTypeIdentifiers forKey:@"types"]; }
- (id)copyWithZone:(NSZone *)zone { return [[UIPasteConfiguration alloc] initWithAcceptableTypeIdentifiers:_acceptableTypeIdentifiers]; }
- (void)addAcceptableTypeIdentifiers:(NSArray<NSString *> *)types {
  self.acceptableTypeIdentifiers = [_acceptableTypeIdentifiers arrayByAddingObjectsFromArray:types];
}
- (void)addTypeIdentifiersForAcceptingClass:(Class<NSItemProviderReading>)kind {
  [self addAcceptableTypeIdentifiers:[kind readableTypeIdentifiersForItemProvider]];
}
- (BOOL)isEqual:(id)other {
  return [other isKindOfClass:[UIPasteConfiguration class]] && [[other acceptableTypeIdentifiers] isEqual:_acceptableTypeIdentifiers];
}
- (NSUInteger)hash { return _acceptableTypeIdentifiers.hash; }
@end

static const char kConfiguration;
@implementation UIResponder (UIPasteConfigurationSupporting)
- (UIPasteConfiguration *)pasteConfiguration { return objc_getAssociatedObject(self, &kConfiguration); }
- (void)setPasteConfiguration:(UIPasteConfiguration *)c { objc_setAssociatedObject(self, &kConfiguration, c, OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (BOOL)canPasteItemProviders:(NSArray<NSItemProvider *> *)providers {
  for (NSString *type in self.pasteConfiguration.acceptableTypeIdentifiers)
    for (NSItemProvider *p in providers)
      if ([p hasItemConformingToTypeIdentifier:type]) return YES;
  return NO;
}
- (void)pasteItemProviders:(NSArray<NSItemProvider *> *)providers {}
@end

@implementation UIPasteboard (UIPasteConfigurationSupporting)
- (NSArray<NSItemProvider *> *)itemProviders {
  NSMutableArray *all = [NSMutableArray array];
  for (NSDictionary<NSString *, id> *item in self.items) {
    NSItemProvider *p = [NSItemProvider new];
    for (NSString *type in item) {
      id v = item[type];
      if ([v conformsToProtocol:@protocol(NSItemProviderWriting)]) [p registerObject:v visibility:NSItemProviderRepresentationVisibilityAll];
      else if ([v isKindOfClass:[NSData class]])
        [p registerDataRepresentationForTypeIdentifier:type visibility:NSItemProviderRepresentationVisibilityAll
                                           loadHandler:^NSProgress *(void (^done)(NSData *, NSError *)) { done(v, nil); return nil; }];
    }
    [all addObject:p];
  }
  return all;
}
- (void)setItemProviders:(NSArray<NSItemProvider *> *)providers {
  NSMutableArray *items = [NSMutableArray array];
  for (NSUInteger i = 0; i < providers.count; i++) [items addObject:[NSMutableDictionary dictionary]];
  self.items = items;  // the data follow when the providers have them
  NSInteger mine = self.changeCount;
  __block NSInteger last = mine;
  [providers enumerateObjectsUsingBlock:^(NSItemProvider *p, NSUInteger i, BOOL *stop) {
    for (NSString *type in p.registeredTypeIdentifiers)
      [p loadDataRepresentationForTypeIdentifier:type completionHandler:^(NSData *data, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
          if (!data || self.changeCount != last) return;  // or something else was copied meanwhile
          items[i][type] = data;
          self.items = items;
          last = self.changeCount;
        });
      }];
  }];
}
@end

@implementation UIPasteControlConfiguration
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  if ((self = [super init])) {
    _cornerStyle = UIButtonConfigurationCornerStyleDynamic;
    _cornerRadius = 6;
    _imagePlacement = NSDirectionalRectEdgeLeading;
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self init])) {
    _displayMode = [coder decodeIntegerForKey:@"displayMode"];
    _cornerStyle = [coder decodeIntegerForKey:@"cornerStyle"];
    _cornerRadius = [coder decodeDoubleForKey:@"cornerRadius"];
    _imagePlacement = [coder decodeIntegerForKey:@"imagePlacement"];
    _baseForegroundColor = [coder decodeObjectOfClass:[UIColor class] forKey:@"baseForegroundColor"];
    _baseBackgroundColor = [coder decodeObjectOfClass:[UIColor class] forKey:@"baseBackgroundColor"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeInteger:_displayMode forKey:@"displayMode"];
  [coder encodeInteger:_cornerStyle forKey:@"cornerStyle"];
  [coder encodeDouble:_cornerRadius forKey:@"cornerRadius"];
  [coder encodeInteger:_imagePlacement forKey:@"imagePlacement"];
  [coder encodeObject:_baseForegroundColor forKey:@"baseForegroundColor"];
  [coder encodeObject:_baseBackgroundColor forKey:@"baseBackgroundColor"];
}
- (UIPasteControlConfiguration *)_apxCopy {
  UIPasteControlConfiguration *c = [UIPasteControlConfiguration new];
  c.displayMode = _displayMode, c.cornerStyle = _cornerStyle, c.cornerRadius = _cornerRadius, c.imagePlacement = _imagePlacement;
  c.baseForegroundColor = _baseForegroundColor, c.baseBackgroundColor = _baseBackgroundColor;
  return c;
}
@end

@implementation UIPasteControl {
  UIButton *_button;
}
@synthesize configuration = _configuration;
- (UIPasteControlConfiguration *)configuration { return [_configuration _apxCopy]; }
- (instancetype)initWithConfiguration:(UIPasteControlConfiguration *)configuration {
  if ((self = [super initWithFrame:CGRectZero])) {
    [self _apxStart:configuration];
    [self sizeToFit];
  }
  return self;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxStart:[UIPasteControlConfiguration new]];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) [self _apxStart:[UIPasteControlConfiguration new]];
  return self;
}
- (void)_apxStart:(UIPasteControlConfiguration *)configuration {
  _configuration = [configuration _apxCopy];
  UIPasteControlDisplayMode mode = _configuration.displayMode;
  UIButtonConfiguration *c = UIButtonConfiguration.filledButtonConfiguration;
  if (mode != UIPasteControlDisplayModeIconOnly) c.title = apx_kit_string(@"Paste");
  if (mode == UIPasteControlDisplayModeArrowAndLabel) c.image = [UIImage systemImageNamed:@"arrow.right.doc.on.clipboard"];
  else if (mode != UIPasteControlDisplayModeLabelOnly) c.image = [UIImage systemImageNamed:@"doc.on.clipboard"];
  c.imagePadding = 6;
  c.imagePlacement = _configuration.imagePlacement;
  c.cornerStyle = _configuration.cornerStyle;
  c.background.cornerRadius = _configuration.cornerRadius;
  c.baseForegroundColor = _configuration.baseForegroundColor;
  c.baseBackgroundColor = _configuration.baseBackgroundColor;
  _button = [UIButton buttonWithConfiguration:c primaryAction:nil];
  _button.accessibilityLabel = apx_kit_string(@"Paste");
  [_button addTarget:self action:@selector(_apxPaste) forControlEvents:UIControlEventTouchUpInside];
  _button.frame = self.bounds;
  _button.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self addSubview:_button];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_apxLook) name:UIPasteboardChangedNotification object:nil];
  [self _apxLook];
}
- (CGSize)intrinsicContentSize { return _button.intrinsicContentSize; }
- (CGSize)sizeThatFits:(CGSize)size { return [_button sizeThatFits:size]; }
- (void)setTarget:(id<UIPasteConfigurationSupporting>)target {
  _target = target;
  [self _apxLook];
}
- (void)setEnabled:(BOOL)enabled {
  [super setEnabled:enabled];
  [self _apxLook];
}
// A text view takes text without saying so.
- (BOOL)_apxText {
  id target = _target;
  return ![target pasteConfiguration] && [target conformsToProtocol:@protocol(UITextInput)] && [target respondsToSelector:@selector(paste:)];
}
- (BOOL)_apxCan {
  id<UIPasteConfigurationSupporting> target = _target;
  if (self._apxText) return UIPasteboard.generalPasteboard.hasStrings;
  NSArray *providers = UIPasteboard.generalPasteboard.itemProviders;
  return providers.count && [target respondsToSelector:@selector(canPasteItemProviders:)] && [target canPasteItemProviders:providers];
}
- (void)_apxLook { _button.enabled = self.enabled && self._apxCan; }
- (void)_apxPaste {
  id<UIPasteConfigurationSupporting> target = _target;
  if (!self._apxCan) return;
  if (self._apxText) [(UIResponder *)target paste:self];
  else if ([target respondsToSelector:@selector(pasteItemProviders:)]) [target pasteItemProviders:UIPasteboard.generalPasteboard.itemProviders];
}
@end
