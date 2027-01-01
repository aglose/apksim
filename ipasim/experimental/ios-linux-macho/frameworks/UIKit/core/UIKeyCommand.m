// Commands, and a hardware keyboard: a key goes to the key commands of the responder chain, then as a press along it,
// then to the text input. Text input comes first for what it types itself, unless a command asks for priority.
#import "UIKitCore_Private.h"
#import <objc/runtime.h>
#include <strings.h>

#define INPUT(name) NSString *const UIKeyInput##name = @"UIKeyInput" #name
INPUT(UpArrow);
INPUT(DownArrow);
INPUT(LeftArrow);
INPUT(RightArrow);
INPUT(Escape);
INPUT(PageUp);
INPUT(PageDown);
INPUT(Home);
INPUT(End);
NSString *const UIKeyInputDelete = @"\x08";
INPUT(F1);
INPUT(F2);
INPUT(F3);
INPUT(F4);
INPUT(F5);
INPUT(F6);
INPUT(F7);
INPUT(F8);
INPUT(F9);
INPUT(F10);
INPUT(F11);
INPUT(F12);

@implementation UICommandAlternate
@synthesize title = _title, action = _action, modifierFlags = _flags;
+ (instancetype)alternateWithTitle:(NSString *)title action:(SEL)action modifierFlags:(UIKeyModifierFlags)flags {
  UICommandAlternate *a = [[self alloc] init];
  a->_title = [title copy];
  a->_action = action;
  a->_flags = flags;
  return a;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

@implementation UICommand {
 @package
  NSString *_title;
  UIImage *_image;
  SEL _action;
  id _propertyList;
  NSArray *_alternates;
}
@synthesize title = _title, image = _image, action = _action, propertyList = _propertyList, alternates = _alternates;
+ (instancetype)commandWithTitle:(NSString *)title image:(UIImage *)image action:(SEL)action propertyList:(id)list {
  return [self commandWithTitle:title image:image action:action propertyList:list alternates:@[]];
}
+ (instancetype)commandWithTitle:(NSString *)title image:(UIImage *)image action:(SEL)action propertyList:(id)list
                      alternates:(NSArray<UICommandAlternate *> *)alternates {
  UICommand *c = [[self alloc] init];
  c->_title = [title copy] ?: @"";
  c->_image = image;
  c->_action = action;
  c->_propertyList = [list copy];
  c->_alternates = [alternates copy] ?: @[];
  return c;
}
- (id)copyWithZone:(NSZone *)zone {
  UICommand *c = [super copyWithZone:zone];
  c->_title = _title;
  c->_image = _image;
  c->_action = _action;
  c->_propertyList = _propertyList;
  c->_alternates = _alternates;
  c.discoverabilityTitle = _discoverabilityTitle;
  c.attributes = _attributes;
  c.state = _state;
  return c;
}
@end

@implementation UIKeyCommand {
 @package
  NSString *_input;
  UIKeyModifierFlags _flags;
}
@synthesize input = _input, modifierFlags = _flags;
- (instancetype)init {
  if ((self = [super init])) _allowsAutomaticLocalization = _allowsAutomaticMirroring = YES;
  return self;
}
+ (instancetype)commandWithTitle:(NSString *)title image:(UIImage *)image action:(SEL)action input:(NSString *)input
                   modifierFlags:(UIKeyModifierFlags)flags propertyList:(id)list {
  return [self commandWithTitle:title image:image action:action input:input modifierFlags:flags propertyList:list
                     alternates:@[]];
}
+ (instancetype)commandWithTitle:(NSString *)title image:(UIImage *)image action:(SEL)action input:(NSString *)input
                   modifierFlags:(UIKeyModifierFlags)flags propertyList:(id)list
                      alternates:(NSArray<UICommandAlternate *> *)alternates {
  UIKeyCommand *c = [self commandWithTitle:title image:image action:action propertyList:list alternates:alternates];
  c->_input = [input copy];
  c->_flags = flags;
  return c;
}
+ (instancetype)keyCommandWithInput:(NSString *)input modifierFlags:(UIKeyModifierFlags)flags action:(SEL)action {
  return [self commandWithTitle:@"" image:nil action:action input:input modifierFlags:flags propertyList:nil];
}
+ (instancetype)keyCommandWithInput:(NSString *)input modifierFlags:(UIKeyModifierFlags)flags action:(SEL)action
               discoverabilityTitle:(NSString *)title {
  UIKeyCommand *c = [self keyCommandWithInput:input modifierFlags:flags action:action];
  c.discoverabilityTitle = title;
  return c;
}
- (id)copyWithZone:(NSZone *)zone {
  UIKeyCommand *c = [super copyWithZone:zone];
  c->_input = _input;
  c->_flags = _flags;
  c.wantsPriorityOverSystemBehavior = _wantsPriorityOverSystemBehavior;
  c.allowsAutomaticLocalization = _allowsAutomaticLocalization;
  c.allowsAutomaticMirroring = _allowsAutomaticMirroring;
  return c;
}
@end

static const char kCommands;
@implementation UIViewController (UIKeyCommand)
- (NSArray<UIKeyCommand *> *)keyCommands {
  return [objc_getAssociatedObject(self, &kCommands) copy];
}
- (void)addKeyCommand:(UIKeyCommand *)command {
  if (!command) return;
  NSMutableArray *all = objc_getAssociatedObject(self, &kCommands);
  if (!all) {
    all = [NSMutableArray array];
    objc_setAssociatedObject(self, &kCommands, all, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  [all addObject:command];
}
- (void)removeKeyCommand:(UIKeyCommand *)command {
  [(NSMutableArray *)objc_getAssociatedObject(self, &kCommands) removeObject:command];
}
- (BOOL)performsActionsWhilePresentingModally {
  return YES;
}
@end

// ---- Keys ----
@implementation UIKey {
 @package
  NSString *_characters, *_plain;
  UIKeyModifierFlags _flags;
  UIKeyboardHIDUsage _code;
}
@synthesize characters = _characters, charactersIgnoringModifiers = _plain, modifierFlags = _flags, keyCode = _code;
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

static UIKey *keyNamed(const char *name, UIKeyModifierFlags flags) {
  static NSDictionary<NSString *, NSArray *> *named;  // input, HID usage
  if (!named) {
    named = @{
      @"UP" : @[ UIKeyInputUpArrow, @(UIKeyboardHIDUsageKeyboardUpArrow) ],
      @"DOWN" : @[ UIKeyInputDownArrow, @(UIKeyboardHIDUsageKeyboardDownArrow) ],
      @"LEFT" : @[ UIKeyInputLeftArrow, @(UIKeyboardHIDUsageKeyboardLeftArrow) ],
      @"RIGHT" : @[ UIKeyInputRightArrow, @(UIKeyboardHIDUsageKeyboardRightArrow) ],
      @"ESCAPE" : @[ UIKeyInputEscape, @(UIKeyboardHIDUsageKeyboardEscape) ],
      @"ESC" : @[ UIKeyInputEscape, @(UIKeyboardHIDUsageKeyboardEscape) ],
      @"PAGE_UP" : @[ UIKeyInputPageUp, @(UIKeyboardHIDUsageKeyboardPageUp) ],
      @"PAGE_DOWN" : @[ UIKeyInputPageDown, @(UIKeyboardHIDUsageKeyboardPageDown) ],
      @"MOVE_HOME" : @[ UIKeyInputHome, @(UIKeyboardHIDUsageKeyboardHome) ],
      @"MOVE_END" : @[ UIKeyInputEnd, @(UIKeyboardHIDUsageKeyboardEnd) ],
      @"DEL" : @[ @"\b", @(UIKeyboardHIDUsageKeyboardDeleteOrBackspace) ],
      @"BACKSPACE" : @[ @"\b", @(UIKeyboardHIDUsageKeyboardDeleteOrBackspace) ],
      @"DELETE" : @[ @"\b", @(UIKeyboardHIDUsageKeyboardDeleteOrBackspace) ],
      @"ENTER" : @[ @"\r", @(UIKeyboardHIDUsageKeyboardReturnOrEnter) ],
      @"RETURN" : @[ @"\r", @(UIKeyboardHIDUsageKeyboardReturnOrEnter) ],
      @"TAB" : @[ @"\t", @(UIKeyboardHIDUsageKeyboardTab) ],
      @"SPACE" : @[ @" ", @(UIKeyboardHIDUsageKeyboardSpacebar) ],
    };
  }
  if (!strncasecmp(name, "DPAD_", 5)) name += 5;
  NSString *n = [NSString stringWithUTF8String:name];
  UIKey *k = [UIKey new];
  k->_flags = flags;
  NSArray *known = named[n.uppercaseString];
  int f = 0;
  if (known) {
    k->_plain = k->_characters = known[0];
    k->_code = [known[1] integerValue];
  } else if ((name[0] == 'F' || name[0] == 'f') && (f = atoi(name + 1)) >= 1 && f <= 12) {
    k->_plain = k->_characters = [NSString stringWithFormat:@"UIKeyInputF%d", f];
    k->_code = UIKeyboardHIDUsageKeyboardF1 + f - 1;
  } else if (n.length == 1) {
    k->_plain = n.lowercaseString;
    k->_characters = flags & UIKeyModifierShift ? n.uppercaseString : k->_plain;
    unichar c = [k->_plain characterAtIndex:0];
    static const char *symbols = "-=[]\\#;'`,./";
    const char *at = c && c < 128 ? strchr(symbols, c) : NULL;
    k->_code = c >= 'a' && c <= 'z' ? UIKeyboardHIDUsageKeyboardA + c - 'a'
               : c == '0'           ? UIKeyboardHIDUsageKeyboard0
               : c >= '1' && c <= '9' ? UIKeyboardHIDUsageKeyboard1 + c - '1'
               : at                 ? UIKeyboardHIDUsageKeyboardHyphen + (at - symbols)
                                    : 0;
  } else {
    return nil;
  }
  return k;
}

NSArray<UIKeyCommand *> *ApxMenuKeyCommands(void);  // UIMenuSystem.m
static BOOL runCommand(UIResponder *first, UIKey *k, BOOL priorityOnly) {
  UIKeyModifierFlags all = UIKeyModifierShift | UIKeyModifierControl | UIKeyModifierAlternate | UIKeyModifierCommand;
  BOOL menu = NO;
  for (UIResponder *r = first; r || !menu; r = r.nextResponder) {
    if (!r) menu = YES;  // those of the main menu are the last
    for (UIKeyCommand *c in r ? r.keyCommands : ApxMenuKeyCommands()) {
      if (!c.input || (c.modifierFlags & all) != k->_flags) continue;
      if ([c.input caseInsensitiveCompare:k->_plain] != NSOrderedSame) continue;
      if (priorityOnly && !c.wantsPriorityOverSystemBehavior) continue;
      UIResponder *target = [first targetForAction:c.action withSender:c];
      if (!target) continue;
      UIKeyCommand *now = [c copy];  // what is said about it holds for this press only
      [target validateCommand:now];
      if (now.attributes & UIMenuElementAttributesDisabled) continue;
      [[UIApplication sharedApplication] sendAction:c.action to:target from:menu ? now : c forEvent:nil];
      return YES;
    }
  }
  return NO;
}

static BOOL sendPresses(UIResponder *first, UIKey *k, BOOL *taken) {
  BOOL heard = NO;
  IMP base = class_getMethodImplementation([UIResponder class], @selector(pressesBegan:withEvent:));
  for (UIResponder *r = first; r && !heard; r = r.nextResponder) {
    heard = class_getMethodImplementation(object_getClass(r), @selector(pressesBegan:withEvent:)) != base;
  }
  if (!heard) return NO;
  UIPress *p = [UIPress new];
  p->_time = apx_now();
  p->_key = k;
  p->_responder = first;
  p->_window = ApxMainWindow();
  switch (k->_code) {
    case UIKeyboardHIDUsageKeyboardUpArrow: p->_type = UIPressTypeUpArrow; break;
    case UIKeyboardHIDUsageKeyboardDownArrow: p->_type = UIPressTypeDownArrow; break;
    case UIKeyboardHIDUsageKeyboardLeftArrow: p->_type = UIPressTypeLeftArrow; break;
    case UIKeyboardHIDUsageKeyboardRightArrow: p->_type = UIPressTypeRightArrow; break;
    default: p->_type = -1;  // a key without a name of its own, as on a device
  }
  UIPressesEvent *e = [UIPressesEvent new];
  NSSet *all = [NSSet setWithObject:p];
  e->_time = p->_time;
  e->_type = UIEventTypePresses;
  e->_presses = all;
  p->_phase = UIPressPhaseBegan;
  [first pressesBegan:all withEvent:e];
  *taken = e->_taken;
  p->_phase = UIPressPhaseEnded;
  [first pressesEnded:all withEvent:e];
  return YES;
}

static BOOL moveCaret(UIResponder *r, UIKey *k) {
  if (![r conformsToProtocol:@protocol(UITextInput)]) return NO;
  id<UITextInput> t = (id<UITextInput>)r;
  UITextLayoutDirection to = k->_code == UIKeyboardHIDUsageKeyboardUpArrow      ? UITextLayoutDirectionUp
                             : k->_code == UIKeyboardHIDUsageKeyboardDownArrow ? UITextLayoutDirectionDown
                             : k->_code == UIKeyboardHIDUsageKeyboardLeftArrow ? UITextLayoutDirectionLeft
                                                                               : UITextLayoutDirectionRight;
  BOOL back = to == UITextLayoutDirectionLeft || to == UITextLayoutDirectionUp;
  UITextRange *now = t.selectedTextRange;
  if (!now) return NO;
  UITextPosition *p = back ? now.start : now.end;
  // An arrow on a selection only drops it.
  if (now.empty || k->_flags & UIKeyModifierShift) p = [t positionFromPosition:p inDirection:to offset:1] ?: p;
  BOOL grows = k->_flags & UIKeyModifierShift;
  t.selectedTextRange = [t textRangeFromPosition:grows && !back ? now.start : p toPosition:grows && back ? now.end : p];
  return YES;
}
// What the text input does with the key itself. NO when it is not its business.
static BOOL typeKey(UIResponder *r, UIKey *k) {
  if (k->_flags & (UIKeyModifierControl | UIKeyModifierCommand)) {
    unichar c = [k->_plain characterAtIndex:0];
    if (k->_plain.length != 1) return NO;
    if (c == 'z') {
      [r.undoManager undo];
      return r.undoManager != nil;
    }
    SEL s = c == 'a' ? @selector(selectAll:) : c == 'c' ? @selector(copy:) : c == 'v' ? @selector(paste:)
            : c == 'x' ? @selector(cut:) : NULL;
    if (!s) {  // where the user may change the look of letters
      s = c == 'b' ? @selector(toggleBoldface:) : c == 'i' ? @selector(toggleItalics:) : c == 'u' ? @selector(toggleUnderline:) : NULL;
      if (!s || ![r canPerformAction:s withSender:k]) return NO;
    }
    return s && [[UIApplication sharedApplication] sendAction:s to:nil from:nil forEvent:nil];
  }
  if (k->_code == UIKeyboardHIDUsageKeyboardEscape) return [r resignFirstResponder];
  if (k->_code >= UIKeyboardHIDUsageKeyboardRightArrow && k->_code <= UIKeyboardHIDUsageKeyboardUpArrow) {
    return moveCaret(r, k);
  }
  NSString *text = k->_characters;
  if ([text hasPrefix:@"UIKeyInput"]) return NO;
  return apx_type_text(r, [text isEqualToString:@"\r"] ? @"\n" : text);
}

int ApxKeyPress(const char *name, UIKeyModifierFlags flags) {
  UIKey *k = keyNamed(name, flags);
  if (!k) return -1;
  UIResponder *r = ApxFirstResponder();
  // Without a first responder keys go to the controller on top.
  UIResponder *first = r ?: apx_vc_top(ApxMainWindow()) ?: (UIResponder *)ApxMainWindow();
  BOOL takesText = r && [r conformsToProtocol:@protocol(UIKeyInput)];
  if (runCommand(first, k, takesText && !(flags & ~UIKeyModifierShift))) return 1;
  BOOL taken = NO, heard = sendPresses(first, k, &taken);
  if (!taken && ApxFocusKey(k->_code, k->_flags, r)) return 1;
  BOOL typed = !taken && r && typeKey(r, k);
  return typed || heard;
}
