#import "ACKeychain.h"
#import <Security/Security.h>

NSErrorDomain const ACKeychainErrorDomain = @"ACKeychainErrorDomain";

static BOOL ACCheck(OSStatus status, NSError **error)
{
    if (status == errSecSuccess) {
        return YES;
    }
    if (error) {
        NSString *message = CFBridgingRelease(SecCopyErrorMessageString(status, NULL));
        *error = [NSError errorWithDomain:ACKeychainErrorDomain code:status userInfo:message ? @{ NSLocalizedDescriptionKey : message } : nil];
    }
    return NO;
}

@implementation ACKeychain

- (instancetype)initWithService:(NSString *)service
{
    if ((self = [super init])) {
        _service = [service copy];
    }
    return self;
}

- (NSMutableDictionary *)queryForAccount:(nullable NSString *)account
{
    NSMutableDictionary *query = [NSMutableDictionary dictionary];
    query[(__bridge id)kSecClass] = (__bridge id)kSecClassGenericPassword;
    query[(__bridge id)kSecAttrService] = self.service;
    query[(__bridge id)kSecAttrAccount] = account;
    return query;
}

- (BOOL)setData:(NSData *)data forAccount:(NSString *)account error:(NSError **)error
{
    NSMutableDictionary *item = [self queryForAccount:account];
    item[(__bridge id)kSecValueData] = data;
    item[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    OSStatus status = SecItemAdd((__bridge CFDictionaryRef)item, NULL);
    if (status == errSecDuplicateItem) {
        NSDictionary *change = @{ (__bridge id)kSecValueData : data };
        status = SecItemUpdate((__bridge CFDictionaryRef)[self queryForAccount:account], (__bridge CFDictionaryRef)change);
    }
    return ACCheck(status, error);
}

- (nullable NSData *)dataForAccount:(NSString *)account error:(NSError **)error
{
    NSMutableDictionary *query = [self queryForAccount:account];
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status == errSecItemNotFound || !ACCheck(status, error)) {
        return nil;
    }
    return CFBridgingRelease(result);
}

- (BOOL)removeAccount:(NSString *)account error:(NSError **)error
{
    OSStatus status = SecItemDelete((__bridge CFDictionaryRef)[self queryForAccount:account]);
    return status == errSecItemNotFound || ACCheck(status, error);
}

- (NSArray<NSString *> *)accounts
{
    NSMutableDictionary *query = [self queryForAccount:nil];
    query[(__bridge id)kSecReturnAttributes] = (__bridge id)kCFBooleanTrue;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitAll;
    CFArrayRef found = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, (CFTypeRef *)&found) != errSecSuccess) {
        return @[];
    }
    NSMutableArray<NSString *> *accounts = [NSMutableArray array];
    for (CFIndex i = 0; i < CFArrayGetCount(found); i++) {
        CFDictionaryRef attributes = CFArrayGetValueAtIndex(found, i);
        CFStringRef account = NULL;
        if (CFDictionaryGetValueIfPresent(attributes, kSecAttrAccount, (const void **)&account)) {
            [accounts addObject:(__bridge NSString *)account];
        }
    }
    CFRelease(found);
    return accounts;
}

@end
