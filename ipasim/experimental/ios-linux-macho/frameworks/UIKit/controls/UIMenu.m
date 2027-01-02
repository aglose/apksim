#import "Controls_Private.h"

UIActionIdentifier const UIActionPasteAndMatchStyle = @"UIActionPasteAndMatchStyle";

static NSString *new_identifier(void) {
  static NSUInteger next;
  return [NSString stringWithFormat:@"com.apple.action.dynamic.%lu", (unsigned long)++next];
}

@implementation UIMenuElement {
 @protected
  NSString *_title;
  UIImage *_image;
}
- (NSString *)title { return _title; }
- (UIImage *)image { return _image; }
- (id)copyWithZone:(NSZone *)zone {
  UIMenuElement *e = [[[self class] alloc] init];
  e->_title = _title;
  e->_image = _image;
  e.subtitle = _subtitle;
  return e;
}
@end

@implementation UIAction {
  UIActionHandler _handler;
  __weak id _sender;
}
+ (instancetype)actionWithHandler:(UIActionHandler)handler {
  return [self actionWithTitle:@"" image:nil identifier:nil handler:handler];
}
+ (instancetype)actionWithTitle:(NSString *)title image:(UIImage *)image identifier:(UIActionIdentifier)identifier
                        handler:(UIActionHandler)handler {
  UIAction *a = [[self alloc] init];
  a->_title = [title copy] ?: @"";
  a->_image = image;
  a->_identifier = [identifier copy] ?: new_identifier();
  a->_handler = [handler copy];
  return a;
}
- (void)setTitle:(NSString *)title { _title = [title copy]; }
- (void)setImage:(UIImage *)image { _image = image; }
- (NSString *)title { return _title; }
- (UIImage *)image { return _image; }
- (id)sender { return _sender; }
- (id)copyWithZone:(NSZone *)zone {
  UIAction *a = [super copyWithZone:zone];
  a->_identifier = _identifier;
  a->_handler = _handler;
  a->_discoverabilityTitle = _discoverabilityTitle;
  a->_attributes = _attributes;
  a->_state = _state;
  a->__apxSelectedImage = __apxSelectedImage;
  return a;
}
- (void)_apxPerformWithSender:(id)sender {
  if (_attributes & UIMenuElementAttributesDisabled) return;
  _sender = sender;
  if (_handler) _handler(self);
  _sender = nil;
}
- (BOOL)isEqual:(id)other {
  return [other isKindOfClass:[UIAction class]] && [((UIAction *)other)->_identifier isEqualToString:_identifier];
}
- (NSUInteger)hash { return _identifier.hash; }
@end

// UNDOCUMENTED: 0, as it is at first, is for the menu to say: here all of a title is shown.
@implementation UIMenuDisplayPreferences
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) self.maximumNumberOfTitleLines = [c decodeIntegerForKey:@"maximumNumberOfTitleLines"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeInteger:_maximumNumberOfTitleLines forKey:@"maximumNumberOfTitleLines"]; }
- (void)setMaximumNumberOfTitleLines:(NSInteger)lines { _maximumNumberOfTitleLines = MAX(0, lines); }
- (id)copyWithZone:(NSZone *)zone {
  UIMenuDisplayPreferences *p = [[[self class] alloc] init];
  p->_maximumNumberOfTitleLines = _maximumNumberOfTitleLines;
  return p;
}
@end

@implementation UIMenu
+ (UIMenu *)menuWithChildren:(NSArray<UIMenuElement *> *)children { return [self menuWithTitle:@"" children:children]; }
+ (UIMenu *)menuWithTitle:(NSString *)title children:(NSArray<UIMenuElement *> *)children {
  return [self menuWithTitle:title image:nil identifier:nil options:0 children:children];
}
+ (UIMenu *)menuWithTitle:(NSString *)title image:(UIImage *)image identifier:(UIMenuIdentifier)identifier
                  options:(UIMenuOptions)options children:(NSArray<UIMenuElement *> *)children {
  UIMenu *m = [[self alloc] init];
  m->_title = [title copy] ?: @"";
  m->_image = image;
  m->_identifier = [identifier copy] ?: new_identifier();
  m->_options = options;
  m->_children = [children copy] ?: @[];
  m->_preferredElementSize = UIMenuElementSizeAutomatic;
  return m;
}
- (UIMenu *)menuByReplacingChildren:(NSArray<UIMenuElement *> *)children {
  UIMenu *m = [UIMenu menuWithTitle:_title image:_image identifier:_identifier options:_options children:children];
  m->_preferredElementSize = _preferredElementSize;
  m.subtitle = self.subtitle;
  m.displayPreferences = _displayPreferences;
  return m;
}
- (NSArray<UIMenuElement *> *)selectedElements {
  NSMutableArray *found = [NSMutableArray array];
  for (UIMenuElement *e in _children) {
    if ([e isKindOfClass:[UIAction class]] && ((UIAction *)e).state == UIMenuElementStateOn) [found addObject:e];
    else if ([e isKindOfClass:[UIMenu class]]) [found addObjectsFromArray:((UIMenu *)e).selectedElements];
  }
  return found;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

@implementation UIDeferredMenuElementProvider {
 @package
  void (^_provider)(void (^)(NSArray<UIMenuElement *> *));
}
+ (instancetype)providerWithElementProvider:(void (^)(void (^)(NSArray<UIMenuElement *> *)))provider {
  UIDeferredMenuElementProvider *p = [(id)[self alloc] init];
  p->_provider = [provider copy];
  return p;
}
@end
@implementation UIResponder (UIDeferredMenuElement)
- (UIDeferredMenuElementProvider *)providerForDeferredMenuElement:(UIDeferredMenuElement *)e { return nil; }
@end
@implementation UIDeferredMenuElement {
  void (^_provider)(void (^)(NSArray<UIMenuElement *> *));
  BOOL _keeps;  // asks once
  NSArray<UIMenuElement *> *_had;
  BOOL _asksFocus;
}
@synthesize identifier = _identifier;
+ (instancetype)elementWithProvider:(void (^)(void (^)(NSArray<UIMenuElement *> *)))provider {
  UIDeferredMenuElement *e = [[self alloc] init];
  e->_provider = [provider copy];
  e->_keeps = YES;
  return e;
}
+ (instancetype)elementWithUncachedProvider:(void (^)(void (^)(NSArray<UIMenuElement *> *)))provider {
  UIDeferredMenuElement *e = [self elementWithProvider:provider];
  e->_keeps = NO;
  return e;
}
+ (instancetype)elementUsingFocusWithIdentifier:(UIDeferredMenuElementIdentifier)identifier shouldCacheItems:(BOOL)keeps {
  UIDeferredMenuElement *e = [[self alloc] init];
  e->_identifier = [identifier copy], e->_keeps = keeps, e->_asksFocus = YES;
  return e;
}
// UNDOCUMENTED: the identifier of an element that the app did not name.
- (UIDeferredMenuElementIdentifier)identifier { return _identifier ?: (_identifier = NSUUID.UUID.UUIDString); }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (void)_apxLoad:(void (^)(NSArray<UIMenuElement *> *))done from:(UIResponder *)first {
  if (_had) return done(_had);
  void (^ask)(void (^)(NSArray<UIMenuElement *> *)) = _provider;
  if (_asksFocus) {
    UIDeferredMenuElementProvider *found = nil;
    for (UIResponder *r = first; r && !found; r = r.nextResponder) found = [r providerForDeferredMenuElement:self];
    if (!found) return done(@[]);  // asked again the next time
    ask = found->_provider;
  }
  ask(^(NSArray<UIMenuElement *> *elements) {
    if (self->_keeps) self->_had = [elements copy];
    done(elements);
  });
}
@end

@implementation UIContextMenuConfiguration {
 @public
  UIViewController * (^_preview)(void);
  UIMenu * (^_actions)(NSArray<UIMenuElement *> *);
}
+ (instancetype)configurationWithIdentifier:(id<NSCopying>)identifier
                            previewProvider:(UIViewController * (^)(void))preview
                             actionProvider:(UIMenu * (^)(NSArray<UIMenuElement *> *))actions {
  UIContextMenuConfiguration *c = [[self alloc] init];
  c->_identifier = identifier;
  c->_preview = [preview copy];
  c->_actions = [actions copy];
  return c;
}
- (UIMenu *)_apxMenuWith:(NSArray<UIMenuElement *> *)suggested { return _actions ? _actions(suggested) : nil; }
- (UIMenu *)_apxMenu { return [self _apxMenuWith:@[]]; }
@end
