// A contact's card and its form, what the user could be recognised by, and the extensions that Spotlight asks.
#import <ContactsUI/ContactsUI.h>
#import <CoreSpotlight/CoreSpotlight.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import "Check.h"

static UIViewController *root(void) { return UIApplication.sharedApplication.delegate.window.rootViewController; }
static void collect(UIView *v, Class c, NSMutableArray *into) {
  if ([v isKindOfClass:c]) [into addObject:v];
  for (UIView *s in v.subviews) collect(s, c, into);
}
static NSArray *all(UIView *v, Class c) {
  NSMutableArray *some = [NSMutableArray array];
  collect(v, c, some);
  return some;
}
static BOOL shows(UIView *v, NSString *text) {
  for (UILabel *l in all(v, UILabel.class)) if ([l.text isEqual:text]) return YES;
  return NO;
}
static UITextField *field(UIView *v, NSString *hint) {
  for (UITextField *f in all(v, UITextField.class)) if ([f.placeholder isEqual:hint]) return f;
  return nil;
}

// ---- Contacts ----
@interface CardWatcher : NSObject <CNContactViewControllerDelegate, LAEnvironmentObserver> {
 @public
  CNContact *done;
  int ends, asked;
  NSString *key;
  LAEnvironmentState *old;
}
@end
@implementation CardWatcher
- (void)contactViewController:(CNContactViewController *)vc didCompleteWithContact:(CNContact *)c { done = c, ends++; }
- (BOOL)contactViewController:(CNContactViewController *)vc shouldPerformDefaultActionForContactProperty:(CNContactProperty *)p {
  key = p.key;
  asked++;
  return NO;
}
- (void)environment:(LAEnvironment *)e stateDidChangeFromOldState:(LAEnvironmentState *)s { old = s; }
@end
static UINavigationController *present(CNContactViewController *card, id<CNContactViewControllerDelegate> d) {
  card.delegate = d;
  UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:card];
  [root() presentViewController:nav animated:NO completion:nil];
  [card.view layoutIfNeeded];
  return nav;
}
static void leave(void) {
  [root() dismissViewControllerAnimated:NO completion:nil];
  waits(^BOOL { return !root().presentedViewController; });
}
static void press(UIBarButtonItem *b) {  // a button of a card, whose table then shows something else
  UIViewController *card = b.target;
  [UIApplication.sharedApplication sendAction:b.action to:card from:b forEvent:nil];
  [card.view layoutIfNeeded];
}

static void checkCards(CardWatcher *w) {
  CNContactStore *store = [CNContactStore new];
  NSArray *keys = @[ [CNContactViewController descriptorForRequiredKeys] ];
  // New: the form, and what comes of it.
  CNMutableContact *half = [CNMutableContact new];
  half.givenName = @"Grace";
  CNContactViewController *card = [CNContactViewController viewControllerForNewContact:half];
  UINavigationController *nav = present(card, w);
  NEED(field(card.view, @"Last name") && field(card.view, @"Add phone"));
  SAME(field(card.view, @"First name").text, @"Grace");
  press(card.navigationItem.leftBarButtonItem);
  CHECK(w->ends == 1 && !w->done && nav.presentingViewController);  // it is left to the delegate to take it away
  field(card.view, @"Last name").text = @"Hopper";
  field(card.view, @"Add phone").text = @"+1 555 0100";
  press(card.navigationItem.rightBarButtonItem);
  NEED(w->ends == 2 && w->done);
  leave();
  CNContact *grace = [store unifiedContactWithIdentifier:w->done.identifier keysToFetch:keys error:NULL];
  NEED(grace != nil);
  SAME(grace.familyName, @"Hopper");
  SAME(grace.phoneNumbers.firstObject.value.stringValue, @"+1 555 0100");
  SAME(grace.phoneNumbers.firstObject.label, CNLabelPhoneNumberMobile);

  // Known: its card, the delegate's word on a press, and a change.
  card = [CNContactViewController viewControllerForContact:grace];
  card.message = @"Admiral";
  nav = present(card, w);
  CHECK(shows(card.view, @"Grace Hopper") && shows(card.view, @"Admiral") && shows(card.view, @"Send Message"));
  PLEASE(@"tap-text +1 555 0100");
  CHECK(waits(^BOOL { return w->asked == 1; }));
  SAME(w->key, CNContactPhoneNumbersKey);
  press(card.navigationItem.rightBarButtonItem);
  field(card.view, @"Company").text = @"Navy";
  field(card.view, @"Phone").text = @"";
  field(card.view, @"Add email").text = @"grace@example.com";
  press(card.navigationItem.rightBarButtonItem);
  CHECK(w->ends == 2 && shows(card.view, @"Navy") && shows(card.view, @"grace@example.com") && !shows(card.view, @"Send Message"));
  leave();
  grace = [store unifiedContactWithIdentifier:grace.identifier keysToFetch:keys error:NULL];
  CHECK(grace.phoneNumbers.count == 0 && [grace.organizationName isEqual:@"Navy"] && [grace.givenName isEqual:@"Grace"]);

  // Unknown: with a store it can be added, to somebody who is there as well.
  CNMutableContact *caller = [CNMutableContact new];
  caller.phoneNumbers = @[ [CNLabeledValue labeledValueWithLabel:CNLabelWork value:[CNPhoneNumber phoneNumberWithStringValue:@"555 0199"]] ];
  card = [CNContactViewController viewControllerForUnknownContact:caller];
  card.alternateName = @"Unknown Caller";
  card.allowsActions = NO;
  present(card, w);
  CHECK(shows(card.view, @"Unknown Caller") && !shows(card.view, @"Create New Contact") && !shows(card.view, @"Send Message"));
  leave();
  card = [CNContactViewController viewControllerForUnknownContact:caller];
  card.contactStore = store;
  present(card, w);
  CHECK(shows(card.view, @"No Name") && shows(card.view, @"Create New Contact"));
  PLEASE(@"tap-text Add to Existing Contact");
  NEED(waits(^BOOL { return card.presentedViewController != nil; }));
  PLEASE(@"tap-text Grace Hopper");
  NEED(waits(^BOOL { return field(card.view, @"Phone") != nil; }));
  SAME(field(card.view, @"Phone").text, @"555 0199");
  press(card.navigationItem.rightBarButtonItem);
  CHECK(w->ends == 3 && [w->done.identifier isEqual:grace.identifier] && w->done.emailAddresses.count == 1);
  leave();
  grace = [store unifiedContactWithIdentifier:grace.identifier keysToFetch:keys error:NULL];
  SAME(grace.phoneNumbers.firstObject.label, CNLabelWork);

  CNContact *part = [store unifiedContactWithIdentifier:grace.identifier keysToFetch:@[ CNContactGivenNameKey ] error:NULL];
  NSString *thrown = nil;
  @try { (void)[CNContactViewController viewControllerForContact:part]; } @catch (NSException *e) { thrown = e.name; }
  SAME(thrown, CNContactPropertyNotFetchedExceptionName);
  CNSaveRequest *gone = [CNSaveRequest new];
  [gone deleteContact:[grace mutableCopy]];
  CHECK([store executeSaveRequest:gone error:NULL]);
}

// ---- Spotlight's extensions ----
static NSArray *gReindexed;
@interface CheckIndexHandler : CSIndexExtensionRequestHandler
@end
@implementation CheckIndexHandler
- (void)searchableIndex:(CSSearchableIndex *)index reindexSearchableItemsWithIdentifiers:(NSArray *)identifiers acknowledgementHandler:(void (^)(void))done {
  gReindexed = identifiers;
  done();
}
@end
@interface CheckImporter : CSImportExtension
@end
@implementation CheckImporter
- (BOOL)updateAttributes:(CSSearchableItemAttributeSet *)a forFileAtURL:(NSURL *)url error:(NSError **)error {
  a.title = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:error];
  return a.title != nil;
}
@end

void checkPeople(void) {
  CardWatcher *w = [CardWatcher new];
  checkCards(w);

  LAEnvironment *user = LAEnvironment.currentUser;
  LAEnvironmentState *state = user.state;
  CHECK(state.biometry.isUsable && state.biometry.isEnrolled && !state.biometry.isLockedOut && state.biometry.biometryType == LABiometryTypeFaceID);
  CHECK(state.biometry.stateHash.length && state.userPassword.isSet && !state.companions.count && state.allMechanisms.count == 2);
  [user addObserver:w];
  PLEASE(@"biometrics unenroll");
  NEED(waits(^BOOL { return w->old != nil; }));
  CHECK(w->old == state && !user.state.biometry.isEnrolled && !user.state.biometry.isUsable && user.state.userPassword.isUsable);
  [user removeObserver:w];
  PLEASE(@"biometrics auto");
  CHECK(waits(^BOOL { return user.state.biometry.isEnrolled; }) && w->old == state);

  PLEASE(@"spotlight reindex one two");
  CHECK(waits(^BOOL { return gReindexed != nil; }));
  SAME(gReindexed, (@[ @"one", @"two" ]));
  NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/a list.apxnote"];
  [@"Eggs and flour" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  PLEASE(@"spotlight import Documents/a list.apxnote");
  __block NSString *found = nil;
  CHECK(waits(^BOOL {
    __block BOOL over = NO;
    CSSearchQuery *q = [[CSSearchQuery alloc] initWithQueryString:@"title == \"Eggs*\"" attributes:@[ @"title" ]];
    q.foundItemsHandler = ^(NSArray<CSSearchableItem *> *items) { dispatch_async(dispatch_get_main_queue(), ^{ found = items.firstObject.uniqueIdentifier; }); };
    q.completionHandler = ^(NSError *e) { dispatch_async(dispatch_get_main_queue(), ^{ over = YES; }); };
    [q start];
    for (int i = 0; i < 200 && !over; i++) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.005]];
    return found != nil;
  }));
  CHECK([found hasSuffix:@"/Documents/a list.apxnote"]);
}
