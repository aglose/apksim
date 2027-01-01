// What a contact's labelled values may be besides numbers, addresses and texts: profiles of social services, addresses for messages, relations.
#import <Contacts/Contacts.h>

// The names of keys and services are what they are called in English. UNDOCUMENTED: how they read.
static NSString *spoken(NSString *key) {
  NSDictionary *names = @{@"urlString" : @"URL", @"username" : @"username", @"userIdentifier" : @"user identifier", @"service" : @"service", @"SinaWeibo" : @"Sina Weibo", @"TencentWeibo" : @"Tencent Weibo",
                          @"GameCenter" : @"Game Center", @"GaduGadu" : @"Gadu-Gadu", @"GoogleTalk" : @"Google Talk"};
  return names[key] ?: key;
}
// Each is its texts: how they are compared, and how they are kept.
#define VALUE(...) \
  -(NSArray<NSString *> *)_apxTexts { return @[ __VA_ARGS__ ]; } \
  -(id)copyWithZone : (NSZone *)zone { return self; } \
  -(BOOL)isEqual : (id)o { return o == self || ([o isKindOfClass:self.class] && [[o _apxTexts] isEqual:self._apxTexts]); } \
  -(NSUInteger)hash { return self._apxTexts.firstObject.hash; } \
  +(BOOL)supportsSecureCoding { return YES; } \
  -(void)encodeWithCoder : (NSCoder *)c { [c encodeObject:self._apxTexts forKey:@"texts"]; }
static NSArray<NSString *> *texts(NSCoder *c, NSUInteger count) {
  NSArray *all = [c decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, NSString.class, nil] forKey:@"texts"];
  if (![all isKindOfClass:NSArray.class] || all.count != count) return nil;
  for (id one in all) if (![one isKindOfClass:NSString.class]) return nil;
  return all;
}

@implementation CNSocialProfile
- (instancetype)initWithUrlString:(NSString *)url username:(NSString *)name userIdentifier:(NSString *)identifier service:(NSString *)service {
  if ((self = [super init])) _urlString = [url copy] ?: @"", _username = [name copy] ?: @"", _userIdentifier = [identifier copy] ?: @"", _service = [service copy] ?: @"";
  return self;
}
VALUE(_urlString, _username, _userIdentifier, _service)
- (instancetype)initWithCoder:(NSCoder *)c {
  NSArray *t = texts(c, 4);
  return t ? [self initWithUrlString:t[0] username:t[1] userIdentifier:t[2] service:t[3]] : nil;
}
+ (NSString *)localizedStringForKey:(NSString *)key { return spoken(key); }
+ (NSString *)localizedStringForService:(NSString *)service { return spoken(service); }
@end
@implementation CNInstantMessageAddress
- (instancetype)initWithUsername:(NSString *)name service:(NSString *)service {
  if ((self = [super init])) _username = [name copy] ?: @"", _service = [service copy] ?: @"";
  return self;
}
VALUE(_username, _service)
- (instancetype)initWithCoder:(NSCoder *)c {
  NSArray *t = texts(c, 2);
  return t ? [self initWithUsername:t[0] service:t[1]] : nil;
}
+ (NSString *)localizedStringForKey:(NSString *)key { return spoken(key); }
+ (NSString *)localizedStringForService:(NSString *)service { return spoken(service); }
@end
@implementation CNContactRelation
+ (instancetype)contactRelationWithName:(NSString *)name { return [[self alloc] initWithName:name]; }
- (instancetype)initWithName:(NSString *)name {
  if ((self = [super init])) _name = [name copy] ?: @"";
  return self;
}
VALUE(_name)
- (instancetype)initWithCoder:(NSCoder *)c {
  NSArray *t = texts(c, 1);
  return t ? [self initWithName:t[0]] : nil;
}
@end
