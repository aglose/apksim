#import <OSLog/OSLog.h>
#import "apx.h"
@implementation OSLogEntry @end
@implementation OSLogEntryLog @end
@implementation OSLogPosition @end
@implementation OSLogStore
+ (instancetype)storeWithScope:(OSLogStoreScope)scope error:(NSError **)error {
  apx_gap("OSLog: no unified log store");
  if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFeatureUnsupportedError userInfo:nil];
  return nil;
}
+ (instancetype)localStoreAndReturnError:(NSError **)error { return [self storeWithScope:OSLogStoreSystem error:error]; }
+ (instancetype)storeWithURL:(NSURL *)url error:(NSError **)error { return [self localStoreAndReturnError:error]; }
@end
