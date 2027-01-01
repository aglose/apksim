// What the contacts, their store and the picker share.
#import <Contacts/Contacts.h>
#import "ApxSystem_Private.h"

@class CNContactProperty;
// What the picker and a contact's card show (ContactPicker.m). `wanted`: names of properties, nil for the usual ones.
NSString *ApxContactName(CNContact *contact, NSString *otherwise);
NSArray<CNContactProperty *> *ApxContactProperties(CNContact *contact, NSArray<NSString *> *wanted);
NSString *ApxContactText(id value);

extern NSString *const ApxContactContainer;
NSSet<NSString *> *ApxContactKeys(NSArray *descriptors);  // the names of the properties, and "identifier"
NSArray<CNContact *> *ApxContactsAll(void);  // whoever asks: the store looks at the permission, the picker needs none
NSDictionary<NSString *, NSDictionary *> *ApxContactGroups(void);  // by identifier, "members" are those of contacts; another object after each change
@interface CNGroup (Apx)
- (id)_apxAs:(Class)type;
+ (CNGroup *)_apxNamed:(NSString *)name identifier:(NSString *)identifier;
@end
// The state of the store, and the numbers of its last change, are of one moment: `with` runs with the store's lock held.
void ApxContactsLocked(void (NS_NOESCAPE ^with)(NSArray<CNContact *> *contacts, NSDictionary<NSString *, NSDictionary *> *groups));
// ContactHistory.m, both with that lock held. NO: it could not be saved.
void ApxContactHistoryLoad(void);
BOOL ApxContactHistoryAdd(NSArray<NSArray *> *changes, NSString *author);  // as CNSaveRequest has them
@interface CNContact (Apx)
- (id)_apxAs:(Class)type;
- (CNContact *)_apxWithKeys:(NSSet<NSString *> *)keys as:(Class)type;
- (CNContact *)_apxWhole;  // to be kept: what it was fetched without is empty
- (CNContact *)_apxChangedBy:(CNContact *)edited;
- (void)_apxSet:(id)value for:(NSString *)key;
@end
