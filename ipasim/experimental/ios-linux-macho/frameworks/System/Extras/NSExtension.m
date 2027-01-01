#import "UN_Private.h"

@implementation NSExtensionItem
- (id)copyWithZone:(NSZone *)zone {
  NSExtensionItem *copy = [NSExtensionItem new];
  copy.attributedTitle = _attributedTitle;
  copy.attributedContentText = _attributedContentText;
  copy.attachments = _attachments;
  copy.userInfo = _userInfo;
  return copy;
}
@end

@implementation NSExtensionContext
@synthesize _apxHost = _host, _apxActions = _actions;
- (void)_apxSetInputItems:(NSArray *)items { _inputItems = [items copy]; }
- (instancetype)init {
  if ((self = [super init])) _inputItems = @[];
  return self;
}
- (void)completeRequestReturningItems:(NSArray *)items completionHandler:(void (^)(BOOL))completion {
  apx_gap("NSExtensionContext: there is no app that this would return to");
  if (completion) completion(NO);
}
- (void)cancelRequestWithError:(NSError *)error { apx_gap("NSExtensionContext: there is no app that this would return to"); }
- (void)openURL:(NSURL *)url completionHandler:(void (^)(BOOL))completion {
  apx_gap("NSExtensionContext: openURL");
  if (completion) completion(NO);
}
@end

// The entry point of an app extension's program, which another app's request starts on a phone.
int NSExtensionMain(int argc, char **argv) {
  apx_gap("NSExtensionMain: an app extension does not run by itself");
  apx_exit(1, "this is an app extension, not an app");
  return 1;
}
