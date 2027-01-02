// The edit menu that a view asks for since iOS 16, whose delegate says what is in it and where it points. The menu
// itself is that of UIMenuController.m.
#import "TextEditing_Private.h"
#import <UIKit/UIEditMenuInteraction.h>
#import <UIKit/UIMenuController.h>

@implementation UIEditMenuConfiguration
+ (instancetype)configurationWithIdentifier:(id<NSCopying>)identifier sourcePoint:(CGPoint)point {
  UIEditMenuConfiguration *c = [[self alloc] init];
  c->_identifier = [(id)identifier copy] ?: [NSUUID UUID];
  c->_sourcePoint = point;
  return c;
}
@end

@interface ApxEditMenuAnimator : NSObject <UIEditMenuInteractionAnimating>
@end
@implementation ApxEditMenuAnimator {
  NSMutableArray<void (^)(void)> *_animations, *_completions;
}
- (void)addAnimations:(void (^)(void))animations {
  if (!_animations) _animations = [NSMutableArray array];
  if (animations) [_animations addObject:animations];
}
- (void)addCompletion:(void (^)(void))completion {
  if (!_completions) _completions = [NSMutableArray array];
  if (completion) [_completions addObject:completion];
}
- (void)_apxRun {
  if (!_animations.count && !_completions.count) return;
  [UIView animateWithDuration:0.15
      animations:^{ for (void (^each)(void) in self->_animations) each(); }
      completion:^(BOOL done) { for (void (^each)(void) in self->_completions) each(); }];
}
@end

@interface UIEditMenuInteraction () <ApxMenuOwner>
@end
@implementation UIEditMenuInteraction {
  UIEditMenuConfiguration *_shown;
}
@synthesize view = _view;
- (instancetype)initWithDelegate:(id<UIEditMenuInteractionDelegate>)delegate {
  if ((self = [super init])) _delegate = delegate;
  return self;
}
- (void)willMoveToView:(UIView *)view { [self dismissMenu]; }
- (void)didMoveToView:(UIView *)view { _view = view; }

- (CGRect)_apxTarget {
  id<UIEditMenuInteractionDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(editMenuInteraction:targetRectForConfiguration:)]) {
    CGRect r = [d editMenuInteraction:self targetRectForConfiguration:_shown];
    if (!CGRectIsNull(r)) return r;
  }
  return (CGRect){_shown.sourcePoint, CGSizeZero};
}
- (void)presentEditMenuWithConfiguration:(UIEditMenuConfiguration *)configuration {
  UIView *view = _view;
  if (!configuration || !view.window) return;
  apx_hide_edit_menu();
  _shown = configuration;
  __weak UIEditMenuInteraction *weakly = self;
  // What is suggested is what can be done where the menu was asked for, also while something is typed elsewhere.
  UIView *there = [view hitTest:configuration.sourcePoint withEvent:nil] ?: view;
  apx_show_edit_menu(view, [self _apxTarget], there, self, ^UIMenu *(NSArray<UIMenuElement *> *suggested) {
    UIEditMenuInteraction *me = weakly;
    id<UIEditMenuInteractionDelegate> d = me.delegate;
    if (![d respondsToSelector:@selector(editMenuInteraction:menuForConfiguration:suggestedActions:)]) return nil;
    return [d editMenuInteraction:me menuForConfiguration:configuration suggestedActions:suggested];
  });
  if (!UIMenuController.sharedMenuController.menuVisible) _shown = nil;  // there was nothing to offer
}
- (UIMenuControllerArrowDirection)_apxMenuDirection {  // the same numbers
  return (UIMenuControllerArrowDirection)_shown.preferredArrowDirection;
}
- (void)_apxMenuWillShow {
  ApxEditMenuAnimator *animator = [[ApxEditMenuAnimator alloc] init];
  id<UIEditMenuInteractionDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(editMenuInteraction:willPresentMenuForConfiguration:animator:)])
    [d editMenuInteraction:self willPresentMenuForConfiguration:_shown animator:animator];
  [animator _apxRun];
}
- (void)_apxMenuWillHide {
  ApxEditMenuAnimator *animator = [[ApxEditMenuAnimator alloc] init];
  id<UIEditMenuInteractionDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(editMenuInteraction:willDismissMenuForConfiguration:animator:)])
    [d editMenuInteraction:self willDismissMenuForConfiguration:_shown animator:animator];
  _shown = nil;
  [animator _apxRun];
}
- (void)dismissMenu {
  if (_shown) apx_hide_edit_menu();
}
- (void)reloadVisibleMenu {
  if (_shown) [UIMenuController.sharedMenuController update];
}
- (void)updateVisibleMenuPositionAnimated:(BOOL)animated {
  UIView *view = _view;
  if (_shown) [UIMenuController.sharedMenuController setTargetRect:[self _apxTarget] inView:view];
}
- (CGPoint)locationInView:(UIView *)view { return [_view convertPoint:_shown.sourcePoint toView:view]; }
@end
