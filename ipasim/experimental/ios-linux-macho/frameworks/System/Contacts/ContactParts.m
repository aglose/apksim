// What goes with contacts: the history's requests and events, and the two ways to write a contact down: an address as it stands on an
// envelope, and a vCard (RFC 2426; 2.1 and RFC 6350 are read as well).
#import "Contacts_Private.h"

// UNDOCUMENTED: words of the key, "userIdentifier": "user identifier".
static NSString *wordsOfKey(NSString *key) { return [CNContact localizedStringForKey:key ?: @""]; }

@implementation CNFetchRequest
@end
@implementation CNChangeHistoryFetchRequest
- (instancetype)init {
  if ((self = [super init])) _shouldUnifyResults = YES;
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_startingToken forKey:@"token"];
  [c encodeObject:_additionalContactKeyDescriptors forKey:@"keys"];
  [c encodeObject:_excludedTransactionAuthors forKey:@"authors"];
  [c encodeInteger:_shouldUnifyResults | _mutableObjects << 1 | _includeGroupChanges << 2 forKey:@"flags"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  NSSet *kinds = [NSSet setWithObjects:[NSArray class], [NSString class], nil];
  if ((self = [self init])) {
    _startingToken = [c decodeObjectOfClass:[NSData class] forKey:@"token"];
    _additionalContactKeyDescriptors = [c decodeObjectOfClasses:kinds forKey:@"keys"];
    _excludedTransactionAuthors = [c decodeObjectOfClasses:kinds forKey:@"authors"];
    NSInteger flags = [c decodeIntegerForKey:@"flags"];
    _shouldUnifyResults = flags & 1, _mutableObjects = flags >> 1 & 1, _includeGroupChanges = flags >> 2 & 1;
  }
  return self;
}
@end

// ---- Events ----
@implementation CNChangeHistoryEvent
- (void)acceptEventVisitor:(id<CNChangeHistoryEventVisitor>)visitor {}
- (id)copyWithZone:(NSZone *)zone { return self; }
+ (BOOL)supportsSecureCoding { return YES; }
+ (NSArray<NSString *> *)_apxKeys { return @[]; }
- (void)encodeWithCoder:(NSCoder *)c { for (NSString *key in self.class._apxKeys) [c encodeObject:[self valueForKey:key] forKey:key]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  NSSet *kinds = [NSSet setWithObjects:[CNContact class], [CNGroup class], [NSString class], nil];
  if ((self = [self init]))
    for (NSString *key in self.class._apxKeys) {
      id v = [c decodeObjectOfClasses:kinds forKey:key];
      Class want = [key hasSuffix:@"dentifier"] ? [NSString class] : [key hasSuffix:@"group"] ? [CNGroup class] : [CNContact class];
      if ([v isKindOfClass:want]) [self setValue:v forKey:key];
    }
  return self;
}
@end
#define EVENT(Name, ...) \
  @implementation CNChangeHistory##Name##Event \
  +(NSArray *)_apxKeys { return @[ __VA_ARGS__ ]; } \
  -(void)acceptEventVisitor : (id<CNChangeHistoryEventVisitor>)v { \
    if ([v respondsToSelector:@selector(visit##Name##Event:)]) [v visit##Name##Event:self]; \
  } \
  @end
EVENT(DropEverything)
EVENT(AddContact, @"contact", @"containerIdentifier")
EVENT(UpdateContact, @"contact")
EVENT(DeleteContact, @"contactIdentifier")
EVENT(AddGroup, @"group", @"containerIdentifier")
EVENT(UpdateGroup, @"group")
EVENT(DeleteGroup, @"groupIdentifier")
EVENT(AddMemberToGroup, @"member", @"group")
EVENT(RemoveMemberFromGroup, @"member", @"group")
EVENT(AddSubgroupToGroup, @"subgroup", @"group")
EVENT(RemoveSubgroupFromGroup, @"subgroup", @"group")

@implementation CNContactsUserDefaults
+ (instancetype)sharedDefaults {
  static CNContactsUserDefaults *one;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ one = [self new]; });
  return one;
}
- (CNContactSortOrder)sortOrder { return CNContactSortOrderFamilyName; }  // as the store takes the user's order
- (NSString *)countryCode { return [NSLocale.currentLocale objectForKey:NSLocaleCountryCode] ?: @"US"; }
@end

// ---- An address on an envelope ----
// By the usage of the countries' posts: lines are apart by "|", the parts by their key. UNDOCUMENTED: which countries.
static NSString *layoutOf(NSString *country) {
  static NSDictionary *layouts;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    void (^say)(NSString *, NSString *) = ^(NSString *countries, NSString *layout) {
      for (NSString *c in [countries componentsSeparatedByString:@" "]) d[c] = layout;
    };
    say(@"US CA AU NZ IN PR ID TH TW SG ZA", @"street|city state postalCode|country");
    say(@"GB IE", @"street|city|state|postalCode|country");
    say(@"DE AT CH FR BE NL LU DK SE NO FI IS PL CZ SK PT GR TR IL HR SI RO BG RS EE LV LT MC LI", @"street|postalCode city|country");
    say(@"IT ES MX AR BR", @"street|postalCode city state|country");
    say(@"HU RU UA BY KZ", @"street|city|state|postalCode|country");
    say(@"JP", @"postalCode|state city|street|country");
    say(@"CN KR HK MO", @"country|state city|street|postalCode");
    layouts = d;
  });
  return layouts[country.uppercaseString ?: @""];
}
@implementation CNPostalAddressFormatter
+ (NSString *)stringFromPostalAddress:(CNPostalAddress *)a style:(CNPostalAddressFormatterStyle)style {
  return [self attributedStringFromPostalAddress:a style:style withDefaultAttributes:@{}].string;
}
+ (NSAttributedString *)attributedStringFromPostalAddress:(CNPostalAddress *)a style:(CNPostalAddressFormatterStyle)style
                                    withDefaultAttributes:(NSDictionary *)attributes {
  NSString *country = a.ISOCountryCode.length ? a.ISOCountryCode : [NSLocale.currentLocale objectForKey:NSLocaleCountryCode];
  NSString *layout = layoutOf(country) ?: layoutOf(@"US");
  NSMutableAttributedString *all = [NSMutableAttributedString new];
  void (^add)(NSString *, NSString *) = ^(NSString *text, NSString *key) {
    NSMutableDictionary *with = [attributes ?: @{} mutableCopy];
    if (key) {
      with[CNPostalAddressPropertyAttribute] = key;
      with[CNPostalAddressLocalizedPropertyNameAttribute] = wordsOfKey(key);
    }
    [all appendAttributedString:[[NSAttributedString alloc] initWithString:text attributes:with]];
  };
  for (NSString *line in [layout componentsSeparatedByString:@"|"]) {
    BOOL begun = NO;
    for (NSString *key in [line componentsSeparatedByString:@" "]) {
      NSString *text = [[a valueForKey:key] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
      if (!text.length) continue;
      if (all.length) add(begun ? @" " : @"\n", nil);
      begun = YES;
      add(text, key);
    }
  }
  return all;
}
- (NSString *)stringFromPostalAddress:(CNPostalAddress *)a { return [CNPostalAddressFormatter stringFromPostalAddress:a style:_style]; }
- (NSAttributedString *)attributedStringFromPostalAddress:(CNPostalAddress *)a withDefaultAttributes:(NSDictionary *)attributes {
  return [CNPostalAddressFormatter attributedStringFromPostalAddress:a style:_style withDefaultAttributes:attributes];
}
- (NSString *)stringForObjectValue:(id)o { return [o isKindOfClass:[CNPostalAddress class]] ? [self stringFromPostalAddress:o] : nil; }
- (NSAttributedString *)attributedStringForObjectValue:(id)o withDefaultAttributes:(NSDictionary *)attributes {
  return [o isKindOfClass:[CNPostalAddress class]] ? [self attributedStringFromPostalAddress:o withDefaultAttributes:attributes] : nil;
}
@end

// ---- vCard ----
static NSString *escaped(NSString *s) {
  NSMutableString *t = [s ?: @"" mutableCopy];
  for (NSArray *p in @[ @[ @"\\", @"\\\\" ], @[ @"\r\n", @"\\n" ], @[ @"\n", @"\\n" ], @[ @",", @"\\," ], @[ @";", @"\\;" ] ])
    [t replaceOccurrencesOfString:p[0] withString:p[1] options:0 range:NSMakeRange(0, t.length)];
  return t;
}
static NSArray<NSString *> *fieldsOf(NSString *s, unichar between) {
  NSMutableArray *all = [NSMutableArray array];
  NSMutableString *one = [NSMutableString string];
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i];
    if (c == '\\' && i + 1 < s.length) {
      c = [s characterAtIndex:++i];
      [one appendFormat:@"%C", c == 'n' || c == 'N' ? (unichar)'\n' : c];
    } else if (between && c == between) {
      [all addObject:one];
      one = [NSMutableString string];
    } else [one appendFormat:@"%C", c];
  }
  [all addObject:one];
  return all;
}
static NSString *dayOf(NSDateComponents *d) {
  if (d.month == NSDateComponentUndefined || d.day == NSDateComponentUndefined) return nil;
  if (d.year == NSDateComponentUndefined) return [NSString stringWithFormat:@"--%02ld-%02ld", (long)d.month, (long)d.day];
  return [NSString stringWithFormat:@"%04ld-%02ld-%02ld", (long)d.year, (long)d.month, (long)d.day];
}
static NSDateComponents *dayFrom(NSString *s) {
  BOOL yearless = [s hasPrefix:@"--"];
  NSString *t = [[s componentsSeparatedByString:@"T"].firstObject stringByReplacingOccurrencesOfString:@"-" withString:@""];
  if (t.length != (yearless ? 4 : 8) || [t rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].length) return nil;
  NSDateComponents *d = [NSDateComponents new];
  d.calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
  if (!yearless) d.year = [t substringToIndex:4].integerValue, t = [t substringFromIndex:4];
  d.month = [t substringToIndex:2].integerValue;
  d.day = [t substringFromIndex:2].integerValue;
  return d.month >= 1 && d.month <= 12 && d.day >= 1 && d.day <= 31 ? d : nil;
}
static NSString *typesOf(NSString *label, BOOL phone) {
  NSDictionary *known = @{CNLabelHome : @"HOME", CNLabelWork : @"WORK", CNLabelOther : @"OTHER", CNLabelPhoneNumberMobile : @"CELL",
                          CNLabelPhoneNumberiPhone : @"IPHONE;type=CELL", CNLabelPhoneNumberMain : @"MAIN", CNLabelPhoneNumberPager : @"PAGER",
                          CNLabelPhoneNumberHomeFax : @"HOME;type=FAX", CNLabelPhoneNumberWorkFax : @"WORK;type=FAX",
                          CNLabelPhoneNumberOtherFax : @"OTHER;type=FAX"};
  NSString *t = label ? known[label] : nil;
  return t ? [NSString stringWithFormat:@";type=%@%@", t, phone && ![t containsString:@"CELL"] && ![t containsString:@"FAX"] ? @";type=VOICE" : @""] : @"";
}
static NSString *labelFrom(NSSet<NSString *> *types) {
  BOOL fax = [types containsObject:@"FAX"], home = [types containsObject:@"HOME"], work = [types containsObject:@"WORK"];
  if (fax) return home ? CNLabelPhoneNumberHomeFax : work ? CNLabelPhoneNumberWorkFax : CNLabelPhoneNumberOtherFax;
  if ([types containsObject:@"IPHONE"]) return CNLabelPhoneNumberiPhone;
  if ([types containsObject:@"CELL"]) return CNLabelPhoneNumberMobile;
  if ([types containsObject:@"MAIN"]) return CNLabelPhoneNumberMain;
  if ([types containsObject:@"PAGER"]) return CNLabelPhoneNumberPager;
  return home ? CNLabelHome : work ? CNLabelWork : [types containsObject:@"OTHER"] ? CNLabelOther : nil;
}
// The value of a parameter. Quotation marks keep what would end it; what they cannot hold (RFC 2426, 4) is left out.
static NSString *parameter(NSString *s) {
  NSMutableCharacterSet *never = [NSMutableCharacterSet characterSetWithRange:NSMakeRange(0, 32)];
  [never addCharactersInString:@"\"\x7F"];
  s = [[s ?: @"" componentsSeparatedByCharactersInSet:never] componentsJoinedByString:@""];
  return [s rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@":;,"]].length ? [NSString stringWithFormat:@"\"%@\"", s] : s;
}
// RFC 2426, 2.6: lines of at most 75 bytes, the rest on ones that begin with a space.
static void addLine(NSMutableString *out, NSString *line) {
  NSUInteger used = 0;
  for (NSUInteger i = 0; i < line.length;) {
    NSRange r = [line rangeOfComposedCharacterSequenceAtIndex:i];
    NSString *c = [line substringWithRange:r];
    NSUInteger n = [c lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    if (used + n > 75) [out appendString:@"\r\n "], used = 1;
    [out appendString:c];
    used += n;
    i = NSMaxRange(r);
  }
  [out appendString:@"\r\n"];
}

@implementation CNContactVCardSerialization
+ (id<CNKeyDescriptor>)descriptorForRequiredKeys { return @"apx.vcard"; }
+ (NSData *)dataWithContacts:(NSArray<CNContact *> *)contacts error:(NSError **)error {
  NSMutableString *out = [NSMutableString string];
  for (CNContact *c in contacts) {
    __block int items = 0;
    void (^line)(NSString *, NSString *) = ^(NSString *name, NSString *value) { if (value.length) addLine(out, [NSString stringWithFormat:@"%@:%@", name, value]); };
    // A label that no type stands for is on a line of its own, tied to its value by the name of a group.
    void (^labeled)(NSString *, CNLabeledValue *, NSString *, BOOL) = ^(NSString *name, CNLabeledValue *v, NSString *value, BOOL phone) {
      NSString *types = typesOf(v.label, phone);
      if (types.length || !v.label.length) return line([name stringByAppendingString:types], value);
      line([NSString stringWithFormat:@"item%d.%@", ++items, name], value);
      line([NSString stringWithFormat:@"item%d.X-ABLabel", items], escaped(v.label));
    };
    line(@"BEGIN", @"VCARD");
    line(@"VERSION", @"3.0");
    NSMutableArray *name = [NSMutableArray array];
    for (NSString *s in @[ c.familyName, c.givenName, c.middleName, c.namePrefix, c.nameSuffix ]) [name addObject:escaped(s)];
    line(@"N", [name componentsJoinedByString:@";"]);
    line(@"FN", escaped([CNContactFormatter stringFromContact:c style:CNContactFormatterStyleFullName] ?: @" "));
    line(@"NICKNAME", escaped(c.nickname));
    line(@"X-MAIDENNAME", escaped(c.previousFamilyName));
    line(@"X-PHONETIC-FIRST-NAME", escaped(c.phoneticGivenName));
    line(@"X-PHONETIC-MIDDLE-NAME", escaped(c.phoneticMiddleName));
    line(@"X-PHONETIC-LAST-NAME", escaped(c.phoneticFamilyName));
    if (c.organizationName.length || c.departmentName.length)
      line(@"ORG", [NSString stringWithFormat:@"%@;%@", escaped(c.organizationName), escaped(c.departmentName)]);
    line(@"TITLE", escaped(c.jobTitle));
    if (c.contactType == CNContactTypeOrganization) line(@"X-ABShowAs", @"COMPANY");
    for (CNLabeledValue<NSString *> *v in c.emailAddresses) labeled(@"EMAIL;type=INTERNET", v, escaped(v.value), NO);
    for (CNLabeledValue<CNPhoneNumber *> *v in c.phoneNumbers) labeled(@"TEL", v, escaped(v.value.stringValue), YES);
    for (CNLabeledValue<CNPostalAddress *> *v in c.postalAddresses) {
      NSMutableArray *parts = [NSMutableArray arrayWithObjects:@"", @"", nil];
      for (NSString *s in @[ v.value.street, v.value.city, v.value.state, v.value.postalCode, v.value.country ]) [parts addObject:escaped(s)];
      labeled(@"ADR", v, [parts componentsJoinedByString:@";"], NO);
    }
    for (CNLabeledValue<NSString *> *v in c.urlAddresses) labeled(@"URL", v, escaped(v.value), NO);
    for (CNLabeledValue<CNSocialProfile *> *v in c.socialProfiles)  // some have a name and no address
      if (v.value.urlString.length || v.value.username.length)
        addLine(out, [NSString stringWithFormat:@"X-SOCIALPROFILE;type=%@;x-user=%@:%@", parameter(v.value.service.lowercaseString), parameter(v.value.username), escaped(v.value.urlString)]);
    for (CNLabeledValue<CNInstantMessageAddress *> *v in c.instantMessageAddresses)
      line([NSString stringWithFormat:@"IMPP;X-SERVICE-TYPE=%@", parameter(v.value.service)], escaped(v.value.username));
    for (CNLabeledValue<CNContactRelation *> *v in c.contactRelations) labeled(@"X-ABRELATEDNAMES", v, escaped(v.value.name), NO);
    line(@"NOTE", escaped(c.note));
    line(@"BDAY", dayOf(c.birthday));
    for (CNLabeledValue<NSDateComponents *> *v in c.dates) labeled(@"X-ABDATE", v, dayOf(v.value), NO);
    line(@"PHOTO;ENCODING=b", [c.imageData base64EncodedStringWithOptions:0]);
    line(@"END", @"VCARD");
  }
  return [out dataUsingEncoding:NSUTF8StringEncoding];
}
static NSString *quotedPrintable(NSString *s) {
  NSMutableData *d = [NSMutableData data];
  const char *p = s.UTF8String ?: "";
  for (; *p; p++) {
    unsigned v;
    if (*p == '=' && isxdigit(p[1]) && isxdigit(p[2]) && sscanf(p + 1, "%2x", &v) == 1) {
      [d appendBytes:&(uint8_t){(uint8_t)v} length:1];
      p += 2;
    } else [d appendBytes:p length:1];
  }
  return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding];
}
+ (NSArray<CNContact *> *)contactsWithData:(NSData *)data error:(NSError **)error {
  NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
  text = [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
  NSMutableArray<NSMutableString *> *lines = [NSMutableArray array];
  enum { Unknown, Goes, Ends } atEquals = Unknown;  // whether the last line, being quoted-printable, goes on after a "=" at its end; found out once
  for (NSString *l in [text componentsSeparatedByString:@"\n"]) {
    NSMutableString *before = lines.lastObject;
    if (before && ([l hasPrefix:@" "] || [l hasPrefix:@"\t"])) [before appendString:[l substringFromIndex:1]];
    else {
      if (atEquals == Unknown && [before hasSuffix:@"="]) {
        NSUInteger colon = [before rangeOfString:@":"].location;
        atEquals = colon != NSNotFound && [before rangeOfString:@"QUOTED-PRINTABLE" options:NSCaseInsensitiveSearch range:NSMakeRange(0, colon)].length ? Goes : Ends;
      }
      if (atEquals == Goes && [before hasSuffix:@"="]) {
        [before deleteCharactersInRange:NSMakeRange(before.length - 1, 1)];
        [before appendString:l];
      } else [lines addObject:[l mutableCopy]], atEquals = Unknown;
    }
  }
  NSMutableArray<CNContact *> *all = [NSMutableArray array];
  CNMutableContact *c = nil;
  NSMutableDictionary<NSString *, NSMutableArray *> *lists = nil;
  NSMutableDictionary<NSString *, NSArray *> *grouped = nil;  // the group of a line -> the list and place of its value
  for (NSString *l in lines) {
    // The value begins after the first colon outside of quotation marks, and semicolons outside of them part what is before it.
    BOOL quoted = NO;
    NSUInteger colon = NSNotFound, from = 0;
    NSMutableArray<NSString *> *head = [NSMutableArray array];
    for (NSUInteger i = 0; i < l.length && colon == NSNotFound; i++) {
      unichar ch = [l characterAtIndex:i];
      if (ch == '"') quoted = !quoted;
      if (quoted || (ch != ':' && ch != ';')) continue;
      [head addObject:[l substringWithRange:NSMakeRange(from, i - from)]];
      from = i + 1;
      if (ch == ':') colon = i;
    }
    if (colon == NSNotFound) continue;
    NSString *value = [l substringFromIndex:colon + 1], *name = head[0].uppercaseString, *group = nil, *service = @"", *user = @"";
    NSUInteger dot = [name rangeOfString:@"."].location;
    if (dot != NSNotFound) group = [name substringToIndex:dot], name = [name substringFromIndex:dot + 1];
    NSMutableSet *types = [NSMutableSet set];
    BOOL base64 = NO;
    for (NSString *parameter in [head subarrayWithRange:NSMakeRange(1, head.count - 1)]) {
      NSRange eq = [parameter rangeOfString:@"="];
      NSString *key = eq.length ? [parameter substringToIndex:eq.location].uppercaseString : @"TYPE";
      NSString *v = [(eq.length ? [parameter substringFromIndex:NSMaxRange(eq)] : parameter) stringByReplacingOccurrencesOfString:@"\"" withString:@""];
      if ([key isEqual:@"TYPE"]) {
        [types addObjectsFromArray:[v.uppercaseString componentsSeparatedByString:@","]];
        if ([name isEqual:@"X-SOCIALPROFILE"] && v.length) service = v;
      } else if ([key isEqual:@"X-SERVICE-TYPE"]) service = v;
      else if ([key isEqual:@"X-USER"]) user = v;
      else if ([key isEqual:@"ENCODING"]) {
        if ([v.uppercaseString isEqual:@"QUOTED-PRINTABLE"]) value = quotedPrintable(value);
        else base64 = YES;
      }
    }
    if ([types containsObject:@"QUOTED-PRINTABLE"]) value = quotedPrintable(value);
    if ([types containsObject:@"BASE64"]) base64 = YES;
    if ([name isEqual:@"BEGIN"] && ![value caseInsensitiveCompare:@"VCARD"]) {
      c = [CNMutableContact new];
      lists = [NSMutableDictionary dictionary];
      grouped = [NSMutableDictionary dictionary];
      continue;
    }
    if (!c) continue;
    NSString *whole = fieldsOf(value, 0)[0];
    void (^add)(NSString *, id) = ^(NSString *list, id v) {
      if (!v) return;
      if (!lists[list]) lists[list] = [NSMutableArray array];
      if (group) grouped[group] = @[ list, @(lists[list].count) ];
      [lists[list] addObject:[CNLabeledValue labeledValueWithLabel:labelFrom(types) value:v]];
    };
    if ([name isEqual:@"END"]) {
      for (NSString *list in lists) [c setValue:lists[list] forKey:list];
      [all addObject:[c copy]];
      c = nil;
      if (all.count >= 20000) break;
    } else if ([name isEqual:@"N"]) {
      NSArray *f = [fieldsOf(value, ';') arrayByAddingObjectsFromArray:@[ @"", @"", @"", @"", @"" ]];
      c.familyName = f[0], c.givenName = f[1], c.middleName = f[2], c.namePrefix = f[3], c.nameSuffix = f[4];
    } else if ([name isEqual:@"FN"]) {
      if (!c.familyName.length && !c.givenName.length) c.givenName = [whole stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    } else if ([name isEqual:@"NICKNAME"]) c.nickname = whole;
    else if ([name isEqual:@"X-MAIDENNAME"]) c.previousFamilyName = whole;
    else if ([name isEqual:@"X-PHONETIC-FIRST-NAME"]) c.phoneticGivenName = whole;
    else if ([name isEqual:@"X-PHONETIC-MIDDLE-NAME"]) c.phoneticMiddleName = whole;
    else if ([name isEqual:@"X-PHONETIC-LAST-NAME"]) c.phoneticFamilyName = whole;
    else if ([name isEqual:@"ORG"]) {
      NSArray *f = fieldsOf(value, ';');
      c.organizationName = f[0];
      if (f.count > 1) c.departmentName = f[1];
      if (!c.familyName.length && c.givenName.length && [c.givenName isEqual:f[0]]) c.givenName = @"", c.contactType = CNContactTypeOrganization;
    } else if ([name isEqual:@"X-ABSHOWAS"] || [name isEqual:@"KIND"]) {
      if (![whole caseInsensitiveCompare:@"COMPANY"] || ![whole caseInsensitiveCompare:@"org"]) c.contactType = CNContactTypeOrganization;
    } else if ([name isEqual:@"TITLE"]) c.jobTitle = whole;
    else if ([name isEqual:@"NOTE"]) c.note = whole;
    else if ([name isEqual:@"BDAY"]) c.birthday = dayFrom(value);
    else if ([name isEqual:@"TEL"]) add(@"phoneNumbers", [CNPhoneNumber phoneNumberWithStringValue:[whole hasPrefix:@"tel:"] ? [whole substringFromIndex:4] : whole]);
    else if ([name isEqual:@"EMAIL"]) add(@"emailAddresses", whole);
    else if ([name isEqual:@"URL"]) add(@"urlAddresses", whole);
    else if ([name isEqual:@"X-ABDATE"] || [name isEqual:@"ANNIVERSARY"]) add(@"dates", dayFrom(value));
    else if ([name isEqual:@"X-ABRELATEDNAMES"]) add(@"contactRelations", [CNContactRelation contactRelationWithName:whole]);
    else if ([name isEqual:@"X-SOCIALPROFILE"])
      add(@"socialProfiles", [[CNSocialProfile alloc] initWithUrlString:whole.length ? whole : nil username:user userIdentifier:nil service:service.capitalizedString]);
    else if ([name isEqual:@"IMPP"]) add(@"instantMessageAddresses", [[CNInstantMessageAddress alloc] initWithUsername:whole service:service]);
    else if ([name isEqual:@"ADR"]) {
      NSArray *f = [fieldsOf(value, ';') arrayByAddingObjectsFromArray:@[ @"", @"", @"", @"", @"", @"", @"" ]];
      CNMutablePostalAddress *a = [CNMutablePostalAddress new];
      a.street = [f[1] length] ? [NSString stringWithFormat:@"%@\n%@", f[2], f[1]] : f[2];
      a.city = f[3], a.state = f[4], a.postalCode = f[5], a.country = f[6];
      add(@"postalAddresses", a);
    } else if ([name isEqual:@"PHOTO"] || [name isEqual:@"LOGO"]) {
      BOOL url = [value hasPrefix:@"data:"];
      NSRange comma = url ? [value rangeOfString:@","] : NSMakeRange(0, 0);
      if (url ? comma.length : base64)  // a data URL without a comma has no data
        c.imageData = [[NSData alloc] initWithBase64EncodedString:[value substringFromIndex:NSMaxRange(comma)] options:NSDataBase64DecodingIgnoreUnknownCharacters];
    } else if ([name isEqual:@"X-ABLABEL"] && group && grouped[group]) {
      NSMutableArray *list = lists[grouped[group][0]];
      NSUInteger at = [grouped[group][1] unsignedIntegerValue];
      list[at] = [CNLabeledValue labeledValueWithLabel:whole value:[(CNLabeledValue *)list[at] value]];
    }
  }
  if (!all.count && data.length) {
    if (error) *error = [NSError errorWithDomain:CNErrorDomain code:CNErrorCodeDataAccessError userInfo:@{NSLocalizedDescriptionKey : @"There is no vCard in the data."}];
    return nil;
  }
  return all;
}
@end
