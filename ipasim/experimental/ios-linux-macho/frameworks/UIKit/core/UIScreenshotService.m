// The command `screenshot [FILE.pdf]`: what a user does with two buttons. The app hears of it, and may give a PDF of its whole content.
#import "UIKitCore_Private.h"

@implementation UIScreenshotService
- (instancetype)_apxInitWithScene:(UIWindowScene *)scene {
  if ((self = [super init])) _windowScene = scene;
  return self;
}
@end
static NSUInteger gAsked;
// The answer comes when the app is ready, so the reply says only whether it was asked, and the log what it gave.
char *ApxScreenshotCommand(NSString *file) {
  [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationUserDidTakeScreenshotNotification object:UIApplication.sharedApplication];
  UIScreenshotService *service = nil;
  for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
    if ([s isKindOfClass:[UIWindowScene class]] && [((UIWindowScene *)s).screenshotService.delegate respondsToSelector:@selector(screenshotService:generatePDFRepresentationWithCompletion:)])
      service = ((UIWindowScene *)s).screenshotService;
  if (!service) return strdup("ok, the app gives no PDF");
  NSUInteger asked = ++gAsked;
  [service.delegate screenshotService:service generatePDFRepresentationWithCompletion:^(NSData *pdf, NSInteger page, CGRect rect) {
    pdf = [pdf copy];
    dispatch_async(dispatch_get_main_queue(), ^{
      if (asked != gAsked) return;  // it answers for an older one, or for the second time
      gAsked++;
      if (!pdf.length) { apx_log("screenshot: the app has no PDF now"); return; }
      BOOL written = file && [pdf writeToFile:file atomically:YES];
      apx_log([NSString stringWithFormat:@"screenshot: %lu bytes of PDF, page %ld, %@%@", (unsigned long)pdf.length, (long)page, NSStringFromCGRect(rect),
                                         !file ? @"" : written ? [@" in " stringByAppendingString:file] : [@", which cannot be written to " stringByAppendingString:file]].UTF8String);
    });
  }];
  return strdup("ok, the app was asked for a PDF");
}
