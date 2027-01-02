// A question of the system's that wants an answer in words: ApxSystemAlert with a text field. For App Intents.
#import "ApxSystem_Private.h"
#include "UIKitCore_Private.h"

// It has the keyboard while it asks, and the app's window gets it back.
@interface __APXAskWindow : ApxSystemWindow
@end
@implementation __APXAskWindow
- (BOOL)canBecomeKeyWindow { return !self.hidden; }
@end

// keyboard: a UIKeyboardType. `done` gets the text, or nil for Cancel, on the main thread.
void ApxSystemAsk(NSString *title, NSString *message, NSInteger keyboard, void (^done)(NSString *)) {
  ApxOnMain(^{
    __block ApxSystemWindow *window = [[__APXAskWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    window.rootViewController = [UIViewController new];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *f) { f.keyboardType = (UIKeyboardType)keyboard; }];
    __weak UIAlertController *weak = alert;
    void (^end)(BOOL) = ^(BOOL yes) {
      NSString *text = yes ? weak.textFields.firstObject.text ?: @"" : nil;
      window.hidden = YES;
      window = nil;
      if (ApxAppState() == UIApplicationStateInactive) ApxAppForeground();
      done(text);
    };
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) { end(NO); }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { end(YES); }]];
    ApxAppResignActive();
    window.hidden = NO;
    [window.rootViewController presentViewController:alert animated:YES completion:nil];
  });
}

// ---- A card with a view of the app's: what an intent answers with. For App Intents. ----
@interface __APXCard : UIViewController {
 @package
  ApxSystemWindow *_window;
  UIStackView *_stack;
  UIViewController *_content;
  UIViewController *_first;
  NSArray<NSString *> *_buttons;
  NSString *_message;
  void (^_done)(NSInteger);
}
@end
@implementation __APXCard
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.3];
  UIView *card = [UIView new];
  card.backgroundColor = UIColor.systemBackgroundColor;
  card.layer.cornerRadius = 28;
  card.layer.cornerCurve = kCACornerCurveContinuous;
  card.clipsToBounds = YES;
  _stack = [UIStackView new];
  _stack.axis = UILayoutConstraintAxisVertical;
  _stack.spacing = 12;
  UILabel *title = [UILabel new];
  title.text = self.title;
  title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
  title.textColor = UIColor.secondaryLabelColor;
  [_stack addArrangedSubview:title];
  if (_message.length) {
    UILabel *said = [UILabel new];
    said.text = _message;
    said.numberOfLines = 0;
    said.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    [_stack addArrangedSubview:said];
  }
  UIStackView *row = [UIStackView new];
  row.distribution = UIStackViewDistributionFillEqually;
  row.spacing = 12;
  __weak __APXCard *weak = self;
  [_buttons enumerateObjectsUsingBlock:^(NSString *name, NSUInteger i, BOOL *stop) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem
                             primaryAction:[UIAction actionWithTitle:name image:nil identifier:nil handler:^(UIAction *a) { [weak end:i]; }]];
    [b.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [row addArrangedSubview:b];
  }];
  [_stack addArrangedSubview:row];
  [card addSubview:_stack];
  [self.view addSubview:card];
  card.translatesAutoresizingMaskIntoConstraints = _stack.translatesAutoresizingMaskIntoConstraints = NO;
  UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [card.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
    [card.bottomAnchor constraintLessThanOrEqualToAnchor:safe.bottomAnchor constant:-8],
    [card.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:8],
    [card.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-8],
    [_stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:16],
    [_stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-8],
    [_stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
    [_stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
  ]];
  [self show:_first];
  _first = nil;
}
- (void)show:(UIViewController *)content {
  [_content willMoveToParentViewController:nil];
  [_content.view removeFromSuperview];
  [_content removeFromParentViewController];
  if (!(_content = content)) return;
  [self addChildViewController:content];
  content.view.backgroundColor = nil;
  [_stack insertArrangedSubview:content.view atIndex:_stack.arrangedSubviews.count - 1];
  [content didMoveToParentViewController:self];
}
- (void)end:(NSInteger)index {
  void (^done)(NSInteger) = _done;
  if (!done) return;
  _done = nil;
  _window.hidden = YES;
  _window.rootViewController = nil;
  _window = nil;
  done(index);
}
@end
// The app stays active: it is what makes the view, and buttons in it perform its intents. Main thread; `done` gets the button's index.
UIViewController *ApxSystemCard(NSString *title, NSString *message, UIViewController *content, NSArray<NSString *> *buttons, void (^done)(NSInteger)) {
  __APXCard *card = [__APXCard new];
  card.title = title;
  card->_message = [message copy];
  card->_first = content;
  card->_buttons = [buttons copy];
  card->_done = [done copy];
  card->_window = [[ApxSystemWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  card->_window.rootViewController = card;
  card->_window.hidden = NO;
  return card;
}
void ApxSystemCardShow(UIViewController *card, UIViewController *content) { [(__APXCard *)card show:content]; }
