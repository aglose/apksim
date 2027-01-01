#import <AdServices/AdServices.h>

NSErrorDomain const AAAttributionErrorDomain = @"AAAttributionErrorDomain";
@implementation AAAttribution
+ (NSString *)attributionTokenWithError:(NSError **)error {  // tokens are the App Store's to give
  if (error) *error = [NSError errorWithDomain:AAAttributionErrorDomain code:AAAttributionErrorCodePlatformNotSupported userInfo:nil];
  return nil;
}
@end
