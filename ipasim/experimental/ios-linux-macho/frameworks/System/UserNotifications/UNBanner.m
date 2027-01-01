#import "UN_Private.h"

// Seconds a banner stays, as on iOS.
static const double kStay = 5;

@interface ApxBannerWindow : ApxSystemWindow
@end
@implementation ApxBannerWindow {
 @package
  BOOL _typing;
}
- (BOOL)canBecomeKeyWindow { return _typing; }
@end

@interface ApxBannerController : UIViewController <ApxExtensionHost, UIGestureRecognizerDelegate>
@end
@implementation ApxBannerController {
 @package
  UNNotification *_notification;
  UNNotificationCategory *_category;
  void (^_chosen)(NSString *, NSString *, UNNotificationActionOptions);
  UIView *_panel;
  UITextField *_field;
  UNTextInputNotificationAction *_reply;
  BOOL _expanded;
  NSArray<UNNotificationAction *> *_buttons;  // whose buttons are on the panel, by their tags
  ApxContentExtension *_extension;            // the app's own view for this category, once expanded
  BOOL _loading, _playing;
  double _keyboardTop;  // on the screen; 0: there is none
}
static ApxBannerWindow *gWindow;
static NSTimer *gTimer;

static UILabel *label(NSString *text, UIFont *font, UIColor *color, NSInteger lines) {
  if (!text.length) return nil;
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectZero];
  l.text = text;
  l.font = font;
  l.textColor = color;
  l.numberOfLines = lines;
  return l;
}
static double panel_width(void) { return MIN([UIScreen mainScreen].bounds.size.width - 16, 408); }
static double panel_top(void) {
  return MAX(8, UIApplication.sharedApplication.windows.firstObject.safeAreaInsets.top);
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = nil;
  [self _apxBuild];
  UISwipeGestureRecognizer *up = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(_apxSwiped)];
  up.direction = UISwipeGestureRecognizerDirectionUp;
  UISwipeGestureRecognizer *down = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(_apxExpand)];
  down.direction = UISwipeGestureRecognizerDirectionDown;
  for (UIGestureRecognizer *g in @[
         [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxTapped)], up, down,
         [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_apxHeld:)]
       ]) {
    g.delegate = self;
    [_panel addGestureRecognizer:g];
  }
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_apxKeyboard:)
                                               name:UIKeyboardWillChangeFrameNotification object:nil];
}
// Touches in an extension's view that takes them are its own.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
  return !_extension.takesTouches || ![touch.view isDescendantOfView:_extension.controller.view];
}
- (void)_apxBuild {
  if (!_panel) {
    _panel = [[UIView alloc] initWithFrame:CGRectZero];
    _panel.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    _panel.layer.cornerRadius = 22;
    _panel.layer.borderWidth = 0.5;
    _panel.layer.borderColor = UIColor.separatorColor.CGColor;
    _panel.clipsToBounds = YES;
    [self.view addSubview:_panel];
  }
  if (!_reply) _field = nil;
  // The extension's view stays, or it would disappear and appear again, and so does a field that somebody types in.
  UIView *own = _extension.controller.viewIfLoaded;
  for (UIView *v in _panel.subviews) if (v != own && v != _field) [v removeFromSuperview];
  double width = panel_width(), x = 14, y = 12, inner = width - 28;
  UNNotificationContent *c = _notification.request.content;
  UIFont *bold = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold], *plain = [UIFont systemFontOfSize:15];
  UIImage *icon = [UIImage imageNamed:@"AppIcon"] ?: [UIImage imageNamed:@"AppIcon60x60"];
  UIImageView *picture = [[UIImageView alloc] initWithFrame:CGRectMake(x, y + 4, 38, 38)];
  picture.image = icon;
  picture.backgroundColor = icon ? nil : UIColor.systemGray4Color;
  picture.layer.cornerRadius = 9;
  picture.clipsToBounds = YES;
  [_panel addSubview:picture];
  UILabel *when = label(@"now", [UIFont systemFontOfSize:13], UIColor.secondaryLabelColor, 1);
  [when sizeToFit];
  when.frame = CGRectMake(width - 14 - when.bounds.size.width, y, when.bounds.size.width, when.bounds.size.height);
  [_panel addSubview:when];
  double tx = x + 48, tw = inner - 48, top = y;
  // Above an extension's view there is the app's name, or the title that the extension gives.
  NSString *head = _extension.overridesTitle ? _extension.controller.title : _extension ? nil : c.title;
  NSMutableArray<UILabel *> *lines = [NSMutableArray array], *below = [NSMutableArray array];
  UILabel *l;
  if ((l = label(head.length ? head : ApxAppName(), bold, UIColor.labelColor, 1))) [lines addObject:l];
  NSMutableArray<UILabel *> *rest = _extension ? below : lines;
  if (_extension && (l = label(c.title, bold, UIColor.labelColor, 0))) [rest addObject:l];
  if ((l = label(c.subtitle, bold, UIColor.labelColor, 1))) [rest addObject:l];
  if ((l = label(c.body, plain, UIColor.labelColor, _expanded ? 0 : 4))) [rest addObject:l];
  if (_extension.hidesDefaultContent) [below removeAllObjects];
  for (UILabel *one in lines) {
    double w = one == lines[0] ? tw - when.bounds.size.width - 8 : tw;
    CGSize s = [one sizeThatFits:CGSizeMake(w, 1e4)];
    one.frame = CGRectMake(tx, y, w, ceil(s.height));
    y += ceil(s.height) + 1;
    [_panel addSubview:one];
  }
  y = MAX(y, top + 46) + 12;
  _buttons = !_expanded || _reply ? @[] : _extension ? _extension.context.notificationActions : _category.actions;
  if (own) {
    double under = below.count ? 24 : 0;
    for (UILabel *one in below) {
      double h = ceil([one sizeThatFits:CGSizeMake(inner, 1e4)].height);
      one.frame = CGRectMake(x, under - 12, inner, h);  // from the end of the extension's view
      under += h + 1;
    }
    double most = [self _apxBottom] - panel_top() - y - under - (_reply ? 48 : 48.0 * _buttons.count);
    double wants = _extension.controller.preferredContentSize.height, h = wants > 0 ? wants : width * _extension.ratio;
    // UNDOCUMENTED: how much of the screen it may have. Here the rest of the banner has to fit as well.
    own.frame = CGRectMake(0, y, width, MIN(h, MAX(most, 44)));
    if (own.superview != _panel) [_panel addSubview:own];
    [self _apxAddMediaButton:own.frame];
    y += own.frame.size.height;
    for (UILabel *one in below) {
      one.frame = CGRectOffset(one.frame, 0, y);
      [_panel addSubview:one];
    }
    y += under;
  }
  [_buttons enumerateObjectsUsingBlock:^(UNNotificationAction *a, NSUInteger i, BOOL *stop) {
    double at = y + 48.0 * i;
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, at, width, 0.5)];
    line.backgroundColor = UIColor.separatorColor;
    [self->_panel addSubview:line];
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:a.title forState:UIControlStateNormal];
    if (a.options & UNNotificationActionOptionDestructive)
      [b setTitleColor:UIColor.systemRedColor forState:UIControlStateNormal];
    b.frame = CGRectMake(0, at, width, 48);
    b.tag = i;
    [b addTarget:self action:@selector(_apxAction:) forControlEvents:UIControlEventTouchUpInside];
    [self->_panel addSubview:b];
  }];
  y += 48.0 * _buttons.count;
  if (_reply) {
    UIButton *send = [UIButton buttonWithType:UIButtonTypeSystem];
    [send setTitle:_reply.textInputButtonTitle.length ? _reply.textInputButtonTitle : @"Send"
          forState:UIControlStateNormal];
    [send sizeToFit];
    double w = send.bounds.size.width + 16;
    send.frame = CGRectMake(width - w - 6, y, w, 36);
    [send addTarget:self action:@selector(_apxSend) forControlEvents:UIControlEventTouchUpInside];
    if (!_field) _field = [UITextField new];
    _field.frame = CGRectMake(14, y, width - w - 24, 36);
    _field.borderStyle = UITextBorderStyleRoundedRect;
    _field.placeholder = _reply.textInputPlaceholder;
    if (_field.superview != _panel) [_panel addSubview:_field];
    [_panel addSubview:send];
    y += 48;
  }
  _panel.frame = CGRectMake(0, 0, width, y);
}
- (void)_apxFit {  // the window covers only the banner, so that the app gets every other touch
  CGSize screen = [UIScreen mainScreen].bounds.size;
  CGSize s = _panel.bounds.size;
  gWindow.frame = CGRectMake((screen.width - s.width) / 2, panel_top(), s.width, s.height);
}
- (void)_apxTapped {
  if (!_reply) [self _apxChoose:UNNotificationDefaultActionIdentifier text:nil options:UNNotificationActionOptionForeground];
}
- (void)_apxSwiped { ApxBannerWithdraw(nil); }
- (void)_apxHeld:(UIGestureRecognizer *)g {
  if (g.state == UIGestureRecognizerStateBegan) [self _apxExpand];
}
- (void)_apxExpand {
  if (_expanded || gWindow.rootViewController != self) return;  // a press may go on while it leaves
  _expanded = YES;
  [gTimer invalidate];  // an expanded one stays
  [self _apxLoadExtension];
  [self _apxRebuild];
}
- (void)_apxRebuild {
  if (_loading || gWindow.rootViewController != self) return;
  [self _apxBuild];
  [self _apxFit];
}
- (void)_apxAction:(UIButton *)b {
  UNNotificationAction *a = _buttons[b.tag];
  if (![a isKindOfClass:[UNTextInputNotificationAction class]]) {
    [self _apxChoose:a.identifier text:nil options:a.options];
    return;
  }
  _reply = (UNTextInputNotificationAction *)a;
  [self _apxRebuild];
  gWindow->_typing = YES;
  [gWindow makeKeyWindow];
  [_field becomeFirstResponder];
}
- (void)_apxSend { [self _apxChoose:_reply.identifier text:_field.text ?: @"" options:_reply.options]; }
// An extension that answers for its actions decides what becomes of the banner. UNDOCUMENTED: whether a phone asks it about
// a tap on the notification as well; here that goes to the app, as the documentation speaks of actions of the categories.
- (void)_apxChoose:(NSString *)action text:(NSString *)text options:(UNNotificationActionOptions)options {
  void (^chosen)(NSString *, NSString *, UNNotificationActionOptions) = _chosen;  // another notification may be shown when the answer comes
  UNNotification *forNote = _notification;
  void (^forward)(void) = ^{
    ApxBannerWithdraw(nil);
    chosen(action, text, options);
  };
  UIViewController<UNNotificationContentExtension> *vc = _extension.controller;
  if ([action isEqualToString:UNNotificationDefaultActionIdentifier] ||
      ![vc respondsToSelector:@selector(didReceiveNotificationResponse:completionHandler:)]) {
    forward();
    return;
  }
  __block BOOL answered = NO;
  void (^answer)(UNNotificationContentExtensionResponseOption) = ^(UNNotificationContentExtensionResponseOption option) {
    if (answered) return;
    answered = YES;
    if (gWindow.rootViewController != self || _notification != forNote) return;  // the user or a newer notification was faster
    if (option == UNNotificationContentExtensionResponseOptionDismissAndForwardAction) forward();
    else if (option == UNNotificationContentExtensionResponseOptionDismiss) ApxBannerWithdraw(nil);
    else if (text) [self _apxEndReply];
  };
  [vc didReceiveNotificationResponse:[UNNotificationResponse _apxResponseTo:_notification action:action text:text]
                   completionHandler:^(UNNotificationContentExtensionResponseOption option) {
                     if (NSThread.isMainThread) answer(option);
                     else ApxOnMain(^{ answer(option); });
                   }];
}
- (void)_apxEndReply {  // the actions again
  [gWindow endEditing:YES];
  _reply = nil;
  [self _apxRebuild];
}

// ---- The app's extension for the category ----
// Runs its code. On a phone an exception there would end the extension alone: the usual banner shows.
- (void)_apxLet:(void (^)(void))run {
  _loading = YES;  // what it changes meanwhile is seen when the banner is laid out after this
  @try {
    run();
  } @catch (NSException *e) {
    apx_gap([NSString stringWithFormat:@"notification content extension: %@: %@", e.name, e.reason].UTF8String);
    [self _apxLetGo];
    [self _apxUnload];
  }
  _loading = NO;
}
- (void)_apxLoadExtension {
  [self _apxLet:^{
    ApxContentExtension *e =
        [ApxContentExtension extensionForCategory:self->_notification.request.content.categoryIdentifier];
    if (!e) return;
    self->_extension = e;
    UIViewController<UNNotificationContentExtension> *vc = e.controller;
    gWindow->_typing = e.takesTouches;  // it may have a field
    e.context._apxHost = self;
    [e show:self->_notification actions:self->_category.actions];
    [self addChildViewController:vc];
    double width = panel_width();
    vc.view.autoresizingMask = UIViewAutoresizingNone;
    vc.view.frame = CGRectMake(0, 0, width, width * e.ratio);
    vc.view.clipsToBounds = YES;
    vc.view.userInteractionEnabled = e.takesTouches;
    // UNDOCUMENTED: that this comes when the view has loaded and has not appeared.
    [vc didReceiveNotification:self->_notification];
    [vc didMoveToParentViewController:self];
  }];
}
- (void)_apxLetGo {  // at once: what it says from now on is for nobody, and nothing goes on playing
  _extension.context._apxHost = nil;
  if (_playing && [_extension.controller respondsToSelector:@selector(mediaPause)]) [_extension.controller mediaPause];
  _playing = NO;
}
- (void)_apxUnload {  // when it is out of sight
  UIViewController *vc = _extension.controller;
  _extension = nil;
  if (vc.parentViewController != self) return;
  [vc willMoveToParentViewController:nil];
  [vc.viewIfLoaded removeFromSuperview];
  [vc removeFromParentViewController];
}
- (void)preferredContentSizeDidChangeForChildContentContainer:(id<UIContentContainer>)container { [self _apxRebuild]; }
- (void)_apxActionsChanged { [self _apxRebuild]; }
- (void)_apxPerformDefault { [self _apxChoose:UNNotificationDefaultActionIdentifier text:nil options:UNNotificationActionOptionForeground]; }
- (void)_apxDismiss { ApxBannerWithdraw(nil); }
- (void)_apxPlaying:(BOOL)playing {
  if (playing == _playing) return;
  _playing = playing;
  [self _apxRebuild];
}
- (void)_apxAddMediaButton:(CGRect)view {
  UIViewController<UNNotificationContentExtension> *vc = _extension.controller;
  if (![vc respondsToSelector:@selector(mediaPlayPauseButtonType)] ||
      ![vc respondsToSelector:@selector(mediaPlayPauseButtonFrame)]) return;
  UNNotificationContentExtensionMediaPlayPauseButtonType type = vc.mediaPlayPauseButtonType;
  if (type == UNNotificationContentExtensionMediaPlayPauseButtonTypeNone) return;
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  [b setImage:[UIImage systemImageNamed:_playing ? @"pause.fill" : @"play.fill"] forState:UIControlStateNormal];
  b.accessibilityLabel = _playing ? @"Pause" : @"Play";
  if ([vc respondsToSelector:@selector(mediaPlayPauseButtonTintColor)]) b.tintColor = vc.mediaPlayPauseButtonTintColor;
  // UNDOCUMENTED: how transparent an overlay is.
  if (type == UNNotificationContentExtensionMediaPlayPauseButtonTypeOverlay) b.alpha = 0.7;
  b.frame = CGRectOffset(vc.mediaPlayPauseButtonFrame, view.origin.x, view.origin.y);
  [b addTarget:self action:@selector(_apxMedia) forControlEvents:UIControlEventTouchUpInside];
  [_panel addSubview:b];
}
- (void)_apxMedia {
  UIViewController<UNNotificationContentExtension> *vc = _extension.controller;
  BOOL plays = !_playing;
  [self _apxPlaying:plays];  // before it says so itself, which then changes nothing
  if (plays && [vc respondsToSelector:@selector(mediaPlay)]) [vc mediaPlay];
  else if (!plays && [vc respondsToSelector:@selector(mediaPause)]) [vc mediaPause];
}
- (double)_apxBottom {  // where the banner has to end, on the screen
  double end = [UIScreen mainScreen].bounds.size.height -
               MAX(8, UIApplication.sharedApplication.windows.firstObject.safeAreaInsets.bottom);
  return _keyboardTop > 0 ? MIN(end, _keyboardTop - 8) : end;
}
- (void)_apxKeyboard:(NSNotification *)n {
  CGRect to = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
  _keyboardTop = to.origin.y < [UIScreen mainScreen].bounds.size.height ? to.origin.y : 0;
  if (_extension) [self _apxRebuild];
}
// A second notification for an extension that is on the screen goes to the same controller.
- (BOOL)_apxTakes:(UNNotification *)notification
         category:(UNNotificationCategory *)category
           chosen:(void (^)(NSString *, NSString *, UNNotificationActionOptions))chosen {
  // UNDOCUMENTED: what happens to an answer that is being typed. Here the new one takes the place of the banner.
  if (!_extension || _reply || ![notification.request.content.categoryIdentifier
                                    isEqualToString:_notification.request.content.categoryIdentifier]) return NO;
  _notification = notification;
  _category = category;
  _chosen = [chosen copy];
  [self _apxLet:^{
    [self->_extension show:notification actions:category.actions];
    [self->_extension.controller didReceiveNotification:notification];
  }];
  [self _apxRebuild];
  return YES;
}
@end

void ApxBannerWithdraw(NSArray<NSString *> *identifiers) {
  ApxBannerController *c = (ApxBannerController *)gWindow.rootViewController;
  if (!c || (identifiers && ![identifiers containsObject:c->_notification.request.identifier])) return;
  [gTimer invalidate];
  gTimer = nil;
  [gWindow endEditing:YES];  // a hidden window does not take the keyboard with it
  [c _apxLetGo];
  ApxBannerWindow *old = gWindow;
  gWindow = nil;
  old.userInteractionEnabled = NO;
  [UIView animateWithDuration:0.25
      animations:^{ old.transform = CGAffineTransformMakeTranslation(0, -CGRectGetMaxY(old.frame)); }
      completion:^(BOOL finished) {
        old.hidden = YES;
        [c _apxUnload];
      }];
}
void ApxBannerShow(UNNotification *notification, UNNotificationCategory *category,
                   void (^chosen)(NSString *, NSString *, UNNotificationActionOptions)) {
  ApxBannerController *before = (ApxBannerController *)gWindow.rootViewController;
  if ([before _apxTakes:notification category:category chosen:chosen]) return;
  [gTimer invalidate];
  [gWindow endEditing:YES];
  [before _apxLetGo];
  gWindow.hidden = YES;  // a new one takes the old one's place
  [before _apxUnload];
  ApxBannerController *c = [ApxBannerController new];
  c->_notification = notification;
  c->_category = category;
  c->_chosen = [chosen copy];
  gWindow = [[ApxBannerWindow alloc] initWithFrame:CGRectMake(0, 0, 100, 100)];
  gWindow.rootViewController = c;
  [c view];
  [c _apxFit];
  gWindow.hidden = NO;
  ApxBannerWindow *shown = gWindow;
  shown.transform = CGAffineTransformMakeTranslation(0, -CGRectGetMaxY(shown.frame));
  [UIView animateWithDuration:0.3 animations:^{ shown.transform = CGAffineTransformIdentity; }];
  gTimer = [NSTimer timerWithTimeInterval:kStay repeats:NO block:^(NSTimer *t) { ApxBannerWithdraw(nil); }];
  [[NSRunLoop mainRunLoop] addTimer:gTimer forMode:NSRunLoopCommonModes];
}
