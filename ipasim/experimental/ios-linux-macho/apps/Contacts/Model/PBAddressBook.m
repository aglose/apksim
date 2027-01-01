#import "PBAddressBook.h"

NSString *const PBAddressBookDidChangeNotification = @"PBAddressBookDidChangeNotification";

static NSString *const kSortsByFirstName = @"sortsByFirstName";
static NSString *const kShowsCompanies = @"showsCompanies";
static NSString *const kFavourites = @"favourites";
static NSString *const kEdits = @"edits";

static const NSInteger kPeopleCount = 500;

/// The same people on every launch, and on every device: a small generator of its own, not arc4random.
static uint32_t PBNextRandom(uint32_t *seed) {
  *seed = (*seed * 1103515245u + 12345u) & 0x7fffffffu;
  return *seed >> 16;
}

@interface PBAddressBook ()
@property(nonatomic, strong) NSUserDefaults *defaults;
@property(nonatomic, strong) NSMutableOrderedSet<NSNumber *> *favourites;
@end

@implementation PBAddressBook

+ (void)registerDefaults {
  [[NSUserDefaults standardUserDefaults] registerDefaults:@{
    kSortsByFirstName : @NO,
    kShowsCompanies : @YES,
    kFavourites : @[ @3 ],
  }];
}

- (instancetype)initWithDefaults:(NSUserDefaults *)defaults {
  self = [super init];
  if (self) {
    _defaults = defaults;
    _favourites = [NSMutableOrderedSet orderedSetWithArray:[defaults arrayForKey:kFavourites] ?: @[]];
    _people = [[self class] generatePeople];
    NSDictionary<NSString *, NSDictionary *> *edits = [defaults dictionaryForKey:kEdits];
    [edits enumerateKeysAndObjectsUsingBlock:^(NSString *identifier, NSDictionary *values, BOOL *stop) {
      NSInteger index = [identifier integerValue];
      if (index >= 0 && index < (NSInteger)self->_people.count) [self->_people[index] setValuesForKeysWithDictionary:values];
    }];
  }
  return self;
}

+ (NSArray<PBPerson *> *)generatePeople {
  NSArray *firstNames = [@"Ana Ben Chloé Dmitri Emma Farid Grace Hiro Inés Jonas Kira Liam Maya Noah Olga Pablo Quinn Rosa Sam Tara "
                         @"Uma Victor Wanda Xavier Yara Zoe" componentsSeparatedByString:@" "];
  NSArray *lastNames = [@"Åberg|Adams|Bianchi|Brown|Carter|Chen|de la Cruz|Dubois|Émond|Evans|Fischer|Garcia|Haddad|Hughes|Ivanov|Jensen|"
                        @"Kowalski|Kumar|Lopez|Martin|Moreau|Nakamura|Novak|Okafor|Özdemir|Patel|Quist|Rossi|Sato|Šimić|Smith|Tanaka|"
                        @"Underwood|van Dijk|Weber|Wilson|Young|Zhang" componentsSeparatedByString:@"|"];
  NSArray *companies = @[
    @"Northwind", @"Blue Fern Studio", @"Harbor & Sons", @"Quiet Machines",
    @"The International Institute for Long and Winding Department Names, Division of Unreasonably Detailed Signage",
  ];
  NSMutableArray<PBPerson *> *people = [NSMutableArray arrayWithCapacity:kPeopleCount];
  for (NSInteger index = 0; index < kPeopleCount - 1; index++) {
    uint32_t seed = (uint32_t)index * 7919u + 17u;
    PBPerson *person = [[PBPerson alloc] initWithIdentifier:index];
    person.firstName = firstNames[PBNextRandom(&seed) % firstNames.count];
    person.lastName = lastNames[PBNextRandom(&seed) % lastNames.count];
    person.company = companies[PBNextRandom(&seed) % companies.count];
    person.phone = [NSString stringWithFormat:@"(555) 01%ld-%04ld", (long)(index % 10), (long)(index * 13 % 10000)];
    NSString *address = [NSString stringWithFormat:@"%@.%@@example.com", person.firstName, person.lastName];
    address = [[address stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil] lowercaseString];
    person.email = [address stringByReplacingOccurrencesOfString:@" " withString:@""];
    if (index % 7 == 3) {
      person.note = @"Met at the conference in spring. Prefers a call in the morning, before ten, and never on a Friday. "
                    @"Ask about the boat.";
    }
    [people addObject:person];
  }
  PBPerson *garage = [[PBPerson alloc] initWithIdentifier:kPeopleCount - 1];
  garage.company = @"3rd Street Garage";
  garage.phone = @"(555) 019-9999";
  [people addObject:garage];
  return people;
}

- (void)postChange {
  [[NSNotificationCenter defaultCenter] postNotificationName:PBAddressBookDidChangeNotification object:self];
}

#pragma mark - Options

- (BOOL)sortsByFirstName {
  return [self.defaults boolForKey:kSortsByFirstName];
}

- (void)setSortsByFirstName:(BOOL)sortsByFirstName {
  [self.defaults setBool:sortsByFirstName forKey:kSortsByFirstName];
  [self postChange];
}

- (BOOL)showsCompanies {
  return [self.defaults boolForKey:kShowsCompanies];
}

- (void)setShowsCompanies:(BOOL)showsCompanies {
  [self.defaults setBool:showsCompanies forKey:kShowsCompanies];
  [self postChange];
}

- (BOOL)isFavourite:(PBPerson *)person {
  return [self.favourites containsObject:@(person.identifier)];
}

- (void)setFavourite:(BOOL)favourite person:(PBPerson *)person {
  if (favourite) {
    [self.favourites addObject:@(person.identifier)];
  } else {
    [self.favourites removeObject:@(person.identifier)];
  }
  [self.defaults setObject:self.favourites.array forKey:kFavourites];
  [self postChange];
}

#pragma mark - People

- (void)updatePerson:(PBPerson *)person values:(NSDictionary<NSString *, NSString *> *)values {
  NSMutableDictionary *changes = [NSMutableDictionary dictionary];
  for (NSString *key in [PBPerson editableKeys]) {
    NSString *value = values[key];
    if (value && ![value isEqualToString:[person valueForKey:key] ?: @""]) changes[key] = value;
  }
  if (changes.count == 0) return;
  [person setValuesForKeysWithDictionary:changes];

  NSString *identifier = [@(person.identifier) stringValue];
  NSMutableDictionary *edits = [[self.defaults dictionaryForKey:kEdits] mutableCopy] ?: [NSMutableDictionary dictionary];
  NSMutableDictionary *earlier = [edits[identifier] mutableCopy] ?: [NSMutableDictionary dictionary];
  [earlier addEntriesFromDictionary:changes];
  edits[identifier] = earlier;
  [self.defaults setObject:edits forKey:kEdits];
  [self postChange];
}

- (NSPredicate *)predicateForWord:(NSString *)word scope:(PBSearchScope)scope {
  NSArray<NSString *> *keys = scope == PBSearchScopeCompany
      ? @[ PBPersonCompanyKey ]
      : @[ PBPersonFirstNameKey, PBPersonLastNameKey, PBPersonCompanyKey, PBPersonPhoneKey ];
  NSMutableArray<NSPredicate *> *any = [NSMutableArray array];
  for (NSString *key in keys) {
    [any addObject:[NSComparisonPredicate predicateWithLeftExpression:[NSExpression expressionForKeyPath:key]
                                                      rightExpression:[NSExpression expressionForConstantValue:word]
                                                             modifier:NSDirectPredicateModifier
                                                                 type:NSContainsPredicateOperatorType
                                                              options:NSCaseInsensitivePredicateOption | NSDiacriticInsensitivePredicateOption]];
  }
  return [NSCompoundPredicate orPredicateWithSubpredicates:any];
}

- (NSArray<PBPerson *> *)peopleMatching:(NSString *)text scope:(PBSearchScope)scope {
  NSMutableArray<NSPredicate *> *all = [NSMutableArray array];
  if (scope == PBSearchScopeFavourites) {
    [all addObject:[NSPredicate predicateWithBlock:^BOOL(PBPerson *person, NSDictionary *bindings) {
      return [self isFavourite:person];
    }]];
  }
  NSArray *words = [text componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
  for (NSString *word in words) {
    if (word.length > 0) [all addObject:[self predicateForWord:word scope:scope]];
  }
  if (all.count == 0) return self.people;
  return [self.people filteredArrayUsingPredicate:[NSCompoundPredicate andPredicateWithSubpredicates:all]];
}

@end
