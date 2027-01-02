#import <AuthenticationServices/AuthenticationServices.h>
#import <BackgroundTasks/BackgroundTasks.h>
#import <CoreSpotlight/CoreSpotlight.h>
#import <OSLog/OSLog.h>
#include <assert.h>
#include <stdio.h>

@interface Receiver : NSObject <ASAuthorizationControllerDelegate>
@property (nonatomic) int callbacks;
@end
@implementation Receiver
- (void)authorizationController:(ASAuthorizationController *)controller didCompleteWithError:(NSError *)error {
  assert([error.domain isEqual:ASAuthorizationErrorDomain] && error.code == ASAuthorizationErrorNotHandled);
  self.callbacks++;
}
@end

int main(void) {
  @autoreleasepool {
    Receiver *receiver = [Receiver new];
    BGTaskScheduler *scheduler = BGTaskScheduler.sharedScheduler;
    BGProcessingTaskRequest *task = [[BGProcessingTaskRequest alloc] initWithIdentifier:@"refresh"];
    task.requiresNetworkConnectivity = YES;
    assert([task.identifier isEqual:@"refresh"] && task.requiresNetworkConnectivity);
    NSError *error = nil;
    assert(![scheduler submitTaskRequest:task error:&error]);
    assert([error.domain isEqual:BGTaskSchedulerErrorDomain] && error.code == BGTaskSchedulerErrorCodeNotPermitted);
    [scheduler getPendingTaskRequestsWithCompletionHandler:^(NSArray *requests) {
      assert(requests && !requests.count);
      receiver.callbacks++;
    }];

    error = nil;
    assert(![OSLogStore storeWithScope:OSLogStoreCurrentProcessIdentifier error:&error]);
    assert(error.code == NSFeatureUnsupportedError);
    assert([CSSearchableIndex isIndexingAvailable]);
    CSSearchableItemAttributeSet *attributes = [[CSSearchableItemAttributeSet alloc] initWithItemContentType:@"public.text"];
    attributes.title = @"example";
    CSSearchableItem *item = [[CSSearchableItem alloc] initWithUniqueIdentifier:nil domainIdentifier:nil attributeSet:attributes];
    assert(item.uniqueIdentifier.length && [item.attributeSet.title isEqual:@"example"]);
    [CSSearchableIndex.defaultSearchableIndex indexSearchableItems:@[item] completionHandler:^(NSError *failure) {
      assert(!failure);
      receiver.callbacks++;
    }];

    ASAuthorizationRequest *request = [[ASAuthorizationPasswordProvider new] createRequest];
    ASAuthorizationController *controller = [[ASAuthorizationController alloc] initWithAuthorizationRequests:@[request]];
    controller.delegate = receiver;
    [controller performRequests];
    ASWebAuthenticationSession *web = [[ASWebAuthenticationSession alloc]
        initWithURL:[NSURL URLWithString:@"https://example.invalid/"] callbackURLScheme:@"example"
        completionHandler:^(NSURL *url, NSError *failure) {
          assert(!url && [failure.domain isEqual:ASWebAuthenticationSessionErrorDomain]);
          receiver.callbacks++;
        }];
    assert(![web start]);
    [web cancel];
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:3];
    while (receiver.callbacks < 4 && limit.timeIntervalSinceNow > 0)
      [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    assert(receiver.callbacks == 4);
    puts("service checks passed");
  }
  return 0;
}
