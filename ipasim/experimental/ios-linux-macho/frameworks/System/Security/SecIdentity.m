#import <Foundation/Foundation.h>
#import "Keys_Private.h"
#include "apx.h"

const CFStringRef kSecImportExportPassphrase = CFSTR("passphrase"), kSecImportItemLabel = CFSTR("label"), kSecImportItemKeyID = CFSTR("keyid"), kSecImportItemTrust = CFSTR("trust"),
                  kSecImportItemCertChain = CFSTR("chain"), kSecImportItemIdentity = CFSTR("identity"), kSecSharedPassword = CFSTR("spwd");

const CFStringRef kSecImportToMemoryOnly = CFSTR("memory");  // UNDOCUMENTED; nothing is put into the keychain here in any case

@implementation __APXIdentity
- (CFTypeID)_cfTypeID { return SecIdentityGetTypeID(); }
- (BOOL)isEqual:(id)o {
  return [o isKindOfClass:[__APXIdentity class]] && [((__APXIdentity *)o)->_certificate isEqual:_certificate] && [((__APXIdentity *)o)->_key isEqual:_key];
}
- (NSUInteger)hash { return [_certificate hash]; }
@end
#define ID(ref) ((__bridge __APXIdentity *)(ref))
CFTypeID SecIdentityGetTypeID(void) { return (CFTypeID)(__bridge void *)[__APXIdentity class]; }
id ApxIdentityMake(id certificate, __APXKey *key) {
  __APXKey *public = certificate ? CFBridgingRelease(SecCertificateCopyKey((__bridge SecCertificateRef)certificate)) : nil;
  if (!key || ![key->_kind isEqual:@"1"] || !public || ![public isEqual:ApxKeyPublic(key)]) return nil;
  __APXIdentity *i = [__APXIdentity new];
  i->_certificate = certificate;
  i->_key = key;
  return i;
}
SecIdentityRef SecIdentityCreate(CFAllocatorRef allocator, SecCertificateRef certificate, SecKeyRef key) {
  return (SecIdentityRef)CFBridgingRetain(ApxIdentityMake((__bridge id)certificate, (__bridge __APXKey *)key));
}
OSStatus SecIdentityCopyCertificate(SecIdentityRef identity, SecCertificateRef *certificate) {
  if (!identity || !certificate) return errSecParam;
  *certificate = (SecCertificateRef)CFBridgingRetain(ID(identity)->_certificate);
  return errSecSuccess;
}
OSStatus SecIdentityCopyPrivateKey(SecIdentityRef identity, SecKeyRef *key) {
  if (!identity || !key) return errSecParam;
  *key = (SecKeyRef)CFBridgingRetain(ID(identity)->_key);
  return errSecSuccess;
}
NSData *ApxIdentityBytes(NSArray *list, ApxIdentity *out) {
  *out = (ApxIdentity){0};
  __APXIdentity *own = [list isKindOfClass:[NSArray class]] ? list.firstObject : nil;
  if (![own isKindOfClass:[__APXIdentity class]] || list.count > 32) return nil;
  NSData *key = ApxKeyDER(own->_key);
  size_t lengths[33];
  int count = 0;
  NSMutableData *all = [NSMutableData data];
  for (id one in list) {
    id c = one == own ? own->_certificate : one;
    if (CFGetTypeID((__bridge CFTypeRef)c) != SecCertificateGetTypeID()) return nil;
    NSData *der = CFBridgingRelease(SecCertificateCopyData((__bridge SecCertificateRef)c));
    [all appendData:der];
    lengths[count++] = der.length;
  }
  if (!key) return nil;
  size_t before = (size_t)count * sizeof *lengths, certificates = all.length;
  NSMutableData *held = [NSMutableData dataWithBytes:lengths length:before];
  [held appendData:all];
  [held appendData:key];
  const uint8_t *p = held.bytes;
  *out = (ApxIdentity){p + before, p + before + certificates, (const size_t *)(const void *)p, count, key.length};
  return held;
}

// ---- PKCS #12 ----
static void take(void *ctx, int kind, const uint8_t *bytes, size_t n, const uint8_t *id, size_t idLength, const char *label) {
  NSMutableArray *found = (__bridge NSMutableArray *)ctx;
  NSData *d = [NSData dataWithBytes:bytes length:n];
  NSObject *one = kind == APX_P12_CERTIFICATE ? CFBridgingRelease(SecCertificateCreateWithData(NULL, (__bridge CFDataRef)d))
                                              : ApxKeyMake(kind == APX_P12_RSA ? @"42" : @"73", @"1", d);
  if (one) [found addObject:@[ one, [NSData dataWithBytes:id length:idLength], [NSString stringWithUTF8String:label] ?: @"" ]];
}
OSStatus SecPKCS12Import(CFDataRef data, CFDictionaryRef options, CFArrayRef *items) {
  if (!data || !items) return errSecParam;
  *items = NULL;
  id password = ((__bridge NSDictionary *)options)[(__bridge id)kSecImportExportPassphrase];
  if (password && ![password isKindOfClass:[NSString class]]) return errSecParam;
  NSData *file = (__bridge NSData *)data;
  NSMutableArray<NSArray *> *found = [NSMutableArray array];
  int failed = apx_p12_read((ApxBytes){file.bytes, file.length}, [password UTF8String], take, (__bridge void *)found);
  if (failed) return failed == APX_P12_PASSWORD ? errSecAuthFailed : errSecDecode;
  NSMutableArray *certificates = [NSMutableArray array], *out = [NSMutableArray array];
  for (NSArray *one in found) if (![one[0] isKindOfClass:[__APXKey class]]) [certificates addObject:one];
  for (NSArray *one in found) {
    if (![one[0] isKindOfClass:[__APXKey class]]) continue;
    id identity = nil;
    NSArray *of = nil;
    for (NSArray *c in certificates) if (!identity && (identity = ApxIdentityMake(c[0], one[0]))) of = c;
    if (!identity) continue;
    NSMutableArray *chain = [NSMutableArray arrayWithObject:of[0]];
    for (NSArray *c in certificates) if (c != of) [chain addObject:c[0]];
    SecPolicyRef basic = SecPolicyCreateBasicX509();
    SecTrustRef trust = NULL;
    SecTrustCreateWithCertificates((__bridge CFArrayRef)chain, basic, &trust);
    CFRelease(basic);
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[(__bridge id)kSecImportItemIdentity] = identity;
    d[(__bridge id)kSecImportItemTrust] = CFBridgingRelease(trust);
    d[(__bridge id)kSecImportItemCertChain] = trust ? CFBridgingRelease(SecTrustCopyCertificateChain(trust)) : nil;
    d[(__bridge id)kSecImportItemKeyID] = [one[1] length] ? one[1] : ApxKeyHash(one[0]);
    NSString *label = [one[2] length] ? one[2] : of[2];
    if (label.length) d[(__bridge id)kSecImportItemLabel] = label;
    [out addObject:d];
  }
  *items = (CFArrayRef)CFBridgingRetain(out);
  return errSecSuccess;
}

static NSError *none(void) {
  apx_gap("Security: shared web credentials");
  return [NSError errorWithDomain:NSOSStatusErrorDomain code:errSecUnimplemented userInfo:nil];
}
void SecAddSharedWebCredential(CFStringRef domain, CFStringRef account, CFStringRef password, void (^completion)(CFErrorRef)) {
  NSError *error = none();
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ completion((__bridge CFErrorRef)error); });
}
void SecRequestSharedWebCredential(CFStringRef domain, CFStringRef account, void (^completion)(CFArrayRef, CFErrorRef)) {
  NSError *error = none();
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ completion(NULL, (__bridge CFErrorRef)error); });
}
CFStringRef SecCreateSharedWebCredentialPassword(void) {  // as documented: four groups of three, parted by dashes
  static const char letters[] = "abcdefghkmnopqrstuvwxyABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  char out[16];
  for (int i = 0; i < 15; i++) out[i] = i % 4 == 3 ? '-' : letters[arc4random_uniform(sizeof letters - 1)];
  out[15] = 0;
  return CFStringCreateWithCString(NULL, out, kCFStringEncodingASCII);
}
