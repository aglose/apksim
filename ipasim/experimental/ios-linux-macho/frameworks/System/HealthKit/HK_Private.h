// What the parts of HealthKit share. How it all works: README.md.
#ifndef HK_PRIVATE_H
#define HK_PRIVATE_H
#import <HealthKit/HealthKit.h>
#include "ApxSystem_Private.h"

NSError *ApxHKError(HKErrorCode code, NSString *text);
void ApxHKRaise(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2) __attribute__((noreturn));  // an invalid argument

@interface HKUnit ()
+ (HKUnit *)_apxParse:(NSString *)string;  // nil if it is no unit
- (BOOL)_apxCompatible:(HKUnit *)unit;
- (double)_apxToBase:(double)value;
- (double)_apxFromBase:(double)value;
@end
@interface HKQuantity ()
- (HKUnit *)_apxUnit;
- (double)_apxValue;
- (double)_apxBase;
@end

typedef struct {
  const char *name, *unit;  // the identifier without HKQuantityTypeIdentifier; one of its units
  HKQuantityAggregationStyle style;
} ApxHKQuantityInfo;
extern const ApxHKQuantityInfo kApxHKQuantities[];  // ends with a NULL name
extern const char kApxHKCategories[], kApxHKCharacteristics[];  // their names, each between spaces
@interface HKObjectType ()
- (instancetype)_initApx:(NSString *)identifier;
+ (HKObjectType *)_apxTypeFor:(NSString *)identifier;  // of whatever kind, or nil
- (NSString *)_apxTitle;  // for the sheet that asks for access
@end
@interface HKQuantityType ()
- (HKUnit *)_apxUnit;  // one of the type's units
@end

// Every object writes itself as a property list, for the file and for a coder.
@protocol ApxHKPlist
- (NSDictionary *)_apxPlist;
+ (instancetype)_apxFromPlist:(NSDictionary *)plist;
@end
// Values that a coder and the store get as a property list. Nothing changes them, so a copy is the same object.
#define APX_HK_VALUE                                                                                                          \
  +(BOOL)supportsSecureCoding { return YES; }                                                                          \
  -(id)copyWithZone:(NSZone *)zone { return self; }                                                                    \
  -(void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:[self _apxPlist] forKey:@"plist"]; }                   \
  -(instancetype)initWithCoder:(NSCoder *)coder {                                                                      \
    NSSet *plain = [NSSet setWithArray:@[ [NSDictionary class], [NSArray class], [NSString class], [NSNumber class], [NSDate class], [NSData class] ]]; \
    NSDictionary *p = [coder decodeObjectOfClasses:plain forKey:@"plist"];                                             \
    @try {  /* an archive can hold a text where a number belongs */                                                    \
      return [p isKindOfClass:[NSDictionary class]] ? (id)[[self class] _apxFromPlist:p] : nil;                        \
    } @catch (NSException *e) {                                                                                        \
      return nil;                                                                                                      \
    }                                                                                                                  \
  }                                                                                                                    \
  -(BOOL)isEqual:(id)o { return self == o || ([o isMemberOfClass:[self class]] && [[o _apxPlist] isEqual:[self _apxPlist]]); } \
  -(NSUInteger)hash { return [self _apxPlist].count; }
id ApxHKEncode(id value);  // of metadata: quantities and dates as well
id ApxHKDecode(id value);
@interface HKSource () <ApxHKPlist>
@end
@interface HKSourceRevision () <ApxHKPlist>
+ (HKSourceRevision *)_apxMine;
+ (HKSourceRevision *)_apxHealthApp;  // where the samples of a control command come from
- (BOOL)_apxMatches:(HKSourceRevision *)one;
@end
@interface HKDevice () <ApxHKPlist>
- (BOOL)_apxMatches:(HKDevice *)one;  // in all that this one says
@end
@interface HKObject () <ApxHKPlist> {
 @public
  NSUInteger _apxAnchor;  // of its saving; 0: not from the store
  __weak HKCorrelation *_apxCorrelation;  // in the store: the one that it is a part of
}
- (void)_apxRead:(NSDictionary *)plist;
- (void)_apxWrite:(NSMutableDictionary *)plist;
- (void)_apxSetSource:(HKSourceRevision *)source;
- (void)_apxSetDevice:(HKDevice *)device metadata:(NSDictionary *)metadata;
@end
@interface HKSample ()
- (instancetype)_initApxType:(HKSampleType *)type start:(NSDate *)start end:(NSDate *)end;
@end
#define VALUE_OBJECT(Class)                    \
  @interface Class ()                          \
  -(instancetype)_initApxValue : (NSInteger)value; \
  @end
VALUE_OBJECT(HKBiologicalSexObject)
VALUE_OBJECT(HKBloodTypeObject)
VALUE_OBJECT(HKFitzpatrickSkinTypeObject)
VALUE_OBJECT(HKWheelchairUseObject)
VALUE_OBJECT(HKActivityMoveModeObject)
// One part of a series: a value and its time.
@interface ApxHKPoint : NSObject
@property (nonatomic) double value;  // in the type's unit
@property (nonatomic) NSDate *start, *end;
@end
@interface HKQuantitySample ()
+ (HKQuantitySample *)_apxSeries:(HKQuantityType *)type points:(NSArray<ApxHKPoint *> *)points
                             end:(NSDate *)end device:(HKDevice *)device metadata:(NSDictionary *)metadata;
- (NSArray<ApxHKPoint *> *)_apxPoints;  // one, but for a series
@end
@interface HKCorrelation ()
- (void)_apxSetObjects:(NSSet<HKSample *> *)objects;
@end
@interface HKWorkoutEvent () <ApxHKPlist>
@end
@interface HKWorkoutConfiguration () <ApxHKPlist>
@end
@interface HKWorkoutActivity () <ApxHKPlist>
- (void)_apxSetEnd:(NSDate *)end;
- (void)_apxAddMetadata:(NSDictionary *)metadata;
- (void)_apxSetStatistics:(NSDictionary *)statistics events:(NSArray<HKWorkoutEvent *> *)events;
@end
@interface HKWorkout ()
- (instancetype)_initApx:(HKWorkoutConfiguration *)configuration start:(NSDate *)start end:(NSDate *)end
                duration:(NSTimeInterval)duration events:(NSArray<HKWorkoutEvent *> *)events
              activities:(NSArray<HKWorkoutActivity *> *)activities totals:(NSDictionary<NSString *, HKQuantity *> *)totals;
- (NSArray<NSString *> *)_apxSampleIDs;  // of the samples that belong to it
- (BOOL)_apxHasSampleID:(NSString *)id;
- (void)_apxAddSampleIDs:(NSArray<NSString *> *)ids;
@end
NSTimeInterval ApxHKActiveTime(NSArray<HKWorkoutEvent *> *events, NSDate *start, NSDate *end);  // without the pauses
@interface HKWorkoutRoute ()
- (instancetype)_initApx:(NSArray<CLLocation *> *)locations device:(HKDevice *)device metadata:(NSDictionary *)metadata;
- (NSArray<CLLocation *> *)_apxLocations;
@end
@interface HKFHIRVersion () <ApxHKPlist>
@end
@interface HKFHIRResource () <ApxHKPlist>
@end
@interface HKVerifiableClinicalRecordSubject () <ApxHKPlist>
@end
@interface HKHealthConceptIdentifier () <ApxHKPlist>
@end
@interface HKClinicalCoding () <ApxHKPlist>
@end
@interface HKMedicationConcept () <ApxHKPlist>
@end
@interface HKAttachment () <ApxHKPlist>
@end
@interface HKUserAnnotatedMedication () <ApxHKPlist>
- (NSString *)_apxTitle;
- (NSString *)_apxName;
- (BOOL)_apxReadable;  // by the answer for it alone, as for the doses of it
@end
@interface HKMedicationDoseEvent ()
- (BOOL)_apxReadable;
@end
@interface HKCDADocument ()
- (instancetype)_initApx:(NSDictionary *)plist;
- (NSDictionary *)_apxPlist;
@end
NSArray<HKUserAnnotatedMedication *> *ApxHKMedications(void);  // all, readable or not
// What the control command says: a problem in words, or nil.
HKSample *ApxHKClinicalRecord(NSString *said, NSString **problem);
NSString *ApxHKAddMedication(NSArray<NSString *> *words);
HKSample *ApxHKDose(NSArray<NSString *> *words, NSDate * (^dateOf)(NSString *), NSString **problem);
HKSample *ApxHKElectrocardiogram(double rate, NSInteger classification, NSDate *end);  // made up, of half a minute
@interface HKDeletedObject () <ApxHKPlist>
- (instancetype)_initApx:(HKObject *)object;
- (HKObject *)_apxObject;
@end
@interface HKQueryAnchor ()
- (NSUInteger)_apxValue;
@end

// ---- The store: one for the process, whoever makes an HKHealthStore ----
// Samples in the order in which they were saved, those after `anchor` only; what the app may not read is left out.
NSArray<__kindof HKSample *> *ApxHKSamples(HKSampleType *type, NSPredicate *predicate, NSUInteger anchor);
NSArray<HKDeletedObject *> *ApxHKDeleted(HKSampleType *type, NSUInteger anchor);
NSArray<HKSample *> *ApxHKSamplesOf(HKWorkout *workout, HKSampleType *type);
NSArray<HKSample *> *ApxHKAll(HKSampleType *type);  // also what the app may not read
HKSample *ApxHKSampleOf(NSUUID *identifier);        // of any type, or nil
@interface ApxHKEffort : NSObject  // that a score is of a workout or of a part of it, by their UUIDs; not `on`: no longer
@property (nonatomic) NSString *workout, *activity, *sample;
@property (nonatomic) BOOL on;
@property (nonatomic) NSUInteger anchor;  // of the last change
@end
NSArray<ApxHKEffort *> *ApxHKEfforts(void);
BOOL ApxHKRelate(HKSample *sample, HKWorkout *workout, HKWorkoutActivity *activity, BOOL on, NSError **error);
HKWorkout *ApxHKWorkoutOf(HKObject *object);  // the first that it belongs to, or nil
NSUInteger ApxHKAnchor(void);  // of the last change
HKErrorCode ApxHKReadError(HKObjectType *type);  // 0: may be asked for
BOOL ApxHKSave(NSArray<HKObject *> *objects, HKSourceRevision *source, HKWorkout *workout, NSError **error);
BOOL ApxHKMayShare(NSArray<HKObject *> *objects, NSError **error);  // of a correlation, its parts
// Calls it on some thread after each change, with the types that changed, until it is taken out.
void ApxHKObserve(id owner, void (^changed)(NSSet<HKSampleType *> *types));
void ApxHKUnobserve(id owner);

@interface HKStatistics ()
+ (HKStatistics *)_apxOf:(NSArray<HKQuantitySample *> *)samples type:(HKQuantityType *)type start:(NSDate *)start
                     end:(NSDate *)end options:(HKStatisticsOptions)options clip:(BOOL)clip;
+ (HKStatistics *)_apxSum:(HKQuantity *)sum type:(HKQuantityType *)type start:(NSDate *)start end:(NSDate *)end;
- (BOOL)_apxEmpty;
@end
@interface HKStatisticsCollection ()
- (instancetype)_initApx:(NSArray<HKQuantitySample *> *)samples type:(HKQuantityType *)type options:(HKStatisticsOptions)options
                  anchor:(NSDate *)anchor components:(NSDateComponents *)components;
- (HKStatistics *)_apxAt:(NSInteger)index;
- (NSInteger)_apxIndex:(NSDate *)date;
- (NSArray<NSNumber *> *)_apxIndexesOf:(HKSample *)sample;  // of the intervals that it is in
@end
void ApxHKCheckOptions(HKQuantityType *type, HKStatisticsOptions options);  // raises for those that the type cannot have
NSInteger ApxHKDayOf(NSDateComponents *components);  // 20260131
@interface HKActivitySummary ()
+ (NSArray<HKActivitySummary *> *)_apxAll;  // a day each, from the samples
@end
@interface HKQuery ()
- (instancetype)_initApx:(HKObjectType *)type predicate:(NSPredicate *)predicate;
- (void)_apxStart;  // on its queue
- (void)_apxChanged:(NSSet<HKSampleType *> *)types;  // on its queue, once it has run; for who keeps running
- (BOOL)_apxKeepsRunning;
- (void)_apxExecute;
- (void)_apxStop;
- (BOOL)_apxStopped;
@end
#endif
