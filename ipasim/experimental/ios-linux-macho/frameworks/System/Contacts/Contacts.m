#import <Contacts/Contacts.h>
#import "ApxSystem_Private.h"
#import "Contacts_Private.h"

NSString *const CNErrorDomain = @"CNErrorDomain";
NSString *const CNContactStoreDidChangeNotification = @"CNContactStoreDidChangeNotification";
// Every key is the property's name.
#define KEYS(K) \
  K(Identifier, identifier) \
  K(PhoneticGivenName, phoneticGivenName) K(PhoneticMiddleName, phoneticMiddleName) \
  K(PhoneticFamilyName, phoneticFamilyName) K(PreviousFamilyName, previousFamilyName) \
  K(PhoneticOrganizationName, phoneticOrganizationName) K(NonGregorianBirthday, nonGregorianBirthday) \
  K(Relations, contactRelations) K(SocialProfiles, socialProfiles) \
  K(InstantMessageAddresses, instantMessageAddresses) K(Dates, dates) \
  K(NamePrefix, namePrefix) K(GivenName, givenName) K(MiddleName, middleName) K(FamilyName, familyName) \
      K(NameSuffix, nameSuffix) K(Nickname, nickname) K(OrganizationName, organizationName) \
          K(DepartmentName, departmentName) K(JobTitle, jobTitle) K(Birthday, birthday) K(Note, note) \
              K(ImageData, imageData) K(ThumbnailImageData, thumbnailImageData) \
                  K(ImageDataAvailable, imageDataAvailable) K(Type, contactType) K(PhoneNumbers, phoneNumbers) \
                      K(EmailAddresses, emailAddresses) K(PostalAddresses, postalAddresses) \
                          K(UrlAddresses, urlAddresses)
#define K(name, property) NSString *const CNContact##name##Key = @#property;
KEYS(K)
#undef K
NSString *const CNLabelHome = @"_$!<Home>!$_", *const CNLabelWork = @"_$!<Work>!$_",
                *const CNLabelOther = @"_$!<Other>!$_", *const CNLabelPhoneNumberiPhone = @"iPhone",
                *const CNLabelPhoneNumberMobile = @"_$!<Mobile>!$_", *const CNLabelPhoneNumberMain = @"_$!<Main>!$_";
NSString *const CNLabelSchool = @"_$!<School>!$_", *const CNLabelURLAddressHomePage = @"_$!<HomePage>!$_",
                *const CNLabelDateAnniversary = @"_$!<Anniversary>!$_",
                *const CNLabelPhoneNumberHomeFax = @"_$!<HomeFAX>!$_",
                *const CNLabelPhoneNumberWorkFax = @"_$!<WorkFAX>!$_",
                *const CNLabelPhoneNumberOtherFax = @"_$!<OtherFAX>!$_",
                *const CNLabelPhoneNumberPager = @"_$!<Pager>!$_", *const CNLabelEmailiCloud = @"iCloud",
                *const CNLabelPhoneNumberAppleWatch = @"APPLEWATCH";
NSString *const CNLabelContactRelationFather = @"_$!<Father>!$_",
                *const CNLabelContactRelationMother = @"_$!<Mother>!$_",
                *const CNLabelContactRelationParent = @"_$!<Parent>!$_",
                *const CNLabelContactRelationBrother = @"_$!<Brother>!$_",
                *const CNLabelContactRelationSister = @"_$!<Sister>!$_",
                *const CNLabelContactRelationSibling = @"_$!<Sibling>!$_",
                *const CNLabelContactRelationSon = @"_$!<Son>!$_",
                *const CNLabelContactRelationDaughter = @"_$!<Daughter>!$_",
                *const CNLabelContactRelationChild = @"_$!<Child>!$_",
                *const CNLabelContactRelationFriend = @"_$!<Friend>!$_",
                *const CNLabelContactRelationSpouse = @"_$!<Spouse>!$_",
                *const CNLabelContactRelationPartner = @"_$!<Partner>!$_",
                *const CNLabelContactRelationAssistant = @"_$!<Assistant>!$_",
                *const CNLabelContactRelationManager = @"_$!<Manager>!$_",
                *const CNLabelContactRelationColleague = @"_$!<Colleague>!$_",
                *const CNLabelContactRelationTeacher = @"_$!<Teacher>!$_",
                *const CNLabelContactRelationWife = @"_$!<Wife>!$_",
                *const CNLabelContactRelationHusband = @"_$!<Husband>!$_",
                *const CNLabelContactRelationGrandparent = @"_$!<Grandparent>!$_",
                *const CNLabelContactRelationGrandchild = @"_$!<Grandchild>!$_";
NSString *const CNPostalAddressStreetKey = @"street", *const CNPostalAddressSubLocalityKey = @"subLocality",
                *const CNPostalAddressCityKey = @"city",
                *const CNPostalAddressSubAdministrativeAreaKey = @"subAdministrativeArea",
                *const CNPostalAddressStateKey = @"state", *const CNPostalAddressPostalCodeKey = @"postalCode",
                *const CNPostalAddressCountryKey = @"country",
                *const CNPostalAddressISOCountryCodeKey = @"ISOCountryCode";
NSString *const CNSocialProfileURLStringKey = @"urlString", *const CNSocialProfileUsernameKey = @"username",
                *const CNSocialProfileUserIdentifierKey = @"userIdentifier",
                *const CNSocialProfileServiceKey = @"service", *const CNSocialProfileServiceFacebook = @"Facebook",
                *const CNSocialProfileServiceFlickr = @"Flickr", *const CNSocialProfileServiceLinkedIn = @"LinkedIn",
                *const CNSocialProfileServiceMySpace = @"MySpace",
                *const CNSocialProfileServiceSinaWeibo = @"SinaWeibo",
                *const CNSocialProfileServiceTencentWeibo = @"TencentWeibo",
                *const CNSocialProfileServiceTwitter = @"Twitter", *const CNSocialProfileServiceYelp = @"Yelp",
                *const CNSocialProfileServiceGameCenter = @"GameCenter";
NSString *const CNInstantMessageAddressUsernameKey = @"username", *const CNInstantMessageAddressServiceKey = @"service",
                *const CNInstantMessageServiceAIM = @"AIM", *const CNInstantMessageServiceFacebook = @"Facebook",
                *const CNInstantMessageServiceGaduGadu = @"GaduGadu",
                *const CNInstantMessageServiceGoogleTalk = @"GoogleTalk", *const CNInstantMessageServiceICQ = @"ICQ",
                *const CNInstantMessageServiceJabber = @"Jabber", *const CNInstantMessageServiceMSN = @"MSN",
                *const CNInstantMessageServiceQQ = @"QQ", *const CNInstantMessageServiceSkype = @"Skype",
                *const CNInstantMessageServiceYahoo = @"Yahoo";
NSString *const CNContactRelationNameKey = @"name",
                *const CNContactPropertyNotFetchedExceptionName = @"CNContactPropertyNotFetchedExceptionName",
                *const CNContactPropertyAttribute = @"CNContactProperty";
NSString *const CNErrorUserInfoAffectedRecordsKey = @"CNErrorUserInfoAffectedRecordsKey",
                *const CNErrorUserInfoAffectedRecordIdentifiersKey = @"CNErrorUserInfoAffectedRecordIdentifiersKey",
                *const CNErrorUserInfoValidationErrorsKey = @"CNErrorUserInfoValidationErrorsKey",
                *const CNErrorUserInfoKeyPathsKey = @"CNErrorUserInfoKeyPathsKey";
NSString *const CNContainerIdentifierKey = @"identifier", *const CNContainerNameKey = @"name",
                *const CNContainerTypeKey = @"type", *const CNGroupIdentifierKey = @"identifier",
                *const CNGroupNameKey = @"name", *const CNPostalAddressPropertyAttribute = @"CNPostalAddressProperty",
                *const CNPostalAddressLocalizedPropertyNameAttribute = @"CNPostalAddressLocalizedPropertyName";

@implementation CNLabeledValue
+ (instancetype)labeledValueWithLabel:(NSString *)label value:(id)value {
  return [[self alloc] initWithLabel:label value:value];
}
- (instancetype)initWithLabel:(NSString *)label value:(id)value {
  if ((self = [super init])) {
    _identifier = [NSUUID UUID].UUIDString;
    _label = [label copy];
    _value = [value copy];
  }
  return self;
}
+ (NSString *)localizedStringForLabel:(NSString *)label {
  if ([label hasPrefix:@"_$!<"] && [label hasSuffix:@">!$_"])
    return [label substringWithRange:NSMakeRange(4, label.length - 8)].lowercaseString;
  return label;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o {
  if (o == self) return YES;
  if (![o isKindOfClass:[CNLabeledValue class]]) return NO;
  CNLabeledValue *v = o;
  return [v.identifier isEqual:_identifier] && (v.label == _label || [v.label isEqual:_label]) &&
         (v.value == _value || [v.value isEqual:_value]);
}
- (NSUInteger)hash { return _identifier.hash; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_identifier forKey:@"identifier"];
  [c encodeObject:_label forKey:@"label"];
  [c encodeObject:_value forKey:@"value"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  NSSet *kinds = [NSSet setWithObjects:[NSString class], [NSDateComponents class], [CNPhoneNumber class],
                                       [CNPostalAddress class], [CNSocialProfile class], [CNInstantMessageAddress class], [CNContactRelation class], nil];
  NSString *label = [c decodeObjectOfClass:[NSString class] forKey:@"label"];
  if ((self = [self initWithLabel:label value:[c decodeObjectOfClasses:kinds forKey:@"value"]]))
    _identifier = [c decodeObjectOfClass:[NSString class] forKey:@"identifier"] ?: _identifier;
  return self;
}
@end
@implementation CNPhoneNumber
+ (instancetype)phoneNumberWithStringValue:(NSString *)s { return [[self alloc] initWithStringValue:s]; }
- (instancetype)initWithStringValue:(NSString *)s {
  if (!s) return nil;
  if ((self = [super init])) _stringValue = [s copy];
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o { return [o isKindOfClass:[CNPhoneNumber class]] && [[o stringValue] isEqual:_stringValue]; }
- (NSUInteger)hash { return _stringValue.hash; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_stringValue forKey:@"string"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithStringValue:[c decodeObjectOfClass:[NSString class] forKey:@"string"]];
}
@end

@implementation CNPostalAddress
- (instancetype)init {
  if ((self = [super init])) _street = _city = _state = _postalCode = _country = _ISOCountryCode = @"";
  return self;
}
- (id)_apxAs:(Class)type {
  CNPostalAddress *a = [type new];
  a->_street = _street;
  a->_city = _city;
  a->_state = _state;
  a->_postalCode = _postalCode;
  a->_country = _country;
  a->_ISOCountryCode = _ISOCountryCode;
  return a;
}
- (id)copyWithZone:(NSZone *)zone { return [self _apxAs:[CNPostalAddress class]]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [self _apxAs:[CNMutablePostalAddress class]]; }
- (NSArray<NSString *> *)_apxFields {
  return @[ _street ?: @"", _city ?: @"", _state ?: @"", _postalCode ?: @"", _country ?: @"", _ISOCountryCode ?: @"" ];
}
- (BOOL)isEqual:(id)o {
  return o == self || ([o isKindOfClass:[CNPostalAddress class]] && [[o _apxFields] isEqual:[self _apxFields]]);
}
- (NSUInteger)hash { return _street.hash ^ _city.hash ^ _postalCode.hash; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:[self _apxFields] forKey:@"fields"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  NSSet *kinds = [NSSet setWithObjects:[NSArray class], [NSString class], nil];
  NSArray *f = [c decodeObjectOfClasses:kinds forKey:@"fields"];
  if ((self = [self init]) && f.count == 6)
    _street = f[0], _city = f[1], _state = f[2], _postalCode = f[3], _country = f[4], _ISOCountryCode = f[5];
  return self;
}
@end
@implementation CNMutablePostalAddress
@dynamic street, city, state, postalCode, country, ISOCountryCode;
- (void)setStreet:(NSString *)s { _street = [s copy]; }
- (void)setCity:(NSString *)s { _city = [s copy]; }
- (void)setState:(NSString *)s { _state = [s copy]; }
- (void)setPostalCode:(NSString *)s { _postalCode = [s copy]; }
- (void)setCountry:(NSString *)s { _country = [s copy]; }
- (void)setISOCountryCode:(NSString *)s { _ISOCountryCode = [s copy]; }
@end

// The one container is the phone's own.
NSString *const ApxContactContainer = @"local";
// The names behind what a fetch asks for. The formatter's one descriptor stands for all that a name can have.
NSSet<NSString *> *ApxContactKeys(NSArray *descriptors) {
  NSMutableSet *keys = [NSMutableSet setWithObject:@"identifier"];
  for (id key in descriptors) {
    if ([key isEqual:@"apx.name"])
      [keys addObjectsFromArray:@[ @"contactType", @"namePrefix", @"givenName", @"middleName", @"familyName",
                                   @"previousFamilyName", @"nameSuffix", @"nickname", @"organizationName",
                                   @"phoneticGivenName", @"phoneticMiddleName", @"phoneticFamilyName",
                                   @"phoneticOrganizationName" ]];
    else if ([key isEqual:@"apx.vcard"]) {
#define K(name, property) [keys addObject:@#property];
      KEYS(K)
#undef K
    } else if ([key isKindOfClass:[NSString class]]) [keys addObject:key];
  }
  if ([keys containsObject:@"thumbnailImageData"] || [keys containsObject:@"imageDataAvailable"]) [keys addObject:@"imageData"];
  return keys;
}
@implementation CNContact {
  NSSet<NSString *> *_fetched;  // nil: all of them
}
- (instancetype)init {
  if ((self = [super init])) {
    _values = [NSMutableDictionary dictionary];
    _values[@"identifier"] = [NSUUID UUID].UUIDString;
  }
  return self;
}
- (id)_apxAs:(Class)type {
  CNContact *c = [type new];
  c->_values = [_values mutableCopy];
  c->_fetched = _fetched;
  return c;
}
// What a fetch hands out: only those keys may be asked for.
- (CNContact *)_apxWithKeys:(NSSet<NSString *> *)keys as:(Class)type {
  CNContact *c = [self _apxAs:type];
  for (NSString *key in _values)
    if (![keys containsObject:key]) [c->_values removeObjectForKey:key];
  c->_fetched = keys;
  return c;
}
- (CNContact *)_apxWhole {
  CNContact *c = [self _apxAs:[CNContact class]];
  c->_fetched = nil;
  return c;
}
// `edited` over what is kept. What it was fetched without stays as it is.
- (CNContact *)_apxChangedBy:(CNContact *)edited {
  CNContact *c = [self _apxAs:[CNContact class]];
  for (NSString *key in edited->_fetched ?: [NSSet setWithArray:[_values.allKeys arrayByAddingObjectsFromArray:edited->_values.allKeys]])
    c->_values[key] = edited->_values[key];
  c->_values[@"identifier"] = self.identifier;
  return c;
}
- (void)_apxSet:(id)value for:(NSString *)key {
  _values[key] = value;
  if (_fetched) _fetched = [_fetched setByAddingObject:key];
}
- (id)_apxValue:(NSString *)key {
  if (_fetched && ![_fetched containsObject:key])
    [NSException raise:CNContactPropertyNotFetchedExceptionName
                format:@"A property was not requested when contact was fetched: %@", key];
  return _values[key];
}
- (id)copyWithZone:(NSZone *)zone { return [self _apxAs:[CNContact class]]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [self _apxAs:[CNMutableContact class]]; }
- (BOOL)isEqual:(id)o {
  return o == self || ([o isKindOfClass:[CNContact class]] && [((CNContact *)o)->_values isEqual:_values]);
}
- (NSUInteger)hash { return self.identifier.hash; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_values forKey:@"values"];
  if (_fetched) [c encodeObject:_fetched.allObjects forKey:@"fetched"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  NSSet *kinds = [NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSString class], [NSNumber class],
                                       [NSData class], [NSDateComponents class], [CNLabeledValue class], nil];
  NSDictionary *values = [c decodeObjectOfClasses:kinds forKey:@"values"];
  if ((self = [self init]) && [values isKindOfClass:[NSDictionary class]]) {
    NSString *identifier = _values[@"identifier"];
    _values = [values mutableCopy];
    if (![_values[@"identifier"] isKindOfClass:[NSString class]]) _values[@"identifier"] = identifier;
  }
  NSSet *names = [NSSet setWithObjects:[NSArray class], [NSString class], nil];
  NSArray *fetched = [c decodeObjectOfClasses:names forKey:@"fetched"];
  if ([fetched isKindOfClass:[NSArray class]]) _fetched = [NSSet setWithArray:fetched];
  return self;
}
- (NSString *)identifier { return _values[@"identifier"]; }
- (CNContactType)contactType { return [[self _apxValue:@"contactType"] integerValue]; }
#define TEXT(name) - (NSString *)name { return [self _apxValue:@#name] ?: @""; }
TEXT(namePrefix)
    TEXT(givenName) TEXT(middleName) TEXT(familyName) TEXT(nameSuffix) TEXT(nickname) TEXT(organizationName)
        TEXT(departmentName) TEXT(jobTitle) TEXT(note) TEXT(phoneticGivenName) TEXT(phoneticMiddleName)
            TEXT(phoneticFamilyName) TEXT(previousFamilyName) TEXT(phoneticOrganizationName)
#define LIST(name) - (NSArray *)name { return [self _apxValue:@#name] ?: @[]; }
            LIST(phoneNumbers) LIST(emailAddresses) LIST(postalAddresses) LIST(urlAddresses) LIST(contactRelations)
                LIST(socialProfiles) LIST(instantMessageAddresses) LIST(dates) -
    (NSData *)imageData { return [self _apxValue:@"imageData"]; }
// The picture as it is kept: there is no smaller one.
- (NSData *)thumbnailImageData { return [self _apxValue:@"thumbnailImageData"] ?: _values[@"imageData"]; }
- (BOOL)imageDataAvailable { return [self _apxValue:@"imageDataAvailable"] || _values[@"imageData"]; }
- (NSDateComponents *)birthday { return [self _apxValue:@"birthday"]; }
- (NSDateComponents *)nonGregorianBirthday { return [self _apxValue:@"nonGregorianBirthday"]; }
- (BOOL)isKeyAvailable:(NSString *)key { return !_fetched || [_fetched containsObject:key]; }
- (BOOL)areKeysAvailable:(NSArray *)keys { return !_fetched || [ApxContactKeys(keys) isSubsetOfSet:_fetched]; }
- (BOOL)isUnifiedWithContactWithIdentifier:(NSString *)identifier { return [identifier isEqual:self.identifier]; }

// ---- What to look for ----
// These are asked about what is kept, which has every key, whatever the fetch is for.
static NSPredicate *matching(BOOL (^test)(CNContact *)) {
  return [NSPredicate predicateWithBlock:^BOOL(id c, NSDictionary *bindings) {
    return [c isKindOfClass:[CNContact class]] && test(c);
  }];
}
static const NSStringCompareOptions kLoose = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch;
static NSArray<NSString *> *wordsOf(NSString *s) {
  NSMutableArray *words = [[s componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] mutableCopy];
  [words removeObject:@""];
  return words;
}
// UNDOCUMENTED: every word that is asked for begins one of the name's. Case and accents do not count.
+ (NSPredicate *)predicateForContactsMatchingName:(NSString *)name {
  NSArray<NSString *> *asked = wordsOf(name ?: @"");
  return matching(^BOOL(CNContact *c) {
    NSArray *there = wordsOf([@[ c.givenName, c.middleName, c.familyName, c.nickname, c.organizationName ]
        componentsJoinedByString:@" "]);
    for (NSString *word in asked)
      if ([there indexOfObjectPassingTest:^BOOL(NSString *s, NSUInteger i, BOOL *stop) {
            return [s rangeOfString:word options:kLoose | NSAnchoredSearch].location != NSNotFound;
          }] == NSNotFound) return NO;
    return asked.count > 0;
  });
}
+ (NSPredicate *)predicateForContactsWithIdentifiers:(NSArray *)identifiers {
  NSSet *all = [NSSet setWithArray:identifiers ?: @[]];
  return matching(^BOOL(CNContact *c) { return [all containsObject:c.identifier]; });
}
+ (NSPredicate *)predicateForContactsMatchingEmailAddress:(NSString *)address {
  return matching(^BOOL(CNContact *c) {
    for (CNLabeledValue *v in c.emailAddresses)
      if ([v.value isKindOfClass:[NSString class]] && address && ![v.value caseInsensitiveCompare:address]) return YES;
    return NO;
  });
}
static NSString *digitsOf(NSString *s) {
  NSMutableString *digits = [NSMutableString string];
  for (NSUInteger i = 0; i < s.length; i++)
    if ([s characterAtIndex:i] >= '0' && [s characterAtIndex:i] <= '9') [digits appendFormat:@"%C", [s characterAtIndex:i]];
  return digits;
}
// UNDOCUMENTED: the digits are the same, or the shorter number has at least seven and ends the longer one, which has a
// code of the country or the town before it.
+ (NSPredicate *)predicateForContactsMatchingPhoneNumber:(CNPhoneNumber *)number {
  NSString *asked = digitsOf(number.stringValue ?: @"");
  return matching(^BOOL(CNContact *c) {
    for (CNLabeledValue *v in c.phoneNumbers) {
      if (![v.value isKindOfClass:[CNPhoneNumber class]]) continue;
      NSString *has = digitsOf([v.value stringValue]);
      if (asked.length && ([has isEqual:asked] || (MIN(has.length, asked.length) >= 7 &&
                                                   ([has hasSuffix:asked] || [asked hasSuffix:has])))) return YES;
    }
    return NO;
  });
}
+ (NSPredicate *)predicateForContactsInContainerWithIdentifier:(NSString *)identifier {
  return [NSPredicate predicateWithValue:[identifier isEqual:ApxContactContainer]];
}
// UNDOCUMENTED: not those of its subgroups.
+ (NSPredicate *)predicateForContactsInGroupWithIdentifier:(NSString *)identifier {
  NSMutableDictionary *known = [NSMutableDictionary dictionary];  // the members, and the groups that they were read from
  return matching(^BOOL(CNContact *c) {
    NSDictionary *now = ApxContactGroups();
    @synchronized(known) {
      if (known[@"groups"] != now) known[@"groups"] = now, known[@"members"] = [NSSet setWithArray:identifier ? now[identifier][@"members"] ?: @[] : @[]];
      return [known[@"members"] containsObject:c.identifier];
    }
  });
}
+ (NSComparator)comparatorForNameSortOrder:(CNContactSortOrder)order {
  return ^NSComparisonResult(CNContact *a, CNContact *b) {
    if (order == CNContactSortOrderNone) return NSOrderedSame;
    // UNDOCUMENTED: the user's order is that of the family names. Who has no name counts by the organization's.
    NSString * (^key)(CNContact *) = ^(CNContact *c) {
      NSString *first = order == CNContactSortOrderGivenName ? c.givenName : c.familyName,
               *second = order == CNContactSortOrderGivenName ? c.familyName : c.givenName;
      return first.length || second.length ? [NSString stringWithFormat:@"%@ %@", first, second] : c.organizationName;
    };
    return [[key(a) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]
        localizedCaseInsensitiveCompare:[key(b) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
  };
}
+ (id<CNKeyDescriptor>)descriptorForAllComparatorKeys { return @"apx.name"; }
+ (NSString *)localizedStringForKey:(NSString *)key {  // "emailAddresses": "email addresses"
  NSMutableString *s = [NSMutableString string];
  for (NSUInteger i = 0; i < key.length; i++) {
    unichar c = [key characterAtIndex:i];
    if (c >= 'A' && c <= 'Z') [s appendFormat:@" %c", c - 'A' + 'a'];
    else [s appendFormat:@"%C", c];
  }
  return s;
}
@end
@implementation CNMutableContact
@dynamic contactType, namePrefix, givenName, middleName, familyName, nameSuffix, nickname, organizationName,
    departmentName, jobTitle, note, imageData, phoneNumbers, emailAddresses, postalAddresses, urlAddresses, birthday,
    phoneticGivenName, phoneticMiddleName, phoneticFamilyName, previousFamilyName, phoneticOrganizationName,
    contactRelations, socialProfiles, instantMessageAddresses, dates, nonGregorianBirthday;
- (void)setContactType:(CNContactType)type { [self _apxSet:@(type) for:@"contactType"]; }
#define SET(Setter, type, key) - (void)set##Setter:(type)v { [self _apxSet:[v copy] for:@#key]; }
SET(NamePrefix, NSString *, namePrefix)
SET(GivenName, NSString *, givenName) SET(MiddleName, NSString *, middleName) SET(FamilyName, NSString *, familyName)
    SET(NameSuffix, NSString *, nameSuffix) SET(Nickname, NSString *, nickname)
        SET(OrganizationName, NSString *, organizationName) SET(DepartmentName, NSString *, departmentName)
            SET(JobTitle, NSString *, jobTitle) SET(Note, NSString *, note) SET(ImageData, NSData *, imageData)
                SET(PhoneNumbers, NSArray *, phoneNumbers) SET(EmailAddresses, NSArray *, emailAddresses)
                    SET(PostalAddresses, NSArray *, postalAddresses) SET(UrlAddresses, NSArray *, urlAddresses)
                        SET(Birthday, NSDateComponents *, birthday)
SET(PhoneticGivenName, NSString *, phoneticGivenName)
SET(PhoneticMiddleName, NSString *, phoneticMiddleName) SET(PhoneticFamilyName, NSString *, phoneticFamilyName)
SET(PreviousFamilyName, NSString *, previousFamilyName) SET(ContactRelations, NSArray *, contactRelations)
SET(PhoneticOrganizationName, NSString *, phoneticOrganizationName) SET(SocialProfiles, NSArray *, socialProfiles)
SET(InstantMessageAddresses, NSArray *, instantMessageAddresses) SET(Dates, NSArray *, dates)
SET(NonGregorianBirthday, NSDateComponents *, nonGregorianBirthday)
@end

@implementation CNContactFormatter
+ (id<CNKeyDescriptor>)descriptorForRequiredKeysForStyle:(CNContactFormatterStyle)style { return @"apx.name"; }
+ (NSString *)stringFromContact:(CNContact *)c style:(CNContactFormatterStyle)style {
  if (!c) return nil;
  if (c.contactType == CNContactTypeOrganization && c.organizationName.length) return c.organizationName;
  NSMutableArray *parts = [NSMutableArray array];
  for (NSString *s in @[ c.namePrefix, c.givenName, c.middleName, c.familyName, c.nameSuffix ])
    if (s.length) [parts addObject:s];
  return parts.count ? [parts componentsJoinedByString:@" "] : c.organizationName.length ? c.organizationName : nil;
}
- (NSString *)stringFromContact:(CNContact *)contact {
  return [CNContactFormatter stringFromContact:contact style:_style];
}
- (NSString *)stringForObjectValue:(id)o {
  return [o isKindOfClass:[CNContact class]] ? [self stringFromContact:o] : nil;
}
@end
@implementation CNContactFetchRequest
- (instancetype)initWithKeysToFetch:(NSArray *)keys {
  if ((self = [super init])) {
    _keysToFetch = [keys copy];
    _unifyResults = YES;
  }
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {  // UNDOCUMENTED: a predicate of a block stays behind
  [c encodeObject:_keysToFetch forKey:@"keys"];
  [c encodeInteger:_sortOrder forKey:@"order"];
  [c encodeBool:_mutableObjects forKey:@"mutable"];
  [c encodeBool:_unifyResults forKey:@"unify"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  NSSet *kinds = [NSSet setWithObjects:[NSArray class], [NSString class], nil];
  if ((self = [self initWithKeysToFetch:[c decodeObjectOfClasses:kinds forKey:@"keys"] ?: @[]])) {
    _sortOrder = [c decodeIntegerForKey:@"order"];
    _mutableObjects = [c decodeBoolForKey:@"mutable"];
    _unifyResults = [c decodeBoolForKey:@"unify"];
  }
  return self;
}
@end
