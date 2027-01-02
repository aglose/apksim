// The sheets in which the user gives a shortcut a phrase, changes it or takes it away, and the button that opens them.
#import <IntentsUI/IntentsUI.h>
#import "ApxSystem_Private.h"
#include "../Intents/INVoiceShortcut_Private.h"

static NSString *nameOf(INShortcut *shortcut) {
  return shortcut.userActivity.title ?: shortcut.intent.suggestedInvocationPhrase ?: (shortcut.intent ? NSStringFromClass([shortcut.intent class]) : @"Shortcut");
}
static void silent(void) { apx_gap("Intents: nobody listens for the phrase of a shortcut"); }
// The name of the shortcut, the field for the phrase, and what else can be pressed.
static UITextField *fill(UIViewController *vc, NSString *title, NSString *name, NSString *phrase, UIButton *button, void (^cancel)(void),
                         UINavigationItem *__strong *item) {
  UILabel *label = [UILabel new], *when = [UILabel new];
  label.text = name;
  label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2];
  label.numberOfLines = 0;
  when.text = @"When I say:";
  when.textColor = UIColor.secondaryLabelColor;
  UITextField *field = [UITextField new];
  field.text = phrase;
  field.placeholder = @"Phrase";
  field.borderStyle = UITextBorderStyleRoundedRect;
  UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ label, when, field, button ]];
  stack.axis = UILayoutConstraintAxisVertical;
  stack.spacing = 16;
  stack.translatesAutoresizingMaskIntoConstraints = NO;
  UIView *content = [UIView new];
  [content addSubview:stack];
  [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:24].active = YES;
  [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20].active = YES;
  [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20].active = YES;
  *item = ApxPlaceholder(vc, title, @"Cancel", content, nil, cancel);
  return field;
}
static UIButton *press(UIViewController *vc, NSString *title, SEL action) {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  [b setTitle:title forState:UIControlStateNormal];
  b.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
  [b addTarget:vc action:action forControlEvents:UIControlEventTouchUpInside];
  return b;
}

@implementation INUIAddVoiceShortcutViewController {
  INShortcut *_shortcut;
  UITextField *_phrase;
}
- (instancetype)initWithShortcut:(INShortcut *)shortcut {
  if ((self = [super initWithNibName:nil bundle:nil])) _shortcut = shortcut;
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  __weak INUIAddVoiceShortcutViewController *weak = self;
  NSString *phrase = _shortcut.userActivity.suggestedInvocationPhrase ?: _shortcut.intent.suggestedInvocationPhrase ?: nameOf(_shortcut);
  UINavigationItem *item;
  _phrase = fill(self, @"Add to Siri", nameOf(_shortcut), phrase, press(self, @"Add to Siri", @selector(_apxAdd)),
                 ^{ [weak.delegate addVoiceShortcutViewControllerDidCancel:weak]; }, &item);
}
- (void)_apxAdd {
  NSString *says = [_phrase.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (!says.length || !_shortcut) return;
  silent();
  INVoiceShortcut *made = [[INVoiceShortcut alloc] _initApx:_shortcut phrase:says identifier:[NSUUID UUID]];
  _shortcut = nil;  // added once, however often it is pressed before the app takes the sheet away
  [INVoiceShortcutCenter.sharedCenter _apxKeep:made.identifier as:made];
  [_delegate addVoiceShortcutViewController:self didFinishWithVoiceShortcut:made error:nil];
}
@end

@implementation INUIEditVoiceShortcutViewController {
  INVoiceShortcut *_shortcut;
  UITextField *_phrase;
}
- (instancetype)initWithVoiceShortcut:(INVoiceShortcut *)shortcut {
  if ((self = [super initWithNibName:nil bundle:nil])) _shortcut = shortcut;
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  __weak INUIEditVoiceShortcutViewController *weak = self;
  UIButton *remove = press(self, @"Delete Shortcut", @selector(_apxDelete));
  [remove setTitleColor:UIColor.systemRedColor forState:UIControlStateNormal];
  UINavigationItem *item;
  _phrase = fill(self, @"Edit Shortcut", nameOf(_shortcut.shortcut), _shortcut.invocationPhrase, remove,
                 ^{ [weak.delegate editVoiceShortcutViewControllerDidCancel:weak]; }, &item);
  item.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(_apxSave)];
}
- (void)_apxSave {
  NSString *says = [_phrase.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (!says.length || !_shortcut) return;
  INVoiceShortcut *changed = [[INVoiceShortcut alloc] _initApx:_shortcut.shortcut phrase:says identifier:_shortcut.identifier];
  [INVoiceShortcutCenter.sharedCenter _apxKeep:changed.identifier as:changed];
  _shortcut = changed;
  [_delegate editVoiceShortcutViewController:self didUpdateVoiceShortcut:changed error:nil];
}
- (void)_apxDelete {
  NSUUID *gone = _shortcut.identifier;
  if (!gone) return;
  _shortcut = nil;  // Done, pressed after this, brings nothing back
  [INVoiceShortcutCenter.sharedCenter _apxKeep:gone as:nil];
  [_delegate editVoiceShortcutViewController:self didDeleteVoiceShortcutWithIdentifier:gone];
}
@end

@implementation INUIAddVoiceShortcutButton
- (instancetype)initWithStyle:(INUIAddVoiceShortcutButtonStyle)style {
  if (!(self = [super initWithFrame:CGRectMake(0, 0, 150, 44)])) return nil;  // UNDOCUMENTED: the size it wants, and its corners
  self.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
  self.cornerRadius = 9;
  self.style = style;
  [self addTarget:self action:@selector(_apxPressed) forControlEvents:UIControlEventTouchUpInside];
  [self _apxUpdate];
  return self;
}
- (CGFloat)cornerRadius { return self.layer.cornerRadius; }
- (void)setCornerRadius:(CGFloat)radius { self.layer.cornerRadius = radius; }
- (void)setStyle:(INUIAddVoiceShortcutButtonStyle)style {
  _style = style;
  BOOL automatic = style >= INUIAddVoiceShortcutButtonStyleAutomatic, black = style == INUIAddVoiceShortcutButtonStyleBlack || style == INUIAddVoiceShortcutButtonStyleBlackOutline;
  UIColor *back = automatic ? UIColor.systemBackgroundColor : black ? UIColor.blackColor : UIColor.whiteColor;
  UIColor *text = automatic ? UIColor.labelColor : black ? UIColor.whiteColor : UIColor.blackColor;
  BOOL outline = style == INUIAddVoiceShortcutButtonStyleWhiteOutline || style == INUIAddVoiceShortcutButtonStyleBlackOutline ||
                 style == INUIAddVoiceShortcutButtonStyleAutomaticOutline;
  self.backgroundColor = back;
  [self setTitleColor:text forState:UIControlStateNormal];
  self.layer.borderWidth = outline ? 1 : 0;
  self.layer.borderColor = UIColor.lightGrayColor.CGColor;
}
- (void)setShortcut:(INShortcut *)shortcut {
  _shortcut = shortcut;
  [self _apxUpdate];
}
- (void)_apxUpdate {
  BOOL added = _shortcut && [INVoiceShortcutCenter.sharedCenter _apxFor:_shortcut];
  [self setTitle:added ? @"Added to Siri" : @"Add to Siri" forState:UIControlStateNormal];
}
- (void)didMoveToWindow {
  [super didMoveToWindow];
  if (self.window) [self _apxUpdate];
}
- (void)_apxPressed {
  if (!_shortcut) return;
  INVoiceShortcut *added = [INVoiceShortcutCenter.sharedCenter _apxFor:_shortcut];
  if (added) [_delegate presentEditVoiceShortcutViewController:[[INUIEditVoiceShortcutViewController alloc] initWithVoiceShortcut:added] forAddVoiceShortcutButton:self];
  else [_delegate presentAddVoiceShortcutViewController:[[INUIAddVoiceShortcutViewController alloc] initWithShortcut:_shortcut] forAddVoiceShortcutButton:self];
}
- (CGSize)intrinsicContentSize { return CGSizeMake(150, 44); }
- (CGSize)sizeThatFits:(CGSize)size { return self.intrinsicContentSize; }
@end
