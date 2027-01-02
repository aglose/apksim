// https://developer.apple.com/documentation/metrickit
// The system gathers metrics from devices of people who share them, and hands them over once a day at most. Nothing gathers them here,
// so a subscriber is not called and there are no past payloads: what a device answers on its first day, and the Simulator always.
// The classes of a payload are there for the code that reads them, and no object of them is ever made.
#import <MetricKit/MetricKit.h>
#import "apx.h"

NSErrorDomain const MXErrorDomain = @"MXErrorDomain";

@interface MXSnapshot : NSObject
@end
@implementation MXSnapshot
- (NSString *)description {
  return @"";
}
@end

void *_MXSignpostMetricsSnapshot(void) {
  static MXSnapshot *one;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    one = [MXSnapshot new];
  });
  return (__bridge void *)one;
}

@implementation MXMetricManager {
  NSHashTable *_subscribers;
  NSMutableDictionary<NSString *, NSNumber *> *_launchTasks;  // whether it has ended
}
+ (MXMetricManager *)sharedManager {
  static MXMetricManager *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    shared = [self new];
  });
  return shared;
}

- (instancetype)init {
  if (!(self = [super init])) return nil;
  _subscribers = [NSHashTable weakObjectsHashTable];
  _launchTasks = [NSMutableDictionary new];
  return self;
}

- (void)addSubscriber:(id<MXMetricManagerSubscriber>)subscriber {
  apx_gap("MetricKit: nothing gathers metrics or diagnostics here, no payload will come");
  @synchronized(self) {
    [_subscribers addObject:subscriber];
  }
}

- (void)removeSubscriber:(id<MXMetricManagerSubscriber>)subscriber {
  @synchronized(self) {
    [_subscribers removeObject:subscriber];
  }
}

- (NSArray *)pastPayloads {
  return @[];
}

- (NSArray *)pastDiagnosticPayloads {
  return @[];
}

+ (os_log_t)makeLogHandleWithCategory:(NSString *)category {
  return os_log_create("com.apple.metrickit.log", category.UTF8String);
}

static BOOL refuse(NSError **error, MXErrorCode code) {
  if (error) *error = [NSError errorWithDomain:MXErrorDomain code:code userInfo:nil];
  return NO;
}

// The documented rules: at most 16 tasks, one at a time for a name, and only one that has begun ends. That the first has to begin before
// the first scene is there, and the next while another runs, is not checked.
+ (BOOL)extendLaunchMeasurementForTaskID:(MXLaunchTaskID)task error:(NSError **)error {
  MXMetricManager *manager = self.sharedManager;
  if (!task.length) return refuse(error, MXErrorLaunchTaskInvalidID);
  @synchronized(manager) {
    if (manager->_launchTasks[task]) return refuse(error, MXErrorLaunchTaskDuplicated);
    if (manager->_launchTasks.count >= 16) return refuse(error, MXErrorLaunchTaskMaxCount);
    manager->_launchTasks[task] = @NO;
  }
  return YES;
}

+ (BOOL)finishExtendedLaunchMeasurementForTaskID:(MXLaunchTaskID)task error:(NSError **)error {
  MXMetricManager *manager = self.sharedManager;
  @synchronized(manager) {
    NSNumber *ended = task ? manager->_launchTasks[task] : nil;
    if (!ended || ended.boolValue) return refuse(error, MXErrorLaunchTaskUnknown);
    manager->_launchTasks[task] = @YES;
  }
  return YES;
}
@end

// An archive of one can only come from a device.
#define MX_CODING                                                                                                                     \
  +(BOOL)supportsSecureCoding {                                                                                                       \
    return YES;                                                                                                                       \
  }                                                                                                                                   \
  -(instancetype)initWithCoder : (NSCoder *)coder {                                                                                   \
    apx_gap("MetricKit: reading an archived payload");                                                                                \
    return nil;                                                                                                                       \
  }                                                                                                                                   \
  -(void)encodeWithCoder : (NSCoder *)coder {                                                                                         \
  }
#define MX_DICTIONARY                                                                                                                 \
  -(NSDictionary *)dictionaryRepresentation {                                                                                         \
    return @{};                                                                                                                       \
  }                                                                                                                                   \
  MX_JSON
#define MX_JSON                                                                                                                       \
  -(NSData *)JSONRepresentation {                                                                                                     \
    return [@"{}" dataUsingEncoding:NSUTF8StringEncoding];                                                                            \
  }

@implementation MXHistogramBucket
MX_CODING
@end

@implementation MXAverage
MX_CODING
@end

@implementation MXHistogram
MX_CODING
@end

@implementation MXMetricPayload
MX_CODING
MX_DICTIONARY
@end

@implementation MXDiagnosticPayload
MX_CODING
MX_DICTIONARY
@end

@implementation MXMetric
MX_CODING
MX_DICTIONARY
@end

@implementation MXCellularConditionMetric
@end

@implementation MXCPUMetric
@end

@implementation MXDisplayMetric
@end

@implementation MXGPUMetric
@end

@implementation MXLocationActivityMetric
@end

@implementation MXNetworkTransferMetric
@end

@implementation MXAppRunTimeMetric
@end

@implementation MXAppExitMetric
@end

@implementation MXForegroundExitData
MX_CODING
@end

@implementation MXBackgroundExitData
MX_CODING
@end

@implementation MXMemoryMetric
@end

@implementation MXAnimationMetric
@end

@implementation MXAppLaunchMetric
@end

@implementation MXAppResponsivenessMetric
@end

@implementation MXDiskIOMetric
@end

@implementation MXDiskSpaceUsageMetric
@end

@implementation MXDiagnostic
MX_CODING
MX_DICTIONARY
@end

@implementation MXAppLaunchDiagnostic
@end

@implementation MXCPUExceptionDiagnostic
@end

@implementation MXCrashDiagnostic
@end

@implementation MXHangDiagnostic
@end

@implementation MXDiskWriteExceptionDiagnostic
@end

@implementation MXSignpostMetric
@end

@implementation MXSignpostIntervalData
MX_CODING
@end

@implementation MXCallStackTree
MX_CODING
MX_JSON
@end

@implementation MXMetaData
MX_CODING
MX_DICTIONARY
@end

@implementation MXCrashDiagnosticObjectiveCExceptionReason
MX_CODING
MX_DICTIONARY
@end

@implementation MXSignpostRecord
MX_CODING
MX_DICTIONARY
@end

// Units of the framework's own.
@implementation MXUnitSignalBars
+ (MXUnitSignalBars *)bars {
  return [[self alloc] initWithSymbol:@"bars"];
}
+ (instancetype)baseUnit {
  return (id)self.bars;
}
@end

@implementation MXUnitAveragePixelLuminance
+ (MXUnitAveragePixelLuminance *)apl {
  return [[self alloc] initWithSymbol:@"apl"];
}
+ (instancetype)baseUnit {
  return (id)self.apl;
}
@end
