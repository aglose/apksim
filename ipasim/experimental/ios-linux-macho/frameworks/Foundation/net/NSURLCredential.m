#import "URLLoading_Private.h"

NSString *const NSURLAuthenticationMethodDefault = @"NSURLAuthenticationMethodDefault";
NSString *const NSURLAuthenticationMethodHTTPBasic = @"NSURLAuthenticationMethodHTTPBasic";
NSString *const NSURLAuthenticationMethodHTTPDigest = @"NSURLAuthenticationMethodHTTPDigest";
NSString *const NSURLAuthenticationMethodServerTrust = @"NSURLAuthenticationMethodServerTrust";
NSString *const NSURLAuthenticationMethodClientCertificate = @"NSURLAuthenticationMethodClientCertificate";
NSString *const NSURLAuthenticationMethodNTLM = @"NSURLAuthenticationMethodNTLM";
NSString *const NSURLAuthenticationMethodNegotiate = @"NSURLAuthenticationMethodNegotiate";
NSString *const NSURLAuthenticationMethodHTMLForm = @"NSURLAuthenticationMethodHTMLForm";
NSString *const NSURLProtectionSpaceHTTP = @"http", *const NSURLProtectionSpaceHTTPS = @"https", *const NSURLProtectionSpaceFTP = @"ftp",
    *const NSURLProtectionSpaceHTTPProxy = @"http", *const NSURLProtectionSpaceHTTPSProxy = @"https";

@implementation NSURLCredential {
  NSString *_user, *_password;
  NSURLCredentialPersistence _persistence;
  id _trust, _identity;
  NSArray *_certificates;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithIdentity:(SecIdentityRef)identity certificates:(NSArray *)certificates persistence:(NSURLCredentialPersistence)p {
  if ((self = [super init])) {
    _identity = (__bridge id)identity;
    _certificates = [certificates copy];
    _persistence = p;
  }
  return self;
}
+ (NSURLCredential *)credentialWithIdentity:(SecIdentityRef)identity certificates:(NSArray *)certificates persistence:(NSURLCredentialPersistence)p {
  return [[self alloc] initWithIdentity:identity certificates:certificates persistence:p];
}
- (SecIdentityRef)identity { return (__bridge SecIdentityRef)_identity; }
- (NSArray *)certificates { return _certificates ?: @[]; }
- (instancetype)initWithUser:(NSString *)user password:(NSString *)password persistence:(NSURLCredentialPersistence)p {
  if ((self = [super init])) {
    _user = [user copy];
    _password = [password copy];
    _persistence = p;
  }
  return self;
}
- (instancetype)initWithTrust:(SecTrustRef)trust {
  if ((self = [super init])) _trust = (__bridge id)trust;
  return self;
}
+ (NSURLCredential *)credentialWithUser:(NSString *)u password:(NSString *)pw persistence:(NSURLCredentialPersistence)p {
  return [[self alloc] initWithUser:u password:pw persistence:p];
}
+ (NSURLCredential *)credentialForTrust:(SecTrustRef)trust { return [[self alloc] initWithTrust:trust]; }
- (BOOL)_apxIsForTrust { return _trust != nil; }
- (NSURLCredentialPersistence)persistence { return _persistence; }
- (NSString *)user { return _user; }
- (NSString *)password { return _password; }
- (BOOL)hasPassword { return _password != nil; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o {
  if (![o isKindOfClass:[NSURLCredential class]]) return NO;
  NSURLCredential *c = o;
  return (_user == c->_user || [_user isEqual:c->_user]) && (_password == c->_password || [_password isEqual:c->_password]) &&
         _persistence == c->_persistence && _trust == c->_trust && (_identity == c->_identity || [_identity isEqual:c->_identity]);
}
- (NSUInteger)hash { return _user.hash; }
- (NSString *)description { return [NSString stringWithFormat:@"<NSURLCredential: %p>: %@", self, _user ?: _identity ? @"(identity)" : @"(server trust)"]; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_user forKey:@"user"];
  [c encodeObject:_password forKey:@"password"];
  [c encodeInteger:_persistence forKey:@"persistence"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithUser:[c decodeObjectOfClass:[NSString class] forKey:@"user"]
                   password:[c decodeObjectOfClass:[NSString class] forKey:@"password"] persistence:[c decodeIntegerForKey:@"persistence"]];
}
@end

@implementation NSURLProtectionSpace {
  NSString *_host, *_protocol, *_realm, *_method;
  NSInteger _port;
  id _trust;
  NSArray *_names;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithHost:(NSString *)host port:(NSInteger)port protocol:(NSString *)protocol realm:(NSString *)realm
        authenticationMethod:(NSString *)method {
  if ((self = [super init])) {
    _host = [host copy];
    _port = port;
    _protocol = [protocol copy];
    _realm = [realm copy];
    _method = [method copy] ?: NSURLAuthenticationMethodDefault;
  }
  return self;
}
- (instancetype)_initApxWithTrust:(NSArray<NSData *> *)certificates verified:(BOOL)verified host:(NSString *)host port:(NSInteger)port {
  self = [self initWithHost:host port:port protocol:@"https" realm:nil authenticationMethod:NSURLAuthenticationMethodServerTrust];
  if (self) _trust = CFBridgingRelease(APXTrustCreate(certificates, host, verified));
  return self;
}
- (instancetype)_initApxWithNames:(NSArray<NSData *> *)names host:(NSString *)host port:(NSInteger)port {
  self = [self initWithHost:host port:port protocol:@"https" realm:nil authenticationMethod:NSURLAuthenticationMethodClientCertificate];
  if (self) _names = [names copy];
  return self;
}
- (NSString *)host { return _host; }
- (NSInteger)port { return _port; }
- (NSString *)protocol { return _protocol; }
- (NSString *)realm { return _realm; }
- (NSString *)authenticationMethod { return _method; }
- (SecTrustRef)serverTrust { return (__bridge SecTrustRef)_trust; }
- (NSArray *)distinguishedNames { return _names; }
- (BOOL)receivesCredentialSecurely { return [_protocol isEqualToString:@"https"] || [_method isEqualToString:NSURLAuthenticationMethodHTTPDigest]; }
- (BOOL)isProxy { return NO; }
- (NSString *)proxyType { return nil; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o {
  if (![o isKindOfClass:[NSURLProtectionSpace class]]) return NO;
  NSURLProtectionSpace *s = o;
  return [_host isEqual:s->_host] && _port == s->_port && (_protocol == s->_protocol || [_protocol isEqual:s->_protocol]) &&
         (_realm == s->_realm || [_realm isEqual:s->_realm]) && [_method isEqual:s->_method];
}
- (NSUInteger)hash { return _host.hash ^ _port ^ _realm.hash; }
- (NSString *)description {
  return [NSString stringWithFormat:@"<NSURLProtectionSpace: %p>: Host:%@, Server:%@, Auth-Scheme:%@, Realm:%@, Port:%ld", self, _host,
                                    _protocol, _method, _realm, (long)_port];
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_host forKey:@"host"];
  [c encodeInteger:_port forKey:@"port"];
  [c encodeObject:_protocol forKey:@"protocol"];
  [c encodeObject:_realm forKey:@"realm"];
  [c encodeObject:_method forKey:@"authenticationMethod"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  Class s = [NSString class];
  return [self initWithHost:[c decodeObjectOfClass:s forKey:@"host"] port:[c decodeIntegerForKey:@"port"]
                   protocol:[c decodeObjectOfClass:s forKey:@"protocol"] realm:[c decodeObjectOfClass:s forKey:@"realm"]
       authenticationMethod:[c decodeObjectOfClass:s forKey:@"authenticationMethod"]];
}
@end

@implementation NSURLAuthenticationChallenge {
  NSURLProtectionSpace *_space;
  NSURLCredential *_proposed;
  NSInteger _failures;
  NSURLResponse *_response;
  NSError *_error;
  id<NSURLAuthenticationChallengeSender> _sender;
}
- (instancetype)initWithProtectionSpace:(NSURLProtectionSpace *)space proposedCredential:(NSURLCredential *)credential
                   previousFailureCount:(NSInteger)failures failureResponse:(NSURLResponse *)response error:(NSError *)error
                                 sender:(id<NSURLAuthenticationChallengeSender>)sender {
  if ((self = [super init])) {
    _space = space;
    _proposed = credential;
    _failures = failures;
    _response = response;
    _error = error;
    _sender = sender;
  }
  return self;
}
- (NSURLProtectionSpace *)protectionSpace { return _space; }
- (NSURLCredential *)proposedCredential { return _proposed; }
- (NSInteger)previousFailureCount { return _failures; }
- (NSURLResponse *)failureResponse { return _response; }
- (NSError *)error { return _error; }
- (id<NSURLAuthenticationChallengeSender>)sender { return _sender; }
- (NSString *)_apxAuthorizationWith:(NSURLCredential *)c {
  NSData *d = [[NSString stringWithFormat:@"%@:%@", c.user ?: @"", c.password ?: @""] dataUsingEncoding:NSUTF8StringEncoding];
  return [@"Basic " stringByAppendingString:[d base64EncodedStringWithOptions:0]];
}
@end

// Credentials last as long as the process: "permanent" ones are not written to a keychain.
@implementation NSURLCredentialStorage {
  NSMutableDictionary<NSURLProtectionSpace *, NSMutableDictionary<NSString *, NSURLCredential *> *> *_all;
  NSMutableDictionary<NSURLProtectionSpace *, NSURLCredential *> *_defaults;
}
+ (NSURLCredentialStorage *)sharedCredentialStorage {
  static NSURLCredentialStorage *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ shared = [[self alloc] _initApxInMemory]; });
  return shared;
}
- (instancetype)_initApxInMemory {
  if ((self = [super init])) {
    _all = [NSMutableDictionary dictionary];
    _defaults = [NSMutableDictionary dictionary];
  }
  return self;
}
- (instancetype)init { return [self _initApxInMemory]; }
- (NSDictionary *)allCredentials { @synchronized(self) { return [_all copy]; } }
- (NSDictionary *)credentialsForProtectionSpace:(NSURLProtectionSpace *)s { @synchronized(self) { return [_all[s] copy]; } }
- (void)setCredential:(NSURLCredential *)c forProtectionSpace:(NSURLProtectionSpace *)s {
  if (!c.user || c.persistence == NSURLCredentialPersistenceNone) return;
  @synchronized(self) {
    if (!_all[s]) _all[s] = [NSMutableDictionary dictionary];
    _all[s][c.user] = c;
  }
}
- (void)removeCredential:(NSURLCredential *)c forProtectionSpace:(NSURLProtectionSpace *)s {
  @synchronized(self) {
    if (c.user) [_all[s] removeObjectForKey:c.user];
    if (_all[s] && !_all[s].count) [_all removeObjectForKey:s];
    if ([_defaults[s] isEqual:c]) [_defaults removeObjectForKey:s];
  }
}
- (void)removeCredential:(NSURLCredential *)c forProtectionSpace:(NSURLProtectionSpace *)s options:(NSDictionary *)o {
  [self removeCredential:c forProtectionSpace:s];
}
- (NSURLCredential *)defaultCredentialForProtectionSpace:(NSURLProtectionSpace *)s {
  @synchronized(self) { return _defaults[s]; }
}
- (void)setDefaultCredential:(NSURLCredential *)c forProtectionSpace:(NSURLProtectionSpace *)s {
  if (!c) return;
  [self setCredential:c forProtectionSpace:s];
  @synchronized(self) { _defaults[s] = c; }
}
@end
