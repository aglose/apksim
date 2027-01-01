// The edit menu: a bar of titles over the window, which points at what they act on. Touches elsewhere hide it and go
// on to what they hit.
#import "TextEditing_Private.h"
#import <UIKit/UIMenuController.h>
#import "UIKit/core/UIKitCore_Private.h"

NSNotificationName const UIMenuControllerWillShowMenuNotification = @"UIMenuControllerWillShowMenuNotification",
    UIMenuControllerDidShowMenuNotification = @"UIMenuControllerDidShowMenuNotification",
    UIMenuControllerWillHideMenuNotification = @"UIMenuControllerWillHideMenuNotification",
    UIMenuControllerDidHideMenuNotification = @"UIMenuControllerDidHideMenuNotification",
    UIMenuControllerMenuFrameDidChangeNotification = @"UIMenuControllerMenuFrameDidChangeNotification";

@implementation UIMenuItem
- (instancetype)initWithTitle:(NSString *)title action:(SEL)action {
  if ((self = [super init])) {
    _title = [title copy];
    _action = action;
  }
  return self;
}
- (instancetype)init { return [self initWithTitle:nil action:NULL]; }
@end

@interface ApxEditMenuButton : UIControl
@property (nonatomic, strong) UIMenuItem *item;  // nil: the button to the next titles
@end
@implementation ApxEditMenuButton
- (void)setHighlighted:(BOOL)on {
  [super setHighlighted:on];
  self.backgroundColor = on ? UIColor.tertiarySystemFillColor : nil;
}
- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityLabel { return _item ? _item.title : apx_kit_string(@"More"); }
- (UIAccessibilityTraits)accessibilityTraits { return UIAccessibilityTraitButton; }
@end

@interface UIMenuController ()
@property (nonatomic, copy) NSArray<UIMenuItem *> * (^apxOther)(NSArray<UIMenuItem *> *items);  // until it is hidden
@property (nonatomic, weak) id<ApxMenuOwner> apxOwner;  // likewise
@property (nonatomic, weak) UIResponder *apxFrom;       // likewise
- (void)_apxFire:(ApxEditMenuButton *)button;
- (void)_apxNext;
@end

// An item of a UIMenu.
@interface ApxEditMenuItem : UIMenuItem
@property (nonatomic, strong) UIMenuElement *element;
@end
@implementation ApxEditMenuItem
@end
static void collect(UIMenu *menu, NSMutableArray<UIMenuItem *> *into) {
  for (UIMenuElement *e in menu.children) {
    if ([e isKindOfClass:[UIMenu class]]) {
      collect((UIMenu *)e, into);  // a bar has no room for a menu in a menu
      continue;
    }
    if (![e isKindOfClass:[UIAction class]] && ![e isKindOfClass:[UICommand class]]) continue;
    if (((UIAction *)e).attributes & (UIMenuElementAttributesHidden | UIMenuElementAttributesDisabled)) continue;
    ApxEditMenuItem *item = [[ApxEditMenuItem alloc] initWithTitle:e.title action:NULL];
    item.element = e;
    [into addObject:item];
  }
}
void apx_show_edit_menu(UIView *view, CGRect rect, UIResponder *from, id<ApxMenuOwner> owner,
                        UIMenu * (^other)(NSArray<UIMenuElement *> *)) {
  UIMenuController *menu = UIMenuController.sharedMenuController;
  if (menu.menuVisible) [menu setMenuVisible:NO animated:NO];
  menu.apxOwner = owner;
  menu.apxFrom = from;
  menu.apxOther = ^NSArray<UIMenuItem *> *(NSArray<UIMenuItem *> *items) {
    NSMutableArray *suggested = [NSMutableArray array], *out = [NSMutableArray array];
    for (UIMenuItem *i in items)
      [suggested addObject:[UICommand commandWithTitle:i.title image:nil action:i.action propertyList:nil]];
    UIMenu *own = other(suggested);
    if (!own) return items;
    collect(own, out);
    return out;
  };
  [menu showMenuFromView:view rect:rect];
  if (!menu.menuVisible) menu.apxOther = nil, menu.apxOwner = nil, menu.apxFrom = nil;
}
void apx_hide_edit_menu(void) { [UIMenuController.sharedMenuController hideMenu]; }

// Cutting, copying and pasting is the delegate's business; the app's own items are that of the cell, which may be of a
// class with these actions.
@interface ApxCellPress : UILongPressGestureRecognizer <UIGestureRecognizerDelegate>
@end
@implementation ApxCellPress {
  __weak UIView *_cell;
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {  // without a menu the press goes on to select the cell
  _cell = [self.view _apxCellWithMenuAt:[self locationInView:self.view]];
  return _cell != nil;
}
- (void)_apxPressed {
  UIView *list = self.view, *cell = _cell;
  if (self.state != UIGestureRecognizerStateBegan || !cell) return;
  apx_show_edit_menu(cell, cell.bounds, cell, nil, ^UIMenu *(NSArray<UIMenuElement *> *suggested) {
    UIMenuController *menu = UIMenuController.sharedMenuController;
    NSMutableArray *all = [NSMutableArray array];
    for (NSArray<NSString *> *each in @[ @[ @"Cut", @"cut:" ], @[ @"Copy", @"copy:" ], @[ @"Paste", @"paste:" ] ]) {
      SEL action = NSSelectorFromString(each[1]);
      if (![list _apxCell:cell can:action sender:menu]) continue;
      [all addObject:[UIAction actionWithTitle:apx_kit_string(each[0])
                                         image:nil
                                    identifier:nil
                                       handler:^(UIAction *a) { [list _apxCell:cell perform:action sender:menu]; }]];
    }
    for (UIMenuItem *item in menu.menuItems) {
      SEL action = item.action;
      if (!action || ![cell canPerformAction:action withSender:menu] || ![list _apxCell:cell can:action sender:menu])
        continue;
      void (^tell)(UIAction *) = ^(UIAction *a) {
        [UIApplication.sharedApplication sendAction:action to:cell from:menu forEvent:nil];
      };
      [all addObject:[UIAction actionWithTitle:item.title image:nil identifier:nil handler:tell]];
    }
    return [UIMenu menuWithChildren:all];
  });
}
@end
void apx_set_cell_menus(UIView *list, BOOL wanted) {
  ApxCellPress *mine = nil;
  for (UIGestureRecognizer *g in list.gestureRecognizers)
    if ([g isKindOfClass:[ApxCellPress class]]) mine = (ApxCellPress *)g;
  if (!wanted && mine) [list removeGestureRecognizer:mine];
  if (!wanted || mine) return;
  mine = [[ApxCellPress alloc] init];
  [mine addTarget:mine action:@selector(_apxPressed)];
  mine.delegate = mine;
  [list addGestureRecognizer:mine];
}

enum { BAR = 44, ARROW = 9, EDGE = 8 };
@interface ApxEditMenu : UIView {
 @public
  UIView *panel;
  CAShapeLayer *arrow;
}
@end
@implementation ApxEditMenu
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    panel = [[UIView alloc] initWithFrame:CGRectZero];
    panel.layer.cornerRadius = 10;
    panel.clipsToBounds = YES;
    arrow = [CAShapeLayer layer];
    [self.layer addSublayer:arrow];
    [self addSubview:panel];
  }
  return self;
}
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)event {
  UIView *hit = [super hitTest:p withEvent:event];
  if (hit != self) return hit;
  if (event) [UIMenuController.sharedMenuController setMenuVisible:NO animated:YES];
  return nil;
}
@end

@implementation UIMenuController {
  CGRect _rect;
  __weak UIView *_view;
  ApxEditMenu *_menu;
  NSArray<UIMenuItem *> *_shown;
  NSUInteger _first, _next;  // of the titles that are in the bar now, and of those after them
}
@synthesize menuVisible = _visible;
+ (UIMenuController *)sharedMenuController {
  static UIMenuController *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ shared = [[self alloc] init]; });
  return shared;
}
static void post(NSNotificationName name) {
  [NSNotificationCenter.defaultCenter postNotificationName:name object:UIMenuController.sharedMenuController];
}

// Where the search for whoever does what a title says begins. A menu that the app shows here is that of the first
// responder, or of the view where there is none. The others say whose they are; if that has gone, it was in the view.
- (UIResponder *)_apxStart { return _apxOther ? _apxFrom ?: _view : ApxFirstResponder() ?: _view; }
- (NSArray<UIMenuItem *> *)_apxItems {
  static const struct { NSString *__unsafe_unretained title; const char *action; } standard[] = {
    {@"Cut", "cut:"}, {@"Copy", "copy:"}, {@"Paste", "paste:"}, {@"Select", "select:"}, {@"Select All", "selectAll:"},
    {@"Delete", "delete:"}, {@"Bold", "toggleBoldface:"}, {@"Italic", "toggleItalics:"}, {@"Underline", "toggleUnderline:"},
  };
  NSMutableArray *out = [NSMutableArray array];
  UIResponder *first = [self _apxStart];
  for (size_t i = 0; i < sizeof standard / sizeof *standard; i++) {
    SEL action = sel_registerName(standard[i].action);
    if ([first targetForAction:action withSender:self])
      [out addObject:[[UIMenuItem alloc] initWithTitle:apx_kit_string(standard[i].title) action:action]];
  }
  for (UIMenuItem *item in _menuItems)
    if (item.action && [first targetForAction:item.action withSender:self]) [out addObject:item];
  return _apxOther ? _apxOther(out) : out;
}

- (void)_apxFill {
  UIWindow *window = _view.window;
  CGRect at = [_view convertRect:_rect toView:nil];
  CGRect room = CGRectInset(UIEdgeInsetsInsetRect(window.bounds, window.safeAreaInsets), EDGE, EDGE);
  _menu.frame = window.bounds;
  UIColor *back = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
    return [UIColor colorWithWhite:t.userInterfaceStyle == UIUserInterfaceStyleDark ? 0.15 : 0.97 alpha:1];
  }];
  UIView *panel = _menu->panel;
  panel.backgroundColor = back;
  for (UIView *v in panel.subviews) [v removeFromSuperview];
  UIFont *font = [UIFont systemFontOfSize:15];
  double x = 0;
  NSUInteger i = _first;
  for (; i < _shown.count; i++) {
    double w = ceil([_shown[i].title sizeWithAttributes:@{NSFontAttributeName : font}].width) + 28;
    // What follows needs a button of its own.
    double after = i + 1 < _shown.count ? BAR : 0;
    if (i > _first && x + w + after > room.size.width) break;
    [self _apxAdd:_shown[i] font:font at:CGRectMake(x, 0, MIN(w, room.size.width - after), BAR)];
    x += w;
  }
  _next = i < _shown.count ? i : 0;
  if (_next || _first) {
    [self _apxAdd:nil font:font at:CGRectMake(x, 0, BAR, BAR)];
    x += BAR;
  }
  x = MIN(x, room.size.width);
  BOOL above = CGRectGetMinY(at) - ARROW - BAR >= CGRectGetMinY(room);
  UIMenuControllerArrowDirection direction = _apxOwner ? _apxOwner._apxMenuDirection : _arrowDirection;
  if (direction == UIMenuControllerArrowUp) above = NO;
  if (direction == UIMenuControllerArrowDown) above = YES;
  double y = above ? CGRectGetMinY(at) - ARROW - BAR : CGRectGetMaxY(at) + ARROW;
  y = MAX(CGRectGetMinY(room), MIN(y, CGRectGetMaxY(room) - BAR));
  double middle = MAX(CGRectGetMinX(room) + 20, MIN(CGRectGetMidX(at), CGRectGetMaxX(room) - 20));
  double left = MAX(CGRectGetMinX(room), MIN(middle - x / 2, CGRectGetMaxX(room) - x));
  panel.frame = CGRectMake(left, y, x, BAR);
  UIBezierPath *path = [UIBezierPath bezierPath];
  double foot = above ? y + BAR : y;
  [path moveToPoint:CGPointMake(middle - ARROW, foot)];
  [path addLineToPoint:CGPointMake(middle, foot + (above ? ARROW : -ARROW))];
  [path addLineToPoint:CGPointMake(middle + ARROW, foot)];
  _menu->arrow.path = path.CGPath;
  _menu->arrow.fillColor = [back resolvedColorWithTraitCollection:window.traitCollection].CGColor;
}
- (void)_apxAdd:(UIMenuItem *)item font:(UIFont *)font at:(CGRect)frame {
  ApxEditMenuButton *b = [[ApxEditMenuButton alloc] initWithFrame:frame];
  b.item = item;
  [b addTarget:self action:item ? @selector(_apxFire:) : @selector(_apxNext)
      forControlEvents:UIControlEventTouchUpInside];
  if (item) {
    UILabel *label = [[UILabel alloc] initWithFrame:b.bounds];
    label.text = item.title;
    label.font = font;
    label.textAlignment = NSTextAlignmentCenter;
    label.isAccessibilityElement = NO;
    [b addSubview:label];
  } else {
    UIImageView *more = [[UIImageView alloc] initWithFrame:b.bounds];
    more.image = apx_glyph(ApxGlyphChevronForward, 14);
    more.contentMode = UIViewContentModeCenter;
    more.tintColor = UIColor.labelColor;
    [b addSubview:more];
  }
  if (frame.origin.x > 0) {
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0.5, BAR)];
    line.backgroundColor = UIColor.separatorColor;
    line.userInteractionEnabled = NO;
    [b addSubview:line];
  }
  [_menu->panel addSubview:b];
}
- (void)_apxNext {
  _first = _next;
  [self _apxFill];
  post(UIMenuControllerMenuFrameDidChangeNotification);
}
- (void)_apxFire:(ApxEditMenuButton *)button {
  SEL action = button.item.action;
  UIView *view = _view;
  UIResponder *first = [self _apxStart];
  [self setMenuVisible:NO animated:YES];
  if ([button.item isKindOfClass:[ApxEditMenuItem class]]) {
    UIMenuElement *e = ((ApxEditMenuItem *)button.item).element;
    if ([e isKindOfClass:[UIAction class]]) return [(UIAction *)e _apxPerformWithSender:view];
    action = ((UICommand *)e).action;
  }
  id target = [first targetForAction:action withSender:self];
  if (!target) return;  // it would go to the first responder, which has not offered it
  [UIApplication.sharedApplication sendAction:action to:target from:self forEvent:nil];
}

- (void)setMenuVisible:(BOOL)visible { [self setMenuVisible:visible animated:NO]; }
- (void)setMenuVisible:(BOOL)visible animated:(BOOL)animated {
  if (visible == _visible) return;
  if (visible) {
    if (!_view.window) return;
    _shown = [self _apxItems];
    if (!_shown.count) return;  // nothing to offer: no menu
    post(UIMenuControllerWillShowMenuNotification);
    [_apxOwner _apxMenuWillShow];
    _visible = YES;
    _first = 0;
    [_menu removeFromSuperview];
    _menu = [[ApxEditMenu alloc] initWithFrame:_view.window.bounds];
    [_view.window addSubview:_menu];
    [self _apxFill];
    post(UIMenuControllerMenuFrameDidChangeNotification);
    post(UIMenuControllerDidShowMenuNotification);
    return;
  }
  post(UIMenuControllerWillHideMenuNotification);
  id<ApxMenuOwner> owner = _apxOwner;
  _apxOwner = nil;
  [owner _apxMenuWillHide];
  _visible = NO;
  _shown = nil;  // there is one controller, and what the titles do may hold a whole page
  _apxOther = nil;
  _apxFrom = nil;
  ApxEditMenu *menu = _menu;
  _menu = nil;
  menu.userInteractionEnabled = NO;
  void (^gone)(BOOL) = ^(BOOL done) {
    [menu removeFromSuperview];
    post(UIMenuControllerDidHideMenuNotification);
  };
  if (animated) [UIView animateWithDuration:0.15 animations:^{ menu.alpha = 0; } completion:gone];
  else gone(YES);
}
- (void)setTargetRect:(CGRect)rect inView:(UIView *)view {
  _rect = rect;
  _view = view;
  if (_visible && view.window) [self _apxFill];
}
- (void)showMenuFromView:(UIView *)view rect:(CGRect)rect {
  [self setTargetRect:rect inView:view];
  [self setMenuVisible:YES animated:YES];
}
- (void)hideMenuFromView:(UIView *)view {
  if (view == _view) [self hideMenu];
}
- (void)hideMenu { [self setMenuVisible:NO animated:YES]; }
- (void)update {
  if (!_visible) return;
  _shown = [self _apxItems];
  if (!_shown.count) return [self setMenuVisible:NO animated:NO];
  if (_first >= _shown.count) _first = 0;
  [self _apxFill];
}
- (void)setMenuItems:(NSArray<UIMenuItem *> *)items { _menuItems = items.count ? [items copy] : nil; }
- (CGRect)menuFrame { return _visible ? [_menu->panel convertRect:_menu->panel.bounds toView:nil] : CGRectZero; }
@end
