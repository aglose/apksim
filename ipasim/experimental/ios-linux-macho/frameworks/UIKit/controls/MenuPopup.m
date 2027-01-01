// Menus of buttons, bar items and long presses: a list over the window, whose rows are ordinary views for touches.
#import "Controls_Private.h"
#import "TitleMenu_Private.h"
UIResponder *ApxFirstResponder(void);
@interface UIWindowSceneActivationAction ()
- (UIAction *)_apxAlternate;
@end

@interface UIMenuElement (ApxLoad)
- (void)_apxLoad:(void (^)(NSArray<UIMenuElement *> *))done from:(UIResponder *)first;
@end
@interface UIContextMenuConfiguration (ApxMenu)
- (UIMenu *)_apxMenu;
@end

@interface ApxMenuRow : UIControl
@property(nonatomic, strong) UIMenuElement *element;
@end
@implementation ApxMenuRow
- (BOOL)_apxActsOnTap { return YES; }
- (void)setHighlighted:(BOOL)on {
  [super setHighlighted:on];
  self.backgroundColor = on ? UIColor.tertiarySystemFillColor : nil;
}
- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityLabel { return _element.title; }
- (UIAccessibilityTraits)accessibilityTraits {
  BOOL on = [_element isKindOfClass:[UIAction class]] && ((UIAction *)_element).state == UIMenuElementStateOn;
  return UIAccessibilityTraitButton | (on ? UIAccessibilityTraitSelected : 0) |
         (self.enabled ? 0 : UIAccessibilityTraitNotEnabled);
}
@end

@interface ApxMenuLine : NSObject {  // elements next to one another
 @public
  NSArray<UIMenuElement *> *all;
  UIMenuElementSize size;
  BOOL scrolls;
}
@end
@implementation ApxMenuLine
- (instancetype)initWithElements:(NSArray *)elements size:(UIMenuElementSize)s scrolls:(BOOL)does {
  if ((self = [super init])) all = elements, size = s, scrolls = does;
  return self;
}
@end

@interface ApxDocumentDrag : NSObject <UIDragInteractionDelegate>
@property(nonatomic, copy) NSArray<UIDragItem *> * (^items)(id<UIDragSession>);
@property(nonatomic, copy) void (^began)(void), (^ended)(void);
@end
@implementation ApxDocumentDrag
- (NSArray<UIDragItem *> *)dragInteraction:(UIDragInteraction *)interaction itemsForBeginningSession:(id<UIDragSession>)session { return _items(session); }
- (void)dragInteraction:(UIDragInteraction *)interaction sessionDidMove:(id<UIDragSession>)session { if (_began) _began(), _began = nil; }
- (void)dragInteraction:(UIDragInteraction *)interaction session:(id<UIDragSession>)session didEndWithOperation:(UIDropOperation)operation { _ended(); }
@end

@interface ApxMenuAnimator : NSObject <UIContextMenuInteractionAnimating>
@end
@implementation ApxMenuAnimator {
  NSMutableArray *_animations, *_completions;
}
- (UIViewController *)previewViewController { return nil; }
- (void)addAnimations:(void (^)(void))animations {
  if (!_animations) _animations = [NSMutableArray array];
  [_animations addObject:[animations copy]];
}
- (void)addCompletion:(void (^)(void))completion {
  if (!_completions) _completions = [NSMutableArray array];
  [_completions addObject:[completion copy]];
}
- (void)_apxRun {
  if (!_animations && !_completions) return;
  [UIView animateWithDuration:0.15 animations:^{
    for (void (^does)(void) in self->_animations) does();
  } completion:^(BOOL done) {
    for (void (^does)(void) in self->_completions) does();
  }];
}
@end

@interface ApxMenuPopup : UIView
@property(nonatomic, copy) void (^told)(BOOL shows, id<UIContextMenuInteractionAnimating> animator);
@property(nonatomic) UIContextMenuConfigurationElementOrder order;
@end
@implementation ApxMenuPopup {
  UIView *_panel;
  UIScrollView *_scroll;
  NSMutableArray<UIMenu *> *_path;
  CGRect _from;
  id _source;
  void (^_chosen)(UIAction *);
  UIResponder *_first;  // where the responders begin that commands are for
  UIDocumentProperties *_document;
  UIView *_head;  // what is known of the document
  id<UIDragInteractionDelegate> _dragger;
  NSMapTable<UIMenuElement *, id> *_loaded;  // what deferred elements gave this popup, or NSNull while they are asked: once each time that it is shown
}
- (instancetype)initWithMenu:(UIMenu *)menu
                      source:(UIView *)source
                        from:(CGRect)from
                       order:(UIContextMenuConfigurationElementOrder)order
                  responders:(UIResponder *)first
                    document:(UIDocumentProperties *)document
                      chosen:(void (^)(UIAction *))chosen {
  UIWindow *window = source.window;
  if ((self = [super initWithFrame:window.bounds])) {
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _path = [NSMutableArray arrayWithObject:menu];
    // SwiftUI's documentation says what the automatic order is on iOS: fixed where the content scrolls, else what is first is next to the finger.
    for (UIView *v = source.superview; v && order == UIContextMenuConfigurationElementOrderAutomatic; v = v.superview)
      if ([v isKindOfClass:[UIScrollView class]] && ((UIScrollView *)v).scrollEnabled) order = UIContextMenuConfigurationElementOrderFixed;
    _order = order;
    _source = source;
    _from = from;
    _chosen = [chosen copy];
    _first = first ?: source;
    _document = document;
    // Of the part of the screen that the source is in. Its own semanticContentAttribute is about where it puts its picture and title.
    UITraitEnvironmentLayoutDirection direction = source.traitCollection.layoutDirection;
    if (self.traitCollection.layoutDirection != direction) ApxViewSetDirection(self, direction);
    _panel = [[UIView alloc] initWithFrame:CGRectZero];
    _panel.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
      return [UIColor colorWithWhite:t.userInterfaceStyle == UIUserInterfaceStyleDark ? 0.15 : 0.97 alpha:0.98];
    }];
    _panel.layer.cornerRadius = 13;
    _panel.clipsToBounds = YES;
    _scroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
    _scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [_panel addSubview:_scroll];
    [self addSubview:_panel];
    [window addSubview:self];
    [self _apxFill];
  }
  return self;
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (!CGRectContainsPoint(_panel.frame, [touches.anyObject locationInView:self])) [self _apxClose];
}
- (void)setTold:(void (^)(BOOL, id<UIContextMenuInteractionAnimating>))told {
  _told = [told copy];
  [self _apxTell:YES];
}
- (void)_apxTell:(BOOL)shows {
  if (!_told) return;
  ApxMenuAnimator *a = [ApxMenuAnimator new];
  _told(shows, a);
  [a _apxRun];
  if (!shows) _told = nil;
}
- (void)_apxClose {
  [self _apxTell:NO];
  UIView *source = _source;
  if ([source isKindOfClass:[UIControl class]] && [source respondsToSelector:@selector(_apxMenuClosed)])
    [(id)source _apxMenuClosed];
  [UIView animateWithDuration:0.15
      animations:^{
        self.alpha = 0;
      }
      completion:^(BOOL done) {
        [self removeFromSuperview];
      }];
  self.userInteractionEnabled = NO;
}
- (void)_apxMenuClosed {}

- (void)_apxCollect:(UIMenu *)menu into:(NSMutableArray *)rows {
  for (__strong UIMenuElement *e in menu.children) {
    if ([e isKindOfClass:[UIWindowSceneActivationAction class]] && !(e = [(UIWindowSceneActivationAction *)e _apxAlternate])) continue;
    if (([e isKindOfClass:[UIAction class]] || [e isKindOfClass:[UICommand class]]) && ((UIAction *)e).attributes & UIMenuElementAttributesHidden) continue;
    // Documented: a command that no responder can carry out is not in the menu.
    if ([e isKindOfClass:[UICommand class]] && ![_first targetForAction:((UICommand *)e).action withSender:e]) continue;
    if ([e isKindOfClass:[UIMenu class]] && ((UIMenu *)e).options & UIMenuOptionsDisplayInline) {
      if (rows.count && rows.lastObject != NSNull.null) [rows addObject:NSNull.null];
      if (![self _apxCollectBeside:(UIMenu *)e into:rows]) [self _apxCollect:(UIMenu *)e into:rows];
      [rows addObject:NSNull.null];
    } else if ([e isKindOfClass:[UIDeferredMenuElement class]]) {
      if (!_loaded) _loaded = [NSMapTable strongToStrongObjectsMapTable];
      id had = [_loaded objectForKey:e];
      if (had) {
        if (had != NSNull.null) [self _apxCollect:[UIMenu menuWithChildren:had] into:rows];
        continue;
      }
      [_loaded setObject:NSNull.null forKey:e];
      __block BOOL now = YES;
      __weak ApxMenuPopup *weak = self;
      [e _apxLoad:^(NSArray<UIMenuElement *> *elements) {
        [weak _apxKeep:elements of:e];
        if (now) return (void)[self _apxCollect:[UIMenu menuWithChildren:elements] into:rows];
        dispatch_async(dispatch_get_main_queue(), ^{
          ApxMenuPopup *p = weak;
          if (!p || !p.superview) return;
          UIMenu *shown = p->_path.lastObject;
          NSMutableArray *all = [shown.children mutableCopy];
          NSUInteger at = [all indexOfObjectIdenticalTo:e];
          if (at == NSNotFound) return;
          [all replaceObjectsInRange:NSMakeRange(at, 1) withObjectsFromArray:elements];
          p->_path[p->_path.count - 1] = [shown menuByReplacingChildren:all];
          [p _apxFill];
        });
      } from:ApxFirstResponder() ?: _first];
      now = NO;
    } else {
      [rows addObject:e];
    }
  }
}
- (void)_apxKeep:(NSArray<UIMenuElement *> *)elements of:(UIMenuElement *)deferred { [_loaded setObject:[elements copy] ?: @[] forKey:deferred]; }
// The children side by side, as an array in one row. Documented: at most three of the medium size or four of the small one, and the others are full rows.
- (BOOL)_apxCollectBeside:(UIMenu *)menu into:(NSMutableArray *)rows {
  BOOL palette = menu.options & UIMenuOptionsDisplayAsPalette;
  UIMenuElementSize size = menu.preferredElementSize;
  if (!palette && size != UIMenuElementSizeSmall && size != UIMenuElementSizeMedium) return NO;
  NSUInteger most = palette ? NSUIntegerMax : size == UIMenuElementSizeMedium ? 3 : 4;
  NSMutableArray *all = [NSMutableArray array], *line = [NSMutableArray array];
  [self _apxCollect:[UIMenu menuWithChildren:menu.children] into:all];
  for (id e in [all copy]) {
    if (e == NSNull.null || line.count == most) break;
    [line addObject:e];
    [all removeObjectAtIndex:0];
  }
  if (!line.count) return NO;
  [rows addObject:[[ApxMenuLine alloc] initWithElements:line size:palette ? UIMenuElementSizeSmall : size scrolls:palette]];
  [rows addObjectsFromArray:all];
  return YES;
}
- (void)_apxFill {
  [self _apxFillReversed:NO];
  // Over what was touched, the first one is at the bottom.
  if (_order != UIContextMenuConfigurationElementOrderFixed && _panel.frame.origin.y < _from.origin.y && CGRectGetMaxY(_panel.frame) <= CGRectGetMinY(_from)) [self _apxFillReversed:YES];
}
- (void)_apxFillReversed:(BOOL)reversed {
  for (UIView *v in _scroll.subviews) [v removeFromSuperview];
  UIMenu *menu = _path.lastObject;
  NSMutableArray *rows = [NSMutableArray array];
  if (![self _apxCollectBeside:menu into:rows]) [self _apxCollect:menu into:rows];
  while (rows.lastObject == NSNull.null) [rows removeLastObject];
  if (reversed) rows = [rows.reverseObjectEnumerator.allObjects mutableCopy];
  double w = 250, y = 0;
  BOOL rtl = apx_right_to_left(self);
  BOOL marks = NO;
  for (id e in rows) marks |= ([e isKindOfClass:[UIAction class]] || [e isKindOfClass:[UICommand class]]) && ((UIAction *)e).state != UIMenuElementStateOff;
  if (_document && _path.count == 1) {
    if (!_head) _head = [self _apxHeadOf:_document width:w];
    [_scroll addSubview:_head];
    y = CGRectGetMaxY(_head.frame);
  }
  if (menu.title.length) {
    UILabel *head = [self _apxText:menu.title style:UIFontTextStyleFootnote color:UIColor.secondaryLabelColor
                                at:CGRectMake(16, y, w - 32, 30)];
    [_scroll addSubview:head];
    y = CGRectGetMaxY(head.frame);
  }
  for (NSUInteger i = 0; i < rows.count; i++) {
    id e = rows[i];
    if (e == NSNull.null) {
      UIView *gap = [[UIView alloc] initWithFrame:CGRectMake(0, y, w, 8)];
      gap.backgroundColor = UIColor.tertiarySystemFillColor;
      [_scroll addSubview:gap];
      y += 8;
      continue;
    }
    if ([e isKindOfClass:[ApxMenuLine class]]) {
      y += [self _apxAddLine:e at:y width:w line:i + 1 < rows.count && rows[i + 1] != NSNull.null];
      continue;
    }
    y += [self _apxAddRow:e at:y width:w marks:marks line:i + 1 < rows.count && rows[i + 1] != NSNull.null];
  }
  if (rtl)
    for (UIView *row in _scroll.subviews)  // the marks are on the right then, and the pictures on the left
      for (UIView *v in [row isKindOfClass:[ApxMenuRow class]] ? row.subviews : @[ row ])
        v.frame = CGRectOffset(v.frame, w - CGRectGetMaxX(v.frame) - v.frame.origin.x, 0);
  _scroll.contentSize = CGSizeMake(w, y);
  [self _apxPlace:CGSizeMake(w, y)];
  if (reversed) _scroll.contentOffset = CGPointMake(0, MAX(0, y - _scroll.bounds.size.height));
}
// Pictures next to one another, with their titles below in the medium size. UNDOCUMENTED: the sizes; a palette scrolls sideways when it is too wide.
- (double)_apxAddLine:(ApxMenuLine *)l at:(double)y width:(double)w line:(BOOL)under {
  double h = l->size == UIMenuElementSizeMedium ? 64 : 48, each = l->scrolls ? MAX(48, w / l->all.count) : w / l->all.count, x = 0;
  UIScrollView *row = [[UIScrollView alloc] initWithFrame:CGRectMake(0, y, w, h)];
  row.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  row.showsHorizontalScrollIndicator = NO;
  BOOL rtl = apx_right_to_left(self);
  for (UIMenuElement *e in rtl ? l->all.reverseObjectEnumerator.allObjects : l->all) {
    UIAction *action = [e isKindOfClass:[UIAction class]] ? (UIAction *)e : nil;
    BOOL off = action.attributes & UIMenuElementAttributesDisabled, red = action.attributes & UIMenuElementAttributesDestructive, on = action.state == UIMenuElementStateOn;
    UIColor *color = off ? UIColor.tertiaryLabelColor : red ? UIColor.systemRedColor : on && !action._apxSelectedImage ? self.tintColor : UIColor.labelColor;
    ApxMenuRow *one = [[ApxMenuRow alloc] initWithFrame:CGRectMake(x, 0, each, h)];
    one.element = e;
    one.enabled = !off;
    [one addTarget:self action:@selector(_apxTapped:) forControlEvents:UIControlEventTouchUpInside];
    BOOL words = l->size == UIMenuElementSizeMedium || !e.image;
    if (e.image) {
      UIImageView *v = [[UIImageView alloc] initWithFrame:CGRectMake((each - 28) / 2, words ? 8 : (h - 28) / 2, 28, 28)];
      v.contentMode = e.image.size.width <= 28 && e.image.size.height <= 28 ? UIViewContentModeCenter : UIViewContentModeScaleAspectFit;
      v.image = on && action._apxSelectedImage ? action._apxSelectedImage : e.image;
      v.tintColor = color;
      [one addSubview:v];
    }
    if (words) {
      UILabel *t = [[UILabel alloc] initWithFrame:e.image ? CGRectMake(4, 38, each - 8, 18) : CGRectMake(4, 0, each - 8, h)];
      t.text = e.title;
      t.font = [UIFont preferredFontForTextStyle:e.image ? UIFontTextStyleCaption1 : UIFontTextStyleBody];
      t.textColor = color;
      t.textAlignment = NSTextAlignmentCenter;
      t.adjustsFontSizeToFitWidth = YES;
      t.minimumScaleFactor = .7;
      [one addSubview:t];
    }
    if (on && !action._apxSelectedImage) {  // the app has a picture for a chosen one
      UIView *mark = [[UIView alloc] initWithFrame:CGRectMake((each - 40) / 2, (h - 40) / 2, 40, 40)];
      mark.backgroundColor = UIColor.tertiarySystemFillColor;
      mark.layer.cornerRadius = 8;
      mark.userInteractionEnabled = NO;
      [one insertSubview:mark atIndex:0];
    }
    [row addSubview:one];
    x += each;
  }
  row.contentSize = CGSizeMake(x, h);
  row.scrollEnabled = x > w + .5;
  if (rtl) row.contentOffset = CGPointMake(x - w, 0);
  if (under) {
    UIView *edge = [[UIView alloc] initWithFrame:CGRectMake(0, y + h - .5, w, .5)];
    edge.backgroundColor = UIColor.separatorColor;
    [_scroll addSubview:row];
    [_scroll addSubview:edge];
  } else [_scroll addSubview:row];
  return h;
}
// The preview, the name, the kind and the size of the document, and a button that shares it. UNDOCUMENTED: where they are and how large.
- (UIView *)_apxHeadOf:(UIDocumentProperties *)document width:(double)w {
  UIView *head = [[UIView alloc] initWithFrame:CGRectZero];
  BOOL shares = document.activityViewControllerProvider || document._apxShares;
  UIImageView *picture = [[UIImageView alloc] initWithFrame:CGRectMake(12, 12, 48, 48)];
  picture.contentMode = UIViewContentModeScaleAspectFit;
  picture.accessibilityLabel = @"Preview";
  [document _apxPicture:^(UIImage *image) { picture.image = image; }];
  if (document.dragItemsProvider) {
    __weak ApxMenuPopup *weak = self;
    ApxDocumentDrag *drag = [[ApxDocumentDrag alloc] init];
    drag.items = document.dragItemsProvider;
    drag.began = ^{ weak.alpha = 0, weak.userInteractionEnabled = NO; };  // out of the way of the places to drop it at, and there until the end for the drag's sake
    drag.ended = ^{ [weak _apxClose]; };
    _dragger = drag;
    picture.userInteractionEnabled = YES;
    UIDragInteraction *interaction = [[UIDragInteraction alloc] initWithDelegate:drag];
    interaction.enabled = YES;
    [picture addInteraction:interaction];
  }
  [head addSubview:picture];
  double room = w - 72 - (shares ? 52 : 12);
  UILabel *name = [self _apxText:document._apxName style:UIFontTextStyleHeadline color:UIColor.labelColor at:CGRectMake(72, 14, room, 22)];
  UILabel *about = [self _apxText:document._apxAbout style:UIFontTextStyleFootnote color:UIColor.secondaryLabelColor
                               at:CGRectMake(72, CGRectGetMaxY(name.frame), room, 18)];
  [head addSubview:name];
  [head addSubview:about];
  double h = MAX(72, CGRectGetMaxY(about.frame) + 12);
  if (shares) {
    UIButton *share = [UIButton buttonWithType:UIButtonTypeSystem];
    share.frame = CGRectMake(w - 52, (h - 44) / 2, 44, 44);
    [share setImage:[UIImage systemImageNamed:@"square.and.arrow.up"] forState:UIControlStateNormal];
    share.accessibilityLabel = @"Share";
    [share addTarget:self action:@selector(_apxShare) forControlEvents:UIControlEventTouchUpInside];
    [head addSubview:share];
  }
  UIView *under = [[UIView alloc] initWithFrame:CGRectMake(0, h, w, 8)];
  under.backgroundColor = UIColor.tertiarySystemFillColor;
  [head addSubview:under];
  head.frame = CGRectMake(0, 0, w, h + 8);
  return head;
}
- (void)_apxShare {
  if (_document._apxShares) {
    void (^share)(UIView *) = _document._apxShares;
    [self _apxClose];
    return share(_source);
  }
  UIActivityViewController *sheet = _document.activityViewControllerProvider ? _document.activityViewControllerProvider() : nil;
  UIView *source = _source;
  UIViewController *top = source.window.rootViewController;
  [self _apxClose];
  while (top.presentedViewController) top = top.presentedViewController;
  if (!sheet || !top) return;
  sheet.popoverPresentationController.sourceView = source;
  sheet.popoverPresentationController.sourceRect = source.bounds;
  [top presentViewController:sheet animated:YES completion:nil];
}
// As high as its lines are at the text size of the user, and at least as `r`.
// UNDOCUMENTED: into how many lines a long title goes when the menu does not say: here all of it is shown.
- (UILabel *)_apxText:(NSString *)text style:(UIFontTextStyle)style color:(UIColor *)color at:(CGRect)r {
  UILabel *l = [[UILabel alloc] initWithFrame:r];
  l.text = text;
  l.font = [UIFont preferredFontForTextStyle:style compatibleWithTraitCollection:self.traitCollection];
  l.textColor = color;
  l.numberOfLines = _path.lastObject.displayPreferences.maximumNumberOfTitleLines;
  r.size.height = MAX(r.size.height, [l sizeThatFits:CGSizeMake(r.size.width, 1e5)].height);
  l.frame = r;
  return l;
}
- (double)_apxAddRow:(UIMenuElement *)e at:(double)y width:(double)w marks:(BOOL)marks line:(BOOL)line {
  // A command has the attributes and the state of an action, but no picture for being chosen.
  UIAction *action = [e isKindOfClass:[UIAction class]] || [e isKindOfClass:[UICommand class]] ? (UIAction *)e : nil;
  BOOL off = action.attributes & UIMenuElementAttributesDisabled,
       red = action.attributes & UIMenuElementAttributesDestructive;
  UIColor *color = off ? UIColor.tertiaryLabelColor : red ? UIColor.systemRedColor : UIColor.labelColor;
  double left = marks ? 34 : 16;
  ApxMenuRow *row = [[ApxMenuRow alloc] initWithFrame:CGRectZero];
  row.element = e;
  row.enabled = !off;
  [row addTarget:self action:@selector(_apxTapped:) forControlEvents:UIControlEventTouchUpInside];
  UILabel *title = [self _apxText:e.title style:UIFontTextStyleBody color:color
                               at:CGRectMake(left, e.subtitle.length ? 9 : 11, w - left - 48, 22)];
  [row addSubview:title];
  double h = CGRectGetMaxY(title.frame) + 11;
  if (e.subtitle.length) {
    UILabel *more = [self _apxText:e.subtitle style:UIFontTextStyleFootnote color:UIColor.secondaryLabelColor
                                at:CGRectMake(left, CGRectGetMaxY(title.frame), w - left - 48, 18)];
    [row addSubview:more];
    h = CGRectGetMaxY(more.frame) + 9;
  }
  row.frame = CGRectMake(0, y, w, h);
  UIImage *image = action ? (action.state == UIMenuElementStateOn && [e isKindOfClass:[UIAction class]] ? action._apxSelectedImage : nil) ?: action.image : e.image ?: apx_glyph(ApxGlyphChevronForward, 14);
  if (image) {
    UIImageView *v = [[UIImageView alloc] initWithFrame:CGRectMake(w - 44, (h - 28) / 2, 28, 28)];
    v.contentMode = UIViewContentModeScaleAspectFit;
    if (image.size.width <= 28 && image.size.height <= 28) v.contentMode = UIViewContentModeCenter;
    v.image = image;
    v.tintColor = color;
    [row addSubview:v];
  }
  if (action.state != UIMenuElementStateOff) {
    UIImageView *v = [[UIImageView alloc] initWithFrame:CGRectMake(10, (h - 18) / 2, 18, 18)];
    v.image = apx_glyph(action.state == UIMenuElementStateOn ? ApxGlyphCheck : ApxGlyphMinus, 14);
    v.contentMode = UIViewContentModeCenter;
    v.tintColor = color;
    [row addSubview:v];
  }
  if (line) {
    UIView *under = [[UIView alloc] initWithFrame:CGRectMake(0, h - 0.5, w, 0.5)];
    under.backgroundColor = UIColor.separatorColor;
    under.userInteractionEnabled = NO;
    [row addSubview:under];
  }
  [_scroll addSubview:row];
  return h;
}
- (void)_apxPlace:(CGSize)size {
  CGRect room = CGRectInset(UIEdgeInsetsInsetRect(self.bounds, self.superview.safeAreaInsets), 8, 8);
  double under = CGRectGetMaxY(room) - CGRectGetMaxY(_from) - 8, over = _from.origin.y - room.origin.y - 8;
  BOOL below = under >= size.height || under >= over;
  double h = MIN(size.height, MAX(88, below ? under : over));
  double x = CGRectGetMidX(_from) < CGRectGetMidX(room) ? _from.origin.x : CGRectGetMaxX(_from) - size.width;
  // UNDOCUMENTED: a menu of something short in the middle of the screen, such as the title in a bar, is in the middle.
  if (_from.size.width < size.width && fabs(CGRectGetMidX(_from) - CGRectGetMidX(room)) < 20)
    x = CGRectGetMidX(_from) - size.width / 2;
  x = MAX(room.origin.x, MIN(x, CGRectGetMaxX(room) - size.width));
  _panel.frame = CGRectMake(x, below ? CGRectGetMaxY(_from) + 8 : _from.origin.y - 8 - h, size.width, h);
  _scroll.frame = _panel.bounds;
  _scroll.contentOffset = CGPointZero;
}
- (void)_apxTapped:(ApxMenuRow *)row {
  UIMenuElement *e = row.element;
  if ([e isKindOfClass:[UIMenu class]]) {
    [_path addObject:(UIMenu *)e];
    [self _apxFill];
    return;
  }
  if ([e isKindOfClass:[UICommand class]]) {
    id target = [_first targetForAction:((UICommand *)e).action withSender:e];
    [self _apxClose];
    if (target) [UIApplication.sharedApplication sendAction:((UICommand *)e).action to:target from:e forEvent:nil];
    return;
  }
  if (![e isKindOfClass:[UIAction class]]) return;
  UIAction *action = (UIAction *)e;
  UIMenu *menu = [self _apxHolderOf:e in:_path.lastObject] ?: _path.lastObject;
  if (menu.options & UIMenuOptionsSingleSelection)
    for (UIMenuElement *other in menu.children)
      if ([other isKindOfClass:[UIAction class]])
        ((UIAction *)other).state = other == e ? UIMenuElementStateOn : UIMenuElementStateOff;
  void (^chosen)(UIAction *) = _chosen;
  id source = _source;
  BOOL stays = action.attributes & UIMenuElementAttributesKeepsMenuPresented;
  if (!stays) [self _apxClose];
  if (chosen) chosen(action);
  [action _apxPerformWithSender:source];
}
// The menu, among those that stand in this one, that an element is of.
- (UIMenu *)_apxHolderOf:(UIMenuElement *)e in:(UIMenu *)menu {
  if ([menu.children indexOfObjectIdenticalTo:e] != NSNotFound) return menu;
  for (UIMenuElement *m in menu.children) {
    if (![m isKindOfClass:[UIMenu class]] || !(((UIMenu *)m).options & UIMenuOptionsDisplayInline)) continue;
    UIMenu *found = [self _apxHolderOf:e in:(UIMenu *)m];
    if (found) return found;
  }
  return nil;
}
@end

void apx_show_menu(UIMenu *menu, UIView *source, void (^chosen)(UIAction *)) { apx_show_menu_ordered(menu, source, UIContextMenuConfigurationElementOrderAutomatic, chosen); }
void apx_show_menu_ordered(UIMenu *menu, UIView *source, NSInteger order, void (^chosen)(UIAction *)) {
  if (!menu || !source.window) return;
  [source.window endEditing:NO];
  (void)[[ApxMenuPopup alloc] initWithMenu:menu
                                    source:source
                                      from:[source convertRect:source.bounds toView:nil]
                                     order:order
                                responders:nil
                                  document:nil
                                    chosen:chosen];
}
void apx_show_menu_beside(UIMenu *menu, UIView *source, CGRect rect, void (^shown)(BOOL, id<UIContextMenuInteractionAnimating>)) {
  if (!menu || !source.window) return;
  ApxMenuPopup *p = [[ApxMenuPopup alloc] initWithMenu:menu source:source from:[source convertRect:rect toView:nil]
                                                 order:UIContextMenuConfigurationElementOrderAutomatic responders:nil document:nil chosen:nil];
  p.told = shown;
}
void apx_show_title_menu(UIMenu *menu, UIView *source, UIResponder *first, UIDocumentProperties *document) {
  if (!source.window) return;
  (void)[[ApxMenuPopup alloc] initWithMenu:menu ?: [UIMenu menuWithChildren:@[]]
                                    source:source
                                      from:[source convertRect:source.bounds toView:nil]
                                     order:UIContextMenuConfigurationElementOrderFixed
                                responders:first
                                  document:document
                                    chosen:nil];
}

// ---- Long presses ----

@implementation UIView (ApxMenu)
- (CGRect)_apxMenuPlace:(CGPoint)p {
  BOOL small = self.bounds.size.height < self.window.bounds.size.height / 2;
  return small ? self.bounds : CGRectMake(p.x, p.y, 0, 0);
}
@end

@interface UIContextMenuInteraction (ApxPress) <UIGestureRecognizerDelegate>
@end

@implementation UIContextMenuInteraction {
  UIContextMenuConfiguration *_next;
  UILongPressGestureRecognizer *_press;
  __weak ApxMenuPopup *_shown;
}
- (instancetype)initWithDelegate:(id<UIContextMenuInteractionDelegate>)delegate {
  if ((self = [super init])) _delegate = delegate;
  return self;
}
- (void)willMoveToView:(UIView *)view {
  if (_press) [_press.view removeGestureRecognizer:_press];
  _press = nil;
}
- (void)didMoveToView:(UIView *)view {
  _view = view;
  if (!view) return;
  _press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_apxPressed:)];
  _press.delegate = self;
  [view addGestureRecognizer:_press];
}
// As documented, without a configuration it does not begin, and leaves the touch to an interaction further in or out.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)press {
  UIView *view = _view;
  if (!view.window) return NO;
  _next = [_delegate contextMenuInteraction:self configurationForMenuAtLocation:[press locationInView:view]];
  return _next != nil;
}
- (void)_apxPressed:(UILongPressGestureRecognizer *)press {
  UIView *view = _view;
  if (press.state != UIGestureRecognizerStateBegan || !view.window) return;
  CGPoint p = [press locationInView:view];
  UIMenu *menu = [_next _apxMenu];
  UIContextMenuConfiguration *shown = _next;
  UIContextMenuConfigurationElementOrder order = _next.preferredMenuElementOrder;
  _next = nil;
  if (!menu) return;  // one with a preview alone, which is not shown here: the press is over with it, and is no tap
  ApxMenuPopup *popup = [[ApxMenuPopup alloc] initWithMenu:menu
                                                    source:view
                                                      from:[view convertRect:[view _apxMenuPlace:p] toView:nil]
                                                     order:order
                                                responders:nil
                                                  document:nil
                                                    chosen:nil];
  _shown = popup;
  __weak UIContextMenuInteraction *weak = self;
  popup.told = ^(BOOL shows, id<UIContextMenuInteractionAnimating> animator) {
    UIContextMenuInteraction *me = weak;
    id<UIContextMenuInteractionDelegate> d = me.delegate;
    if (shows && [d respondsToSelector:@selector(contextMenuInteraction:willDisplayMenuForConfiguration:animator:)])
      [d contextMenuInteraction:me willDisplayMenuForConfiguration:shown animator:animator];
    if (!shows && [d respondsToSelector:@selector(contextMenuInteraction:willEndForConfiguration:animator:)])
      [d contextMenuInteraction:me willEndForConfiguration:shown animator:animator];
  };
}
- (void)dismissMenu { [_shown _apxClose]; }
@end
