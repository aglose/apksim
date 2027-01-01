#import "PBPerson.h"

NSString *const PBPersonFirstNameKey = @"firstName";
NSString *const PBPersonLastNameKey = @"lastName";
NSString *const PBPersonCompanyKey = @"company";
NSString *const PBPersonPhoneKey = @"phone";
NSString *const PBPersonEmailKey = @"email";

@implementation PBPerson

+ (NSArray<NSString *> *)editableKeys {
  return @[ PBPersonFirstNameKey, PBPersonLastNameKey, PBPersonCompanyKey, PBPersonPhoneKey, PBPersonEmailKey ];
}

- (instancetype)initWithIdentifier:(NSInteger)identifier {
  self = [super init];
  if (self) {
    _identifier = identifier;
  }
  return self;
}

- (NSPersonNameComponents *)nameComponents {
  NSPersonNameComponents *components = [[NSPersonNameComponents alloc] init];
  components.givenName = self.firstName;
  components.familyName = self.lastName;
  return components;
}

- (NSString *)displayName {
  NSString *name = [NSPersonNameComponentsFormatter localizedStringFromPersonNameComponents:[self nameComponents]
                                                                                      style:NSPersonNameComponentsFormatterStyleDefault
                                                                                    options:0];
  return name.length > 0 ? name : (self.company ?: @"No Name");
}

- (NSString *)initials {
  NSString *initials = [NSPersonNameComponentsFormatter localizedStringFromPersonNameComponents:[self nameComponents]
                                                                                          style:NSPersonNameComponentsFormatterStyleAbbreviated
                                                                                        options:0];
  if (initials.length > 0) return initials;
  return self.company.length > 0 ? [self.company substringToIndex:1] : @"?";
}

- (NSString *)joinParts:(NSArray<NSString *> *)parts {
  NSPredicate *filled = [NSPredicate predicateWithBlock:^BOOL(NSString *part, NSDictionary *bindings) {
    return part.length > 0;
  }];
  NSString *joined = [[parts filteredArrayUsingPredicate:filled] componentsJoinedByString:@" "];
  return joined.length > 0 ? joined : self.displayName;
}

- (NSString *)lastNameFirst {
  return [self joinParts:@[ self.lastName ?: @"", self.firstName ?: @"" ]];
}

- (NSString *)firstNameFirst {
  return [self joinParts:@[ self.firstName ?: @"", self.lastName ?: @"" ]];
}

- (NSString *)debugDescription {
  return [NSString stringWithFormat:@"<%@ %ld %@>", [self class], (long)self.identifier, self.displayName];
}

@end
