#import "CSVExporter.h"
#import "FuelEntry.h"

static const NSInteger kRowsPerTick = 500;

@interface CSVExporter ()
- (void)threadMain:(id)unused;
- (void)beginExport:(NSDictionary *)job;
- (void)writeRows:(NSTimer *)timer;
@end

@implementation CSVExporter

@synthesize delegate = delegate_;

- (id)init {
  if ((self = [super init])) {
    port_ = [[NSPort port] retain];
    thread_ = [[NSThread alloc] initWithTarget:self selector:@selector(threadMain:) object:nil];
    [thread_ setName:@"CSV exporter"];
    [thread_ start];
  }
  return self;
}

- (void)dealloc {
  [port_ release];
  [thread_ release];
  [entries_ release];
  [file_ release];
  [path_ release];
  [super dealloc];
}

- (void)threadMain:(id)unused {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
  NSRunLoop *loop = [NSRunLoop currentRunLoop];
  [loop addPort:port_ forMode:NSDefaultRunLoopMode];  // without a source the loop would return at once
  while (!stopped_) {
    NSAutoreleasePool *inner = [[NSAutoreleasePool alloc] init];
    [loop runMode:NSDefaultRunLoopMode beforeDate:[NSDate distantFuture]];
    [inner drain];
  }
  [loop removePort:port_ forMode:NSDefaultRunLoopMode];
  [pool drain];
}

- (void)markStopped { stopped_ = YES; }
- (void)stop { [self performSelector:@selector(markStopped) onThread:thread_ withObject:nil waitUntilDone:YES]; }

- (void)exportEntries:(NSArray *)entries copies:(NSInteger)copies {
  NSDictionary *job = [NSDictionary dictionaryWithObjectsAndKeys:entries, @"entries", [NSNumber numberWithInteger:copies],
                                                                 @"copies", nil];
  [self performSelector:@selector(beginExport:) onThread:thread_ withObject:job waitUntilDone:NO];
}

- (void)failWithError:(NSError *)error {
  if ([delegate_ respondsToSelector:@selector(exporter:didFailWithError:)]) [delegate_ exporter:self didFailWithError:error];
}

- (void)beginExport:(NSDictionary *)job {
  NSAssert([NSThread currentThread] == thread_, @"export must run on its thread");
  if (file_) return;  // one at a time
  entries_ = [[job objectForKey:@"entries"] retain];
  copies_ = [[job objectForKey:@"copies"] integerValue];
  row_ = 0;
  rows_ = [entries_ count] * copies_;
  path_ = [[NSTemporaryDirectory() stringByAppendingPathComponent:@"fuel.csv"] retain];
  NSError *error = nil;
  if (![@"vehicle;date;distance;litres;cost\r\n" writeToFile:path_ atomically:NO encoding:NSUTF8StringEncoding error:&error]) {
    [self performSelectorOnMainThread:@selector(failWithError:) withObject:error waitUntilDone:NO];
    return;
  }
  file_ = [[NSFileHandle fileHandleForWritingAtPath:path_] retain];
  [file_ seekToEndOfFile];
  // On this thread's run loop: the thread stays free for -stop between two batches.
  [NSTimer scheduledTimerWithTimeInterval:0.02 target:self selector:@selector(writeRows:) userInfo:nil repeats:YES];
}

- (void)writeRows:(NSTimer *)timer {
  NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
  [formatter setLocale:[[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"] autorelease]];
  [formatter setTimeZone:[NSTimeZone timeZoneForSecondsFromGMT:0]];
  [formatter setDateFormat:@"yyyy-MM-dd"];
  NSMutableString *text = [[NSMutableString alloc] init];
  NSInteger end = MIN(row_ + kRowsPerTick, rows_);
  for (; row_ < end; row_++) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    // A private copy of each row, as the main thread may edit the original meanwhile.
    FuelEntry *entry = [[[entries_ objectAtIndex:row_ % [entries_ count]] copy] autorelease];
    NSString *vehicle = [entry.vehicle stringByReplacingOccurrencesOfString:@";" withString:@","];
    [text appendFormat:@"%@;%@;%.0f;%.2f;%@\r\n", vehicle, [formatter stringFromDate:entry.date], entry.distance, entry.litres,
                       entry.cost];
    [pool drain];
  }
  [file_ writeData:[text dataUsingEncoding:NSUTF8StringEncoding]];
  [text release];
  [formatter release];
  NSNumber *percent = [NSNumber numberWithInteger:row_ * 100 / MAX(rows_, 1)];
  [self performSelectorOnMainThread:@selector(reportPercent:) withObject:percent waitUntilDone:YES];
  if (row_ < rows_) return;
  [timer invalidate];
  [file_ closeFile];
  RELEASE_SAFELY(file_);
  RELEASE_SAFELY(entries_);
  NSDictionary *result = [NSDictionary dictionaryWithObjectsAndKeys:path_, @"path", [NSNumber numberWithInteger:rows_], @"rows", nil];
  RELEASE_SAFELY(path_);
  [self performSelectorOnMainThread:@selector(reportDone:) withObject:result waitUntilDone:NO];
}

- (void)reportPercent:(NSNumber *)percent {
  NSAssert([NSThread isMainThread], @"delegates are called on the main thread");
  [delegate_ exporter:self didReachPercent:[percent integerValue]];
}

- (void)reportDone:(NSDictionary *)result {
  [delegate_ exporter:self didFinishAtPath:[result objectForKey:@"path"] rows:[[result objectForKey:@"rows"] integerValue]];
}

@end
