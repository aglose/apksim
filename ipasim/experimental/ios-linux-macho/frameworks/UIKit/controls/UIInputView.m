// Views in the keyboard's place or above it. TextEditing.m places them.
#import <UIKit/UIKit.h>
#import <Contacts/Contacts.h>
#import "../layout/UIKitBridge_Private.h"

@interface UILexiconEntry ()
- (instancetype)_apxInitWith:(NSString *)word __attribute__((objc_method_family(init)));
@end
@interface UILexicon ()
- (instancetype)_apxInitWith:(NSArray<UILexiconEntry *> *)entries __attribute__((objc_method_family(init)));
@end

@implementation UIInputView
- (instancetype)initWithFrame:(CGRect)frame inputViewStyle:(UIInputViewStyle)style {
  if ((self = [super initWithFrame:frame])) {
    _inputViewStyle = style;
    if (style == UIInputViewStyleKeyboard)
      self.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        return t.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:0.17 alpha:1]
                                                                : [UIColor colorWithRed:0.82 green:0.835 blue:0.86 alpha:1];
      }];
  }
  return self;
}
- (instancetype)initWithFrame:(CGRect)frame { return [self initWithFrame:frame inputViewStyle:UIInputViewStyleDefault]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) _inputViewStyle = [c decodeIntegerForKey:@"UIInputViewStyle"];
  return self;
}
- (void)setAllowsSelfSizing:(BOOL)allows {
  _allowsSelfSizing = allows;
  apx_input_view_changed(self);
}
@end

@implementation UILexiconEntry
- (instancetype)_apxInitWith:(NSString *)word {
  if ((self = [super init])) _documentText = [word copy], _userInput = [word.lowercaseString copy];
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation UILexicon
- (instancetype)_apxInitWith:(NSArray<UILexiconEntry *> *)entries {
  if ((self = [super init])) _entries = entries;
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

@implementation UIInputViewController
- (void)loadView {
  if (self.nibName) [super loadView];
  else self.view = [[UIInputView alloc] initWithFrame:CGRectZero inputViewStyle:UIInputViewStyleKeyboard];
}
- (UIInputView *)inputView {
  UIView *v = self.view;
  return [v isKindOfClass:[UIInputView class]] ? (UIInputView *)v : nil;
}
- (void)setInputView:(UIInputView *)view { self.view = view; }
// UNDOCUMENTED: how a name is typed; here in small letters.
- (void)requestSupplementaryLexiconWithCompletion:(void (^)(UILexicon *))handler {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSMutableOrderedSet<NSString *> *words = [NSMutableOrderedSet orderedSet];
    if ([CNContactStore authorizationStatusForEntityType:CNEntityTypeContacts] == CNAuthorizationStatusAuthorized) {
      CNContactFetchRequest *all = [[CNContactFetchRequest alloc] initWithKeysToFetch:@[ CNContactGivenNameKey, CNContactFamilyNameKey ]];
      [[CNContactStore new] enumerateContactsWithFetchRequest:all error:NULL usingBlock:^(CNContact *c, BOOL *stop) {
        if (c.givenName.length) [words addObject:c.givenName];
        if (c.familyName.length) [words addObject:c.familyName];
        *stop = words.count > 20000;
      }];
    }
    NSMutableArray *entries = [NSMutableArray array];
    for (NSString *w in words) [entries addObject:[[UILexiconEntry alloc] _apxInitWith:w]];
    UILexicon *lexicon = [[UILexicon alloc] _apxInitWith:entries];
    dispatch_async(dispatch_get_main_queue(), ^{ handler(lexicon); });
  });
}
- (BOOL)hasFullAccess { return NO; }  // these two are for keyboards in extensions
- (BOOL)needsInputModeSwitchKey { return NO; }
- (void)dismissKeyboard { [UIApplication.sharedApplication sendAction:@selector(resignFirstResponder) to:nil from:self forEvent:nil]; }
@end
