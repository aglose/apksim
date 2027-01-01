// The tests ask three hosts on the internet: their addresses lead to the check's own server.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
@implementation NSURL (Here)
+ (void)load { method_exchangeImplementations(class_getClassMethod(self, @selector(URLWithString:)), class_getClassMethod(self, @selector(here_URLWithString:))); }
+ (NSURL *)here_URLWithString:(NSString *)s {
  NSString *base = NSProcessInfo.processInfo.environment[@"HTTPBIN_BASE_URL"];
  for (NSString *host in @[ @"http://scitechdaily.com", @"https://secure.gravatar.com", @"https://httpbingo.org" ])
    if (base && [s hasPrefix:host]) s = [base stringByAppendingString:[s substringFromIndex:host.length]];
  return [self here_URLWithString:s];
}
@end

// Their certificates were valid until 2021: the trusts that they make are for a day before that.
#import "Tests.pch"
#undef SecTrustCreateWithCertificates
OSStatus here_trust(CFTypeRef certificates, CFTypeRef policies, SecTrustRef *trust) {
  OSStatus status = SecTrustCreateWithCertificates(certificates, policies, trust);
  if (!status) SecTrustSetVerifyDate(*trust, (__bridge CFDateRef)[NSDate dateWithTimeIntervalSince1970:1606780800]);  // 1 December 2020
  return status;
}
