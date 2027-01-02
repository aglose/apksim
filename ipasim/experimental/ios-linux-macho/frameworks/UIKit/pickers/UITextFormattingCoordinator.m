// The font panel of a scene: the page with the fonts. UNDOCUMENTED: that a font chosen there keeps the size that the text has.
#import <UIKit/UIKit.h>
#import "../core/UIKitCore_Private.h"

@interface UITextFormattingCoordinator () <UIFontPickerViewControllerDelegate>
@end
static NSHashTable<UITextFormattingCoordinator *> *gAll;
static __weak UIFontPickerViewController *gPanel;
@implementation UITextFormattingCoordinator {
  __weak UIWindowScene *_scene;
  NSDictionary<NSString *, id> *_attributes;
  BOOL _multiple;
}
- (instancetype)initWithWindowScene:(UIWindowScene *)scene {
  if ((self = [super init])) {
    _scene = scene;
    if (!gAll) gAll = [NSHashTable weakObjectsHashTable];
    [gAll addObject:self];
  }
  return self;
}
+ (instancetype)textFormattingCoordinatorForWindowScene:(UIWindowScene *)scene {
  for (UITextFormattingCoordinator *c in gAll) if (c->_scene == scene && [c isMemberOfClass:self]) return c;
  return [[self alloc] initWithWindowScene:scene];
}
+ (BOOL)isFontPanelVisible { return gPanel.viewIfLoaded.window != nil; }
- (void)setSelectedAttributes:(NSDictionary<NSString *, id> *)attributes isMultiple:(BOOL)flag {
  _attributes = [attributes copy], _multiple = flag;
  if (gPanel.delegate == self) [self _apxShowSelected];
}
- (void)_apxShowSelected {  // of several fonts none is the chosen one
  UIFont *f = _attributes[NSFontAttributeName];
  gPanel.selectedFontDescriptor = !_multiple && [f isKindOfClass:UIFont.class] ? f.fontDescriptor : nil;
}
+ (void)toggleFontPanel:(id)sender {
  if (gPanel.presentingViewController) return [gPanel dismissViewControllerAnimated:YES completion:nil];
  UIWindow *w = ApxMainWindow();
  UITextFormattingCoordinator *of = nil;
  for (UITextFormattingCoordinator *c in gAll) if (c->_scene == w.windowScene && (!of || c.delegate)) of = c;
  UIViewController *top = w.rootViewController;
  while (top.presentedViewController && !top.presentedViewController.beingDismissed) top = top.presentedViewController;
  if (!top) return;
  UIFontPickerViewController *panel = [UIFontPickerViewController new];
  panel.delegate = of, gPanel = panel;
  [of _apxShowSelected];
  [top presentViewController:panel animated:YES completion:nil];
}
- (void)fontPickerViewControllerDidPickFont:(UIFontPickerViewController *)picker {
  UIFontDescriptor *chosen = picker.selectedFontDescriptor;
  if (!chosen) return;
  [_delegate updateTextAttributesWithConversionHandler:^(NSDictionary<NSAttributedStringKey, id> *had) {
    UIFont *before = had[NSFontAttributeName];
    NSMutableDictionary *now = [NSMutableDictionary dictionaryWithDictionary:had ?: @{}];
    now[NSFontAttributeName] = [UIFont fontWithDescriptor:chosen size:[before isKindOfClass:UIFont.class] ? before.pointSize : UIFont.systemFontSize];
    return (NSDictionary *)now;
  }];
}
@end
