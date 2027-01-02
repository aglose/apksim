#import "Check.h"
#import <Contacts/Contacts.h>
#import <CoreData/CoreData.h>
void people(void) {
  CNMutablePostalAddress *a = [CNMutablePostalAddress new];
  a.street = @"1 High Street", a.city = @"Oxford", a.postalCode = @"OX1 4AA", a.country = @"United Kingdom", a.ISOCountryCode = @"gb";
  NSString *text = [CNPostalAddressFormatter stringFromPostalAddress:a style:CNPostalAddressFormatterStyleMailingAddress];
  CHECK([text hasPrefix:@"1 High Street\n"] && [text containsString:@"OX1 4AA"]);
  a.ISOCountryCode = @"us", a.city = @"Springfield", a.state = @"IL", a.postalCode = @"62701", a.country = @"United States";
  SAME([CNPostalAddressFormatter stringFromPostalAddress:a style:CNPostalAddressFormatterStyleMailingAddress], @"1 High Street\nSpringfield IL 62701\nUnited States");

  CNMutableContact *c = [CNMutableContact new];
  c.givenName = @"Ada", c.familyName = @"Example; Jr", c.note = @"";
  c.phoneNumbers = @[[CNLabeledValue labeledValueWithLabel:CNLabelHome value:[CNPhoneNumber phoneNumberWithStringValue:@"+1 555 0100"]]];
  c.postalAddresses = @[[CNLabeledValue labeledValueWithLabel:CNLabelWork value:a]];
  NSError *e;
  NSData *card = [CNContactVCardSerialization dataWithContacts:@[c] error:&e];
  CHECK([[[NSString alloc] initWithData:card encoding:4] containsString:@"BEGIN:VCARD\r\n"]);
  CNContact *back = [CNContactVCardSerialization contactsWithData:card error:&e].firstObject;
  SAME(back.givenName, @"Ada");
  SAME(back.familyName, @"Example; Jr");
  SAME(back.phoneNumbers.firstObject.value.stringValue, @"+1 555 0100");
  SAME(back.phoneNumbers.firstObject.label, CNLabelHome);
  SAME(back.postalAddresses.firstObject.value.city, @"Springfield");
  CHECK([CNContactVCardSerialization contactsWithData:[@"BEGIN:VCARD\nN:x" dataUsingEncoding:4] error:&e].count <= 1);

  // Names without an address, and what would end a parameter or a line.
  c.socialProfiles = @[[CNLabeledValue labeledValueWithLabel:nil value:[[CNSocialProfile alloc] initWithUrlString:nil username:@"ada" userIdentifier:nil service:CNSocialProfileServiceTwitter]],
                       [CNLabeledValue labeledValueWithLabel:nil value:[[CNSocialProfile alloc] initWithUrlString:@"https://s.test/a" username:@"a:b;c\r\nNOTE:\"x\"" userIdentifier:nil service:@"My:net"]]];
  c.instantMessageAddresses = @[[CNLabeledValue labeledValueWithLabel:nil value:[[CNInstantMessageAddress alloc] initWithUsername:@"ada" service:@"a;b:c\nd"]]];
  back = [CNContactVCardSerialization contactsWithData:[CNContactVCardSerialization dataWithContacts:@[c] error:&e] error:&e].firstObject;
  CHECK(back.socialProfiles.count == 2 && back.instantMessageAddresses.count == 1);
  SAME(back.socialProfiles.firstObject.value.username, @"ada");
  SAME(back.socialProfiles.firstObject.value.service, CNSocialProfileServiceTwitter);
  SAME(back.socialProfiles.lastObject.value.username, @"a:b;cNOTE:x");
  SAME(back.socialProfiles.lastObject.value.urlString, @"https://s.test/a");
  SAME(back.instantMessageAddresses.firstObject.value.service, @"a;b:cd");
  SAME(back.instantMessageAddresses.firstObject.value.username, @"ada");
  SAME(back.note, @"");
  c.socialProfiles = @[], c.instantMessageAddresses = @[];
  // A picture without its data; a text over many lines.
  CNContact *(^from)(NSString *) = ^(NSString *lines) {
    return [CNContactVCardSerialization contactsWithData:[[NSString stringWithFormat:@"BEGIN:VCARD\nFN:Bo\n%@\nEND:VCARD\n", lines] dataUsingEncoding:4] error:NULL].firstObject;
  };
  back = from(@"PHOTO;ENCODING=b:data:abc");
  CHECK(back && !back.imageData.length);
  SAME(from(@"PHOTO:data:image/png;base64,QUJD").imageData, [@"ABC" dataUsingEncoding:4]);
  SAME(from(@"NOTE;encoding=quoted-printable:a=3D=\nb=\nc\nTITLE:d=").note, @"a=bc");
  SAME(from(@"NOTE:QUOTED-PRINTABLE=\nTITLE:d").jobTitle, @"d");
  NSDate *began = NSDate.date;
  NSString *folded = [@"" stringByPaddingToLength:120000 withString:@"abc=\n" startingAtIndex:0];
  CHECK(from([NSString stringWithFormat:@"NOTE;ENCODING=QUOTED-PRINTABLE:%@.", folded]).note.length == 72001);
  double took = -began.timeIntervalSinceNow;
  check(took < 4, __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"24000 lines took %.2f s", took]);

  // What an app hears of the address book since the token that it kept.
  CNContactStore *book = [CNContactStore new];
  __block int granted = -1;
  [book requestAccessForEntityType:CNEntityTypeContacts completionHandler:^(BOOL ok, NSError *x) { granted = ok; }];
  NEED(waits(^{ return (BOOL)(granted >= 0); }) && granted == 1);
  NSString * (^news)(NSData *, NSArray *) = ^(NSData *token, NSArray *without) {
    CNChangeHistoryFetchRequest *r = [CNChangeHistoryFetchRequest new];
    r.startingToken = token, r.includeGroupChanges = YES, r.excludedTransactionAuthors = without, r.additionalContactKeyDescriptors = @[CNContactGivenNameKey];
    NSMutableArray *all = [NSMutableArray array];
    for (CNChangeHistoryEvent *x in [book enumeratorForChangeHistoryFetchRequest:r error:NULL].value)
      [all addObject:[[NSStringFromClass(x.class) stringByReplacingOccurrencesOfString:@"CNChangeHistory" withString:@""] stringByReplacingOccurrencesOfString:@"Event" withString:@""]];
    return [all componentsJoinedByString:@" "];
  };
  NSData *token = book.currentHistoryToken;
  CNMutableGroup *friends = [CNMutableGroup new], *near = [CNMutableGroup new];
  friends.name = @"Friends", near.name = @"Near";
  CNSaveRequest *save = [CNSaveRequest new];
  [save addContact:c toContainerWithIdentifier:nil], [save addGroup:friends toContainerWithIdentifier:nil], [save addGroup:near toContainerWithIdentifier:nil];
  [save addMember:c toGroup:friends], [save addSubgroup:near toGroup:friends];
  save.transactionAuthor = @"me";
  CHECK([book executeSaveRequest:save error:&e]);
  SAME(news(token, nil), @"AddContact AddGroup AddGroup AddMemberToGroup AddSubgroupToGroup");
  SAME(news(token, @[@"me"]), @"");
  SAME(news(nil, nil), @"DropEverything AddContact AddGroup AddGroup AddMemberToGroup AddSubgroupToGroup");
  token = book.currentHistoryToken;
  SAME(news(token, nil), @"");
  CNMutableContact *known = [[book unifiedContactWithIdentifier:c.identifier keysToFetch:@[CNContactGivenNameKey] error:&e] mutableCopy];
  known.givenName = @"Bea";
  save = [CNSaveRequest new];
  [save updateContact:known], [save removeMember:known fromGroup:friends], [save deleteGroup:near];
  CHECK([book executeSaveRequest:save error:&e]);
  SAME(news(token, nil), @"UpdateContact RemoveMemberFromGroup DeleteGroup");
}

static NSAttributeDescription *attribute(NSString *name, NSAttributeType type) {
  NSAttributeDescription *a = [NSAttributeDescription new];
  a.name = name, a.attributeType = type, a.optional = YES;
  return a;
}
void stores(void) {
  NSEntityDescription *n = [NSEntityDescription new];
  n.name = @"Note", n.managedObjectClassName = @"NSManagedObject";
  NSDerivedAttributeDescription *plain = [NSDerivedAttributeDescription new];
  plain.name = @"plain", plain.attributeType = NSStringAttributeType, plain.optional = YES, plain.derivationExpression = [NSExpression expressionWithFormat:@"canonical:(title)"];
  n.properties = @[attribute(@"title", NSStringAttributeType), attribute(@"size", NSInteger64AttributeType), plain];
  n.indexes = @[[[NSFetchIndexDescription alloc] initWithName:@"bySize" elements:@[[[NSFetchIndexElementDescription alloc] initWithProperty:n.propertiesByName[@"size"] collationType:NSFetchIndexElementTypeBinary]]]];
  NSManagedObjectModel *m = [NSManagedObjectModel new];
  m.entities = @[n];
  CHECK(m.versionChecksum.length > 8);
  NSPersistentContainer *box = [[NSPersistentCloudKitContainer alloc] initWithName:@"Notes" managedObjectModel:m];
  box.persistentStoreDescriptions = @[[NSPersistentStoreDescription persistentStoreDescriptionWithURL:[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"notes.sqlite"]]]];
  __block NSError *error;
  __block BOOL loaded = NO;
  [box loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *d, NSError *e) { error = e, loaded = YES; }];
  CHECK(loaded && !error);
  NSManagedObjectContext *c = box.viewContext;
  for (int i = 0; i < 3; i++) {
    NSManagedObject *o = [NSEntityDescription insertNewObjectForEntityForName:@"Note" inManagedObjectContext:c];
    [o setValue:@[@"Éclair", @"Bun", @"Pie"][(NSUInteger)i] forKey:@"title"];
    [o setValue:@(i) forKey:@"size"];
  }
  NSError *e;
  CHECK([c save:&e]);
  NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"Note"];
  r.predicate = [NSPredicate predicateWithFormat:@"plain == 'eclair'"];
  __block NSArray *found;
  NSAsynchronousFetchRequest *later = [[NSAsynchronousFetchRequest alloc] initWithFetchRequest:r completionBlock:^(NSAsynchronousFetchResult *x) { found = x.finalResult; }];
  CHECK([c executeRequest:later error:&e] != nil);
  NEED(waits(^{ return (BOOL)(found != nil); }));
  CHECK(found.count == 1);
  SAME([found.firstObject valueForKey:@"title"], @"Éclair");
}
