#ifndef APX_NSUSERACTIVITY_H
#define APX_NSUSERACTIVITY_H
#include <Foundation/NSDate.h>
#include <Foundation/NSDictionary.h>
#include <Foundation/NSSet.h>
#include <Foundation/NSURL.h>
NS_ASSUME_NONNULL_BEGIN
@protocol NSUserActivityDelegate;
@interface NSUserActivity : NSObject
- (instancetype)initWithActivityType:(NSString *)activityType NS_DESIGNATED_INITIALIZER;
- (instancetype)init;
@property(readonly, copy) NSString *activityType;
@property(nullable, copy) NSString *title;
@property(nullable, copy) NSDictionary *userInfo;
- (void)addUserInfoEntriesFromDictionary:(NSDictionary *)otherDictionary;
@property(nullable, copy) NSSet<NSString *> *requiredUserInfoKeys;
@property BOOL needsSave;
@property(nullable, copy) NSURL *webpageURL;
@property(nullable, copy) NSURL *referrerURL;
@property(nullable, copy) NSDate *expirationDate;
@property(copy) NSSet<NSString *> *keywords;
@property(nullable, weak) id<NSUserActivityDelegate> delegate;
@property(nullable, copy) NSString *targetContentIdentifier;
@property(nullable, copy) NSString *persistentIdentifier;
- (void)becomeCurrent;
- (void)resignCurrent;
- (void)invalidate;
@property(getter=isEligibleForHandoff) BOOL eligibleForHandoff;
@property(getter=isEligibleForSearch) BOOL eligibleForSearch;
@property(getter=isEligibleForPublicIndexing) BOOL eligibleForPublicIndexing;
@property(getter=isEligibleForPrediction) BOOL eligibleForPrediction;
@end
FOUNDATION_EXPORT NSString *const NSUserActivityTypeBrowsingWeb;
@protocol NSUserActivityDelegate <NSObject>
@optional
- (void)userActivityWillSave:(NSUserActivity *)userActivity;
- (void)userActivityWasContinued:(NSUserActivity *)userActivity;
@end
NS_ASSUME_NONNULL_END
#endif
