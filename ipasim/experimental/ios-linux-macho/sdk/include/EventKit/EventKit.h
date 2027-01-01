#ifndef APX_EVENTKIT_H
#define APX_EVENTKIT_H
#import <CoreLocation/CoreLocation.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIColor.h>
// The permission is asked for as on a phone. The calendars are the app's own: a first one for events, one for reminders,
// and what the app saves. No alarm goes off, and nobody can be invited.
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSString *const EKErrorDomain;
typedef NS_ENUM(NSInteger, EKErrorCode) {
  EKErrorEventNotMutable,
  EKErrorNoCalendar,
  EKErrorNoStartDate,
  EKErrorNoEndDate,
  EKErrorDatesInverted,
  EKErrorInternalFailure,
  EKErrorCalendarReadOnly,
  EKErrorDurationGreaterThanRecurrence,
  EKErrorAlarmGreaterThanRecurrence,
  EKErrorStartDateTooFarInFuture,
  EKErrorStartDateCollidesWithOtherOccurrence,
  EKErrorObjectBelongsToDifferentStore,
  EKErrorInvitesCannotBeMoved,
  EKErrorInvalidSpan,
  EKErrorCalendarHasNoSource,
  EKErrorCalendarSourceCannotBeModified,
  EKErrorCalendarIsImmutable,
  EKErrorSourceDoesNotAllowCalendarAddDelete,
  EKErrorRecurringReminderRequiresDueDate,
  EKErrorStructuredLocationsNotSupported,
  EKErrorReminderLocationsNotSupported,
  EKErrorAlarmProximityNotSupported,
  EKErrorCalendarDoesNotAllowEvents,
  EKErrorCalendarDoesNotAllowReminders,
  EKErrorSourceDoesNotAllowReminders,
  EKErrorSourceDoesNotAllowEvents,
  EKErrorPriorityIsInvalid,
  EKErrorInvalidEntityType,
  EKErrorProcedureAlarmsNotMutable,
  EKErrorEventStoreNotAuthorized,
  EKErrorOSNotSupported,
};
typedef NS_ENUM(NSInteger, EKSourceType) {
  EKSourceTypeLocal, EKSourceTypeExchange, EKSourceTypeCalDAV, EKSourceTypeMobileMe, EKSourceTypeSubscribed,
  EKSourceTypeBirthdays,
};
typedef NS_ENUM(NSInteger, EKCalendarType) {
  EKCalendarTypeLocal, EKCalendarTypeCalDAV, EKCalendarTypeExchange, EKCalendarTypeSubscription, EKCalendarTypeBirthday,
};
typedef NS_ENUM(NSInteger, EKEventStatus) {
  EKEventStatusNone, EKEventStatusConfirmed, EKEventStatusTentative, EKEventStatusCanceled,
};
typedef NS_ENUM(NSInteger, EKEventAvailability) {
  EKEventAvailabilityNotSupported = -1, EKEventAvailabilityBusy, EKEventAvailabilityFree, EKEventAvailabilityTentative,
  EKEventAvailabilityUnavailable,
};
typedef NS_ENUM(NSInteger, EKAuthorizationStatus) {
  EKAuthorizationStatusNotDetermined = 0,
  EKAuthorizationStatusRestricted,
  EKAuthorizationStatusDenied,
  EKAuthorizationStatusFullAccess,
  EKAuthorizationStatusWriteOnly,
  EKAuthorizationStatusAuthorized = EKAuthorizationStatusFullAccess,
};
typedef NS_ENUM(NSUInteger, EKEntityType) { EKEntityTypeEvent, EKEntityTypeReminder };
typedef NS_OPTIONS(NSUInteger, EKEntityMask) {
  EKEntityMaskEvent = 1 << EKEntityTypeEvent,
  EKEntityMaskReminder = 1 << EKEntityTypeReminder,
};
typedef NS_ENUM(NSInteger, EKSpan) { EKSpanThisEvent, EKSpanFutureEvents };
typedef NS_ENUM(NSInteger, EKAlarmProximity) { EKAlarmProximityNone, EKAlarmProximityEnter, EKAlarmProximityLeave };
typedef NS_ENUM(NSInteger, EKParticipantRole) {
  EKParticipantRoleUnknown, EKParticipantRoleRequired, EKParticipantRoleOptional, EKParticipantRoleChair, EKParticipantRoleNonParticipant,
};
typedef NS_ENUM(NSInteger, EKParticipantType) {
  EKParticipantTypeUnknown, EKParticipantTypePerson, EKParticipantTypeRoom, EKParticipantTypeResource, EKParticipantTypeGroup,
};
typedef NS_ENUM(NSInteger, EKParticipantStatus) {
  EKParticipantStatusUnknown, EKParticipantStatusPending, EKParticipantStatusAccepted, EKParticipantStatusDeclined, EKParticipantStatusTentative,
  EKParticipantStatusDelegated, EKParticipantStatusCompleted, EKParticipantStatusInProcess,
};
@class EKEventStore, MKMapItem;
@interface EKObject : NSObject
@property (nonatomic, readonly) BOOL hasChanges;
#ifdef __cplusplus
- (BOOL)isNew;  // `new` cannot be a name in C++
#else
@property (nonatomic, readonly, getter=isNew) BOOL new;
#endif
- (void)reset;
- (void)rollback;
- (BOOL)refresh;
@end
@class EKCalendar;
@interface EKSource : EKObject
@property (nonatomic, readonly) EKSourceType sourceType;
- (NSSet<EKCalendar *> *)calendarsForEntityType:(EKEntityType)entityType;
@property (nonatomic, readonly) NSString *sourceIdentifier;
@property (nonatomic, readonly) NSString *title;
@end
@interface EKCalendar : EKObject
+ (EKCalendar *)calendarForEntityType:(EKEntityType)entityType eventStore:(EKEventStore *)eventStore;
@property (nonatomic, nullable) EKSource *source;
@property (nonatomic, readonly) NSString *calendarIdentifier;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, readonly) BOOL allowsContentModifications;
@property (nonatomic, readonly, getter=isSubscribed) BOOL subscribed;
@property (nonatomic, readonly, getter=isImmutable) BOOL immutable;
@property (nonatomic, nullable) CGColorRef CGColor;
@property (nonatomic, copy, nullable) UIColor *color;
@property (nonatomic, readonly) EKCalendarType type;
@property (nonatomic, readonly) EKEntityMask allowedEntityTypes;
@end
@interface EKStructuredLocation : EKObject <NSCopying>
+ (instancetype)locationWithTitle:(NSString *)title;
+ (instancetype)locationWithMapItem:(MKMapItem *)mapItem;
@property (nonatomic, strong, nullable) NSString *title;
@property (nonatomic, strong, nullable) CLLocation *geoLocation;
@property (nonatomic) double radius;
@end
// Nobody can be invited, so an app sees none of these.
@interface EKParticipant : EKObject <NSCopying>
@property (nonatomic, readonly) NSURL *URL;
@property (nonatomic, readonly, nullable) NSString *name;
@property (nonatomic, readonly) EKParticipantStatus participantStatus;
@property (nonatomic, readonly) EKParticipantRole participantRole;
@property (nonatomic, readonly) EKParticipantType participantType;
@property (nonatomic, readonly, getter=isCurrentUser) BOOL currentUser;
@property (nonatomic, readonly) NSPredicate *contactPredicate;
@end
@interface EKAlarm : EKObject <NSCopying>
+ (EKAlarm *)alarmWithAbsoluteDate:(NSDate *)date;
+ (EKAlarm *)alarmWithRelativeOffset:(NSTimeInterval)offset;
@property (nonatomic) NSTimeInterval relativeOffset;
@property (nonatomic, copy, nullable) NSDate *absoluteDate;
@property (nonatomic, copy, nullable) EKStructuredLocation *structuredLocation;
@property (nonatomic) EKAlarmProximity proximity;
@end
typedef NS_ENUM(NSInteger, EKRecurrenceFrequency) { EKRecurrenceFrequencyDaily, EKRecurrenceFrequencyWeekly, EKRecurrenceFrequencyMonthly, EKRecurrenceFrequencyYearly };
typedef NS_ENUM(NSInteger, EKWeekday) {
  EKWeekdaySunday = 1, EKWeekdayMonday, EKWeekdayTuesday, EKWeekdayWednesday, EKWeekdayThursday, EKWeekdayFriday, EKWeekdaySaturday,
  EKSunday = EKWeekdaySunday, EKMonday, EKTuesday, EKWednesday, EKThursday, EKFriday, EKSaturday,
};
@interface EKRecurrenceEnd : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)recurrenceEndWithEndDate:(NSDate *)endDate;
+ (instancetype)recurrenceEndWithOccurrenceCount:(NSUInteger)occurrenceCount;
@property (nonatomic, readonly, nullable) NSDate *endDate;
@property (nonatomic, readonly) NSUInteger occurrenceCount;
@end
@interface EKRecurrenceDayOfWeek : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)dayOfWeek:(EKWeekday)dayOfTheWeek;
+ (instancetype)dayOfWeek:(EKWeekday)dayOfTheWeek weekNumber:(NSInteger)weekNumber;
- (instancetype)initWithDayOfTheWeek:(EKWeekday)dayOfTheWeek weekNumber:(NSInteger)weekNumber;
@property (nonatomic, readonly) EKWeekday dayOfTheWeek;
@property (nonatomic, readonly) NSInteger weekNumber;
@end
@interface EKRecurrenceRule : EKObject
- (nullable instancetype)initRecurrenceWithFrequency:(EKRecurrenceFrequency)type interval:(NSInteger)interval end:(nullable EKRecurrenceEnd *)end;
- (nullable instancetype)initRecurrenceWithFrequency:(EKRecurrenceFrequency)type
                                            interval:(NSInteger)interval
                                       daysOfTheWeek:(nullable NSArray<EKRecurrenceDayOfWeek *> *)days
                                      daysOfTheMonth:(nullable NSArray<NSNumber *> *)monthDays
                                     monthsOfTheYear:(nullable NSArray<NSNumber *> *)months
                                      weeksOfTheYear:(nullable NSArray<NSNumber *> *)weeksOfTheYear
                                       daysOfTheYear:(nullable NSArray<NSNumber *> *)daysOfTheYear
                                        setPositions:(nullable NSArray<NSNumber *> *)setPositions
                                                 end:(nullable EKRecurrenceEnd *)end;
@property (nonatomic, readonly) NSString *calendarIdentifier;
@property (nonatomic, readonly, nullable) EKRecurrenceEnd *recurrenceEnd;
@property (nonatomic, readonly) EKRecurrenceFrequency frequency;
@property (nonatomic, readonly) NSInteger interval, firstDayOfTheWeek;
@property (nonatomic, readonly, nullable) NSArray<EKRecurrenceDayOfWeek *> *daysOfTheWeek;
@property (nonatomic, readonly, nullable) NSArray<NSNumber *> *daysOfTheMonth, *daysOfTheYear, *weeksOfTheYear, *monthsOfTheYear, *setPositions;
@end
@interface EKCalendarItem : EKObject
@property (nonatomic, nullable) EKCalendar *calendar;
@property (nonatomic, readonly) NSString *calendarItemIdentifier;
@property (nonatomic, copy, null_unspecified) NSString *title;
@property (nonatomic, copy, nullable) NSString *location;
@property (nonatomic, copy, nullable) NSString *notes;
@property (nonatomic, copy, nullable) NSURL *URL;
@property (nonatomic, copy, nullable) NSTimeZone *timeZone;
@property (nonatomic, copy, nullable) NSArray<EKAlarm *> *alarms;
- (void)addAlarm:(EKAlarm *)alarm;
- (void)removeAlarm:(EKAlarm *)alarm;
@property (nonatomic, copy, nullable) NSArray<EKRecurrenceRule *> *recurrenceRules;  // one of them
- (void)addRecurrenceRule:(EKRecurrenceRule *)rule;
- (void)removeRecurrenceRule:(EKRecurrenceRule *)rule;
@property (nonatomic, readonly) BOOL hasRecurrenceRules, hasAlarms, hasNotes;
@property (nonatomic, readonly, null_unspecified) NSString *calendarItemExternalIdentifier;
@property (nonatomic, readonly, nullable) NSDate *creationDate, *lastModifiedDate;
@end
@interface EKEvent : EKCalendarItem
+ (EKEvent *)eventWithEventStore:(EKEventStore *)eventStore;
@property (nonatomic, readonly, null_unspecified) NSString *eventIdentifier;
@property (nonatomic, getter=isAllDay) BOOL allDay;
@property (nonatomic, copy, null_unspecified) NSDate *startDate;
@property (nonatomic, readonly, null_unspecified) NSDate *occurrenceDate;
@property (nonatomic, copy, null_unspecified) NSDate *endDate;
@property (nonatomic) EKEventAvailability availability;
@property (nonatomic, readonly) EKEventStatus status;
@property (nonatomic, readonly) BOOL isDetached;
- (NSComparisonResult)compareStartDateWithEvent:(EKEvent *)other;
@property (nonatomic, copy, nullable) EKStructuredLocation *structuredLocation;
@end
@interface EKCalendarItem (People)
@property (nonatomic, readonly) BOOL hasAttendees;
@property (nonatomic, readonly, nullable) NSArray<__kindof EKParticipant *> *attendees;
@end
@interface EKEvent (People)
@property (nonatomic, readonly, nullable) EKParticipant *organizer;
@property (nonatomic, readonly, nullable) NSString *birthdayContactIdentifier;
@property (nonatomic, readonly) NSInteger birthdayPersonID;
@end
@interface EKReminder : EKCalendarItem
+ (EKReminder *)reminderWithEventStore:(EKEventStore *)eventStore;
@property (nonatomic, copy, nullable) NSDateComponents *startDateComponents, *dueDateComponents;
@property (nonatomic, getter=isCompleted) BOOL completed;
@property (nonatomic, copy, nullable) NSDate *completionDate;
@property (nonatomic) NSUInteger priority;
@end
typedef void (^EKEventStoreRequestAccessCompletionHandler)(BOOL granted, NSError *_Nullable error);
FOUNDATION_EXPORT NSString *const EKEventStoreChangedNotification;
@interface EKEventStore : NSObject
+ (EKAuthorizationStatus)authorizationStatusForEntityType:(EKEntityType)entityType;
- (void)requestAccessToEntityType:(EKEntityType)entityType
                       completion:(EKEventStoreRequestAccessCompletionHandler)completion;
- (void)requestFullAccessToEventsWithCompletion:(EKEventStoreRequestAccessCompletionHandler)completion;
- (void)requestWriteOnlyAccessToEventsWithCompletion:(EKEventStoreRequestAccessCompletionHandler)completion;
- (void)requestFullAccessToRemindersWithCompletion:(EKEventStoreRequestAccessCompletionHandler)completion;
@property (nonatomic, readonly) NSString *eventStoreIdentifier;
@property (nonatomic, readonly) NSArray<EKSource *> *sources, *delegateSources;
- (nullable EKSource *)sourceWithIdentifier:(NSString *)identifier;
- (void)refreshSourcesIfNecessary;
- (NSArray<EKCalendar *> *)calendarsForEntityType:(EKEntityType)entityType;
@property (nullable, nonatomic, readonly) EKCalendar *defaultCalendarForNewEvents;
- (nullable EKCalendar *)defaultCalendarForNewReminders;
- (nullable EKCalendar *)calendarWithIdentifier:(NSString *)identifier;
- (BOOL)saveCalendar:(EKCalendar *)calendar commit:(BOOL)commit error:(NSError **)error;
- (BOOL)removeCalendar:(EKCalendar *)calendar commit:(BOOL)commit error:(NSError **)error;
- (BOOL)saveEvent:(EKEvent *)event span:(EKSpan)span error:(NSError **)error;
- (BOOL)saveEvent:(EKEvent *)event span:(EKSpan)span commit:(BOOL)commit error:(NSError **)error;
- (BOOL)removeEvent:(EKEvent *)event span:(EKSpan)span error:(NSError **)error;
- (BOOL)removeEvent:(EKEvent *)event span:(EKSpan)span commit:(BOOL)commit error:(NSError **)error;
- (nullable EKCalendarItem *)calendarItemWithIdentifier:(NSString *)identifier;
- (NSArray<EKCalendarItem *> *)calendarItemsWithExternalIdentifier:(NSString *)externalIdentifier;
- (void)enumerateEventsMatchingPredicate:(NSPredicate *)predicate usingBlock:(void (^)(EKEvent *event, BOOL *stop))block;
- (nullable EKEvent *)eventWithIdentifier:(NSString *)identifier;
- (NSArray<EKEvent *> *)eventsMatchingPredicate:(NSPredicate *)predicate;
- (NSPredicate *)predicateForEventsWithStartDate:(NSDate *)startDate
                                         endDate:(NSDate *)endDate
                                       calendars:(nullable NSArray<EKCalendar *> *)calendars;
- (BOOL)saveReminder:(EKReminder *)reminder commit:(BOOL)commit error:(NSError **)error;
- (BOOL)removeReminder:(EKReminder *)reminder commit:(BOOL)commit error:(NSError **)error;
- (NSPredicate *)predicateForRemindersInCalendars:(nullable NSArray<EKCalendar *> *)calendars;
- (id)fetchRemindersMatchingPredicate:(NSPredicate *)predicate
                           completion:(void (^)(NSArray<EKReminder *> *_Nullable reminders))completion;
- (void)cancelFetchRequest:(id)fetchIdentifier;
- (NSPredicate *)predicateForIncompleteRemindersWithDueDateStarting:(nullable NSDate *)startDate
                                                            ending:(nullable NSDate *)endDate
                                                         calendars:(nullable NSArray<EKCalendar *> *)calendars;
- (NSPredicate *)predicateForCompletedRemindersWithCompletionDateStarting:(nullable NSDate *)startDate
                                                                   ending:(nullable NSDate *)endDate
                                                                calendars:(nullable NSArray<EKCalendar *> *)calendars;
- (BOOL)commit:(NSError **)error;
- (void)reset;
@end
// What an extension for video conferences tells Calendar. No other app asks for it here.
typedef NSString *EKVirtualConferenceRoomTypeIdentifier NS_TYPED_EXTENSIBLE_ENUM;
@interface EKVirtualConferenceRoomTypeDescriptor : NSObject
- (instancetype)initWithTitle:(NSString *)title identifier:(EKVirtualConferenceRoomTypeIdentifier)identifier;
@property (nonatomic, copy, readonly) NSString *title;
@property (nonatomic, copy, readonly) EKVirtualConferenceRoomTypeIdentifier identifier;
@end
@interface EKVirtualConferenceURLDescriptor : NSObject
- (instancetype)initWithTitle:(nullable NSString *)title URL:(NSURL *)URL;
@property (nonatomic, copy, readonly, nullable) NSString *title;
@property (nonatomic, copy, readonly) NSURL *URL;
@end
@interface EKVirtualConferenceDescriptor : NSObject
- (instancetype)initWithTitle:(nullable NSString *)title
               URLDescriptors:(NSArray<EKVirtualConferenceURLDescriptor *> *)URLDescriptors
            conferenceDetails:(nullable NSString *)conferenceDetails;
@property (nonatomic, copy, readonly, nullable) NSString *title;
@property (nonatomic, copy, readonly) NSArray<EKVirtualConferenceURLDescriptor *> *URLDescriptors;
@property (nonatomic, copy, readonly, nullable) NSString *conferenceDetails;
@end
@interface EKVirtualConferenceProvider : NSObject
- (void)fetchAvailableRoomTypesWithCompletionHandler:(void (^)(NSArray<EKVirtualConferenceRoomTypeDescriptor *> *_Nullable, NSError *_Nullable))completionHandler;
- (void)fetchVirtualConferenceForIdentifier:(EKVirtualConferenceRoomTypeIdentifier)identifier
                          completionHandler:(void (^)(EKVirtualConferenceDescriptor *_Nullable, NSError *_Nullable))completionHandler;
@end
NS_ASSUME_NONNULL_END
#endif
