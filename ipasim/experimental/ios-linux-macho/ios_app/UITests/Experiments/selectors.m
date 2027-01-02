// Compile this client for the simulator. The fixture only overrides async setup.
#import <XCTest/XCTest.h>

void exerciseSelectors(XCTestCase *test, NSPredicate *predicate, id object) {
  [test setUpWithCompletionHandler:^(NSError *error) {}];
  [test tearDownWithCompletionHandler:^(NSError *error) {}];
  [test expectationForPredicate:predicate evaluatedWithObject:object handler:^BOOL { return YES; }];
}
