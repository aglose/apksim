#import "VC_Private.h"

@interface UIAlertAction () {
 @public
  void (^_handler)(UIAlertAction *);
  // Private on iOS as well, but many apps set them with setValue:forKey:.
  UIColor *_titleTextColor, *_imageTintColor;
  UIImage *_image;
  NSTextAlignment _titleTextAlignment;
  BOOL _checked;
  __weak UIAlertController *_controller;
}
// Inspectors such as FLEX look these up as properties.
@property(nonatomic, strong) UIImage *image;
@property(nonatomic, strong) UIColor *titleTextColor, *imageTintColor;
@property(nonatomic, copy) NSString *keyCommandInput;
@property(nonatomic, readonly, weak) UIAlertController *_alertController;
@property(nonatomic, readonly) BOOL _isPreferred;
@end
@interface UIAlertController () {
 @public
  NSMutableArray<UIAlertAction *> *_all;
  UIAlertAction *_chosen;
  void (^_choosing)(UIAlertAction *);
}
@property(nonatomic, strong) UIImage *image;  // private on iOS too
- (UIAlertAction *)_apxCancelAction;
- (void)_apxChoose:(UIAlertAction *)action;
- (CGRect)_apxFrameIn:(UIView *)container;
- (void)_apxActionChanged;
@end

@implementation UIAlertAction
+ (instancetype)actionWithTitle:(NSString *)title
                          style:(UIAlertActionStyle)style
                        handler:(void (^)(UIAlertAction *))handler {
  UIAlertAction *a = [[self alloc] init];
  a->_title = [title copy];
  a->_style = style;
  a->_handler = [handler copy];
  a->_enabled = YES;
  a->_titleTextAlignment = NSTextAlignmentCenter;
  return a;
}
- (id)copyWithZone:(NSZone *)zone {
  UIAlertAction *a = [[self class] actionWithTitle:_title style:_style handler:_handler];
  a->_enabled = _enabled;
  a->_titleTextColor = _titleTextColor, a->_imageTintColor = _imageTintColor;
  a->_image = _image;
  a->_titleTextAlignment = _titleTextAlignment;
  a->_checked = _checked;
  a->_keyCommandInput = _keyCommandInput;
  return a;
}
- (void)setEnabled:(BOOL)enabled {
  _enabled = enabled;
  [_controller _apxActionChanged];
}
- (void)setTitleTextColor:(UIColor *)color {
  _titleTextColor = color;
  [_controller _apxActionChanged];
}
- (UIColor *)titleTextColor { return _titleTextColor; }
- (UIAlertController *)_alertController { return _controller; }
- (BOOL)_isPreferred { return _controller.preferredAction == self; }
- (void)setImage:(UIImage *)image {
  _image = image;
  [_controller _apxActionChanged];
}
- (UIImage *)image { return _image; }
- (void)setImageTintColor:(UIColor *)color {
  _imageTintColor = color;
  [_controller _apxActionChanged];
}
- (UIColor *)imageTintColor { return _imageTintColor; }
- (void)setChecked:(BOOL)checked {
  _checked = checked;
  [_controller _apxActionChanged];
}
- (void)setTitleTextAlignment:(NSTextAlignment)alignment {
  _titleTextAlignment = alignment;
  [_controller _apxActionChanged];
}
@end

// ---- The pieces ----

@interface ApxAlertButton : UIControl
@property(nonatomic, strong) UIAlertAction *action;
@property(nonatomic, strong) UILabel *label;
@property(nonatomic, strong) UIImageView *picture, *check;
@end
@implementation ApxAlertButton
// The title is in the middle of the whole row, with a picture at its beginning or a check mark at its end as well.
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  double left = 8, right = 8;
  BOOL rtl = apx_right_to_left(self);
  if (_picture.image) {
    CGSize s = _picture.image.size;
    _picture.frame = CGRectMake(rtl ? b.size.width - 16 - s.width : 16, (b.size.height - s.height) / 2, s.width, s.height);
    left = 16 + s.width + 8;
  }
  if (_check.image) {
    CGSize s = _check.image.size;
    _check.frame = CGRectMake(rtl ? 16 : b.size.width - 16 - s.width, (b.size.height - s.height) / 2, s.width, s.height);
    right = 16 + s.width + 8;
  }
  double both = MAX(left, right);  // unless it needs the room at the other side
  if (_label.textAlignment == NSTextAlignmentCenter && _label.intrinsicContentSize.width <= b.size.width - 2 * both)
    left = right = both;
  _label.frame = CGRectMake(rtl ? right : left, 0, MAX(0, b.size.width - left - right), b.size.height);
}
- (BOOL)_apxActsOnTap { return YES; }
- (void)setHighlighted:(BOOL)on {
  [super setHighlighted:on];
  self.backgroundColor = on ? UIColor.tertiarySystemFillColor : UIColor.clearColor;
}
- (BOOL)isAccessibilityElement { return YES; }
- (void)tintColorDidChange {  // the window's, or alert.view.tintColor set by the app
  [super tintColorDidChange];
  [_action->_controller _apxActionChanged];
}
- (NSString *)accessibilityLabel { return _action.title; }
- (UIAccessibilityTraits)accessibilityTraits {
  return UIAccessibilityTraitButton | (self.enabled ? 0 : UIAccessibilityTraitNotEnabled);
}
@end

// An alert's or action sheet's place above the presenter: a dimming view and the alert's own frame.
@interface ApxAlertPresentation : UIPresentationController
@end
@implementation ApxAlertPresentation {
  UIView *_dim;
}
- (UIAlertController *)_apxAlert { return (UIAlertController *)self.presentedViewController; }
- (BOOL)shouldRemovePresentersView { return NO; }
- (CGRect)frameOfPresentedViewInContainerView { return [[self _apxAlert] _apxFrameIn:_container]; }
- (void)_apxWillTransition:(ApxTransition *)t presenting:(BOOL)presenting {
  if (presenting) {
    _dim = [[UIView alloc] initWithFrame:_container.bounds];
    _dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.2];
    _dim.alpha = 0;
    [_container insertSubview:_dim atIndex:0];
    if ([self _apxAlert].preferredStyle == UIAlertControllerStyleActionSheet)
      [_dim addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self
                                                                         action:@selector(_apxTappedOutside)]];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_apxKeyboardMoved)
                                               name:UIKeyboardWillChangeFrameNotification object:nil];
  } else {
    [NSNotificationCenter.defaultCenter removeObserver:self];
  }
  UIView *dim = _dim;
  [t
      animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> c) {
        dim.alpha = presenting ? 1 : 0;
      }
                      completion:nil];
}
- (void)_apxKeyboardMoved { [_container setNeedsLayout]; }
- (void)_apxTappedOutside {
  UIAlertAction *cancel = [[self _apxAlert] _apxCancelAction];
  if (cancel) [[self _apxAlert] _apxChoose:cancel];
}
- (BOOL)_apxUserDismiss {
  [self _apxTappedOutside];
  return YES;
}
@end
UIPresentationController *apx_alert_presentation(UIViewController *alert, UIViewController *presenting) {
  ApxAlertPresentation *p = [[ApxAlertPresentation alloc] initWithPresentedViewController:alert
                                                                 presentingViewController:presenting];
  p->_style = UIModalPresentationOverFullScreen;
  return p;
}

@implementation UIAlertController {
  NSMutableArray<UITextField *> *_fields;
  NSMutableArray<ApxAlertButton *> *_buttons;
  NSMutableArray<UIView *> *_lines;
  UILabel *_titleLabel, *_messageLabel;
  UIImageView *_picture;  // over the title. UNDOCUMENTED: all about it
  UIView *_panel, *_cancelPanel, *_fieldBox;
  UIScrollView *_scroll, *_rows;
  NSAttributedString *_attributedTitle, *_attributedMessage;
  UIViewController *_contentViewController;
  double _headHeight, _buttonsHeight;
}
@dynamic title;
- (void)setImage:(UIImage *)image {
  _image = image;
  if (_view) [self _apxRebuild];
}

+ (instancetype)alertControllerWithTitle:(NSString *)title
                                 message:(NSString *)message
                          preferredStyle:(UIAlertControllerStyle)style {
  UIAlertController *a = [[self alloc] init];
  a.title = title;
  a->_message = [message copy];
  a->_preferredStyle = style;
  return a;
}
- (instancetype)initWithNibName:(NSString *)nib bundle:(NSBundle *)bundle {
  if ((self = [super initWithNibName:nib bundle:bundle])) {
    _all = [NSMutableArray array];
    _fields = [NSMutableArray array];
  }
  return self;
}
- (NSArray<UIAlertAction *> *)actions { return [_all copy]; }
- (NSArray<UITextField *> *)textFields { return _fields.count ? [_fields copy] : nil; }
- (void)addAction:(UIAlertAction *)action {
  if (action.style == UIAlertActionStyleCancel && [self _apxCancelAction])
    [NSException raise:NSInternalInconsistencyException
                format:@"UIAlertController can only have one action with a style of UIAlertActionStyleCancel"];
  action->_controller = self;
  [_all addObject:action];
  if (_view) [self _apxRebuild];
}
- (void)setPreferredAction:(UIAlertAction *)action {
  if (action && ![_all containsObject:action])
    [NSException
         raise:NSInternalInconsistencyException
        format:@"The preferredAction can only be set to an action that has been added to the UIAlertController"];
  _preferredAction = action;
  if (_view) [self _apxRebuild];
}
- (void)addTextFieldWithConfigurationHandler:(void (^)(UITextField *))configure {
  if (_preferredStyle != UIAlertControllerStyleAlert)
    [NSException raise:NSInternalInconsistencyException
                format:@"Text fields can only be added to an alert controller of style UIAlertControllerStyleAlert"];
  UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 238, 30)];
  f.font = [UIFont systemFontOfSize:13];
  [_fields addObject:f];
  if (configure) configure(f);
  if (_view) [self _apxRebuild];
}
- (UIAlertAction *)_apxCancelAction {
  for (UIAlertAction *a in _all)
    if (a.style == UIAlertActionStyleCancel) return a;
  return nil;
}
- (void)setTitle:(NSString *)title {
  [super setTitle:title];
  if (_view) [self _apxRebuild];
}
- (void)setMessage:(NSString *)message {
  _message = [message copy];
  if (_view) [self _apxRebuild];
}
// Private on iOS as well, but many apps set them with setValue:forKey:.
- (void)setAttributedTitle:(NSAttributedString *)text {
  _attributedTitle = [text copy];
  if (_view) [self _apxRebuild];
}
- (NSAttributedString *)attributedTitle { return _attributedTitle; }
- (void)setAttributedMessage:(NSAttributedString *)text {
  _attributedMessage = [text copy];
  if (_view) [self _apxRebuild];
}
- (NSAttributedString *)attributedMessage { return _attributedMessage; }
- (UIViewController *)contentViewController { return _contentViewController; }
- (void)setContentViewController:(UIViewController *)vc {
  _contentViewController = vc;
  if (vc) [self addChildViewController:vc];
  if (_view) [self _apxRebuild];
}

- (BOOL)_apxHasOwnAnimation { return YES; }
- (void)_apxAnimateIn:(ApxTransition *)t {
  UIView *v = self.view;
  if (_preferredStyle == UIAlertControllerStyleActionSheet) {
    CGRect end = v.frame, start = end;
    start.origin.y = t.container.bounds.size.height;
    t.before = ^{ v.frame = start; };
    t.animations = ^{ v.frame = end; };
  } else {
    t.before = ^{
      v.alpha = 0;
      v.transform = CGAffineTransformMakeScale(1.15, 1.15);
    };
    t.animations = ^{
      v.alpha = 1;
      v.transform = CGAffineTransformIdentity;
    };
  }
}
- (void)_apxAnimateOut:(ApxTransition *)t {
  UIView *v = self.view;
  if (_preferredStyle == UIAlertControllerStyleActionSheet) {
    CGRect end = v.frame;
    end.origin.y = t.container.bounds.size.height;
    t.animations = ^{ v.frame = end; };
  } else {
    t.animations = ^{ v.alpha = 0; };
  }
}

// ---- Building ----

- (void)loadView {
  UIView *v = [[ApxContainerView alloc] initWithFrame:CGRectMake(0, 0, 270, 100)];
  self.view = v;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  [self _apxRebuild];
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  if (!self.title.length && !_message.length && !_all.count && !_attributedTitle && !_attributedMessage &&
      !_contentViewController)
    [NSException raise:NSInternalInconsistencyException
                format:@"UIAlertController must have a title, a message or an action to display"];
  [_fields.firstObject becomeFirstResponder];
}
- (void)viewIsAppearing:(BOOL)animated {
  [super viewIsAppearing:animated];
  if (!_fields.firstObject.isFirstResponder) [_fields.firstObject becomeFirstResponder];
}
static UIView *panel(UIView *parent, double radius) {
  UIView *p = [[UIView alloc] initWithFrame:CGRectZero];
  p.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
    return t.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:0.15 alpha:0.98]
                                                            : [UIColor colorWithWhite:0.97 alpha:0.98];
  }];
  p.layer.cornerRadius = radius;
  p.clipsToBounds = YES;
  [parent addSubview:p];
  return p;
}
- (UILabel *)_apxLabel:(NSString *)text
            attributed:(NSAttributedString *)rich
                  font:(UIFont *)font
                 color:(UIColor *)color {
  if (!text.length && !rich.length) return nil;
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectZero];
  l.numberOfLines = 0;
  l.font = font;
  l.textColor = color;
  l.textAlignment = NSTextAlignmentCenter;
  if (rich.length) l.attributedText = rich;
  else l.text = text;
  return l;
}
- (void)_apxRebuild {
  UIView *v = self.view;
  for (UIView *s in v.subviews) [s removeFromSuperview];
  BOOL sheet = _preferredStyle == UIAlertControllerStyleActionSheet;
  _panel = panel(v, sheet ? 13 : 14);
  _scroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
  _scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  [_panel addSubview:_scroll];
  _rows = [[UIScrollView alloc] initWithFrame:CGRectZero];  // more actions than fit scroll
  _rows.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  [_panel addSubview:_rows];
  UIColor *gray = UIColor.secondaryLabelColor, *black = UIColor.labelColor;
  _titleLabel = [self _apxLabel:self.title
                     attributed:_attributedTitle
                           font:sheet ? [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold]
                                      : [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold]
                          color:sheet ? gray : black];
  _messageLabel = [self _apxLabel:_message
                       attributed:_attributedMessage
                             font:[UIFont systemFontOfSize:13]
                            color:sheet ? gray : black];
  _picture = _image.size.width > 0 && _image.size.height > 0 ? [[UIImageView alloc] initWithImage:_image] : nil;
  if (_picture) [_scroll addSubview:_picture];
  if (_titleLabel) [_scroll addSubview:_titleLabel];
  if (_messageLabel) [_scroll addSubview:_messageLabel];
  _fieldBox = nil;
  if (_fields.count) {
    _fieldBox = [[UIView alloc] initWithFrame:CGRectZero];
    _fieldBox.backgroundColor = UIColor.systemBackgroundColor;
    _fieldBox.layer.borderWidth = 1.0 / 3;
    _fieldBox.layer.borderColor = UIColor.separatorColor.CGColor;
    _fieldBox.layer.cornerRadius = 5;
    [_scroll addSubview:_fieldBox];
    for (UITextField *f in _fields) [_fieldBox addSubview:f];
  }
  if (_contentViewController) [_scroll addSubview:_contentViewController.view];

  _buttons = [NSMutableArray array];
  _lines = [NSMutableArray array];
  _cancelPanel = nil;
  UIAlertAction *cancel = [self _apxCancelAction];
  if (sheet && cancel) {
    _cancelPanel = panel(v, 13);
    _cancelPanel.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
  }
  // The cancel action goes last, or left of the one other.
  NSMutableArray<UIAlertAction *> *order = [_all mutableCopy];
  if (cancel) {
    [order removeObjectIdenticalTo:cancel];
    if (!sheet && order.count == 1) [order insertObject:cancel atIndex:0];
    else [order addObject:cancel];
  }
  UIAlertAction *bold = _preferredAction ?: cancel;
  for (UIAlertAction *a in order) {
    ApxAlertButton *b = [[ApxAlertButton alloc] initWithFrame:CGRectZero];
    b.action = a;
    b.enabled = a.enabled;
    b.label = [[UILabel alloc] initWithFrame:CGRectZero];
    b.label.text = a.title;
    b.label.adjustsFontSizeToFitWidth = YES;
    b.label.minimumScaleFactor = 0.6;
    b.label.font = [UIFont systemFontOfSize:sheet ? 20 : 17
                                     weight:a == bold ? UIFontWeightSemibold : UIFontWeightRegular];
    [b addSubview:b.label];
    [b addTarget:self action:@selector(_apxTapped:) forControlEvents:UIControlEventTouchUpInside];
    [_cancelPanel && a == cancel ? _cancelPanel : _rows addSubview:b];
    [_buttons addObject:b];
  }
  [self _apxActionChanged];
  [v.superview setNeedsLayout];
  [v setNeedsLayout];
}
- (void)_apxActionChanged {
  for (ApxAlertButton *b in _buttons) {
    b.enabled = b.action.enabled;
    b.label.textColor = !b.action.enabled                                ? UIColor.tertiaryLabelColor
                        : b.action->_titleTextColor                      ? b.action->_titleTextColor
                        : b.action.style == UIAlertActionStyleDestructive ? UIColor.systemRedColor
                                                                          : _view.tintColor;
    b.label.textAlignment = b.action->_titleTextAlignment;
    if (b.action->_image && !b.picture) [b addSubview:b.picture = [[UIImageView alloc] initWithFrame:CGRectZero]];
    UIImage *image = b.action->_image;  // coloured like the title, unless the app says that its colours are to stay
    if (image.renderingMode == UIImageRenderingModeAutomatic)
      image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    b.picture.image = image;
    b.picture.tintColor = b.action->_imageTintColor ?: b.label.textColor;
    if (b.action->_checked && !b.check)
      [b addSubview:b.check = [[UIImageView alloc] initWithImage:apx_glyph(ApxGlyphCheck, 17)]];
    b.check.hidden = !b.action->_checked;
    b.check.tintColor = b.label.textColor;
    [b setNeedsLayout];
  }
}

// ---- Layout ----

// Heights for a width; places the pieces when asked to.
- (CGSize)_apxArrange:(double)width max:(double)most place:(BOOL)place {
  BOOL sheet = _preferredStyle == UIAlertControllerStyleActionSheet;
  double pad = 16, y = sheet ? 14 : 20, inner = width - 2 * pad;
  double hair = 1 / (UIScreen.mainScreen.scale ?: 1);
  if (_picture) {
    CGSize s = _image.size;
    double scale = MIN(1, inner / s.width);
    if (place) _picture.frame = CGRectMake(pad + (inner - s.width * scale) / 2, y, s.width * scale, s.height * scale);
    y += s.height * scale + (_titleLabel || _messageLabel ? 10 : 0);
  }
  for (UILabel *l in @[ _titleLabel ?: (id)NSNull.null, _messageLabel ?: (id)NSNull.null ]) {
    if ((id)l == NSNull.null) continue;
    if (l == _messageLabel && _titleLabel) y += sheet ? 10 : 2;
    double h = [l sizeThatFits:CGSizeMake(inner, CGFLOAT_MAX)].height;
    if (place) l.frame = CGRectMake(pad, y, inner, h);
    y += h;
  }
  BOOL head = _picture || _titleLabel || _messageLabel || _fields.count || _contentViewController;
  if (_fields.count) {
    y += 15;
    double row = 25;
    if (place) {
      _fieldBox.frame = CGRectMake(pad, y, inner, row * _fields.count);
      for (NSUInteger i = 0; i < _fields.count; i++) _fields[i].frame = CGRectMake(5, row * i, inner - 10, row);
    }
    y += row * _fields.count;
  }
  if (_contentViewController) {
    CGSize want = _contentViewController.preferredContentSize;
    if (want.height <= 0)
      want.height = [_contentViewController.view systemLayoutSizeFittingSize:CGSizeMake(width, 0)].height;
    if (place) _contentViewController.view.frame = CGRectMake(0, y, width, want.height);
    y += want.height;
  }
  y = head ? y + (sheet ? 14 : 20) : 0;

  double each = sheet ? 57 : 44;
  NSUInteger n = _buttons.count - (_cancelPanel ? 1 : 0);
  BOOL beside = !sheet && n == 2;
  if (beside)
    for (ApxAlertButton *b in _buttons)
      if (b.label.intrinsicContentSize.width > width / 2 - 16) beside = NO;
  double rows = n ? (beside ? each : each * n) : 0, below = _cancelPanel ? each + 8 : 0;
  double head_shown = MIN(y, MAX(100, most - below - MIN(rows, each * 3.5)));
  double rows_shown = MIN(rows, most - below - head_shown);
  if (place) {
    for (UIView *line in _lines) [line removeFromSuperview];
    [_lines removeAllObjects];
    _panel.frame = CGRectMake(0, 0, width, head_shown + rows_shown);
    _scroll.frame = CGRectMake(0, 0, width, head_shown);
    _scroll.contentSize = CGSizeMake(width, y);
    _rows.frame = CGRectMake(0, head_shown, width, rows_shown);
    _rows.contentSize = CGSizeMake(width, rows);
    for (NSUInteger i = 0; i < n; i++) {
      ApxAlertButton *b = _buttons[i];
      double w = beside ? width / 2 : width;
      b.frame = beside ? CGRectMake(i * w, 0, w, each) : CGRectMake(0, i * each, w, each);
      if (i == 0 && !head) continue;
      UIView *line = [[UIView alloc] initWithFrame:beside && i ? CGRectMake(w, 0, hair, each)
                                                               : CGRectMake(0, b.frame.origin.y, width, hair)];
      line.backgroundColor = UIColor.separatorColor;
      line.userInteractionEnabled = NO;
      [_rows addSubview:line];
      [_lines addObject:line];
    }
    if (_cancelPanel) {
      _cancelPanel.frame = CGRectMake(0, head_shown + rows_shown + (n || head ? 8 : 0), width, each);
      ApxAlertButton *b = _buttons.lastObject;
      b.frame = _cancelPanel.bounds;
    }
  }
  return CGSizeMake(width, head_shown + rows_shown + (below ? each + (n || head ? 8 : 0) : 0));
}
- (CGRect)_apxFrameIn:(UIView *)container {
  CGRect b = container.bounds;
  UIEdgeInsets safe = container.safeAreaInsets;
  if (_preferredStyle == UIAlertControllerStyleActionSheet) {
    double w = MIN(b.size.width, b.size.height) - 16, bottom = MAX(safe.bottom, 8);
    CGSize s = [self _apxArrange:w max:b.size.height - safe.top - bottom - 8 place:NO];
    return CGRectMake((b.size.width - w) / 2, b.size.height - bottom - s.height, w, s.height);
  }
  double covered = _fields.count ? apx_keyboard_overlap(container) : 0, top = safe.top,
         room = b.size.height - top - MAX(covered, safe.bottom);
  CGSize s = [self _apxArrange:270 max:room - 16 place:NO];
  double y = covered > 0 ? top + (room - s.height) / 2 : (b.size.height - s.height) / 2;
  return CGRectMake(apx_pixel((b.size.width - 270) / 2), apx_pixel(y), 270, s.height);
}
- (void)_apxLayoutContainer {
  CGRect b = _view.bounds;
  [self _apxArrange:b.size.width max:MAX(b.size.height, 100) place:YES];
}

// ---- Choosing ----

- (void)_apxBeforeDismissal:(void (^)(UIAlertAction *))choosing { _choosing = [choosing copy]; }
- (void)_apxTapped:(ApxAlertButton *)button { [self _apxChoose:button.action]; }
- (void)_apxChoose:(UIAlertAction *)action {
  if (_chosen || !_presenting) return;
  _chosen = action;
  if (_choosing) _choosing(action);
  [_view endEditing:YES];
  // The handler runs once the alert is gone, so that it can present the next one.
  [_presenting dismissViewControllerAnimated:YES completion:^{
    self->_chosen = nil;
    if (action->_handler) action->_handler(action);
  }];
}
- (BOOL)_apxBack {
  UIAlertAction *cancel = [self _apxCancelAction];
  if (cancel) [self _apxChoose:cancel];
  return _presenting != nil;
}
@end
