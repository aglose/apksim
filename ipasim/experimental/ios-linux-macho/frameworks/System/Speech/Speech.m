// Speech on a phone whose recognizer cannot be reached: the user is asked, a recognizer exists and is not available, and a task that is begun nevertheless ends with an error.
#import <Speech/Speech.h>
#import "ApxSystem_Private.h"
#include "apx.h"

NSErrorDomain const SFSpeechErrorDomain = @"SFSpeechErrorDomain";
static NSError *failure(SFSpeechErrorCode code, NSString *why) { return [NSError errorWithDomain:SFSpeechErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey : why}]; }

// None of them is ever made by the runner, so there is nothing in them to copy or to store.
#define EMPTY(Class) \
  @implementation Class \
  + (BOOL)supportsSecureCoding { return YES; } \
  - (id)copyWithZone:(NSZone *)zone { return self; } \
  - (void)encodeWithCoder:(NSCoder *)c {} \
  - (instancetype)initWithCoder:(NSCoder *)c { return nil; } \
  @end
EMPTY(SFAcousticFeature)
EMPTY(SFVoiceAnalytics)
EMPTY(SFTranscriptionSegment)
EMPTY(SFTranscription)
EMPTY(SFSpeechRecognitionMetadata)
EMPTY(SFSpeechRecognitionResult)

@implementation SFSpeechLanguageModelConfiguration
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithLanguageModel:(NSURL *)model { return [self initWithLanguageModel:model vocabulary:nil weight:nil]; }
- (instancetype)initWithLanguageModel:(NSURL *)model vocabulary:(NSURL *)vocabulary { return [self initWithLanguageModel:model vocabulary:vocabulary weight:nil]; }
- (instancetype)initWithLanguageModel:(NSURL *)model vocabulary:(NSURL *)vocabulary weight:(NSNumber *)weight {
  if ((self = [super init])) _languageModel = [model copy], _vocabulary = [vocabulary copy], _weight = weight;
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_languageModel forKey:@"languageModel"];
  [c encodeObject:_vocabulary forKey:@"vocabulary"];
  [c encodeObject:_weight forKey:@"weight"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  NSURL *model = [c decodeObjectOfClass:NSURL.class forKey:@"languageModel"];
  return model ? [self initWithLanguageModel:model vocabulary:[c decodeObjectOfClass:NSURL.class forKey:@"vocabulary"] weight:[c decodeObjectOfClass:NSNumber.class forKey:@"weight"]] : nil;
}
@end
@implementation SFSpeechLanguageModel
+ (void)prepareCustomLanguageModelForUrl:(NSURL *)asset configuration:(SFSpeechLanguageModelConfiguration *)c completion:(void (^)(NSError *))done {
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ done(failure(SFSpeechErrorCodeNoModel, @"This device has no speech recognizer that a language model could be made for.")); });
}
+ (void)prepareCustomLanguageModelForUrl:(NSURL *)asset configuration:(SFSpeechLanguageModelConfiguration *)c ignoresCache:(BOOL)ignores completion:(void (^)(NSError *))done {
  [self prepareCustomLanguageModelForUrl:asset configuration:c completion:done];
}
+ (void)prepareCustomLanguageModelForUrl:(NSURL *)asset clientIdentifier:(NSString *)client configuration:(SFSpeechLanguageModelConfiguration *)c completion:(void (^)(NSError *))done {
  [self prepareCustomLanguageModelForUrl:asset configuration:c completion:done];
}
+ (void)prepareCustomLanguageModelForUrl:(NSURL *)asset clientIdentifier:(NSString *)client configuration:(SFSpeechLanguageModelConfiguration *)c ignoresCache:(BOOL)ignores
                              completion:(void (^)(NSError *))done {
  [self prepareCustomLanguageModelForUrl:asset configuration:c completion:done];
}
@end

@implementation SFSpeechRecognitionRequest
- (instancetype)init {
  if ((self = [super init])) {
    _shouldReportPartialResults = YES;
    _contextualStrings = @[];
  }
  return self;
}
@end
@implementation SFSpeechURLRecognitionRequest
- (instancetype)initWithURL:(NSURL *)url {
  if ((self = [super init])) _URL = [url copy];
  return self;
}
@end
@implementation SFSpeechAudioBufferRecognitionRequest
- (AVAudioFormat *)nativeAudioFormat { return [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatInt16 sampleRate:16000 channels:1 interleaved:NO]; }  // UNDOCUMENTED: which one
- (void)appendAudioPCMBuffer:(AVAudioPCMBuffer *)buffer {}
- (void)appendAudioSampleBuffer:(CMSampleBufferRef)sample {}
- (void)endAudio {}
@end

@implementation SFSpeechRecognitionTask {
  id<SFSpeechRecognitionTaskDelegate> _delegate;  // until it is over
  void (^_handler)(SFSpeechRecognitionResult *, NSError *);
  SFSpeechRecognitionTaskState _state;
  BOOL _cancelled;
  NSError *_error;
}
- (instancetype)_initApxDelegate:(id<SFSpeechRecognitionTaskDelegate>)delegate handler:(void (^)(SFSpeechRecognitionResult *, NSError *))handler __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _delegate = delegate, _handler = [handler copy];
  return self;
}
- (BOOL)isFinishing { return self.state == SFSpeechRecognitionTaskStateFinishing; }
- (SFSpeechRecognitionTaskState)state { @synchronized(self) { return _state; } }
- (BOOL)isCancelled { @synchronized(self) { return _cancelled; } }
- (NSError *)error { @synchronized(self) { return _error; } }
- (void)finish {
  @synchronized(self) { if (_state < SFSpeechRecognitionTaskStateFinishing) _state = SFSpeechRecognitionTaskStateFinishing; }
}
- (void)cancel {
  @synchronized(self) {
    if (_state >= SFSpeechRecognitionTaskStateCanceling) return;
    _state = SFSpeechRecognitionTaskStateCanceling;
    _cancelled = YES;
  }
}
- (void)_apxEnd:(NSError *)error {
  id<SFSpeechRecognitionTaskDelegate> d = _delegate;
  void (^handler)(SFSpeechRecognitionResult *, NSError *) = _handler;
  BOOL cancelled;
  @synchronized(self) {
    cancelled = _cancelled;
    _state = SFSpeechRecognitionTaskStateCompleted;
    _error = error;
  }
  _delegate = nil;
  _handler = nil;
  if (cancelled && [d respondsToSelector:@selector(speechRecognitionTaskWasCancelled:)]) [d speechRecognitionTaskWasCancelled:self];
  if ([d respondsToSelector:@selector(speechRecognitionTask:didFinishSuccessfully:)]) [d speechRecognitionTask:self didFinishSuccessfully:NO];
  if (handler) handler(nil, error);
}
@end

@implementation SFSpeechRecognizer
// UNDOCUMENTED: which languages. An app that asks finds the phone's own and English.
+ (NSSet *)supportedLocales {
  return [NSSet setWithObjects:[NSLocale localeWithLocaleIdentifier:NSLocale.preferredLanguages.firstObject ?: @"en-US"], [NSLocale localeWithLocaleIdentifier:@"en-US"], nil];
}
+ (SFSpeechRecognizerAuthorizationStatus)authorizationStatus {
  NSInteger a = ApxPermission(@"speech");
  return !a ? SFSpeechRecognizerAuthorizationStatusNotDetermined : a > 0 ? SFSpeechRecognizerAuthorizationStatusAuthorized : SFSpeechRecognizerAuthorizationStatusDenied;
}
+ (void)requestAuthorization:(void (^)(SFSpeechRecognizerAuthorizationStatus))handler {
  // UNDOCUMENTED: the words of the question.
  ApxPermissionAskSimple(@"speech", @"NSSpeechRecognitionUsageDescription", @"Access Speech Recognition", ^(NSInteger answer) {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ handler(self.authorizationStatus); });
  });
}
- (instancetype)init { return [self initWithLocale:[NSLocale localeWithLocaleIdentifier:NSLocale.preferredLanguages.firstObject ?: @"en-US"]]; }
- (instancetype)initWithLocale:(NSLocale *)locale {
  if ((self = [super init])) {
    _locale = [locale copy];
    _queue = NSOperationQueue.mainQueue;
  }
  return self;
}
- (BOOL)isAvailable {
  apx_gap("Speech: recognizing speech (the recognizer is not available)");
  return NO;
}
- (SFSpeechRecognitionTask *)_apxBegin:(SFSpeechRecognitionTask *)task {
  BOOL may = SFSpeechRecognizer.authorizationStatus == SFSpeechRecognizerAuthorizationStatusAuthorized;
  if (self.available) return task;
  // UNDOCUMENTED: the numbers and the texts of both.
  NSError *error = failure(SFSpeechErrorCodeInternalServiceError, may ? @"The speech recognizer is not available." : @"The app may not use speech recognition.");
  [_queue addOperationWithBlock:^{ [task _apxEnd:error]; }];
  return task;
}
- (SFSpeechRecognitionTask *)recognitionTaskWithRequest:(SFSpeechRecognitionRequest *)request resultHandler:(void (^)(SFSpeechRecognitionResult *, NSError *))handler {
  return [self _apxBegin:[[SFSpeechRecognitionTask alloc] _initApxDelegate:nil handler:handler]];
}
- (SFSpeechRecognitionTask *)recognitionTaskWithRequest:(SFSpeechRecognitionRequest *)request delegate:(id<SFSpeechRecognitionTaskDelegate>)delegate {
  return [self _apxBegin:[[SFSpeechRecognitionTask alloc] _initApxDelegate:delegate handler:nil]];
}
@end
