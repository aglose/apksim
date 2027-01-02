// Presses by force. As documented for a device whose screen does not measure it, none of this ever begins; the traits'
// forceTouchCapability tells an app so, and it shows what it has in a context menu.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include "apx.h"

@implementation UIPreviewInteraction
- (instancetype)initWithView:(UIView *)view {
  if ((self = [super init])) {
    _view = view;
    apx_gap("UIPreviewInteraction: the screen does not measure force");
  }
  return self;
}
- (CGPoint)locationInCoordinateSpace:(id<UICoordinateSpace>)space { return CGPointZero; }
- (void)cancelInteraction {}
@end

@implementation UIPreviewAction {
  UIPreviewActionStyle _style;
}
@synthesize title = _title;
+ (instancetype)actionWithTitle:(NSString *)title style:(UIPreviewActionStyle)style handler:(void (^)(UIPreviewAction *, UIViewController *))handler {
  UIPreviewAction *a = [self new];
  a->_title = [title copy];
  a->_style = style;
  a->_handler = [handler copy];
  return a;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation UIPreviewActionGroup {
  UIPreviewActionStyle _style;
  NSArray<UIPreviewAction *> *_actions;
}
@synthesize title = _title;
+ (instancetype)actionGroupWithTitle:(NSString *)title style:(UIPreviewActionStyle)style actions:(NSArray<UIPreviewAction *> *)actions {
  UIPreviewActionGroup *g = [self new];
  g->_title = [title copy];
  g->_style = style;
  g->_actions = [actions copy];
  return g;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

@interface ApxPreviewing : NSObject <UIViewControllerPreviewing> {
 @package
  __weak id<UIViewControllerPreviewingDelegate> _delegate;
  __weak UIView *_sourceView;
}
@end
@implementation ApxPreviewing
@synthesize sourceRect = _sourceRect, previewingGestureRecognizerForFailureRelationship = _gesture;
- (id<UIViewControllerPreviewingDelegate>)delegate { return _delegate; }
- (UIView *)sourceView { return _sourceView; }
- (UIGestureRecognizer *)previewingGestureRecognizerForFailureRelationship {  // of no view: it never begins
  return _gesture ?: (_gesture = [[UIGestureRecognizer alloc] initWithTarget:nil action:NULL]);
}
@end
@implementation UIViewController (UIViewControllerPreviewing)
- (NSArray<id<UIPreviewActionItem>> *)previewActionItems { return @[]; }
- (id<UIViewControllerPreviewing>)registerForPreviewingWithDelegate:(id<UIViewControllerPreviewingDelegate>)delegate sourceView:(UIView *)view {
  ApxPreviewing *p = [ApxPreviewing new];
  p->_delegate = delegate;
  p->_sourceView = view;
  p.sourceRect = view.bounds;
  return p;
}
- (void)unregisterForPreviewingWithContext:(id<UIViewControllerPreviewing>)previewing {}
@end
