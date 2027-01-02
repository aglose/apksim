// What Apple's documentation says of Speech (https://developer.apple.com/documentation/speech) for Objective-C. Nothing here understands speech: a recognizer can be made, and
// says that it is not available.
#ifndef APX_SPEECH_H
#define APX_SPEECH_H
#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
// UNDOCUMENTED: the numbers of these enumerations.
typedef NS_ENUM(NSInteger, SFSpeechRecognizerAuthorizationStatus) {
  SFSpeechRecognizerAuthorizationStatusNotDetermined, SFSpeechRecognizerAuthorizationStatusDenied, SFSpeechRecognizerAuthorizationStatusRestricted, SFSpeechRecognizerAuthorizationStatusAuthorized,
};
typedef NS_ENUM(NSInteger, SFSpeechRecognitionTaskState) {
  SFSpeechRecognitionTaskStateStarting, SFSpeechRecognitionTaskStateRunning, SFSpeechRecognitionTaskStateFinishing, SFSpeechRecognitionTaskStateCanceling, SFSpeechRecognitionTaskStateCompleted,
};
typedef NS_ENUM(NSInteger, SFSpeechRecognitionTaskHint) {
  SFSpeechRecognitionTaskHintUnspecified, SFSpeechRecognitionTaskHintDictation, SFSpeechRecognitionTaskHintSearch, SFSpeechRecognitionTaskHintConfirmation,
};
FOUNDATION_EXPORT NSErrorDomain const SFSpeechErrorDomain;
typedef NS_ERROR_ENUM(SFSpeechErrorDomain, SFSpeechErrorCode) {
  SFSpeechErrorCodeInternalServiceError = 1, SFSpeechErrorCodeAudioReadFailed, SFSpeechErrorCodeAudioDisordered, SFSpeechErrorCodeUnexpectedAudioFormat, SFSpeechErrorCodeNoModel,
  SFSpeechErrorCodeIncompatibleAudioFormats, SFSpeechErrorCodeAssetLocaleNotAllocated, SFSpeechErrorCodeTooManyAssetLocalesAllocated, SFSpeechErrorCodeCannotAllocateUnsupportedLocale,
  SFSpeechErrorCodeTimeout, SFSpeechErrorCodeInsufficientResources, SFSpeechErrorCodeModuleOutputFailed, SFSpeechErrorCodeCannotConfigureAudioSystem,
  SFSpeechErrorCodeUndefinedTemplateClassName, SFSpeechErrorCodeMalformedSupplementalModel, SFSpeechErrorCodeMissingParameter,
};
@class SFSpeechRecognizer, SFSpeechRecognitionTask;

// ---- What a recognizer would give: no instance comes from here ----
@interface SFAcousticFeature : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, copy, readonly) NSArray<NSNumber *> *acousticFeatureValuePerFrame;
@property (nonatomic, readonly) NSTimeInterval frameDuration;
@end
@interface SFVoiceAnalytics : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, copy, readonly) SFAcousticFeature *jitter, *shimmer, *pitch, *voicing;
@end
@interface SFTranscriptionSegment : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, copy, readonly) NSString *substring;
@property (nonatomic, readonly) NSRange substringRange;
@property (nonatomic, readonly) NSTimeInterval timestamp, duration;
@property (nonatomic, readonly) float confidence;
@property (nonatomic, readonly) NSArray<NSString *> *alternativeSubstrings;
@property (nonatomic, readonly, nullable) SFVoiceAnalytics *voiceAnalytics;
@end
@interface SFTranscription : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, copy, readonly) NSString *formattedString;
@property (nonatomic, copy, readonly) NSArray<SFTranscriptionSegment *> *segments;
@property (nonatomic, readonly) double speakingRate;
@property (nonatomic, readonly) NSTimeInterval averagePauseDuration;
@end
@interface SFSpeechRecognitionMetadata : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly) double speakingRate;
@property (nonatomic, readonly) NSTimeInterval averagePauseDuration, speechStartTimestamp, speechDuration;
@property (nonatomic, readonly, nullable) SFVoiceAnalytics *voiceAnalytics;
@end
@interface SFSpeechRecognitionResult : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, copy, readonly) SFTranscription *bestTranscription;
@property (nonatomic, copy, readonly) NSArray<SFTranscription *> *transcriptions;
@property (nonatomic, readonly, nullable) SFSpeechRecognitionMetadata *speechRecognitionMetadata;
@property (nonatomic, readonly, getter=isFinal) BOOL final;
@end

// ---- What an app asks for ----
NS_SWIFT_NAME(SFSpeechLanguageModel.Configuration)
@interface SFSpeechLanguageModelConfiguration : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithLanguageModel:(NSURL *)languageModel;
- (instancetype)initWithLanguageModel:(NSURL *)languageModel vocabulary:(nullable NSURL *)vocabulary;
- (instancetype)initWithLanguageModel:(NSURL *)languageModel vocabulary:(nullable NSURL *)vocabulary weight:(nullable NSNumber *)weight;
@property (nonatomic, copy, readonly) NSURL *languageModel;
@property (nonatomic, copy, readonly, nullable) NSURL *vocabulary;
@property (nonatomic, copy, readonly, nullable) NSNumber *weight;
@end
@interface SFSpeechLanguageModel : NSObject
+ (void)prepareCustomLanguageModelForUrl:(NSURL *)asset configuration:(SFSpeechLanguageModelConfiguration *)configuration completion:(void (^)(NSError *_Nullable error))completion;
+ (void)prepareCustomLanguageModelForUrl:(NSURL *)asset configuration:(SFSpeechLanguageModelConfiguration *)configuration ignoresCache:(BOOL)ignoresCache
                              completion:(void (^)(NSError *_Nullable error))completion;
+ (void)prepareCustomLanguageModelForUrl:(NSURL *)asset clientIdentifier:(NSString *)clientIdentifier configuration:(SFSpeechLanguageModelConfiguration *)configuration
                              completion:(void (^)(NSError *_Nullable error))completion;
+ (void)prepareCustomLanguageModelForUrl:(NSURL *)asset clientIdentifier:(NSString *)clientIdentifier configuration:(SFSpeechLanguageModelConfiguration *)configuration
                            ignoresCache:(BOOL)ignoresCache completion:(void (^)(NSError *_Nullable error))completion;
@end
@interface SFSpeechRecognitionRequest : NSObject
@property (nonatomic) SFSpeechRecognitionTaskHint taskHint;
@property (nonatomic) BOOL shouldReportPartialResults, requiresOnDeviceRecognition, addsPunctuation;
@property (nonatomic, copy) NSArray<NSString *> *contextualStrings;
@property (nonatomic, copy, nullable) NSString *interactionIdentifier;
@property (nonatomic, copy, nullable) SFSpeechLanguageModelConfiguration *customizedLanguageModel;
@end
@interface SFSpeechURLRecognitionRequest : SFSpeechRecognitionRequest
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithURL:(NSURL *)URL NS_DESIGNATED_INITIALIZER;
@property (nonatomic, copy, readonly) NSURL *URL;
@end
@interface SFSpeechAudioBufferRecognitionRequest : SFSpeechRecognitionRequest  // what is appended goes nowhere
@property (nonatomic, readonly) AVAudioFormat *nativeAudioFormat;
- (void)appendAudioPCMBuffer:(AVAudioPCMBuffer *)audioPCMBuffer;
- (void)appendAudioSampleBuffer:(CMSampleBufferRef)sampleBuffer;
- (void)endAudio;
@end
@protocol SFSpeechRecognitionTaskDelegate <NSObject>
@optional
- (void)speechRecognitionDidDetectSpeech:(SFSpeechRecognitionTask *)task;
- (void)speechRecognitionTask:(SFSpeechRecognitionTask *)task didHypothesizeTranscription:(SFTranscription *)transcription;
- (void)speechRecognitionTask:(SFSpeechRecognitionTask *)task didFinishRecognition:(SFSpeechRecognitionResult *)recognitionResult;
- (void)speechRecognitionTaskFinishedReadingAudio:(SFSpeechRecognitionTask *)task;
- (void)speechRecognitionTaskWasCancelled:(SFSpeechRecognitionTask *)task;
- (void)speechRecognitionTask:(SFSpeechRecognitionTask *)task didFinishSuccessfully:(BOOL)successfully;
- (void)speechRecognitionTask:(SFSpeechRecognitionTask *)task didProcessAudioDuration:(NSTimeInterval)duration;
@end
@interface SFSpeechRecognitionTask : NSObject
@property (nonatomic, readonly) SFSpeechRecognitionTaskState state;
@property (nonatomic, readonly, getter=isFinishing) BOOL finishing;
@property (nonatomic, readonly, getter=isCancelled) BOOL cancelled;
@property (nonatomic, copy, readonly, nullable) NSError *error;
- (void)finish;
- (void)cancel;
@end
@protocol SFSpeechRecognizerDelegate <NSObject>
@optional
- (void)speechRecognizer:(SFSpeechRecognizer *)speechRecognizer availabilityDidChange:(BOOL)available;
@end
@interface SFSpeechRecognizer : NSObject
+ (NSSet<NSLocale *> *)supportedLocales;
+ (SFSpeechRecognizerAuthorizationStatus)authorizationStatus;
+ (void)requestAuthorization:(void (^)(SFSpeechRecognizerAuthorizationStatus status))handler;
- (nullable instancetype)init;
- (nullable instancetype)initWithLocale:(NSLocale *)locale NS_DESIGNATED_INITIALIZER;
@property (nonatomic, readonly, getter=isAvailable) BOOL available;
@property (nonatomic, copy, readonly) NSLocale *locale;
@property (nonatomic) BOOL supportsOnDeviceRecognition;
@property (nonatomic, weak, nullable) id<SFSpeechRecognizerDelegate> delegate;
@property (nonatomic) SFSpeechRecognitionTaskHint defaultTaskHint;
@property (nonatomic, strong) NSOperationQueue *queue;
- (SFSpeechRecognitionTask *)recognitionTaskWithRequest:(SFSpeechRecognitionRequest *)request resultHandler:(void (^)(SFSpeechRecognitionResult *_Nullable result, NSError *_Nullable error))resultHandler;
- (SFSpeechRecognitionTask *)recognitionTaskWithRequest:(SFSpeechRecognitionRequest *)request delegate:(id<SFSpeechRecognitionTaskDelegate>)delegate;
@end
NS_ASSUME_NONNULL_END
#endif
