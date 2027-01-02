// The accounts that a password manager says it knows, kept in its container. UNDOCUMENTED: which error numbers these have.
#import <AuthenticationServices/AuthenticationServices.h>
#import "ApxSystem_Private.h"

NSErrorDomain const ASCredentialIdentityStoreErrorDomain = @"ASCredentialIdentityStoreErrorDomain";

@implementation ASCredentialServiceIdentifier
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithIdentifier:(NSString *)identifier type:(ASCredentialServiceIdentifierType)type {
  if ((self = [super init])) {
    _identifier = [identifier copy];
    _type = type;
  }
  return self;
}
- (instancetype)initWithIdentifier:(NSString *)identifier type:(ASCredentialServiceIdentifierType)type displayName:(NSString *)name {
  if ((self = [self initWithIdentifier:identifier type:type])) _displayName = [name copy];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithIdentifier:[c decodeObjectOfClass:NSString.class forKey:@"identifier"] ?: @"" type:[c decodeIntegerForKey:@"type"]
                      displayName:[c decodeObjectOfClass:NSString.class forKey:@"name"]];
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_identifier forKey:@"identifier"];
  [c encodeInteger:_type forKey:@"type"];
  [c encodeObject:_displayName forKey:@"name"];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSUInteger)hash { return _identifier.hash; }
- (BOOL)isEqual:(ASCredentialServiceIdentifier *)o { return [o isKindOfClass:ASCredentialServiceIdentifier.class] && o.type == _type && [o.identifier isEqual:_identifier]; }
@end

// The three kinds differ in a few values only: `_values` has them.
@interface ApxAccount : NSObject <NSCopying, NSSecureCoding> {
 @package
  ASCredentialServiceIdentifier *_serviceIdentifier;
  NSDictionary<NSString *, id> *_values;
}
@property (nonatomic) NSInteger rank;
@end
@implementation ApxAccount
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)_apxInitWith:(ASCredentialServiceIdentifier *)service values:(NSDictionary *)values __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _serviceIdentifier = service, _values = values;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  NSSet *classes = [NSSet setWithObjects:NSDictionary.class, NSString.class, NSData.class, nil];
  self = [self _apxInitWith:[c decodeObjectOfClass:ASCredentialServiceIdentifier.class forKey:@"service"] values:[c decodeObjectOfClasses:classes forKey:@"values"]];
  _rank = [c decodeIntegerForKey:@"rank"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_serviceIdentifier forKey:@"service"];
  [c encodeObject:_values forKey:@"values"];
  [c encodeInteger:_rank forKey:@"rank"];
}
- (id)copyWithZone:(NSZone *)zone {
  ApxAccount *a = [[self.class alloc] _apxInitWith:_serviceIdentifier values:_values];
  a.rank = _rank;
  return a;
}
- (NSUInteger)hash { return _values.hash; }
- (BOOL)isEqual:(ApxAccount *)o { return [o isMemberOfClass:self.class] && [o->_serviceIdentifier isEqual:_serviceIdentifier] && [o->_values isEqual:_values]; }
- (ASCredentialServiceIdentifier *)serviceIdentifier { return _serviceIdentifier; }
- (NSString *)recordIdentifier { return _values[@"record"]; }
- (NSString *)user { return _values[@"user"]; }
- (NSString *)userName { return _values[@"user"]; }
- (NSString *)label { return _values[@"user"]; }
- (NSString *)relyingPartyIdentifier { return _serviceIdentifier.identifier; }
- (NSData *)credentialID { return _values[@"credential"]; }
- (NSData *)userHandle { return _values[@"handle"]; }
@end
static NSDictionary *values(NSString *user, NSString *record, NSData *credential, NSData *handle) {
  NSMutableDictionary *d = [NSMutableDictionary new];
  d[@"user"] = [user copy], d[@"record"] = [record copy], d[@"credential"] = [credential copy], d[@"handle"] = [handle copy];
  return d;
}

// The public classes are not of ApxAccount's kind; each holds one and passes everything on to it.
#define ACCOUNT(name) \
  @interface name () { @package ApxAccount *_account; } @end \
  @implementation name \
  + (BOOL)supportsSecureCoding { return YES; } \
  - (instancetype)_apxInit:(ApxAccount *)account __attribute__((objc_method_family(init))) { if ((self = [super init])) _account = account; return self; } \
  - (instancetype)initWithCoder:(NSCoder *)c { return [self _apxInit:[c decodeObjectOfClass:ApxAccount.class forKey:@"account"]]; } \
  - (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_account forKey:@"account"]; } \
  - (id)copyWithZone:(NSZone *)zone { return [[self.class alloc] _apxInit:[_account copy]]; } \
  - (NSUInteger)hash { return _account.hash; } \
  - (BOOL)isEqual:(name *)o { return [o isKindOfClass:name.class] && [o->_account isEqual:_account]; } \
  - (ASCredentialServiceIdentifier *)serviceIdentifier { return _account.serviceIdentifier; } \
  - (NSString *)user { return _account.user; } \
  - (NSString *)recordIdentifier { return _account.recordIdentifier; } \
  - (NSInteger)rank { return _account.rank; } \
  - (void)setRank:(NSInteger)rank { _account.rank = rank; }

ACCOUNT(ASPasswordCredentialIdentity)
- (instancetype)initWithServiceIdentifier:(ASCredentialServiceIdentifier *)service user:(NSString *)user recordIdentifier:(NSString *)record {
  return [self _apxInit:[[ApxAccount alloc] _apxInitWith:service values:values(user, record, nil, nil)]];
}
+ (instancetype)identityWithServiceIdentifier:(ASCredentialServiceIdentifier *)service user:(NSString *)user recordIdentifier:(NSString *)record {
  return [[self alloc] initWithServiceIdentifier:service user:user recordIdentifier:record];
}
@end
ACCOUNT(ASPasskeyCredentialIdentity)
- (instancetype)initWithRelyingPartyIdentifier:(NSString *)party userName:(NSString *)user credentialID:(NSData *)credential
                                    userHandle:(NSData *)handle recordIdentifier:(NSString *)record {
  ASCredentialServiceIdentifier *service = [[ASCredentialServiceIdentifier alloc] initWithIdentifier:party type:ASCredentialServiceIdentifierTypeDomain];
  return [self _apxInit:[[ApxAccount alloc] _apxInitWith:service values:values(user, record, credential, handle)]];
}
+ (instancetype)identityWithRelyingPartyIdentifier:(NSString *)party userName:(NSString *)user credentialID:(NSData *)credential
                                        userHandle:(NSData *)handle recordIdentifier:(NSString *)record {
  return [[self alloc] initWithRelyingPartyIdentifier:party userName:user credentialID:credential userHandle:handle recordIdentifier:record];
}
- (NSString *)userName { return _account.userName; }
- (NSString *)relyingPartyIdentifier { return _account.relyingPartyIdentifier; }
- (NSData *)credentialID { return _account.credentialID; }
- (NSData *)userHandle { return _account.userHandle; }
@end
ACCOUNT(ASOneTimeCodeCredentialIdentity)
- (instancetype)initWithServiceIdentifier:(ASCredentialServiceIdentifier *)service label:(NSString *)label recordIdentifier:(NSString *)record {
  return [self _apxInit:[[ApxAccount alloc] _apxInitWith:service values:values(label, record, nil, nil)]];
}
- (NSString *)label { return _account.label; }
@end

@interface ASCredentialIdentityStoreState ()
@property (nonatomic) BOOL enabled, supportsIncrementalUpdates;
@end
@implementation ASCredentialIdentityStoreState
@end

static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
static NSMutableArray<id<ASCredentialIdentity>> *kept;
static void load(void) {
  NSData *data = ApxStoreRead(@"credential-identities");
  NSSet *classes = [NSSet setWithObjects:NSArray.class, ASPasswordCredentialIdentity.class, ASPasskeyCredentialIdentity.class, ASOneTimeCodeCredentialIdentity.class, nil];
  NSArray *all = [data isKindOfClass:NSData.class] ? [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:NULL] : nil;
  kept = [([all isKindOfClass:NSArray.class] ? all : @[]) mutableCopy];
}
__attribute__((constructor)) static void keep(void) { ApxStoreKeep(&lock, load); }

@implementation ASCredentialIdentityStore
+ (ASCredentialIdentityStore *)sharedStore {
  static ASCredentialIdentityStore *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ shared = [self new]; });
  return shared;
}
- (void)getCredentialIdentityStoreStateWithCompletion:(void (^)(ASCredentialIdentityStoreState *))completion {
  ASCredentialIdentityStoreState *state = [ASCredentialIdentityStoreState new];
  state.enabled = state.supportsIncrementalUpdates = YES;
  ApxOnMain(^{ completion(state); });
}
// One change of the list. UNDOCUMENTED: on which thread the answer comes; here it is the main one.
- (void)_apxChange:(void (^)(NSMutableArray *all))change then:(void (^)(BOOL, NSError *))completion {
  apx_gap("AuthenticationServices: the accounts of a password manager are kept, and no keyboard offers them");
  os_unfair_lock_lock(&lock);
  if (!kept) load();
  NSMutableArray *next = [kept mutableCopy];
  change(next);
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:next requiringSecureCoding:YES error:NULL];
  BOOL saved = data && ApxStoreWrite(@"credential-identities", data);
  if (saved) kept = next;
  os_unfair_lock_unlock(&lock);
  NSError *error = saved ? nil : [NSError errorWithDomain:ASCredentialIdentityStoreErrorDomain code:ASCredentialIdentityStoreErrorCodeInternalError userInfo:nil];
  if (completion) ApxOnMain(^{ completion(saved, error); });
}
static NSArray *copies(NSArray *identities) { return [[NSArray alloc] initWithArray:identities copyItems:YES]; }
- (void)saveCredentialIdentityEntries:(NSArray *)identities completion:(void (^)(BOOL, NSError *))completion {
  [self _apxChange:^(NSMutableArray *all) {
    [all removeObjectsInArray:identities];
    [all addObjectsFromArray:copies(identities)];
  } then:completion];
}
- (void)removeCredentialIdentityEntries:(NSArray *)identities completion:(void (^)(BOOL, NSError *))completion {
  [self _apxChange:^(NSMutableArray *all) { [all removeObjectsInArray:identities]; } then:completion];
}
- (void)replaceCredentialIdentityEntries:(NSArray *)identities completion:(void (^)(BOOL, NSError *))completion {
  [self _apxChange:^(NSMutableArray *all) { [all setArray:copies(identities)]; } then:completion];
}
- (void)removeAllCredentialIdentitiesWithCompletion:(void (^)(BOOL, NSError *))completion {
  [self _apxChange:^(NSMutableArray *all) { [all removeAllObjects]; } then:completion];
}
- (void)saveCredentialIdentities:(NSArray *)i completion:(void (^)(BOOL, NSError *))completion { [self saveCredentialIdentityEntries:i completion:completion]; }
- (void)removeCredentialIdentities:(NSArray *)i completion:(void (^)(BOOL, NSError *))completion { [self removeCredentialIdentityEntries:i completion:completion]; }
- (void)replaceCredentialIdentitiesWithIdentities:(NSArray *)i completion:(void (^)(BOOL, NSError *))completion { [self replaceCredentialIdentityEntries:i completion:completion]; }
- (void)getCredentialIdentitiesForService:(ASCredentialServiceIdentifier *)service credentialIdentityTypes:(ASCredentialIdentityTypes)types
                        completionHandler:(void (^)(NSArray<id<ASCredentialIdentity>> *))completion {
  os_unfair_lock_lock(&lock);
  if (!kept) load();
  NSArray *all = copies(kept);
  os_unfair_lock_unlock(&lock);
  NSArray *found = [all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id<ASCredentialIdentity> one, NSDictionary *b) {
    ASCredentialIdentityTypes type = [(id)one isKindOfClass:ASPasswordCredentialIdentity.class] ? ASCredentialIdentityTypesPassword :
                                     [(id)one isKindOfClass:ASPasskeyCredentialIdentity.class] ? ASCredentialIdentityTypesPasskey : ASCredentialIdentityTypesOneTimeCode;
    return (!types || (types & type)) && (!service || [one.serviceIdentifier isEqual:service]);
  }]];
  ApxOnMain(^{ completion(found); });
}
@end

@implementation ASSettingsHelper
static void noSettings(void (^completion)(NSError *)) {
  apx_gap("AuthenticationServices: there is no Settings app with a page for password managers");
  if (completion) ApxOnMain(^{ completion([NSError errorWithDomain:NSCocoaErrorDomain code:NSFeatureUnsupportedError userInfo:nil]); });
}
+ (void)openCredentialProviderAppSettingsWithCompletionHandler:(void (^)(NSError *))completion { noSettings(completion); }
+ (void)openVerificationCodeAppSettingsWithCompletionHandler:(void (^)(NSError *))completion { noSettings(completion); }
+ (void)requestToTurnOnCredentialProviderExtensionWithCompletionHandler:(void (^)(BOOL))completion { ApxOnMain(^{ completion(NO); }); }
@end
