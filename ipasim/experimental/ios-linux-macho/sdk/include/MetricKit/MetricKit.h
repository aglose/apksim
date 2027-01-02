// From the public documentation (frameworks/System/MetricKit).
#ifndef METRICKIT_H
#define METRICKIT_H
#import <Foundation/Foundation.h>
#import <os/log.h>
NS_ASSUME_NONNULL_BEGIN
@class MXMetricManager, MXMetricPayload, MXDiagnosticPayload, MXMetric, MXCellularConditionMetric, MXUnitSignalBars,
    MXCPUMetric, MXDisplayMetric, MXUnitAveragePixelLuminance, MXGPUMetric, MXLocationActivityMetric, MXNetworkTransferMetric,
    MXAppRunTimeMetric, MXAppExitMetric, MXForegroundExitData, MXBackgroundExitData, MXMemoryMetric, MXAnimationMetric,
    MXAppLaunchMetric, MXAppResponsivenessMetric, MXDiskIOMetric, MXDiskSpaceUsageMetric, MXDiagnostic, MXAppLaunchDiagnostic,
    MXCPUExceptionDiagnostic, MXCrashDiagnostic, MXHangDiagnostic, MXDiskWriteExceptionDiagnostic, MXSignpostMetric,
    MXSignpostIntervalData, MXCallStackTree, MXMetaData, MXCrashDiagnosticObjectiveCExceptionReason, MXSignpostRecord;
@protocol MXMetricManagerSubscriber;

@interface MXUnitSignalBars : NSDimension
@property (class, copy, readonly) MXUnitSignalBars *bars;
@end

@interface MXUnitAveragePixelLuminance : NSDimension
@property (class, copy, readonly) MXUnitAveragePixelLuminance *apl;
@end

@interface MXHistogramBucket<__covariant UnitType : NSUnit *> : NSObject <NSSecureCoding>
@property (strong, readonly) NSMeasurement<UnitType> *bucketStart;
@property (strong, readonly) NSMeasurement<UnitType> *bucketEnd;
@property (readonly) NSUInteger bucketCount;
@end

@interface MXAverage<__covariant UnitType : NSUnit *> : NSObject <NSSecureCoding>
@property (strong, readonly) NSMeasurement<UnitType> *averageMeasurement;
@property (readonly) NSInteger sampleCount;
@property (readonly) double standardDeviation;
@end

@interface MXHistogram<__covariant UnitType : NSUnit *> : NSObject <NSSecureCoding>
@property (strong, readonly) NSEnumerator<MXHistogramBucket<UnitType> *> *bucketEnumerator;
@property (readonly) NSUInteger totalBucketCount;
@end

FOUNDATION_EXPORT NSErrorDomain const MXErrorDomain;
// The values are a guess (UNDOCUMENTED).
typedef NS_ERROR_ENUM(MXErrorDomain, MXErrorCode) {
  MXErrorLaunchTaskInvalidID, MXErrorLaunchTaskMaxCount, MXErrorLaunchTaskPastDeadline, MXErrorLaunchTaskDuplicated,
  MXErrorLaunchTaskUnknown, MXErrorLaunchTaskInternalFailure,
} NS_SWIFT_NAME(MXError);

typedef NSString *MXLaunchTaskID NS_TYPED_EXTENSIBLE_ENUM;
// What the app was using at a signpost: the argument that mxSignpost() of Swift's side takes by itself.
FOUNDATION_EXPORT void *_MXSignpostMetricsSnapshot(void);

@interface MXMetricManager : NSObject
@property (class, strong, readonly) MXMetricManager *sharedManager;
- (void)addSubscriber:(id<MXMetricManagerSubscriber>)subscriber NS_SWIFT_NAME(add(_:));
- (void)removeSubscriber:(id<MXMetricManagerSubscriber>)subscriber NS_SWIFT_NAME(remove(_:));
@property (strong, readonly) NSArray<MXMetricPayload *> *pastPayloads;
@property (strong, readonly) NSArray<MXDiagnosticPayload *> *pastDiagnosticPayloads;
+ (os_log_t)makeLogHandleWithCategory:(NSString *)category NS_SWIFT_NAME(makeLogHandle(category:));
+ (BOOL)extendLaunchMeasurementForTaskID:(MXLaunchTaskID)taskID error:(NSError **)error
    NS_SWIFT_NAME(extendLaunchMeasurement(forTaskID:));
+ (BOOL)finishExtendedLaunchMeasurementForTaskID:(MXLaunchTaskID)taskID error:(NSError **)error
    NS_SWIFT_NAME(finishExtendedLaunchMeasurement(forTaskID:));
@end

@interface MXMetricPayload : NSObject <NSSecureCoding>
@property (strong, readonly, nullable) MXCellularConditionMetric *cellularConditionMetrics;
@property (strong, readonly, nullable) MXCPUMetric *cpuMetrics;
@property (strong, readonly, nullable) MXDisplayMetric *displayMetrics;
@property (strong, readonly, nullable) MXGPUMetric *gpuMetrics;
@property (strong, readonly, nullable) MXLocationActivityMetric *locationActivityMetrics;
@property (strong, readonly, nullable) MXNetworkTransferMetric *networkTransferMetrics;
@property (strong, readonly, nullable) MXAppExitMetric *applicationExitMetrics;
@property (strong, readonly, nullable) MXAppRunTimeMetric *applicationTimeMetrics;
@property (strong, readonly, nullable) MXMemoryMetric *memoryMetrics;
@property (strong, readonly, nullable) MXAppLaunchMetric *applicationLaunchMetrics;
@property (strong, readonly, nullable) MXAnimationMetric *animationMetrics;
@property (strong, readonly, nullable) MXAppResponsivenessMetric *applicationResponsivenessMetrics;
@property (strong, readonly, nullable) MXDiskIOMetric *diskIOMetrics;
@property (strong, readonly, nullable) NSArray<MXSignpostMetric *> *signpostMetrics;
- (NSData *)JSONRepresentation NS_SWIFT_NAME(jsonRepresentation());
- (NSDictionary *)dictionaryRepresentation NS_SWIFT_NAME(dictionaryRepresentation());
@property (strong, readonly) NSDate *timeStampBegin;
@property (strong, readonly) NSDate *timeStampEnd;
@property (readonly) BOOL includesMultipleApplicationVersions;
@property (strong, readonly) NSString *latestApplicationVersion;
@property (strong, readonly, nullable) MXMetaData *metaData;
@property (strong, readonly, nullable) MXDiskSpaceUsageMetric *diskSpaceUsageMetrics;
@end

@interface MXDiagnosticPayload : NSObject <NSSecureCoding>
@property (strong, readonly, nullable) NSArray<MXCrashDiagnostic *> *crashDiagnostics;
@property (strong, readonly, nullable) NSArray<MXCPUExceptionDiagnostic *> *cpuExceptionDiagnostics;
@property (strong, readonly, nullable) NSArray<MXAppLaunchDiagnostic *> *appLaunchDiagnostics;
@property (strong, readonly, nullable) NSArray<MXHangDiagnostic *> *hangDiagnostics;
@property (strong, readonly, nullable) NSArray<MXDiskWriteExceptionDiagnostic *> *diskWriteExceptionDiagnostics;
- (NSData *)JSONRepresentation NS_SWIFT_NAME(jsonRepresentation());
- (NSDictionary *)dictionaryRepresentation NS_SWIFT_NAME(dictionaryRepresentation());
@property (strong, readonly) NSDate *timeStampBegin;
@property (strong, readonly) NSDate *timeStampEnd;
@end

@protocol MXMetricManagerSubscriber <NSObject>
@optional
- (void)didReceiveMetricPayloads:(NSArray<MXMetricPayload *> *)payloads NS_SWIFT_NAME(didReceive(_:));
- (void)didReceiveDiagnosticPayloads:(NSArray<MXDiagnosticPayload *> *)payloads NS_SWIFT_NAME(didReceive(_:));
@end

@interface MXMetric : NSObject <NSSecureCoding>
- (NSDictionary *)dictionaryRepresentation NS_SWIFT_NAME(dictionaryRepresentation());
- (NSData *)JSONRepresentation NS_SWIFT_NAME(jsonRepresentation());
@end

@interface MXCellularConditionMetric : MXMetric
@property (strong, readonly) MXHistogram<MXUnitSignalBars *> *histogrammedCellularConditionTime;
@end

@interface MXCPUMetric : MXMetric
@property (strong, readonly) NSMeasurement<NSUnitDuration *> *cumulativeCPUTime;
@property (strong, readonly) NSMeasurement<NSUnit *> *cumulativeCPUInstructions;
@end

@interface MXDisplayMetric : MXMetric
@property (strong, readonly, nullable) MXAverage<MXUnitAveragePixelLuminance *> *averagePixelLuminance;
@end

@interface MXGPUMetric : MXMetric
@property (strong, readonly) NSMeasurement<NSUnitDuration *> *cumulativeGPUTime;
@end

@interface MXLocationActivityMetric : MXMetric
@property (strong, readonly) NSMeasurement<NSUnitDuration *> *cumulativeBestAccuracyForNavigationTime;
@property (strong, readonly) NSMeasurement<NSUnitDuration *> *cumulativeBestAccuracyTime;
@property (strong, readonly) NSMeasurement<NSUnitDuration *> *cumulativeNearestTenMetersAccuracyTime;
@property (strong, readonly) NSMeasurement<NSUnitDuration *> *cumulativeHundredMetersAccuracyTime;
@property (strong, readonly) NSMeasurement<NSUnitDuration *> *cumulativeKilometerAccuracyTime;
@property (strong, readonly) NSMeasurement<NSUnitDuration *> *cumulativeThreeKilometersAccuracyTime;
@end

@interface MXNetworkTransferMetric : MXMetric
@property (strong, readonly) NSMeasurement<NSUnitInformationStorage *> *cumulativeCellularDownload;
@property (strong, readonly) NSMeasurement<NSUnitInformationStorage *> *cumulativeCellularUpload;
@property (strong, readonly) NSMeasurement<NSUnitInformationStorage *> *cumulativeWifiDownload;
@property (strong, readonly) NSMeasurement<NSUnitInformationStorage *> *cumulativeWifiUpload;
@end

@interface MXAppRunTimeMetric : MXMetric
@property (strong, readonly) NSMeasurement<NSUnitDuration *> *cumulativeForegroundTime;
@property (strong, readonly) NSMeasurement<NSUnitDuration *> *cumulativeBackgroundTime;
@property (strong, readonly) NSMeasurement<NSUnitDuration *> *cumulativeBackgroundAudioTime;
@property (strong, readonly) NSMeasurement<NSUnitDuration *> *cumulativeBackgroundLocationTime;
@end

@interface MXAppExitMetric : MXMetric
@property (strong, readonly) MXForegroundExitData *foregroundExitData;
@property (strong, readonly) MXBackgroundExitData *backgroundExitData;
@end

@interface MXForegroundExitData : NSObject <NSSecureCoding>
@property (readonly) NSUInteger cumulativeNormalAppExitCount;
@property (readonly) NSUInteger cumulativeAbnormalExitCount;
@property (readonly) NSUInteger cumulativeAppWatchdogExitCount;
@property (readonly) NSUInteger cumulativeMemoryResourceLimitExitCount;
@property (readonly) NSUInteger cumulativeBadAccessExitCount;
@property (readonly) NSUInteger cumulativeIllegalInstructionExitCount;
@end

@interface MXBackgroundExitData : NSObject <NSSecureCoding>
@property (readonly) NSUInteger cumulativeNormalAppExitCount;
@property (readonly) NSUInteger cumulativeAbnormalExitCount;
@property (readonly) NSUInteger cumulativeAppWatchdogExitCount;
@property (readonly) NSUInteger cumulativeCPUResourceLimitExitCount;
@property (readonly) NSUInteger cumulativeMemoryResourceLimitExitCount;
@property (readonly) NSUInteger cumulativeMemoryPressureExitCount;
@property (readonly) NSUInteger cumulativeSuspendedWithLockedFileExitCount;
@property (readonly) NSUInteger cumulativeBadAccessExitCount;
@property (readonly) NSUInteger cumulativeIllegalInstructionExitCount;
@property (readonly) NSUInteger cumulativeBackgroundTaskAssertionTimeoutExitCount;
@end

@interface MXMemoryMetric : MXMetric
@property (strong, readonly) MXAverage<NSUnitInformationStorage *> *averageSuspendedMemory;
@property (strong, readonly) NSMeasurement<NSUnitInformationStorage *> *peakMemoryUsage;
@end

@interface MXAnimationMetric : MXMetric
@property (strong, readonly) NSMeasurement<NSUnit *> *scrollHitchTimeRatio;
@property (strong, readonly) NSMeasurement<NSUnit *> *hitchTimeRatio;
@end

@interface MXAppLaunchMetric : MXMetric
@property (strong, readonly) MXHistogram<NSUnitDuration *> *histogrammedOptimizedTimeToFirstDraw;
@property (strong, readonly) MXHistogram<NSUnitDuration *> *histogrammedTimeToFirstDraw;
@property (strong, readonly) MXHistogram<NSUnitDuration *> *histogrammedApplicationResumeTime;
@property (strong, readonly) MXHistogram<NSUnitDuration *> *histogrammedExtendedLaunch;
@end

@interface MXAppResponsivenessMetric : MXMetric
@property (strong, readonly) MXHistogram<NSUnitDuration *> *histogrammedApplicationHangTime;
@end

@interface MXDiskIOMetric : MXMetric
@property (strong, readonly) NSMeasurement<NSUnitInformationStorage *> *cumulativeLogicalWrites;
@end

@interface MXDiskSpaceUsageMetric : MXMetric
@property (readonly) NSInteger totalBinaryFileCount;
@property (readonly) NSInteger totalDataFileCount;
@property (strong, readonly) NSMeasurement<NSUnitInformationStorage *> *totalBinaryFileSize;
@property (strong, readonly) NSMeasurement<NSUnitInformationStorage *> *totalCacheFolderSize;
@property (strong, readonly) NSMeasurement<NSUnitInformationStorage *> *totalCloneSize;
@property (strong, readonly) NSMeasurement<NSUnitInformationStorage *> *totalDataFileSize;
@property (strong, readonly) NSMeasurement<NSUnitInformationStorage *> *totalDiskSpaceCapacity;
@property (strong, readonly) NSMeasurement<NSUnitInformationStorage *> *totalDiskSpaceUsedSize;
@end

@interface MXDiagnostic : NSObject <NSSecureCoding>
@property (strong, readonly) NSString *applicationVersion;
@property (strong, readonly) MXMetaData *metaData;
@property (strong, readonly, nullable) NSArray<MXSignpostRecord *> *signpostData;
- (NSData *)JSONRepresentation NS_SWIFT_NAME(jsonRepresentation());
- (NSDictionary *)dictionaryRepresentation NS_SWIFT_NAME(dictionaryRepresentation());
@end

@interface MXAppLaunchDiagnostic : MXDiagnostic
@property (strong, readonly) MXCallStackTree *callStackTree;
@property (strong, readonly) NSMeasurement<NSUnitDuration *> *launchDuration;
@end

@interface MXCPUExceptionDiagnostic : MXDiagnostic
@property (strong, readonly) MXCallStackTree *callStackTree;
@property (strong, readonly) NSMeasurement<NSUnitDuration *> *totalCPUTime;
@property (strong, readonly) NSMeasurement<NSUnitDuration *> *totalSampledTime;
@end

@interface MXCrashDiagnostic : MXDiagnostic
@property (strong, readonly, nullable) NSNumber *exceptionType;
@property (strong, readonly, nullable) NSNumber *exceptionCode;
@property (strong, readonly, nullable) NSNumber *signal;
@property (strong, readonly, nullable) MXCrashDiagnosticObjectiveCExceptionReason *exceptionReason;
@property (strong, readonly, nullable) NSString *terminationReason;
@property (strong, readonly, nullable) NSString *virtualMemoryRegionInfo;
@property (strong, readonly) MXCallStackTree *callStackTree;
@end

@interface MXHangDiagnostic : MXDiagnostic
@property (strong, readonly) NSMeasurement<NSUnitDuration *> *hangDuration;
@property (strong, readonly) MXCallStackTree *callStackTree;
@end

@interface MXDiskWriteExceptionDiagnostic : MXDiagnostic
@property (strong, readonly) NSMeasurement<NSUnitInformationStorage *> *totalWritesCaused;
@property (strong, readonly) MXCallStackTree *callStackTree;
@end

@interface MXSignpostMetric : MXMetric
@property (strong, readonly, nullable) MXSignpostIntervalData *signpostIntervalData;
@property (strong, readonly) NSString *signpostName;
@property (strong, readonly) NSString *signpostCategory;
@property (readonly) NSUInteger totalCount;
@end

@interface MXSignpostIntervalData : NSObject <NSSecureCoding>
@property (strong, readonly) MXHistogram<NSUnitDuration *> *histogrammedSignpostDuration;
@property (strong, readonly, nullable) MXAverage<NSUnitInformationStorage *> *averageMemory;
@property (strong, readonly, nullable) NSMeasurement<NSUnitDuration *> *cumulativeCPUTime;
@property (strong, readonly, nullable) NSMeasurement<NSUnitInformationStorage *> *cumulativeLogicalWrites;
@property (strong, readonly, nullable) NSMeasurement<NSUnit *> *cumulativeHitchTimeRatio;
@end

@interface MXCallStackTree : NSObject <NSSecureCoding>
- (NSData *)JSONRepresentation NS_SWIFT_NAME(jsonRepresentation());
@end

@interface MXMetaData : NSObject <NSSecureCoding>
@property (strong, readonly) NSString *applicationBuildVersion;
@property (strong, readonly) NSString *deviceType;
@property (readonly) BOOL isTestFlightApp;
@property (readonly) BOOL lowPowerModeEnabled;
@property (strong, readonly) NSString *osVersion;
@property (strong, readonly) NSString *platformArchitecture;
@property (strong, readonly) NSString *regionFormat;
@property (readonly) pid_t pid;
- (NSDictionary *)dictionaryRepresentation NS_SWIFT_NAME(dictionaryRepresentation());
- (NSData *)JSONRepresentation NS_SWIFT_NAME(jsonRepresentation());
@property (readonly) NSString *bundleIdentifier;
@end

@interface MXCrashDiagnosticObjectiveCExceptionReason : NSObject <NSSecureCoding>
- (NSDictionary *)dictionaryRepresentation NS_SWIFT_NAME(dictionaryRepresentation());
- (NSData *)JSONRepresentation NS_SWIFT_NAME(jsonRepresentation());
@property (copy, readonly) NSArray<NSString *> *arguments;
@property (copy, readonly) NSString *className;
@property (copy, readonly) NSString *composedMessage;
@property (copy, readonly) NSString *exceptionName;
@property (copy, readonly) NSString *exceptionType;
@property (copy, readonly) NSString *formatString;
@end

@interface MXSignpostRecord : NSObject <NSSecureCoding>
- (NSDictionary *)dictionaryRepresentation NS_SWIFT_NAME(dictionaryRepresentation());
- (NSData *)JSONRepresentation NS_SWIFT_NAME(jsonRepresentation());
@property (copy, readonly) NSDate *beginTimeStamp;
@property (copy, readonly) NSString *category;
@property (copy, readonly, nullable) NSMeasurement<NSUnitDuration *> *duration;
@property (copy, readonly, nullable) NSDate *endTimeStamp;
@property (readonly) BOOL isInterval;
@property (copy, readonly) NSString *name;
@property (copy, readonly) NSString *subsystem;
@end

NS_ASSUME_NONNULL_END
#endif
