#ifndef APX_NSTIMEZONE_H
#define APX_NSTIMEZONE_H
#include <Foundation/NSDate.h>
@class NSArray<ObjectType>, NSDictionary<KeyType, ObjectType>, NSData, NSLocale;
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, NSTimeZoneNameStyle) {
  NSTimeZoneNameStyleStandard,
  NSTimeZoneNameStyleShortStandard,
  NSTimeZoneNameStyleDaylightSaving,
  NSTimeZoneNameStyleShortDaylightSaving,
  NSTimeZoneNameStyleGeneric,
  NSTimeZoneNameStyleShortGeneric
};
@interface NSTimeZone : NSObject <NSCopying, NSSecureCoding>
@property(readonly, copy) NSString *name;
@property(readonly, copy) NSData *data;
- (NSInteger)secondsFromGMTForDate:(NSDate *)aDate;
- (nullable NSString *)abbreviationForDate:(NSDate *)aDate;
- (BOOL)isDaylightSavingTimeForDate:(NSDate *)aDate;
- (NSTimeInterval)daylightSavingTimeOffsetForDate:(NSDate *)aDate;
- (nullable NSDate *)nextDaylightSavingTimeTransitionAfterDate:(NSDate *)aDate;
@property(class, readonly, copy) NSTimeZone *systemTimeZone;
+ (void)resetSystemTimeZone;
@property(class, copy) NSTimeZone *defaultTimeZone;
@property(class, readonly, copy) NSTimeZone *localTimeZone;
@property(class, readonly, copy) NSArray<NSString *> *knownTimeZoneNames;
@property(class, copy) NSDictionary<NSString *, NSString *> *abbreviationDictionary;
@property(readonly) NSInteger secondsFromGMT;
@property(nullable, readonly, copy) NSString *abbreviation;
@property(readonly, getter=isDaylightSavingTime) BOOL daylightSavingTime;
@property(readonly) NSTimeInterval daylightSavingTimeOffset;
@property(nullable, readonly, copy) NSDate *nextDaylightSavingTimeTransition;
- (BOOL)isEqualToTimeZone:(NSTimeZone *)aTimeZone;
- (nullable NSString *)localizedName:(NSTimeZoneNameStyle)style locale:(nullable NSLocale *)locale;
+ (nullable instancetype)timeZoneWithName:(NSString *)tzName;
+ (instancetype)timeZoneForSecondsFromGMT:(NSInteger)seconds;
+ (nullable instancetype)timeZoneWithAbbreviation:(NSString *)abbreviation;
- (nullable instancetype)initWithName:(NSString *)tzName;
- (nullable instancetype)initWithName:(NSString *)tzName data:(nullable NSData *)aData;
+ (nullable instancetype)timeZoneWithName:(NSString *)tzName data:(nullable NSData *)aData;
@property(class, readonly, copy) NSString *timeZoneDataVersion;
@end
FOUNDATION_EXPORT NSNotificationName const NSSystemTimeZoneDidChangeNotification;
NS_ASSUME_NONNULL_END
#endif
