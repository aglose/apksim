// Analyzers that open sound, and no classifier to put into them: making a request fails, and says why.
#import <SoundAnalysis/SoundAnalysis.h>
#include "apx.h"

NSString *const SNErrorDomain = @"SNErrorDomain";
SNClassifierIdentifier const SNClassifierIdentifierVersion1 = @"SNClassifierIdentifierVersion1";
static BOOL failed(NSError **to, SNErrorCode code, NSString *why) {
  if (to) *to = [NSError errorWithDomain:SNErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey : why}];
  return NO;
}
@implementation SNTimeDurationConstraint
- (instancetype)initWithEnumeratedDurations:(NSArray *)durations {
  if ((self = [super init])) _type = SNTimeDurationConstraintTypeEnumerated, _enumeratedDurations = [durations copy], _durationRange = kCMTimeRangeZero;
  return self;
}
- (instancetype)initWithDurationRange:(CMTimeRange)range {
  if ((self = [super init])) _type = SNTimeDurationConstraintTypeRange, _enumeratedDurations = @[], _durationRange = range;
  return self;
}
@end
@implementation SNClassifySoundRequest
- (instancetype)initWithMLModel:(MLModel *)model error:(NSError **)error {
  apx_gap("SoundAnalysis: a sound classifier (no request can be made)");
  failed(error, SNErrorCodeInvalidModel, @"This device cannot run the model.");
  return nil;
}
- (instancetype)initWithClassifierIdentifier:(SNClassifierIdentifier)identifier error:(NSError **)error {
  apx_gap("SoundAnalysis: a sound classifier (no request can be made)");
  failed(error, SNErrorCodeInvalidModel, @"This device has no sound classifier.");
  return nil;
}
@end
@implementation SNClassification
@end
@implementation SNClassificationResult
- (SNClassification *)classificationForIdentifier:(NSString *)identifier {
  for (SNClassification *c in _classifications) if ([c.identifier isEqual:identifier]) return c;
  return nil;
}
@end

// A request of the app's own class is none that an analyzer knows.
#define REQUESTS \
  - (BOOL)addRequest:(id<SNRequest>)request withObserver:(id<SNResultsObserving>)observer error:(NSError **)error { return failed(error, SNErrorCodeOperationFailed, @"The request cannot be done."); } \
  - (void)removeRequest:(id<SNRequest>)request {} \
  - (void)removeAllRequests {}
@implementation SNAudioStreamAnalyzer
- (instancetype)initWithFormat:(AVAudioFormat *)format { return self = [super init]; }
REQUESTS
- (void)analyzeAudioBuffer:(AVAudioBuffer *)buffer atAudioFramePosition:(AVAudioFramePosition)position {}
- (void)completeAnalysis {}
@end
@implementation SNAudioFileAnalyzer {
  int _run;  // counts what was cancelled
}
- (instancetype)initWithURL:(NSURL *)url error:(NSError **)error {
  if (![[AVAudioFile alloc] initForReading:url error:NULL]) {
    failed(error, SNErrorCodeInvalidFile, @"The file has no sound that can be read.");
    return nil;
  }
  return self = [super init];
}
REQUESTS
- (void)analyze {}
- (void)analyzeWithCompletionHandler:(void (^)(BOOL))done {
  int run;
  @synchronized(self) { run = _run; }
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    BOOL reached;
    @synchronized(self) { reached = run == self->_run; }
    if (done) done(reached);
  });
}
- (void)cancelAnalysis { @synchronized(self) { _run++; } }
@end
