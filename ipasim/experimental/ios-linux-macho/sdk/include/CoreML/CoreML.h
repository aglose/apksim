// What Apple's documentation says of Core ML (https://developer.apple.com/documentation/coreml), without collections of models, plans of what runs where and
// the structure of a model. UNDOCUMENTED: the numbers, which are in the order of the documentation; those of array types are the ones of the published model format.
#ifndef APX_COREML_H
#define APX_COREML_H
#import <CoreGraphics/CoreGraphics.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <ImageIO/CGImageProperties.h>
@protocol MTLDevice, MTLCommandBuffer, MTLTexture;
@class MLMultiArray, MLSequence, MLFeatureValue, MLImageConstraint, MLParameterKey, MLParameterDescription;
NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const MLModelErrorDomain;
typedef NS_ERROR_ENUM(MLModelErrorDomain, MLModelError) {
  MLModelErrorGeneric = 0, MLModelErrorFeatureType, MLModelErrorIO, MLModelErrorCustomLayer, MLModelErrorCustomModel, MLModelErrorUpdate, MLModelErrorParameters, MLModelErrorModelDecryptionKeyFetch,
  MLModelErrorModelDecryption, MLModelErrorModelCollection, MLModelErrorPredictionCancelled
};

// ---- Values ----
typedef NS_ENUM(NSInteger, MLFeatureType) {
  MLFeatureTypeInvalid = 0, MLFeatureTypeInt64, MLFeatureTypeDouble, MLFeatureTypeString, MLFeatureTypeImage, MLFeatureTypeMultiArray, MLFeatureTypeDictionary, MLFeatureTypeSequence, MLFeatureTypeState
};
typedef NS_ENUM(NSInteger, MLMultiArrayDataType) {
  MLMultiArrayDataTypeDouble = 65600, MLMultiArrayDataTypeFloat64 = MLMultiArrayDataTypeDouble, MLMultiArrayDataTypeFloat32 = 65568, MLMultiArrayDataTypeFloat = MLMultiArrayDataTypeFloat32,
  MLMultiArrayDataTypeFloat16 = 65552, MLMultiArrayDataTypeInt32 = 131104, MLMultiArrayDataTypeInt8 = 131080
};
@interface MLMultiArray : NSObject <NSSecureCoding>
@property (readonly, nonatomic) void *dataPointer NS_SWIFT_NAME(dataPointer);
@property (readonly, nonatomic) MLMultiArrayDataType dataType;
@property (readonly, nonatomic) NSArray<NSNumber *> *shape;
@property (readonly, nonatomic) NSArray<NSNumber *> *strides;
@property (readonly, nonatomic) NSInteger count;
@property (readonly, nonatomic, nullable) CVPixelBufferRef pixelBuffer;
- (nullable instancetype)initWithShape:(NSArray<NSNumber *> *)shape dataType:(MLMultiArrayDataType)dataType error:(NSError **)error;
- (nullable instancetype)initWithDataPointer:(void *)dataPointer shape:(NSArray<NSNumber *> *)shape dataType:(MLMultiArrayDataType)dataType strides:(NSArray<NSNumber *> *)strides
                                 deallocator:(void (^_Nullable)(void *bytes))deallocator error:(NSError **)error;
- (instancetype)initWithPixelBuffer:(CVPixelBufferRef)pixelBuffer shape:(NSArray<NSNumber *> *)shape;
+ (instancetype)multiArrayByConcatenatingMultiArrays:(NSArray<MLMultiArray *> *)multiArrays alongAxis:(NSInteger)axis dataType:(MLMultiArrayDataType)dataType NS_SWIFT_NAME(init(concatenating:axis:dataType:));
- (NSNumber *)objectAtIndexedSubscript:(NSInteger)idx;
- (NSNumber *)objectForKeyedSubscript:(NSArray<NSNumber *> *)key;
- (void)setObject:(NSNumber *)obj atIndexedSubscript:(NSInteger)idx;
- (void)setObject:(NSNumber *)obj forKeyedSubscript:(NSArray<NSNumber *> *)key;
- (void)getBytesWithHandler:(void (NS_NOESCAPE ^)(const void *bytes, NSInteger size))handler NS_REFINED_FOR_SWIFT;
- (void)getMutableBytesWithHandler:(void (NS_NOESCAPE ^)(void *mutableBytes, NSInteger size, NSArray<NSNumber *> *strides))handler NS_REFINED_FOR_SWIFT;
- (void)transferToMultiArray:(MLMultiArray *)destinationMultiArray NS_SWIFT_NAME(transfer(to:));
@end
@interface MLSequence : NSObject <NSSecureCoding>
@property (readonly, nonatomic) MLFeatureType type;
@property (readonly, nonatomic) NSArray<NSString *> *stringValues;
@property (readonly, nonatomic) NSArray<NSNumber *> *int64Values;
+ (instancetype)emptySequenceWithType:(MLFeatureType)type NS_SWIFT_NAME(init(empty:));
+ (instancetype)sequenceWithStringArray:(NSArray<NSString *> *)stringValues NS_SWIFT_NAME(init(strings:));
+ (instancetype)sequenceWithInt64Array:(NSArray<NSNumber *> *)int64Values NS_SWIFT_NAME(init(int64s:));
@end
typedef NSString *MLFeatureValueImageOption NS_TYPED_ENUM NS_SWIFT_NAME(MLFeatureValue.ImageOption);
FOUNDATION_EXPORT MLFeatureValueImageOption const MLFeatureValueImageOptionCropRect;
FOUNDATION_EXPORT MLFeatureValueImageOption const MLFeatureValueImageOptionCropAndScale;  // the number of a VNImageCropAndScaleOption
@interface MLFeatureValue : NSObject <NSCopying, NSSecureCoding>
@property (readonly, nonatomic) MLFeatureType type;
@property (readonly, nonatomic, getter=isUndefined) BOOL undefined;
@property (readonly, nonatomic) int64_t int64Value;
@property (readonly, nonatomic) double doubleValue;
@property (readonly, copy, nonatomic) NSString *stringValue;
@property (readonly, nonatomic, nullable) MLMultiArray *multiArrayValue;
@property (readonly, nonatomic) NSDictionary<id, NSNumber *> *dictionaryValue;
@property (readonly, nonatomic, nullable) CVPixelBufferRef imageBufferValue;
@property (readonly, nonatomic, nullable) MLSequence *sequenceValue;
+ (instancetype)featureValueWithInt64:(int64_t)value NS_SWIFT_NAME(init(int64:));
+ (instancetype)featureValueWithDouble:(double)value NS_SWIFT_NAME(init(double:));
+ (instancetype)featureValueWithString:(NSString *)value NS_SWIFT_NAME(init(string:));
+ (instancetype)featureValueWithMultiArray:(MLMultiArray *)value NS_SWIFT_NAME(init(multiArray:));
+ (instancetype)featureValueWithPixelBuffer:(CVPixelBufferRef)value NS_SWIFT_NAME(init(pixelBuffer:));
+ (instancetype)featureValueWithSequence:(MLSequence *)sequence NS_SWIFT_NAME(init(sequence:));
+ (nullable instancetype)featureValueWithDictionary:(NSDictionary<id, NSNumber *> *)value error:(NSError **)error NS_SWIFT_NAME(init(dictionary:));
+ (instancetype)undefinedFeatureValueWithType:(MLFeatureType)type NS_SWIFT_NAME(init(undefined:));
+ (nullable instancetype)featureValueWithCGImage:(CGImageRef)cgImage pixelsWide:(NSInteger)pixelsWide pixelsHigh:(NSInteger)pixelsHigh pixelFormatType:(OSType)pixelFormatType
                                         options:(nullable NSDictionary<MLFeatureValueImageOption, id> *)options error:(NSError **)error NS_SWIFT_NAME(init(cgImage:pixelsWide:pixelsHigh:pixelFormatType:options:));
+ (nullable instancetype)featureValueWithCGImage:(CGImageRef)cgImage constraint:(MLImageConstraint *)constraint options:(nullable NSDictionary<MLFeatureValueImageOption, id> *)options
                                           error:(NSError **)error NS_SWIFT_NAME(init(cgImage:constraint:options:));
+ (nullable instancetype)featureValueWithCGImage:(CGImageRef)cgImage orientation:(CGImagePropertyOrientation)orientation pixelsWide:(NSInteger)pixelsWide pixelsHigh:(NSInteger)pixelsHigh
                                 pixelFormatType:(OSType)pixelFormatType options:(nullable NSDictionary<MLFeatureValueImageOption, id> *)options error:(NSError **)error
    NS_SWIFT_NAME(init(cgImage:orientation:pixelsWide:pixelsHigh:pixelFormatType:options:));
+ (nullable instancetype)featureValueWithCGImage:(CGImageRef)cgImage orientation:(CGImagePropertyOrientation)orientation constraint:(MLImageConstraint *)constraint
                                         options:(nullable NSDictionary<MLFeatureValueImageOption, id> *)options error:(NSError **)error NS_SWIFT_NAME(init(cgImage:orientation:constraint:options:));
+ (nullable instancetype)featureValueWithImageAtURL:(NSURL *)url pixelsWide:(NSInteger)pixelsWide pixelsHigh:(NSInteger)pixelsHigh pixelFormatType:(OSType)pixelFormatType
                                            options:(nullable NSDictionary<MLFeatureValueImageOption, id> *)options error:(NSError **)error NS_SWIFT_NAME(init(imageAt:pixelsWide:pixelsHigh:pixelFormatType:options:));
+ (nullable instancetype)featureValueWithImageAtURL:(NSURL *)url constraint:(MLImageConstraint *)constraint options:(nullable NSDictionary<MLFeatureValueImageOption, id> *)options
                                              error:(NSError **)error NS_SWIFT_NAME(init(imageAt:constraint:options:));
+ (nullable instancetype)featureValueWithImageAtURL:(NSURL *)url orientation:(CGImagePropertyOrientation)orientation pixelsWide:(NSInteger)pixelsWide pixelsHigh:(NSInteger)pixelsHigh
                                    pixelFormatType:(OSType)pixelFormatType options:(nullable NSDictionary<MLFeatureValueImageOption, id> *)options error:(NSError **)error
    NS_SWIFT_NAME(init(imageAt:orientation:pixelsWide:pixelsHigh:pixelFormatType:options:));
+ (nullable instancetype)featureValueWithImageAtURL:(NSURL *)url orientation:(CGImagePropertyOrientation)orientation constraint:(MLImageConstraint *)constraint
                                            options:(nullable NSDictionary<MLFeatureValueImageOption, id> *)options error:(NSError **)error NS_SWIFT_NAME(init(imageAt:orientation:constraint:options:));
- (BOOL)isEqualToFeatureValue:(MLFeatureValue *)value NS_SWIFT_NAME(isEqual(to:));
@end

// ---- Providers ----
@protocol MLFeatureProvider
@property (readonly, nonatomic) NSSet<NSString *> *featureNames;
- (nullable MLFeatureValue *)featureValueForName:(NSString *)featureName NS_SWIFT_NAME(featureValue(for:));
@end
@interface MLDictionaryFeatureProvider : NSObject <MLFeatureProvider, NSFastEnumeration, NSSecureCoding>
@property (readonly, nonatomic) NSDictionary<NSString *, MLFeatureValue *> *dictionary;
- (nullable instancetype)initWithDictionary:(NSDictionary<NSString *, id> *)dictionary error:(NSError **)error;
- (nullable MLFeatureValue *)objectForKeyedSubscript:(NSString *)featureName;
@end
@protocol MLBatchProvider
@property (readonly, nonatomic) NSInteger count;
- (id<MLFeatureProvider>)featuresAtIndex:(NSInteger)index NS_SWIFT_NAME(features(at:));
@end
@interface MLArrayBatchProvider : NSObject <MLBatchProvider>
@property (readonly, nonatomic) NSArray<id<MLFeatureProvider>> *array;
- (instancetype)initWithFeatureProviderArray:(NSArray<id<MLFeatureProvider>> *)array NS_SWIFT_NAME(init(array:));
- (nullable instancetype)initWithDictionary:(NSDictionary<NSString *, NSArray *> *)dictionary error:(NSError **)error;
@end

// ---- What a model takes and gives ----
typedef NS_ENUM(NSInteger, MLImageSizeConstraintType) { MLImageSizeConstraintTypeUnspecified = 0, MLImageSizeConstraintTypeEnumerated, MLImageSizeConstraintTypeRange };
@interface MLImageSize : NSObject <NSSecureCoding>
@property (readonly, nonatomic) NSInteger pixelsWide, pixelsHigh;
@end
@interface MLImageSizeConstraint : NSObject <NSSecureCoding>
@property (readonly, nonatomic) MLImageSizeConstraintType type;
@property (readonly, nonatomic) NSRange pixelsWideRange, pixelsHighRange;
@property (readonly, nonatomic) NSArray<MLImageSize *> *enumeratedImageSizes;
@end
@interface MLImageConstraint : NSObject <NSSecureCoding>
@property (readonly, nonatomic) NSInteger pixelsHigh, pixelsWide;
@property (readonly, nonatomic) OSType pixelFormatType;
@property (readonly, nonatomic) MLImageSizeConstraint *sizeConstraint;
@end
typedef NS_ENUM(NSInteger, MLMultiArrayShapeConstraintType) { MLMultiArrayShapeConstraintTypeUnspecified = 0, MLMultiArrayShapeConstraintTypeEnumerated, MLMultiArrayShapeConstraintTypeRange };
@interface MLMultiArrayShapeConstraint : NSObject <NSSecureCoding>
@property (readonly, nonatomic) MLMultiArrayShapeConstraintType type;
@property (readonly, nonatomic) NSArray<NSValue *> *sizeRangeForDimension;
@property (readonly, nonatomic) NSArray<NSArray<NSNumber *> *> *enumeratedShapes;
@end
@interface MLMultiArrayConstraint : NSObject <NSSecureCoding>
@property (readonly, nonatomic) NSArray<NSNumber *> *shape;
@property (readonly, nonatomic) MLMultiArrayDataType dataType;
@property (readonly, nonatomic) MLMultiArrayShapeConstraint *shapeConstraint;
@end
@interface MLDictionaryConstraint : NSObject <NSSecureCoding>
@property (readonly, nonatomic) MLFeatureType keyType;
@end
@interface MLStateConstraint : NSObject <NSSecureCoding>
@property (readonly, nonatomic) NSArray<NSNumber *> *bufferShape NS_REFINED_FOR_SWIFT;
@property (readonly, nonatomic) MLMultiArrayDataType dataType;
@end
@class MLSequenceConstraint;
@interface MLFeatureDescription : NSObject <NSCopying, NSSecureCoding>
@property (readonly, copy, nonatomic) NSString *name;
@property (readonly, nonatomic) MLFeatureType type;
@property (readonly, nonatomic, getter=isOptional) BOOL optional;
@property (readonly, nonatomic, nullable) MLMultiArrayConstraint *multiArrayConstraint;
@property (readonly, nonatomic, nullable) MLImageConstraint *imageConstraint;
@property (readonly, nonatomic, nullable) MLDictionaryConstraint *dictionaryConstraint;
@property (readonly, nonatomic, nullable) MLSequenceConstraint *sequenceConstraint;
@property (readonly, nonatomic, nullable) MLStateConstraint *stateConstraint;
- (BOOL)isAllowedValue:(MLFeatureValue *)value;
@end
@interface MLSequenceConstraint : NSObject <NSCopying, NSSecureCoding>
@property (readonly, nonatomic) MLFeatureDescription *valueDescription;
@property (readonly, nonatomic) NSRange countRange;
@end
@interface MLNumericConstraint : NSObject <NSSecureCoding>
@property (readonly, nonatomic) NSNumber *minNumber, *maxNumber;
@property (readonly, nonatomic, nullable) NSSet<NSNumber *> *enumeratedNumbers;
@end
@interface MLKey : NSObject <NSCopying, NSSecureCoding>
@property (readonly) NSString *name;
@property (readonly, nullable) NSString *scope;
@end
@interface MLParameterKey : MLKey
@property (class, readonly, nonatomic) MLParameterKey *learningRate, *momentum, *miniBatchSize, *beta1, *beta2, *eps, *epochs, *shuffle, *seed, *numberOfNeighbors, *linkedModelFileName, *linkedModelSearchPath,
    *weights, *biases;
- (MLParameterKey *)scopedTo:(NSString *)scope;
@end
@interface MLMetricKey : MLKey
@property (class, readonly, nonatomic) MLMetricKey *lossValue, *epochIndex, *miniBatchIndex;
@end
@interface MLParameterDescription : NSObject <NSSecureCoding>
@property (readonly, nonatomic) MLParameterKey *key;
@property (readonly, nonatomic) id defaultValue;
@property (readonly, nonatomic, nullable) MLNumericConstraint *numericConstraint;
@end
typedef NSString *MLModelMetadataKey NS_TYPED_ENUM;
FOUNDATION_EXPORT MLModelMetadataKey const MLModelDescriptionKey, MLModelVersionStringKey, MLModelAuthorKey, MLModelLicenseKey, MLModelCreatorDefinedKey;
@interface MLModelDescription : NSObject <NSSecureCoding>
@property (readonly, nonatomic) NSDictionary<NSString *, MLFeatureDescription *> *inputDescriptionsByName, *outputDescriptionsByName, *trainingInputDescriptionsByName, *stateDescriptionsByName;
@property (readonly, copy, nonatomic, nullable) NSString *predictedFeatureName, *predictedProbabilitiesName;
@property (readonly, nonatomic) NSDictionary<MLModelMetadataKey, id> *metadata;
@property (readonly, copy, nonatomic, nullable) NSArray *classLabels;
@property (readonly, nonatomic) BOOL isUpdatable;
@property (readonly, nonatomic) NSDictionary<MLParameterKey *, MLParameterDescription *> *parameterDescriptionsByKey;
@end

// ---- Models ----
typedef NS_ENUM(NSInteger, MLComputeUnits) { MLComputeUnitsCPUOnly = 0, MLComputeUnitsCPUAndGPU, MLComputeUnitsAll, MLComputeUnitsCPUAndNeuralEngine };
typedef NS_ENUM(NSInteger, MLReshapeFrequencyHint) { MLReshapeFrequencyHintFrequent = 0, MLReshapeFrequencyHintInfrequent };
typedef NS_ENUM(NSInteger, MLSpecializationStrategy) { MLSpecializationStrategyDefault = 0, MLSpecializationStrategyFastPrediction };
NS_REFINED_FOR_SWIFT
@interface MLOptimizationHints : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic) MLReshapeFrequencyHint reshapeFrequency;
@property (nonatomic) MLSpecializationStrategy specializationStrategy;
@end
@interface MLModelConfiguration : NSObject <NSCopying, NSSecureCoding>
@property (copy, nullable) NSString *modelDisplayName;
@property MLComputeUnits computeUnits;
@property BOOL allowLowPrecisionAccumulationOnGPU;
@property (strong, nullable) id<MTLDevice> preferredMetalDevice;
@property (strong, nullable) NSDictionary<MLParameterKey *, id> *parameters;
@property (copy, nullable) NSString *functionName;
@property (copy) MLOptimizationHints *optimizationHints NS_REFINED_FOR_SWIFT;
@end
@interface MLPredictionOptions : NSObject
@property BOOL usesCPUOnly;
@property (copy) NSDictionary<NSString *, id> *outputBackings;
@end
@protocol MLComputeDeviceProtocol <NSObject>
@end
@interface MLCPUComputeDevice : NSObject <MLComputeDeviceProtocol>
@end
@interface MLGPUComputeDevice : NSObject <MLComputeDeviceProtocol>
@property (readonly, strong, nonatomic) id<MTLDevice> metalDevice;
@end
@interface MLNeuralEngineComputeDevice : NSObject <MLComputeDeviceProtocol>
@property (readonly, nonatomic) NSInteger totalCoreCount;
@end
FOUNDATION_EXPORT NSArray<id<MLComputeDeviceProtocol>> *MLAllComputeDevices(void) NS_REFINED_FOR_SWIFT;
@interface MLModelAsset : NSObject
+ (nullable instancetype)modelAssetWithSpecificationData:(NSData *)specificationData error:(NSError **)error NS_SWIFT_NAME(init(specification:));
+ (nullable instancetype)modelAssetWithSpecificationData:(NSData *)specificationData blobMapping:(NSDictionary<NSURL *, NSData *> *)blobMapping error:(NSError **)error NS_SWIFT_NAME(init(specification:blobMapping:));
+ (nullable instancetype)modelAssetWithURL:(NSURL *)compiledModelURL error:(NSError **)error NS_SWIFT_NAME(init(url:));
- (void)modelDescriptionWithCompletionHandler:(void (^)(MLModelDescription *_Nullable modelDescription, NSError *_Nullable error))handler NS_SWIFT_NAME(modelDescription(completionHandler:));
- (void)modelDescriptionOfFunctionNamed:(NSString *)functionName completionHandler:(void (^)(MLModelDescription *_Nullable modelDescription, NSError *_Nullable error))handler
    NS_SWIFT_NAME(modelDescription(ofFunctionNamed:completionHandler:));
- (void)functionNamesWithCompletionHandler:(void (^)(NSArray<NSString *> *_Nullable functionNames, NSError *_Nullable error))handler NS_SWIFT_NAME(functionNames(completionHandler:));
@end
@interface MLState : NSObject
- (void)getMultiArrayForStateNamed:(NSString *)stateName handler:(void (NS_NOESCAPE ^)(MLMultiArray *buffer))handler NS_REFINED_FOR_SWIFT;
@end
@interface MLModel : NSObject
@property (readonly, nonatomic) MLModelDescription *modelDescription;
@property (readonly, nonatomic) MLModelConfiguration *configuration;
@property (class, readonly, nonatomic) NSArray<id<MLComputeDeviceProtocol>> *availableComputeDevices NS_REFINED_FOR_SWIFT;
+ (nullable instancetype)modelWithContentsOfURL:(NSURL *)url error:(NSError **)error NS_SWIFT_NAME(init(contentsOf:));
+ (nullable instancetype)modelWithContentsOfURL:(NSURL *)url configuration:(MLModelConfiguration *)configuration error:(NSError **)error NS_SWIFT_NAME(init(contentsOf:configuration:));
+ (void)loadContentsOfURL:(NSURL *)url configuration:(MLModelConfiguration *)configuration completionHandler:(void (^)(MLModel *_Nullable model, NSError *_Nullable error))handler
    NS_SWIFT_NAME(load(contentsOf:configuration:completionHandler:));
+ (void)loadModelAsset:(MLModelAsset *)asset configuration:(MLModelConfiguration *)configuration completionHandler:(void (^)(MLModel *_Nullable model, NSError *_Nullable error))handler
    NS_SWIFT_NAME(load(asset:configuration:completionHandler:));
+ (nullable NSURL *)compileModelAtURL:(NSURL *)modelURL error:(NSError **)error NS_SWIFT_NAME(compileModel(at:));
+ (void)compileModelAtURL:(NSURL *)modelURL completionHandler:(void (^)(NSURL *_Nullable compiledModelURL, NSError *_Nullable error))handler NS_SWIFT_NAME(compileModel(at:completionHandler:));
- (nullable id<MLFeatureProvider>)predictionFromFeatures:(id<MLFeatureProvider>)input error:(NSError **)error NS_SWIFT_NAME(prediction(from:));
- (nullable id<MLFeatureProvider>)predictionFromFeatures:(id<MLFeatureProvider>)input options:(MLPredictionOptions *)options error:(NSError **)error NS_SWIFT_NAME(prediction(from:options:));
- (void)predictionFromFeatures:(id<MLFeatureProvider>)input completionHandler:(void (^)(id<MLFeatureProvider> _Nullable output, NSError *_Nullable error))completionHandler NS_REFINED_FOR_SWIFT;
- (void)predictionFromFeatures:(id<MLFeatureProvider>)input options:(MLPredictionOptions *)options
             completionHandler:(void (^)(id<MLFeatureProvider> _Nullable output, NSError *_Nullable error))completionHandler NS_REFINED_FOR_SWIFT;
- (nullable id<MLBatchProvider>)predictionsFromBatch:(id<MLBatchProvider>)inputBatch error:(NSError **)error NS_SWIFT_NAME(predictions(fromBatch:));
- (nullable id<MLBatchProvider>)predictionsFromBatch:(id<MLBatchProvider>)inputBatch options:(MLPredictionOptions *)options error:(NSError **)error NS_SWIFT_NAME(predictions(from:options:));
- (MLState *)newState NS_SWIFT_NAME(makeState());
- (nullable id<MLFeatureProvider>)predictionFromFeatures:(id<MLFeatureProvider>)inputFeatures usingState:(MLState *)state error:(NSError **)error NS_SWIFT_NAME(prediction(from:using:));
- (nullable id<MLFeatureProvider>)predictionFromFeatures:(id<MLFeatureProvider>)inputFeatures usingState:(MLState *)state options:(MLPredictionOptions *)options error:(NSError **)error
    NS_SWIFT_NAME(prediction(from:using:options:));
- (void)predictionFromFeatures:(id<MLFeatureProvider>)inputFeatures usingState:(MLState *)state options:(MLPredictionOptions *)options
             completionHandler:(void (^)(id<MLFeatureProvider> _Nullable output, NSError *_Nullable error))completionHandler NS_REFINED_FOR_SWIFT;
- (nullable id)parameterValueForKey:(MLParameterKey *)key error:(NSError **)error NS_SWIFT_NAME(parameterValue(for:));
@end

// ---- What a model is made of, and what running it takes ----
@class MLModelStructure, MLModelStructureNeuralNetwork, MLModelStructureNeuralNetworkLayer, MLModelStructurePipeline, MLModelStructureProgram, MLModelStructureProgramFunction, MLModelStructureProgramBlock,
    MLModelStructureProgramOperation, MLModelStructureProgramArgument, MLModelStructureProgramBinding, MLModelStructureProgramValue, MLModelStructureProgramValueType, MLModelStructureProgramNamedValueType;
NS_REFINED_FOR_SWIFT
@interface MLModelStructureProgramValueType : NSObject
@end
NS_REFINED_FOR_SWIFT
@interface MLModelStructureProgramValue : NSObject
@end
NS_REFINED_FOR_SWIFT
@interface MLModelStructureProgramNamedValueType : NSObject
@property (readonly, copy, nonatomic) NSString *name;
@property (readonly, strong, nonatomic) MLModelStructureProgramValueType *type;
@end
NS_REFINED_FOR_SWIFT
@interface MLModelStructureProgramBinding : NSObject
@property (readonly, copy, nullable, nonatomic) NSString *name;
@property (readonly, strong, nullable, nonatomic) MLModelStructureProgramValue *value;
@end
NS_REFINED_FOR_SWIFT
@interface MLModelStructureProgramArgument : NSObject
@property (readonly, copy, nonatomic) NSArray<MLModelStructureProgramBinding *> *bindings;
@end
NS_REFINED_FOR_SWIFT
@interface MLModelStructureProgramOperation : NSObject
@property (readonly, copy, nonatomic) NSString *operatorName;
@property (readonly, copy, nonatomic) NSDictionary<NSString *, MLModelStructureProgramArgument *> *inputs;
@property (readonly, copy, nonatomic) NSArray<MLModelStructureProgramNamedValueType *> *outputs;
@property (readonly, copy, nonatomic) NSArray<MLModelStructureProgramBlock *> *blocks;
@end
NS_REFINED_FOR_SWIFT
@interface MLModelStructureProgramBlock : NSObject
@property (readonly, copy, nonatomic) NSArray<MLModelStructureProgramNamedValueType *> *inputs;
@property (readonly, copy, nonatomic) NSArray<MLModelStructureProgramOperation *> *operations;
@property (readonly, copy, nonatomic) NSArray<NSString *> *outputNames;
@end
NS_REFINED_FOR_SWIFT
@interface MLModelStructureProgramFunction : NSObject
@property (readonly, copy, nonatomic) NSArray<MLModelStructureProgramNamedValueType *> *inputs;
@property (readonly, strong, nonatomic) MLModelStructureProgramBlock *block;
@end
NS_REFINED_FOR_SWIFT
@interface MLModelStructureProgram : NSObject
@property (readonly, copy, nonatomic) NSDictionary<NSString *, MLModelStructureProgramFunction *> *functions;
@end
NS_REFINED_FOR_SWIFT
@interface MLModelStructureNeuralNetworkLayer : NSObject
@property (readonly, copy, nonatomic) NSString *name;
@property (readonly, copy, nonatomic) NSString *type;
@property (readonly, copy, nonatomic) NSArray<NSString *> *inputNames;
@property (readonly, copy, nonatomic) NSArray<NSString *> *outputNames;
@end
NS_REFINED_FOR_SWIFT
@interface MLModelStructureNeuralNetwork : NSObject
@property (readonly, copy, nonatomic) NSArray<MLModelStructureNeuralNetworkLayer *> *layers;
@end
NS_REFINED_FOR_SWIFT
@interface MLModelStructurePipeline : NSObject
@property (readonly, copy, nonatomic) NSArray<NSString *> *subModelNames;
@property (readonly, copy, nonatomic) NSArray<MLModelStructure *> *subModels;
@end
NS_REFINED_FOR_SWIFT
@interface MLModelStructure : NSObject
@property (readonly, strong, nullable, nonatomic) MLModelStructureNeuralNetwork *neuralNetwork;
@property (readonly, strong, nullable, nonatomic) MLModelStructurePipeline *pipeline;
@property (readonly, strong, nullable, nonatomic) MLModelStructureProgram *program;
+ (void)loadContentsOfURL:(NSURL *)url completionHandler:(void (^)(MLModelStructure *_Nullable modelStructure, NSError *_Nullable error))handler;
+ (void)loadModelAsset:(MLModelAsset *)asset completionHandler:(void (^)(MLModelStructure *_Nullable modelStructure, NSError *_Nullable error))handler;
@end
NS_REFINED_FOR_SWIFT
@interface MLComputePlanCost : NSObject
@property (readonly, nonatomic) double weight;  // of the whole prediction, from 0 to 1
@end
NS_REFINED_FOR_SWIFT
@interface MLComputePlanDeviceUsage : NSObject
@property (readonly, copy, nonatomic) NSArray<id<MLComputeDeviceProtocol>> *supportedComputeDevices;
@property (readonly, strong, nonatomic) id<MLComputeDeviceProtocol> preferredComputeDevice;
@end
NS_REFINED_FOR_SWIFT
@interface MLComputePlan : NSObject
@property (readonly, strong, nonatomic) MLModelStructure *modelStructure;
+ (void)loadContentsOfURL:(NSURL *)url configuration:(MLModelConfiguration *)configuration completionHandler:(void (^)(MLComputePlan *_Nullable computePlan, NSError *_Nullable error))handler;
+ (void)loadModelAsset:(MLModelAsset *)asset configuration:(MLModelConfiguration *)configuration completionHandler:(void (^)(MLComputePlan *_Nullable computePlan, NSError *_Nullable error))handler;
- (nullable MLComputePlanCost *)estimatedCostOfMLProgramOperation:(MLModelStructureProgramOperation *)operation;
- (nullable MLComputePlanDeviceUsage *)computeDeviceUsageForMLProgramOperation:(MLModelStructureProgramOperation *)operation;
- (nullable MLComputePlanDeviceUsage *)computeDeviceUsageForNeuralNetworkLayer:(MLModelStructureNeuralNetworkLayer *)layer;
@end

// ---- Layers and models of the app's own ----
@protocol MLCustomLayer
- (nullable instancetype)initWithParameterDictionary:(NSDictionary<NSString *, id> *)parameters error:(NSError **)error NS_SWIFT_NAME(init(parameters:));
- (BOOL)setWeightData:(NSArray<NSData *> *)weights error:(NSError **)error;
- (nullable NSArray<NSArray<NSNumber *> *> *)outputShapesForInputShapes:(NSArray<NSArray<NSNumber *> *> *)inputShapes error:(NSError **)error;
- (BOOL)evaluateOnCPUWithInputs:(NSArray<MLMultiArray *> *)inputs outputs:(NSArray<MLMultiArray *> *)outputs error:(NSError **)error NS_SWIFT_NAME(evaluate(inputs:outputs:));
@optional
- (BOOL)encodeToCommandBuffer:(id<MTLCommandBuffer>)commandBuffer inputs:(NSArray<id<MTLTexture>> *)inputs outputs:(NSArray<id<MTLTexture>> *)outputs error:(NSError **)error
    NS_SWIFT_NAME(encode(commandBuffer:inputs:outputs:));
@end
@protocol MLCustomModel
- (nullable instancetype)initWithModelDescription:(MLModelDescription *)modelDescription parameterDictionary:(NSDictionary<NSString *, id> *)parameters error:(NSError **)error
    NS_SWIFT_NAME(init(modelDescription:parameters:));
- (nullable id<MLFeatureProvider>)predictionFromFeatures:(id<MLFeatureProvider>)input options:(MLPredictionOptions *)options error:(NSError **)error NS_SWIFT_NAME(prediction(from:options:));
@optional
- (nullable id<MLBatchProvider>)predictionsFromBatch:(id<MLBatchProvider>)inputBatch options:(MLPredictionOptions *)options error:(NSError **)error NS_SWIFT_NAME(predictions(from:options:));
@end

// ---- Learning on the device ----
@protocol MLWritable <NSObject>
- (BOOL)writeToURL:(NSURL *)url error:(NSError **)error NS_SWIFT_NAME(write(to:));
@end
typedef NS_ENUM(NSInteger, MLTaskState) { MLTaskStateRunning = 0, MLTaskStateSuspended, MLTaskStateCancelling, MLTaskStateCompleted, MLTaskStateFailed };
@interface MLTask : NSObject
@property (readonly, copy, nonatomic) NSString *taskIdentifier;
@property (readonly, atomic) MLTaskState state;
@property (readonly, copy, atomic, nullable) NSError *error;
- (void)resume;
- (void)cancel;
@end
typedef NS_OPTIONS(NSInteger, MLUpdateProgressEvent) { MLUpdateProgressEventTrainingBegin = 1 << 0, MLUpdateProgressEventMiniBatchEnd = 1 << 1, MLUpdateProgressEventEpochEnd = 1 << 2 };
@class MLUpdateTask;
@interface MLUpdateContext : NSObject
@property (readonly, nonatomic) MLUpdateTask *task;
@property (readonly, nonatomic) MLModel<MLWritable> *model;
@property (readonly, nonatomic) MLUpdateProgressEvent event;
@property (readonly, nonatomic) NSDictionary<MLMetricKey *, id> *metrics;
@property (readonly, nonatomic) NSDictionary<MLParameterKey *, id> *parameters;
@end
@interface MLUpdateProgressHandlers : NSObject
- (instancetype)initForEvents:(MLUpdateProgressEvent)interestedEvents progressHandler:(nullable void (^)(MLUpdateContext *context))progressHandler
            completionHandler:(void (^)(MLUpdateContext *context))completionHandler;
@end
@interface MLUpdateTask : MLTask
+ (nullable instancetype)updateTaskForModelAtURL:(NSURL *)modelURL trainingData:(id<MLBatchProvider>)trainingData configuration:(nullable MLModelConfiguration *)configuration
                               completionHandler:(void (^)(MLUpdateContext *context))completionHandler error:(NSError **)error NS_SWIFT_NAME(init(forModelAt:trainingData:configuration:completionHandler:));
+ (nullable instancetype)updateTaskForModelAtURL:(NSURL *)modelURL trainingData:(id<MLBatchProvider>)trainingData completionHandler:(void (^)(MLUpdateContext *context))completionHandler
                                           error:(NSError **)error NS_SWIFT_NAME(init(forModelAt:trainingData:completionHandler:));
+ (nullable instancetype)updateTaskForModelAtURL:(NSURL *)modelURL trainingData:(id<MLBatchProvider>)trainingData configuration:(nullable MLModelConfiguration *)configuration
                                progressHandlers:(MLUpdateProgressHandlers *)progressHandlers error:(NSError **)error NS_SWIFT_NAME(init(forModelAt:trainingData:configuration:progressHandlers:));
+ (nullable instancetype)updateTaskForModelAtURL:(NSURL *)modelURL trainingData:(id<MLBatchProvider>)trainingData progressHandlers:(MLUpdateProgressHandlers *)progressHandlers
                                           error:(NSError **)error NS_SWIFT_NAME(init(forModelAt:trainingData:progressHandlers:));
- (void)resumeWithParameters:(NSDictionary<MLParameterKey *, id> *)updateParameters NS_SWIFT_NAME(resume(withParameters:));
@end
NS_ASSUME_NONNULL_END
#endif
