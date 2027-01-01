#import <Foundation/Foundation.h>
#import "PBPerson.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, PBSearchScope) {
  PBSearchScopeAll,
  PBSearchScopeFavourites,
  PBSearchScopeCompany,
};

extern NSString *const PBAddressBookDidChangeNotification;

/// 500 generated people. What the user changes (edits, favourites, options) is in the user defaults.
@interface PBAddressBook : NSObject
@property(nonatomic, readonly) NSArray<PBPerson *> *people;
@property(nonatomic) BOOL sortsByFirstName;
@property(nonatomic) BOOL showsCompanies;

+ (void)registerDefaults;
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults;

- (BOOL)isFavourite:(PBPerson *)person;
- (void)setFavourite:(BOOL)favourite person:(PBPerson *)person;
- (void)updatePerson:(PBPerson *)person values:(NSDictionary<NSString *, NSString *> *)values;
- (NSArray<PBPerson *> *)peopleMatching:(NSString *)text scope:(PBSearchScope)scope;
@end

NS_ASSUME_NONNULL_END
