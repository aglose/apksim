// Trust in a chain of certificates: a server's, for an authentication challenge, or one that the app has put together.
// runtime/trust.c checks it. A challenge comes only after the connection was verified (runtime/net.c), so what fails
// here is mostly what the app adds: anchors, a host name, a date.
#import "URLLoading_Private.h"
#import <Security/Security.h>
#include "apx.h"

@interface __APXCertificate : NSObject {
 @public
  NSData *_der;
}
@end
@implementation __APXCertificate
- (BOOL)isEqual:(id)o { return [o isKindOfClass:[__APXCertificate class]] && [_der isEqual:((__APXCertificate *)o)->_der]; }
- (NSUInteger)hash { return _der.hash; }
@end
@interface __APXPolicy : NSObject {
 @public
  int _purpose;  // APX_TRUST_*
  NSString *_host;  // nil: any
}
@end
@implementation __APXPolicy
@end
// What is not const here is read and changed only while the trust is locked.
@interface __APXTrust : NSObject {
 @public
  // What the peer sent, which may be anything, and the path that was built from its own certificate
  NSArray<__APXCertificate *> *_given, *_path;
  NSMutableArray *_older;  // paths: SecTrustGetCertificateAtIndex gives what the trust keeps
  NSArray *_anchors, *_policies;
  BOOL _anchorsOnly;
  NSString *_connectedTo;  // the host whose connection was verified with this chain
  NSDate *_date;
  NSNumber *_result;  // an error code, 0 for trusted; nil until it is evaluated
  ApxTrustErrors _errors, _accepted;  // what is wrong, and SecTrustSetExceptions
}
@end
@implementation __APXTrust
@end

static __APXCertificate *certificate(NSData *der) {
  __APXCertificate *c = [__APXCertificate new];
  c->_der = [der copy];
  return c;
}
static __APXPolicy *policy(int purpose, NSString *host) {
  __APXPolicy *p = [__APXPolicy new];
  p->_purpose = purpose;
  p->_host = [host hasSuffix:@"."] ? [host substringToIndex:host.length - 1] : [host copy];  // the DNS's root
  return p;
}
static __APXTrust *trustIn(NSArray *certificates, id policies) {
  __APXTrust *t = [__APXTrust new];
  t->_given = certificates;
  t->_older = [NSMutableArray array];
  t->_policies = !policies || [policies isKindOfClass:[NSArray class]] ? policies : @[ policies ];
  return t;
}
CFTypeRef APXTrustCreate(NSArray<NSData *> *certificates, NSString *host, BOOL verified) {
  NSMutableArray *chain = [NSMutableArray array];
  for (NSData *d in certificates) [chain addObject:certificate(d)];
  __APXPolicy *p = policy(APX_TRUST_SERVER, host);
  __APXTrust *t = trustIn(chain, p);
  if (verified) t->_connectedTo = p->_host ?: @"";
  return CFBridgingRetain(t);
}
OSStatus SecTrustCreateWithCertificates(CFTypeRef certificates, CFTypeRef policies, SecTrustRef *trust) {
  id all = (__bridge id)certificates;
  if (all && ![all isKindOfClass:[NSArray class]]) all = @[ all ];
  if (![all count] || !trust) return errSecParam;
  *trust = (SecTrustRef)CFBridgingRetain(trustIn([all copy], (__bridge id)policies));
  return errSecSuccess;
}
#define T(ref) ((__bridge __APXTrust *)(ref))

static NSData *joined(NSArray<__APXCertificate *> *certificates, size_t *lengths) {
  NSMutableData *all = [NSMutableData data];
  for (__APXCertificate *c in certificates) {
    *lengths++ = c->_der.length;
    [all appendData:c->_der];
  }
  return all;
}
// A name that cannot be one: "" fits no certificate.
static const char *host_name(NSString *host) {
  const char *name = host.UTF8String;
  return !host || (name && strlen(name) == [host lengthOfBytesUsingEncoding:NSUTF8StringEncoding]) ? name : "";
}
static bool any(const ApxTrustErrors *e) { return e->own[0] || e->own[1] || e->above[0] || e->above[1]; }
static ApxTrustErrors without(ApxTrustErrors e, ApxTrustErrors these) {
  for (int i = 0; i < 2; i++) e.own[i] &= ~these.own[i], e.above[i] &= ~these.above[i];
  return e;
}
static bool take(ApxTrustErrors *e, int code) {
  uint64_t bit = 1ull << code % 64;
  bool there = (e->own[code / 64] | e->above[code / 64]) & bit;
  e->own[code / 64] &= ~bit, e->above[code / 64] &= ~bit;
  return there;
}
// The one that is told: that there is no trust at all comes before what else is wrong.
static OSStatus told(ApxTrustErrors e) {
  enum { NOT_YET = 9, EXPIRED = 10, OTHER_HOST = 62, OTHER_ADDRESS = 64 };  // X509_V_ERR_*
  bool name = take(&e, OTHER_HOST), address = take(&e, OTHER_ADDRESS), expired = take(&e, EXPIRED);
  bool early = take(&e, NOT_YET), period = take(&e, APX_TRUST_TOO_LONG);
  return any(&e)           ? errSecNotTrusted
         : name || address ? errSecHostNameMismatch
         : expired         ? errSecCertificateExpired
         : early           ? errSecCertificateNotValidYet
         : period          ? errSecCertificateValidityPeriodTooLong
                           : errSecSuccess;
}

static OSStatus check(__APXTrust *t) {
  t->_errors = (ApxTrustErrors){0};
  if (!t->_given.count) return errSecNotTrusted;
  size_t *lengths = calloc(t->_given.count + t->_anchors.count, sizeof *lengths), *more = lengths + t->_given.count;
  NSData *given = joined(t->_given, lengths), *anchors = joined(t->_anchors, more);
  t->_path = @[ t->_given[0] ];
  bool failed = false;  // the path is that of the first policy that fails
  for (__APXPolicy *p in t->_policies.count ? t->_policies : @[ policy(APX_TRUST_ANY, nil) ]) {
    ApxTrust in = {.certificates = given.bytes, .lengths = lengths, .count = (int)t->_given.count};
    in.anchors = anchors.bytes, in.anchor_lengths = more, in.anchor_count = (int)t->_anchors.count;
    in.system = !t->_anchorsOnly, in.purpose = p->_purpose, in.host = host_name(p->_host);
    // Unless the app says when: on the machine's own clock. A connection is checked by that too (runtime/net.c), so that a test whose date is far
    // from today can still talk to a server.
    in.when = t->_date ? t->_date.timeIntervalSince1970 : apx_real_time();
    ApxTrustPath out;
    if (!apx_trust_check(&in, &out)) {
      apx_gap("SecTrust: without libcrypto.so.3 no chain is checked: only a connection's own certificate is trusted");
      // The connection was verified for its host, now, with the system's anchors: nothing else is known.
      bool same =
          !p->_host || (t->_connectedTo.length && [p->_host caseInsensitiveCompare:t->_connectedTo] == NSOrderedSame);
      if (!t->_connectedTo || !same || t->_anchorsOnly || t->_date || p->_purpose == APX_TRUST_CLIENT)
        out.errors.own[APX_TRUST_UNKNOWN / 64] |= 1ull << APX_TRUST_UNKNOWN % 64;
    }
    if (out.count && !failed) {
      NSMutableArray *path = [NSMutableArray array];
      const uint8_t *at = out.certificates;
      for (int i = 0; i < out.count; at += out.lengths[i++])
        [path addObject:certificate([NSData dataWithBytes:at length:out.lengths[i]])];
      t->_path = path;
    }
    free(out.certificates);
    failed = failed || any(&out.errors);
    for (int i = 0; i < 2; i++) t->_errors.own[i] |= out.errors.own[i], t->_errors.above[i] |= out.errors.above[i];
  }
  free(lengths);
  [t->_older addObject:t->_path];
  return told(t->_errors);
}
// excepted: whether something is wrong that the app has accepted.
static OSStatus evaluated(__APXTrust *t, bool *excepted) {
  @synchronized(t) {
    if (!t->_result) t->_result = @(check(t));
    OSStatus status = t->_result.intValue, left = any(&t->_errors) ? told(without(t->_errors, t->_accepted)) : status;
    if (excepted) *excepted = status && !left;
    return left;
  }
}
static NSArray<__APXCertificate *> *path(SecTrustRef trust) {
  __APXTrust *t = T(trust);
  @synchronized(t) {
    evaluated(t, NULL);
    return t->_path;
  }
}
bool SecTrustEvaluateWithError(SecTrustRef trust, CFErrorRef *error) {
  if (error) *error = NULL;
  if (!trust) return false;
  OSStatus status = evaluated(T(trust), NULL);
  if (status && error) {
    NSString *what = status == errSecCertificateExpired                 ? @"is expired"
                     : status == errSecCertificateNotValidYet           ? @"is not valid yet"
                     : status == errSecHostNameMismatch                 ? @"name does not match input"
                     : status == errSecCertificateValidityPeriodTooLong ? @"is not standards compliant"
                                                                        : @"is not trusted";
    SecCertificateRef own = SecTrustGetCertificateAtIndex(trust, 0);
    NSString *name = own ? CFBridgingRelease(SecCertificateCopySubjectSummary(own)) : nil;
    NSDictionary *info = @{NSLocalizedDescriptionKey : [NSString stringWithFormat:@"“%@” certificate %@", name, what]};
    *error = (CFErrorRef)CFBridgingRetain([NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:info]);
  }
  return !status;
}
OSStatus SecTrustEvaluate(SecTrustRef trust, SecTrustResultType *result) {
  if (!trust) return errSecParam;
  bool excepted, ok = !evaluated(T(trust), &excepted);
  if (result)
    *result = !ok        ? kSecTrustResultRecoverableTrustFailure
              : excepted ? kSecTrustResultProceed
                         : kSecTrustResultUnspecified;
  return errSecSuccess;
}
OSStatus SecTrustEvaluateAsyncWithError(SecTrustRef trust, dispatch_queue_t queue, SecTrustWithErrorCallback result) {
  id t = (__bridge id)trust;
  dispatch_async(queue, ^{
    CFErrorRef error = NULL;
    bool ok = SecTrustEvaluateWithError((__bridge SecTrustRef)t, &error);
    result((__bridge SecTrustRef)t, ok, error);
    if (error) CFRelease(error);
  });
  return errSecSuccess;
}
OSStatus SecTrustGetTrustResult(SecTrustRef trust, SecTrustResultType *result) {
  if (!trust || !result) return errSecParam;
  @synchronized(T(trust)) {
    if (T(trust)->_result) return SecTrustEvaluate(trust, result);
  }
  *result = kSecTrustResultInvalid;
  return errSecSuccess;
}
#define CHANGE(field, value) \
  if (!trust) return errSecParam; \
  @synchronized(T(trust)) { \
    T(trust)->field = (value); \
    T(trust)->_result = nil; \
  } \
  return errSecSuccess
OSStatus SecTrustSetPolicies(SecTrustRef trust, CFTypeRef policies) {
  id p = (__bridge id)policies;
  if (!p) return errSecParam;
  CHANGE(_policies, [p isKindOfClass:[NSArray class]] ? [p copy] : @[ p ]);
}
// With anchors of its own a trust leaves out the system's, until the app says otherwise.
OSStatus SecTrustSetAnchorCertificates(SecTrustRef trust, CFArrayRef anchors) {
  if (trust) @synchronized(T(trust)) { T(trust)->_anchorsOnly = anchors != NULL; }
  CHANGE(_anchors, [(__bridge NSArray *)anchors copy]);
}
OSStatus SecTrustSetAnchorCertificatesOnly(SecTrustRef trust, Boolean only) { CHANGE(_anchorsOnly, only); }
OSStatus SecTrustSetVerifyDate(SecTrustRef trust, CFDateRef date) { CHANGE(_date, (__bridge NSDate *)date); }
CFAbsoluteTime SecTrustGetVerifyTime(SecTrustRef trust) {
  if (!trust) return 0;
  @synchronized(T(trust)) { return T(trust)->_date ? T(trust)->_date.timeIntervalSinceReferenceDate : apx_real_time() - NSTimeIntervalSince1970; }
}
// Nothing is ever fetched.
OSStatus SecTrustSetNetworkFetchAllowed(SecTrustRef trust, Boolean allowed) {
  return trust ? errSecSuccess : errSecParam;
}
OSStatus SecTrustGetNetworkFetchAllowed(SecTrustRef trust, Boolean *allowed) {
  if (!trust || !allowed) return errSecParam;
  *allowed = false;
  return errSecSuccess;
}
OSStatus SecTrustCopyPolicies(SecTrustRef trust, CFArrayRef *policies) {
  if (!trust || !policies) return errSecParam;
  @synchronized(T(trust)) { *policies = (CFArrayRef)CFBridgingRetain(T(trust)->_policies ?: @[]); }
  return errSecSuccess;
}
OSStatus SecTrustCopyCustomAnchorCertificates(SecTrustRef trust, CFArrayRef *anchors) {
  if (!trust || !anchors) return errSecParam;
  @synchronized(T(trust)) { *anchors = (CFArrayRef)CFBridgingRetain(T(trust)->_anchors); }
  return errSecSuccess;
}
// All that is wrong with this certificate now. Another error later is not covered by it.
CFDataRef SecTrustCopyExceptions(SecTrustRef trust) {
  if (!trust || !T(trust)->_given.count) return NULL;
  @synchronized(T(trust)) {
    evaluated(T(trust), NULL);
    NSMutableData *d = [NSMutableData dataWithBytes:&T(trust)->_errors length:sizeof(ApxTrustErrors)];
    [d appendData:T(trust)->_given[0]->_der];
    return (CFDataRef)CFBridgingRetain(d);
  }
}
bool SecTrustSetExceptions(SecTrustRef trust, CFDataRef exceptions) {
  if (!trust || !T(trust)->_given.count) return false;
  NSData *e = (__bridge NSData *)exceptions, *own = T(trust)->_given[0]->_der;
  ApxTrustErrors these = {0};
  NSRange rest = NSMakeRange(sizeof these, own.length);
  bool fits = e.length == NSMaxRange(rest) && [[e subdataWithRange:rest] isEqual:own];
  if (fits) [e getBytes:&these length:sizeof these];
  take(&these, APX_TRUST_UNKNOWN);
  @synchronized(T(trust)) { T(trust)->_accepted = these; }
  return fits;
}
// The path, never the list that the peer sent: a certificate in there that has nothing to do with the server's would pass for a pinned one.
CFIndex SecTrustGetCertificateCount(SecTrustRef trust) { return trust ? (CFIndex)path(trust).count : 0; }
SecCertificateRef SecTrustGetCertificateAtIndex(SecTrustRef trust, CFIndex i) {
  NSArray *p = trust && i >= 0 ? path(trust) : nil;
  return (NSUInteger)i < p.count ? (__bridge SecCertificateRef)p[(NSUInteger)i] : NULL;
}
CFArrayRef SecTrustCopyCertificateChain(SecTrustRef trust) { return trust ? (CFArrayRef)CFBridgingRetain(path(trust)) : NULL; }
SecPolicyRef SecPolicyCreateSSL(Boolean server, CFStringRef host) {
  return (SecPolicyRef)CFBridgingRetain(
      policy(server ? APX_TRUST_SERVER : APX_TRUST_CLIENT, (__bridge NSString *)host));
}
SecPolicyRef SecPolicyCreateBasicX509(void) { return (SecPolicyRef)CFBridgingRetain(policy(APX_TRUST_ANY, nil)); }
SecCertificateRef SecCertificateCreateWithData(CFAllocatorRef a, CFDataRef data) {
  NSData *d = (__bridge NSData *)data;
  return d.length && *(const uint8_t *)d.bytes == 0x30 ? (SecCertificateRef)CFBridgingRetain(certificate(d)) : NULL;  // a SEQUENCE
}
CFDataRef SecCertificateCopyData(SecCertificateRef c) { return (CFDataRef)CFBridgingRetain(((__bridge __APXCertificate *)c)->_der); }
