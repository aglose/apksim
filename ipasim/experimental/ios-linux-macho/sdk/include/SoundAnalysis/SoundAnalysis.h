// What Apple's documentation says of SoundAnalysis (https://developer.apple.com/documentation/soundanalysis) for Objective-C. There is no classifier here: no request can be made.
#ifndef APX_SOUNDANALYSIS_H
#define APX_SOUNDANALYSIS_H
#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@class MLModel;
FOUNDATION_EXPORT NSString *const SNErrorDomain;
typedef NS_ERROR_ENUM(SNErrorDomain, SNErrorCode) {  // UNDOCUMENTED: the numbers
  SNErrorCodeUnknownError = 1, SNErrorCodeOperationFailed, SNErrorCodeInvalidFormat, SNErrorCodeInvalidModel, SNErrorCodeInvalidFile,
};
@protocol SNRequest <NSObject>
@end
@protocol SNResult <NSObject>
@end
@protocol SNResultsObserving <NSObject>
- (void)request:(id<SNRequest>)request didProduceResult:(id<SNResult>)result NS_SWIFT_NAME(request(_:didProduce:));
@optional
- (void)request:(id<SNRequest>)request didFailWithError:(NSError *)error;
- (void)requestDidComplete:(id<SNRequest>)request;
@end
typedef NS_ENUM(NSInteger, SNTimeDurationConstraintType) { SNTimeDurationConstraintTypeEnumerated = 1, SNTimeDurationConstraintTypeRange };  // UNDOCUMENTED: the numbers
NS_REFINED_FOR_SWIFT
@interface SNTimeDurationConstraint : NSObject
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithEnumeratedDurations:(NSArray<NSValue *> *)enumeratedDurations;
- (instancetype)initWithDurationRange:(CMTimeRange)durationRange;
@property (assign, readonly) SNTimeDurationConstraintType type;
@property (strong, readonly) NSArray<NSValue *> *enumeratedDurations;
@property (assign, readonly) CMTimeRange durationRange;
@end
typedef NSString *SNClassifierIdentifier NS_TYPED_ENUM;
FOUNDATION_EXPORT SNClassifierIdentifier const SNClassifierIdentifierVersion1;
@interface SNClassifySoundRequest : NSObject <SNRequest>
- (instancetype)init NS_UNAVAILABLE;
- (nullable instancetype)initWithMLModel:(MLModel *)mlModel error:(NSError **)error;
- (nullable instancetype)initWithClassifierIdentifier:(SNClassifierIdentifier)classifierIdentifier error:(NSError **)error;
@property (assign, readwrite) double overlapFactor;
@property (assign, readwrite) CMTime windowDuration;
@property (readonly) SNTimeDurationConstraint *windowDurationConstraint NS_REFINED_FOR_SWIFT;
@property (copy, readonly) NSArray<NSString *> *knownClassifications;
@end
@interface SNClassification : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (copy, readonly) NSString *identifier;
@property (assign, readonly) double confidence;
@end
@interface SNClassificationResult : NSObject <SNResult>
- (instancetype)init NS_UNAVAILABLE;
@property (copy, readonly) NSArray<SNClassification *> *classifications;
@property (readonly) CMTimeRange timeRange;
- (nullable SNClassification *)classificationForIdentifier:(NSString *)identifier NS_SWIFT_NAME(classification(forIdentifier:));
@end
@interface SNAudioStreamAnalyzer : NSObject
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithFormat:(AVAudioFormat *)format;
- (BOOL)addRequest:(id<SNRequest>)request withObserver:(id<SNResultsObserving>)observer error:(NSError **)error NS_SWIFT_NAME(add(_:withObserver:));
- (void)removeRequest:(id<SNRequest>)request;
- (void)removeAllRequests;
- (void)analyzeAudioBuffer:(AVAudioBuffer *)audioBuffer atAudioFramePosition:(AVAudioFramePosition)audioFramePosition;
- (void)completeAnalysis;
@end
@interface SNAudioFileAnalyzer : NSObject
- (instancetype)init NS_UNAVAILABLE;
- (nullable instancetype)initWithURL:(NSURL *)url error:(NSError **)error;
- (BOOL)addRequest:(id<SNRequest>)request withObserver:(id<SNResultsObserving>)observer error:(NSError **)error NS_SWIFT_NAME(add(_:withObserver:));
- (void)removeRequest:(id<SNRequest>)request;
- (void)removeAllRequests;
- (void)analyze;
- (void)analyzeWithCompletionHandler:(void (^_Nullable)(BOOL didReachEndOfFile))completionHandler;
- (void)cancelAnalysis;
@end
NS_ASSUME_NONNULL_END
#endif
