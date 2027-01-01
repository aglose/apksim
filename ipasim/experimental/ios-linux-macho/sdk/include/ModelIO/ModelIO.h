// Model I/O from Apple's documentation. Left out: MDLVoxelArray, MDLUtility, probes that are taken from a scene, and Alembic files.
// UNDOCUMENTED: the numbers of the enumerations, which are in the order the documentation has them in.
#ifndef MODELIO_H
#define MODELIO_H
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <simd/simd.h>
NS_ASSUME_NONNULL_BEGIN
@class MDLAsset, MDLMesh, MDLMaterial, MDLObject, MDLLight, MDLLightProbe, MDLSubmesh, MDLTexture, MDLTransform, MDLVertexDescriptor, MDLMeshBufferMap, MDLMaterialProperty, MDLMaterialPropertyNode;
@protocol MDLMeshBuffer, MDLMeshBufferAllocator, MDLMeshBufferZone;

FOUNDATION_EXPORT NSString *const kUTType3dObject, *const kUTTypeAlembic, *const kUTTypePolygon, *const kUTTypeStereolithography, *const kUTTypeUniversalSceneDescription, *const kUTTypeUniversalSceneDescriptionMobile;
typedef struct { vector_float3 maxBounds, minBounds; } MDLAxisAlignedBoundingBox;
typedef NS_ENUM(NSUInteger, MDLDataPrecision) { MDLDataPrecisionUndefined, MDLDataPrecisionFloat, MDLDataPrecisionDouble };
@protocol MDLNamed
@property(nonatomic, copy) NSString *name;
@end
@protocol MDLComponent <NSObject>
@end

// ---- Values over time ----
typedef NS_ENUM(NSUInteger, MDLAnimatedValueInterpolation) { MDLAnimatedValueInterpolationConstant, MDLAnimatedValueInterpolationLinear };
@interface MDLAnimatedValue : NSObject <NSCopying>
@property(nonatomic, readonly) MDLDataPrecision precision;
@property(nonatomic, readonly) NSUInteger timeSampleCount;
@property(nonatomic, readonly) NSTimeInterval minimumTime, maximumTime;
@property(nonatomic) MDLAnimatedValueInterpolation interpolation;
@property(nonatomic, readonly) NSArray<NSNumber *> *keyTimes;
- (BOOL)isAnimated;
- (void)clear;
- (NSUInteger)getTimes:(NSTimeInterval *)timesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getTimes(_:maxCount:));
@end
@interface MDLAnimatedScalar : MDLAnimatedValue
- (void)setFloat:(float)value atTime:(NSTimeInterval)time;
- (float)floatAtTime:(NSTimeInterval)time;
- (void)setDouble:(double)value atTime:(NSTimeInterval)time;
- (double)doubleAtTime:(NSTimeInterval)time;
- (void)resetWithFloatArray:(const float *)valuesArray atTimes:(const NSTimeInterval *)timesArray count:(NSUInteger)count NS_SWIFT_NAME(__reset(withFloatArray:atTimes:count:));
- (NSUInteger)getFloatArray:(float *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getFloatArray(_:maxCount:));
- (void)resetWithDoubleArray:(const double *)valuesArray atTimes:(const NSTimeInterval *)timesArray count:(NSUInteger)count NS_SWIFT_NAME(__reset(withDoubleArray:atTimes:count:));
- (NSUInteger)getDoubleArray:(double *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getDoubleArray(_:maxCount:));
@end
@interface MDLAnimatedVector2 : MDLAnimatedValue
- (void)setFloat2:(vector_float2)value atTime:(NSTimeInterval)time;
- (vector_float2)float2AtTime:(NSTimeInterval)time;
- (void)setDouble2:(vector_double2)value atTime:(NSTimeInterval)time;
- (vector_double2)double2AtTime:(NSTimeInterval)time;
- (void)resetWithFloat2Array:(const vector_float2 *)valuesArray atTimes:(const NSTimeInterval *)timesArray count:(NSUInteger)count NS_SWIFT_NAME(__reset(withFloat2Array:atTimes:count:));
- (NSUInteger)getFloat2Array:(vector_float2 *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getFloat2Array(_:maxCount:));
- (void)resetWithDouble2Array:(const vector_double2 *)valuesArray atTimes:(const NSTimeInterval *)timesArray count:(NSUInteger)count NS_SWIFT_NAME(__reset(withDouble2Array:atTimes:count:));
- (NSUInteger)getDouble2Array:(vector_double2 *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getDouble2Array(_:maxCount:));
@end
@interface MDLAnimatedVector3 : MDLAnimatedValue
- (void)setFloat3:(vector_float3)value atTime:(NSTimeInterval)time;
- (vector_float3)float3AtTime:(NSTimeInterval)time;
- (void)setDouble3:(vector_double3)value atTime:(NSTimeInterval)time;
- (vector_double3)double3AtTime:(NSTimeInterval)time;
- (void)resetWithFloat3Array:(const vector_float3 *)valuesArray atTimes:(const NSTimeInterval *)timesArray count:(NSUInteger)count NS_SWIFT_NAME(__reset(withFloat3Array:atTimes:count:));
- (NSUInteger)getFloat3Array:(vector_float3 *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getFloat3Array(_:maxCount:));
- (void)resetWithDouble3Array:(const vector_double3 *)valuesArray atTimes:(const NSTimeInterval *)timesArray count:(NSUInteger)count NS_SWIFT_NAME(__reset(withDouble3Array:atTimes:count:));
- (NSUInteger)getDouble3Array:(vector_double3 *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getDouble3Array(_:maxCount:));
@end
@interface MDLAnimatedVector4 : MDLAnimatedValue
- (void)setFloat4:(vector_float4)value atTime:(NSTimeInterval)time;
- (vector_float4)float4AtTime:(NSTimeInterval)time;
- (void)setDouble4:(vector_double4)value atTime:(NSTimeInterval)time;
- (vector_double4)double4AtTime:(NSTimeInterval)time;
- (void)resetWithFloat4Array:(const vector_float4 *)valuesArray atTimes:(const NSTimeInterval *)timesArray count:(NSUInteger)count NS_SWIFT_NAME(__reset(withFloat4Array:atTimes:count:));
- (NSUInteger)getFloat4Array:(vector_float4 *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getFloat4Array(_:maxCount:));
- (void)resetWithDouble4Array:(const vector_double4 *)valuesArray atTimes:(const NSTimeInterval *)timesArray count:(NSUInteger)count NS_SWIFT_NAME(__reset(withDouble4Array:atTimes:count:));
- (NSUInteger)getDouble4Array:(vector_double4 *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getDouble4Array(_:maxCount:));
@end
@interface MDLAnimatedMatrix4x4 : MDLAnimatedValue
- (void)setFloat4x4:(matrix_float4x4)value atTime:(NSTimeInterval)time;
- (matrix_float4x4)float4x4AtTime:(NSTimeInterval)time;
- (void)setDouble4x4:(matrix_double4x4)value atTime:(NSTimeInterval)time;
- (matrix_double4x4)double4x4AtTime:(NSTimeInterval)time;
- (void)resetWithFloat4x4Array:(const matrix_float4x4 *)valuesArray atTimes:(const NSTimeInterval *)timesArray count:(NSUInteger)count NS_SWIFT_NAME(__reset(withFloat4x4Array:atTimes:count:));
- (NSUInteger)getFloat4x4Array:(matrix_float4x4 *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getFloat4x4Array(_:maxCount:));
- (void)resetWithDouble4x4Array:(const matrix_double4x4 *)valuesArray atTimes:(const NSTimeInterval *)timesArray count:(NSUInteger)count NS_SWIFT_NAME(__reset(withDouble4x4Array:atTimes:count:));
- (NSUInteger)getDouble4x4Array:(matrix_double4x4 *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getDouble4x4Array(_:maxCount:));
@end
@interface MDLAnimatedQuaternion : MDLAnimatedValue
- (void)setFloatQuaternion:(simd_quatf)value atTime:(NSTimeInterval)time;
- (simd_quatf)floatQuaternionAtTime:(NSTimeInterval)time;
- (void)setDoubleQuaternion:(simd_quatd)value atTime:(NSTimeInterval)time;
- (simd_quatd)doubleQuaternionAtTime:(NSTimeInterval)time;
- (void)resetWithFloatQuaternionArray:(const simd_quatf *)valuesArray atTimes:(const NSTimeInterval *)timesArray count:(NSUInteger)count NS_SWIFT_NAME(__reset(withFloatQuaternionArray:atTimes:count:));
- (NSUInteger)getFloatQuaternionArray:(simd_quatf *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getFloatQuaternionArray(_:maxCount:));
- (void)resetWithDoubleQuaternionArray:(const simd_quatd *)valuesArray atTimes:(const NSTimeInterval *)timesArray count:(NSUInteger)count NS_SWIFT_NAME(__reset(withDoubleQuaternionArray:atTimes:count:));
- (NSUInteger)getDoubleQuaternionArray:(simd_quatd *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getDoubleQuaternionArray(_:maxCount:));
@end
@interface MDLAnimatedScalarArray : MDLAnimatedValue
@property(nonatomic, readonly) NSUInteger elementCount;
- (id)initWithElementCount:(NSUInteger)arrayElementCount;
- (void)setFloatArray:(const float *)array count:(NSUInteger)count atTime:(NSTimeInterval)time NS_SWIFT_NAME(__setFloat(_:count:atTime:));
- (void)resetWithFloatArray:(const float *)valuesArray count:(NSUInteger)valuesCount atTimes:(const NSTimeInterval *)timesArray count:(NSUInteger)timesCount NS_SWIFT_NAME(__reset(with:count:atTimes:count:));
- (NSUInteger)getFloatArray:(float *)array maxCount:(NSUInteger)maxCount atTime:(NSTimeInterval)time NS_SWIFT_NAME(__getFloat(_:maxCount:atTime:));
- (NSUInteger)getFloatArray:(float *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getFloat(_:maxCount:));
- (void)setDoubleArray:(const double *)array count:(NSUInteger)count atTime:(NSTimeInterval)time NS_SWIFT_NAME(__setDouble(_:count:atTime:));
- (void)resetWithDoubleArray:(const double *)valuesArray count:(NSUInteger)valuesCount atTimes:(const NSTimeInterval *)timesArray count:(NSUInteger)timesCount NS_SWIFT_NAME(__reset(with:count:atTimes:count:));
- (NSUInteger)getDoubleArray:(double *)array maxCount:(NSUInteger)maxCount atTime:(NSTimeInterval)time NS_SWIFT_NAME(__getDouble(_:maxCount:atTime:));
- (NSUInteger)getDoubleArray:(double *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getDouble(_:maxCount:));
@end
@interface MDLAnimatedVector3Array : MDLAnimatedValue
@property(nonatomic, readonly) NSUInteger elementCount;
- (id)initWithElementCount:(NSUInteger)arrayElementCount;
- (void)setFloat3Array:(const vector_float3 *)array count:(NSUInteger)count atTime:(NSTimeInterval)time NS_SWIFT_NAME(__setFloat3(_:count:atTime:));
- (void)resetWithFloat3Array:(const vector_float3 *)valuesArray count:(NSUInteger)valuesCount atTimes:(const NSTimeInterval *)timesArray count:(NSUInteger)timesCount NS_SWIFT_NAME(__reset(withFloat3Array:count:atTimes:count:));
- (NSUInteger)getFloat3Array:(vector_float3 *)array maxCount:(NSUInteger)maxCount atTime:(NSTimeInterval)time NS_SWIFT_NAME(__getFloat3Array(_:maxCount:atTime:));
- (NSUInteger)getFloat3Array:(vector_float3 *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getFloat3Array(_:maxCount:));
- (void)setDouble3Array:(const vector_double3 *)array count:(NSUInteger)count atTime:(NSTimeInterval)time NS_SWIFT_NAME(__setDouble3(_:count:atTime:));
- (void)resetWithDouble3Array:(const vector_double3 *)valuesArray count:(NSUInteger)valuesCount atTimes:(const NSTimeInterval *)timesArray count:(NSUInteger)timesCount NS_SWIFT_NAME(__reset(withDouble3Array:count:atTimes:count:));
- (NSUInteger)getDouble3Array:(vector_double3 *)array maxCount:(NSUInteger)maxCount atTime:(NSTimeInterval)time NS_SWIFT_NAME(__getDouble3Array(_:maxCount:atTime:));
- (NSUInteger)getDouble3Array:(vector_double3 *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getDouble3Array(_:maxCount:));
@end
@interface MDLAnimatedQuaternionArray : MDLAnimatedValue
@property(nonatomic, readonly) NSUInteger elementCount;
- (id)initWithElementCount:(NSUInteger)arrayElementCount;
- (void)setFloatQuaternionArray:(const simd_quatf *)array count:(NSUInteger)count atTime:(NSTimeInterval)time NS_SWIFT_NAME(__setFloat(_:count:atTime:));
- (void)resetWithFloatQuaternionArray:(const simd_quatf *)valuesArray count:(NSUInteger)valuesCount atTimes:(const NSTimeInterval *)timesArray count:(NSUInteger)timesCount NS_SWIFT_NAME(__reset(withFloat:count:atTimes:count:));
- (NSUInteger)getFloatQuaternionArray:(simd_quatf *)array maxCount:(NSUInteger)maxCount atTime:(NSTimeInterval)time NS_SWIFT_NAME(__getFloat(_:maxCount:atTime:));
- (NSUInteger)getFloatQuaternionArray:(simd_quatf *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getFloat(_:maxCount:));
- (void)setDoubleQuaternionArray:(const simd_quatd *)array count:(NSUInteger)count atTime:(NSTimeInterval)time NS_SWIFT_NAME(__setDouble(_:count:atTime:));
- (void)resetWithDoubleQuaternionArray:(const simd_quatd *)valuesArray count:(NSUInteger)valuesCount atTimes:(const NSTimeInterval *)timesArray count:(NSUInteger)timesCount NS_SWIFT_NAME(__reset(withDouble:count:atTimes:count:));
- (NSUInteger)getDoubleQuaternionArray:(simd_quatd *)array maxCount:(NSUInteger)maxCount atTime:(NSTimeInterval)time NS_SWIFT_NAME(__getDouble(_:maxCount:atTime:));
- (NSUInteger)getDoubleQuaternionArray:(simd_quatd *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getDouble(_:maxCount:));
@end
@interface MDLMatrix4x4Array : NSObject <NSCopying>
@property(nonatomic, readonly) NSUInteger elementCount;
@property(nonatomic, readonly) MDLDataPrecision precision;
- (instancetype)initWithElementCount:(NSUInteger)arrayElementCount;
- (void)clear;
- (void)setFloat4x4Array:(const matrix_float4x4 *)valuesArray count:(NSUInteger)count NS_SWIFT_NAME(__setFloat4x4(_:count:));
- (void)setDouble4x4Array:(const matrix_double4x4 *)valuesArray count:(NSUInteger)count NS_SWIFT_NAME(__setDouble4x4(_:count:));
- (NSUInteger)getFloat4x4Array:(matrix_float4x4 *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getFloat4x4Array(_:maxCount:));
- (NSUInteger)getDouble4x4Array:(matrix_double4x4 *)valuesArray maxCount:(NSUInteger)maxCount NS_SWIFT_NAME(__getDouble4x4Array(_:maxCount:));
@end

// ---- Transforms ----
@protocol MDLTransformComponent <MDLComponent>
@property(nonatomic, assign) matrix_float4x4 matrix;
@property(nonatomic, assign) BOOL resetsTransform;
@property(nonatomic, readonly) NSTimeInterval minimumTime, maximumTime;
@property(nonatomic, copy, readonly) NSArray<NSNumber *> *keyTimes;
@optional
- (void)setLocalTransform:(matrix_float4x4)transform forTime:(NSTimeInterval)time;
- (void)setLocalTransform:(matrix_float4x4)transform;
- (matrix_float4x4)localTransformAtTime:(NSTimeInterval)time;
+ (matrix_float4x4)globalTransformWithObject:(MDLObject *)object atTime:(NSTimeInterval)time;
@end
@interface MDLTransform : NSObject <NSCopying, MDLTransformComponent>
- (instancetype)init;
- (instancetype)initWithIdentity NS_SWIFT_UNAVAILABLE("Use init()");
- (instancetype)initWithTransformComponent:(id<MDLTransformComponent>)component;
- (instancetype)initWithTransformComponent:(id<MDLTransformComponent>)component resetsTransform:(BOOL)resetsTransform;
- (instancetype)initWithMatrix:(matrix_float4x4)matrix;
- (instancetype)initWithMatrix:(matrix_float4x4)matrix resetsTransform:(BOOL)resetsTransform;
- (void)setIdentity;
@property(nonatomic, readwrite) vector_float3 translation, rotation, shear, scale;
- (vector_float3)translationAtTime:(NSTimeInterval)time;
- (vector_float3)rotationAtTime:(NSTimeInterval)time;
- (vector_float3)shearAtTime:(NSTimeInterval)time;
- (vector_float3)scaleAtTime:(NSTimeInterval)time;
- (void)setMatrix:(matrix_float4x4)matrix forTime:(NSTimeInterval)time;
- (void)setTranslation:(vector_float3)translation forTime:(NSTimeInterval)time;
- (void)setRotation:(vector_float3)rotation forTime:(NSTimeInterval)time;
- (void)setShear:(vector_float3)shear forTime:(NSTimeInterval)time;
- (void)setScale:(vector_float3)scale forTime:(NSTimeInterval)time;
- (matrix_float4x4)rotationMatrixAtTime:(NSTimeInterval)time;
@end
typedef NS_ENUM(NSUInteger, MDLTransformOpRotationOrder) {
  MDLTransformOpRotationOrderXYZ, MDLTransformOpRotationOrderXZY, MDLTransformOpRotationOrderYXZ, MDLTransformOpRotationOrderYZX, MDLTransformOpRotationOrderZXY, MDLTransformOpRotationOrderZYX
};
@protocol MDLTransformOp
@property(nonatomic, readonly) NSString *name;
- (matrix_float4x4)float4x4AtTime:(NSTimeInterval)time;
- (matrix_double4x4)double4x4AtTime:(NSTimeInterval)time;
- (bool)IsInverseOp;
@end
#define APX_MDL_OP(cls, value) \
  @interface cls : NSObject <MDLTransformOp> \
  @property(nonatomic, readonly) NSString *name; \
  @property(nonatomic, readonly) value *animatedValue; \
  @end
APX_MDL_OP(MDLTransformRotateXOp, MDLAnimatedScalar)
APX_MDL_OP(MDLTransformRotateYOp, MDLAnimatedScalar)
APX_MDL_OP(MDLTransformRotateZOp, MDLAnimatedScalar)
APX_MDL_OP(MDLTransformRotateOp, MDLAnimatedVector3)
APX_MDL_OP(MDLTransformTranslateOp, MDLAnimatedVector3)
APX_MDL_OP(MDLTransformScaleOp, MDLAnimatedVector3)
APX_MDL_OP(MDLTransformMatrixOp, MDLAnimatedMatrix4x4)
APX_MDL_OP(MDLTransformOrientOp, MDLAnimatedQuaternion)
#undef APX_MDL_OP
@interface MDLTransformStack : NSObject <NSCopying, MDLTransformComponent>
- (id)init;
- (MDLTransformTranslateOp *)addTranslateOp:(NSString *)animatedValueName inverse:(bool)inverse;
- (MDLTransformRotateXOp *)addRotateXOp:(NSString *)animatedValueName inverse:(bool)inverse;
- (MDLTransformRotateYOp *)addRotateYOp:(NSString *)animatedValueName inverse:(bool)inverse;
- (MDLTransformRotateZOp *)addRotateZOp:(NSString *)animatedValueName inverse:(bool)inverse;
- (MDLTransformRotateOp *)addRotateOp:(NSString *)animatedValueName order:(MDLTransformOpRotationOrder)order inverse:(bool)inverse;
- (MDLTransformScaleOp *)addScaleOp:(NSString *)animatedValueName inverse:(bool)inverse;
- (MDLTransformMatrixOp *)addMatrixOp:(NSString *)animatedValueName inverse:(bool)inverse;
- (MDLTransformOrientOp *)addOrientOp:(NSString *)animatedValueName inverse:(bool)inverse;
- (MDLAnimatedValue *)animatedValueWithName:(NSString *)name;
- (matrix_float4x4)float4x4AtTime:(NSTimeInterval)time;
- (matrix_double4x4)double4x4AtTime:(NSTimeInterval)time;
- (NSUInteger)count;
@property(nonatomic, copy, readonly) NSArray<NSNumber *> *keyTimes;
@property(nonatomic, copy, readonly) NSArray<id<MDLTransformOp>> *transformOps;
@end

// ---- Objects ----
@protocol MDLObjectContainerComponent <MDLComponent, NSFastEnumeration>
- (void)addObject:(MDLObject *)object;
- (void)removeObject:(MDLObject *)object;
- (MDLObject *)objectAtIndexedSubscript:(NSUInteger)index;
@property(readonly) NSUInteger count;
@property(nonatomic, retain, readonly) NSArray<MDLObject *> *objects;
@end
@interface MDLObjectContainer : NSObject <MDLObjectContainerComponent>
@end
@interface MDLObject : NSObject <MDLNamed>
@property(nonatomic, copy, readonly) NSArray<id<MDLComponent>> *components;
- (void)setComponent:(id<MDLComponent>)component forProtocol:(Protocol *)protocol;
- (nullable id<MDLComponent>)componentConformingToProtocol:(Protocol *)protocol;
- (nullable id<MDLComponent>)objectForKeyedSubscript:(Protocol *)key;
- (void)setObject:(nullable id<MDLComponent>)obj forKeyedSubscript:(Protocol *)key;
@property(nonatomic, weak, nullable) MDLObject *parent;
@property(nonatomic, retain, nullable) MDLObject *instance;
@property(nonatomic, readonly) NSString *path;
- (MDLObject *)objectAtPath:(NSString *)path;
- (void)enumerateChildObjectsOfClass:(Class)objectClass root:(MDLObject *)root usingBlock:(void (^)(MDLObject *object, BOOL *stop))block stopPointer:(BOOL *)stopPointer;
@property(nonatomic, retain, nullable) id<MDLTransformComponent> transform;
@property(nonatomic, retain) id<MDLObjectContainerComponent> children;
@property(nonatomic) BOOL hidden;
- (void)addChild:(MDLObject *)child;
- (MDLAxisAlignedBoundingBox)boundingBoxAtTime:(NSTimeInterval)time;
@end

// ---- The layout of points ----
FOUNDATION_EXPORT NSString *const MDLVertexAttributeAnisotropy, *const MDLVertexAttributeBinormal, *const MDLVertexAttributeBitangent, *const MDLVertexAttributeColor, *const MDLVertexAttributeEdgeCrease, *const MDLVertexAttributeJointIndices,
    *const MDLVertexAttributeJointWeights, *const MDLVertexAttributeNormal, *const MDLVertexAttributeOcclusionValue, *const MDLVertexAttributePosition, *const MDLVertexAttributeShadingBasisU, *const MDLVertexAttributeShadingBasisV,
    *const MDLVertexAttributeSubdivisionStencil, *const MDLVertexAttributeTangent, *const MDLVertexAttributeTextureCoordinate;
typedef NS_ENUM(NSUInteger, MDLVertexFormat) {  // documented: the lowest byte is the number of components, and the packed formats are less than 0x10000
  MDLVertexFormatInvalid = 0, MDLVertexFormatPackedBit = 0x1000,
  MDLVertexFormatUCharBits = 0x10000, MDLVertexFormatCharBits = 0x20000, MDLVertexFormatUCharNormalizedBits = 0x30000, MDLVertexFormatCharNormalizedBits = 0x40000, MDLVertexFormatUShortBits = 0x50000, MDLVertexFormatShortBits = 0x60000,
  MDLVertexFormatUShortNormalizedBits = 0x70000, MDLVertexFormatShortNormalizedBits = 0x80000, MDLVertexFormatUIntBits = 0x90000, MDLVertexFormatIntBits = 0xA0000, MDLVertexFormatHalfBits = 0xB0000, MDLVertexFormatFloatBits = 0xC0000,
#define APX_MDL_FORMATS(n) \
  MDLVertexFormat##n = MDLVertexFormat##n##Bits | 1, MDLVertexFormat##n##2 = MDLVertexFormat##n##Bits | 2, MDLVertexFormat##n##3 = MDLVertexFormat##n##Bits | 3, MDLVertexFormat##n##4 = MDLVertexFormat##n##Bits | 4
#define APX_MDL_NORMALIZED(n) \
  MDLVertexFormat##n##Normalized = MDLVertexFormat##n##NormalizedBits | 1, MDLVertexFormat##n##2Normalized = MDLVertexFormat##n##NormalizedBits | 2, MDLVertexFormat##n##3Normalized = MDLVertexFormat##n##NormalizedBits | 3, \
  MDLVertexFormat##n##4Normalized = MDLVertexFormat##n##NormalizedBits | 4
  APX_MDL_FORMATS(UChar), APX_MDL_FORMATS(Char), APX_MDL_NORMALIZED(UChar), APX_MDL_NORMALIZED(Char), APX_MDL_FORMATS(UShort), APX_MDL_FORMATS(Short), APX_MDL_NORMALIZED(UShort), APX_MDL_NORMALIZED(Short), APX_MDL_FORMATS(UInt),
  APX_MDL_FORMATS(Int), APX_MDL_FORMATS(Half), APX_MDL_FORMATS(Float),
#undef APX_MDL_FORMATS
#undef APX_MDL_NORMALIZED
  MDLVertexFormatInt1010102Normalized = MDLVertexFormatPackedBit | 4, MDLVertexFormatUInt1010102Normalized = MDLVertexFormatPackedBit | 0x100 | 4
};
@interface MDLVertexAttribute : NSObject <NSCopying>
- (instancetype)initWithName:(NSString *)name format:(MDLVertexFormat)format offset:(NSUInteger)offset bufferIndex:(NSUInteger)bufferIndex;
@property(nonatomic, copy) NSString *name;
@property(nonatomic, readwrite) MDLVertexFormat format;
@property(nonatomic, readwrite) NSUInteger offset, bufferIndex;
@property(nonatomic, readwrite) NSTimeInterval time;
@property(nonatomic, readwrite) vector_float4 initializationValue;
@end
@interface MDLVertexBufferLayout : NSObject <NSCopying>
- (instancetype)initWithStride:(NSUInteger)stride;
@property(nonatomic, readwrite) NSUInteger stride;
@end
@interface MDLVertexDescriptor : NSObject <NSCopying>
- (instancetype)initWithVertexDescriptor:(MDLVertexDescriptor *)vertexDescriptor;
- (nullable MDLVertexAttribute *)attributeNamed:(NSString *)name;
- (void)addOrReplaceAttribute:(MDLVertexAttribute *)attribute;
- (void)removeAttributeNamed:(NSString *)name;
@property(nonatomic, retain) NSMutableArray<MDLVertexAttribute *> *attributes;
@property(nonatomic, retain) NSMutableArray<MDLVertexBufferLayout *> *layouts;
- (void)reset;
- (void)setPackedStrides;
- (void)setPackedOffsets;
@end
@interface MDLVertexAttributeData : NSObject
@property(nonatomic, retain) MDLMeshBufferMap *map;
@property(nonatomic) void *dataStart;
@property(nonatomic) NSUInteger stride, bufferSize;
@property(nonatomic) MDLVertexFormat format;
@end

// ---- Memory ----
typedef NS_ENUM(NSUInteger, MDLMeshBufferType) { MDLMeshBufferTypeVertex, MDLMeshBufferTypeIndex, MDLMeshBufferTypeCustom };
@interface MDLMeshBufferMap : NSObject
- (instancetype)initWithBytes:(void *)bytes deallocator:(nullable void (^)(void))deallocator;
@property(nonatomic, readonly) void *bytes NS_RETURNS_INNER_POINTER;
@end
@protocol MDLMeshBuffer <NSObject, NSCopying>
- (void)fillData:(NSData *)data offset:(NSUInteger)offset;
- (MDLMeshBufferMap *)map;
@property(nonatomic, readonly) NSUInteger length;
@property(nonatomic, retain, readonly) id<MDLMeshBufferAllocator> allocator;
@property(nonatomic, retain, readonly) id<MDLMeshBufferZone> zone;
@property(nonatomic, readonly) MDLMeshBufferType type;
@end
@protocol MDLMeshBufferZone <NSObject>
@property(nonatomic, readonly) NSUInteger capacity;
@property(nonatomic, readonly) id<MDLMeshBufferAllocator> allocator;
@end
@protocol MDLMeshBufferAllocator <NSObject>
- (id<MDLMeshBufferZone>)newZone:(NSUInteger)capacity;
- (id<MDLMeshBufferZone>)newZoneForBuffersWithSize:(NSArray<NSNumber *> *)sizes andType:(NSArray<NSNumber *> *)types;
- (id<MDLMeshBuffer>)newBuffer:(NSUInteger)length type:(MDLMeshBufferType)type;
- (id<MDLMeshBuffer>)newBufferWithData:(NSData *)data type:(MDLMeshBufferType)type;
- (nullable id<MDLMeshBuffer>)newBufferFromZone:(nullable id<MDLMeshBufferZone>)zone length:(NSUInteger)length type:(MDLMeshBufferType)type;
- (nullable id<MDLMeshBuffer>)newBufferFromZone:(nullable id<MDLMeshBufferZone>)zone data:(NSData *)data type:(MDLMeshBufferType)type;
@end
@interface MDLMeshBufferData : NSObject <MDLMeshBuffer, NSCopying>
- (instancetype)initWithType:(MDLMeshBufferType)type length:(NSUInteger)length;
- (instancetype)initWithType:(MDLMeshBufferType)type data:(nullable NSData *)data;
@property(nonatomic, retain, readonly) NSData *data;
@end
@interface MDLMeshBufferDataAllocator : NSObject <MDLMeshBufferAllocator>
@end
@interface MDLMeshBufferZoneDefault : NSObject <MDLMeshBufferZone>
@property(nonatomic, readonly) NSUInteger capacity;
@property(nonatomic, retain, readonly) id<MDLMeshBufferAllocator> allocator;
@end

// ---- Meshes ----
typedef NS_ENUM(NSUInteger, MDLIndexBitDepth) {
  MDLIndexBitDepthInvalid = 0, MDLIndexBitDepthUInt8 = 8, MDLIndexBitDepthUInt16 = 16, MDLIndexBitDepthUInt32 = 32,
  MDLIndexBitDepthUint8 = MDLIndexBitDepthUInt8, MDLIndexBitDepthUint16 = MDLIndexBitDepthUInt16, MDLIndexBitDepthUint32 = MDLIndexBitDepthUInt32
};
typedef NS_ENUM(NSInteger, MDLGeometryType) { MDLGeometryTypePoints, MDLGeometryTypeLines, MDLGeometryTypeTriangles, MDLGeometryTypeTriangleStrips, MDLGeometryTypeQuads, MDLGeometryTypeVariableTopology };
@interface MDLSubmeshTopology : NSObject
- (instancetype)initWithSubmesh:(MDLSubmesh *)submesh;
@property(nonatomic, retain, nullable) id<MDLMeshBuffer> faceTopology, vertexCreaseIndices, vertexCreases, edgeCreaseIndices, edgeCreases, holes;
@property(nonatomic) NSUInteger faceCount, vertexCreaseCount, edgeCreaseCount, holeCount;
@end
@interface MDLSubmesh : NSObject <MDLNamed>
- (instancetype)initWithName:(NSString *)name indexBuffer:(id<MDLMeshBuffer>)indexBuffer indexCount:(NSUInteger)indexCount indexType:(MDLIndexBitDepth)indexType geometryType:(MDLGeometryType)geometryType material:(nullable MDLMaterial *)material;
- (instancetype)initWithIndexBuffer:(id<MDLMeshBuffer>)indexBuffer indexCount:(NSUInteger)indexCount indexType:(MDLIndexBitDepth)indexType geometryType:(MDLGeometryType)geometryType material:(nullable MDLMaterial *)material;
- (instancetype)initWithName:(NSString *)name indexBuffer:(id<MDLMeshBuffer>)indexBuffer indexCount:(NSUInteger)indexCount indexType:(MDLIndexBitDepth)indexType geometryType:(MDLGeometryType)geometryType material:(nullable MDLMaterial *)material
                    topology:(nullable MDLSubmeshTopology *)topology;
- (nullable instancetype)initWithMDLSubmesh:(MDLSubmesh *)submesh indexType:(MDLIndexBitDepth)indexType geometryType:(MDLGeometryType)geometryType;
@property(nonatomic, retain, readonly) id<MDLMeshBuffer> indexBuffer;
- (id<MDLMeshBuffer>)indexBufferAsIndexType:(MDLIndexBitDepth)indexType;
@property(nonatomic, readonly) NSUInteger indexCount;
@property(nonatomic, readonly) MDLIndexBitDepth indexType;
@property(nonatomic, readonly) MDLGeometryType geometryType;
@property(nonatomic, retain, nullable) MDLMaterial *material;
@property(nonatomic, retain, nullable) MDLSubmeshTopology *topology;
@property(nonatomic, copy) NSString *name;
@end
@interface MDLMesh : MDLObject
- (instancetype)initWithBufferAllocator:(nullable id<MDLMeshBufferAllocator>)bufferAllocator;
- (instancetype)initWithVertexBuffer:(id<MDLMeshBuffer>)vertexBuffer vertexCount:(NSUInteger)vertexCount descriptor:(MDLVertexDescriptor *)descriptor submeshes:(NSArray<MDLSubmesh *> *)submeshes;
- (instancetype)initWithVertexBuffers:(NSArray<id<MDLMeshBuffer>> *)vertexBuffers vertexCount:(NSUInteger)vertexCount descriptor:(MDLVertexDescriptor *)descriptor submeshes:(NSArray<MDLSubmesh *> *)submeshes;
- (nullable MDLVertexAttributeData *)vertexAttributeDataForAttributeNamed:(NSString *)name;
- (nullable MDLVertexAttributeData *)vertexAttributeDataForAttributeNamed:(NSString *)name asFormat:(MDLVertexFormat)format;
@property(nonatomic, readonly) MDLAxisAlignedBoundingBox boundingBox;
@property(nonatomic, copy, readwrite) MDLVertexDescriptor *vertexDescriptor;
@property(nonatomic, readwrite) NSUInteger vertexCount;
@property(nonatomic, retain, readwrite) NSArray<id<MDLMeshBuffer>> *vertexBuffers;
@property(nonatomic, copy, nullable) NSMutableArray<MDLSubmesh *> *submeshes;
@property(nonatomic, retain, readonly) id<MDLMeshBufferAllocator> allocator;
@end
@interface MDLMesh (Modifiers)
- (void)addAttributeWithName:(NSString *)name format:(MDLVertexFormat)format;
- (void)addAttributeWithName:(NSString *)name format:(MDLVertexFormat)format type:(NSString *)type data:(NSData *)data stride:(NSInteger)stride;
- (void)addAttributeWithName:(NSString *)name format:(MDLVertexFormat)format type:(NSString *)type data:(NSData *)data stride:(NSInteger)stride time:(NSTimeInterval)time;
- (void)addNormalsWithAttributeNamed:(nullable NSString *)attributeName creaseThreshold:(float)creaseThreshold;
- (void)addTangentBasisForTextureCoordinateAttributeNamed:(NSString *)textureCoordinateAttributeName tangentAttributeNamed:(NSString *)tangentAttributeName bitangentAttributeNamed:(nullable NSString *)bitangentAttributeName;
- (void)addTangentBasisForTextureCoordinateAttributeNamed:(NSString *)textureCoordinateAttributeName normalAttributeNamed:(NSString *)normalAttributeName tangentAttributeNamed:(NSString *)tangentAttributeName;
- (void)addOrthTanBasisForTextureCoordinateAttributeNamed:(NSString *)textureCoordinateAttributeName normalAttributeNamed:(NSString *)normalAttributeName tangentAttributeNamed:(NSString *)tangentAttributeName;
- (void)addUnwrappedTextureCoordinatesForAttributeNamed:(NSString *)textureCoordinateAttributeName;
- (void)flipTextureCoordinatesInAttributeNamed:(NSString *)textureCoordinateAttributeName;
- (void)makeVerticesUnique API_DEPRECATED("Use makeVerticesUniqueAndReturnError:", ios(9.0, 11.0));
- (BOOL)makeVerticesUniqueAndReturnError:(NSError **)error;
- (void)replaceAttributeNamed:(NSString *)name withData:(MDLVertexAttributeData *)newData;
- (void)updateAttributeNamed:(NSString *)name withData:(MDLVertexAttributeData *)newData;
- (void)removeAttributeNamed:(NSString *)name;
@end
@interface MDLMesh (Generators)
- (instancetype)initBoxWithExtent:(vector_float3)extent segments:(vector_uint3)segments inwardNormals:(BOOL)inwardNormals geometryType:(MDLGeometryType)geometryType allocator:(nullable id<MDLMeshBufferAllocator>)allocator;
- (instancetype)initSphereWithExtent:(vector_float3)extent segments:(vector_uint2)segments inwardNormals:(BOOL)inwardNormals geometryType:(MDLGeometryType)geometryType allocator:(nullable id<MDLMeshBufferAllocator>)allocator;
- (instancetype)initHemisphereWithExtent:(vector_float3)extent segments:(vector_uint2)segments inwardNormals:(BOOL)inwardNormals cap:(BOOL)cap geometryType:(MDLGeometryType)geometryType allocator:(nullable id<MDLMeshBufferAllocator>)allocator;
- (instancetype)initCylinderWithExtent:(vector_float3)extent segments:(vector_uint2)segments inwardNormals:(BOOL)inwardNormals topCap:(BOOL)topCap bottomCap:(BOOL)bottomCap geometryType:(MDLGeometryType)geometryType
                             allocator:(nullable id<MDLMeshBufferAllocator>)allocator;
- (instancetype)initCapsuleWithExtent:(vector_float3)extent cylinderSegments:(vector_uint2)segments hemisphereSegments:(int)hemisphereSegments inwardNormals:(BOOL)inwardNormals geometryType:(MDLGeometryType)geometryType
                            allocator:(nullable id<MDLMeshBufferAllocator>)allocator;
- (instancetype)initConeWithExtent:(vector_float3)extent segments:(vector_uint2)segments inwardNormals:(BOOL)inwardNormals cap:(BOOL)cap geometryType:(MDLGeometryType)geometryType allocator:(nullable id<MDLMeshBufferAllocator>)allocator;
- (instancetype)initPlaneWithExtent:(vector_float3)extent segments:(vector_uint2)segments geometryType:(MDLGeometryType)geometryType allocator:(nullable id<MDLMeshBufferAllocator>)allocator;
- (instancetype)initIcosahedronWithExtent:(vector_float3)extent inwardNormals:(BOOL)inwardNormals geometryType:(MDLGeometryType)geometryType allocator:(nullable id<MDLMeshBufferAllocator>)allocator;
- (instancetype)initMeshBySubdividingMesh:(MDLMesh *)mesh submeshIndex:(int)submeshIndex subdivisionLevels:(unsigned int)subdivisionLevels allocator:(nullable id<MDLMeshBufferAllocator>)allocator;
+ (instancetype)newBoxWithDimensions:(vector_float3)dimensions segments:(vector_uint3)segments geometryType:(MDLGeometryType)geometryType inwardNormals:(BOOL)inwardNormals allocator:(nullable id<MDLMeshBufferAllocator>)allocator;
+ (instancetype)newEllipsoidWithRadii:(vector_float3)radii radialSegments:(NSUInteger)radialSegments verticalSegments:(NSUInteger)verticalSegments geometryType:(MDLGeometryType)geometryType inwardNormals:(BOOL)inwardNormals
                           hemisphere:(BOOL)hemisphere allocator:(nullable id<MDLMeshBufferAllocator>)allocator;
+ (instancetype)newCylinderWithHeight:(float)height radii:(vector_float2)radii radialSegments:(NSUInteger)radialSegments verticalSegments:(NSUInteger)verticalSegments geometryType:(MDLGeometryType)geometryType
                        inwardNormals:(BOOL)inwardNormals allocator:(nullable id<MDLMeshBufferAllocator>)allocator;
+ (instancetype)newCapsuleWithHeight:(float)height radii:(vector_float2)radii radialSegments:(NSUInteger)radialSegments verticalSegments:(NSUInteger)verticalSegments hemisphereSegments:(NSUInteger)hemisphereSegments
                        geometryType:(MDLGeometryType)geometryType inwardNormals:(BOOL)inwardNormals allocator:(nullable id<MDLMeshBufferAllocator>)allocator;
+ (instancetype)newEllipticalConeWithHeight:(float)height radii:(vector_float2)radii radialSegments:(NSUInteger)radialSegments verticalSegments:(NSUInteger)verticalSegments geometryType:(MDLGeometryType)geometryType
                              inwardNormals:(BOOL)inwardNormals allocator:(nullable id<MDLMeshBufferAllocator>)allocator;
+ (instancetype)newPlaneWithDimensions:(vector_float2)dimensions segments:(vector_uint2)segments geometryType:(MDLGeometryType)geometryType allocator:(nullable id<MDLMeshBufferAllocator>)allocator;
+ (instancetype)newIcosahedronWithRadius:(float)radius inwardNormals:(BOOL)inwardNormals geometryType:(MDLGeometryType)geometryType allocator:(nullable id<MDLMeshBufferAllocator>)allocator;
+ (instancetype)newIcosahedronWithRadius:(float)radius inwardNormals:(BOOL)inwardNormals allocator:(nullable id<MDLMeshBufferAllocator>)allocator;
+ (nullable instancetype)newSubdividedMesh:(MDLMesh *)mesh submeshIndex:(NSUInteger)submeshIndex subdivisionLevels:(NSUInteger)subdivisionLevels;
@end
@interface MDLMesh (LightBaking)
- (BOOL)generateAmbientOcclusionTextureWithSize:(vector_int2)textureSize raysPerSample:(NSInteger)raysPerSample attenuationFactor:(float)attenuationFactor objectsToConsider:(NSArray<MDLObject *> *)objectsToConsider
                           vertexAttributeNamed:(NSString *)vertexAttributeName materialPropertyNamed:(NSString *)materialPropertyName;
- (BOOL)generateAmbientOcclusionTextureWithQuality:(float)bakeQuality attenuationFactor:(float)attenuationFactor objectsToConsider:(NSArray<MDLObject *> *)objectsToConsider vertexAttributeNamed:(NSString *)vertexAttributeName
                             materialPropertyNamed:(NSString *)materialPropertyName;
- (BOOL)generateAmbientOcclusionVertexColorsWithRaysPerSample:(NSInteger)raysPerSample attenuationFactor:(float)attenuationFactor objectsToConsider:(NSArray<MDLObject *> *)objectsToConsider vertexAttributeNamed:(NSString *)vertexAttributeName;
- (BOOL)generateAmbientOcclusionVertexColorsWithQuality:(float)bakeQuality attenuationFactor:(float)attenuationFactor objectsToConsider:(NSArray<MDLObject *> *)objectsToConsider vertexAttributeNamed:(NSString *)vertexAttributeName;
- (BOOL)generateLightMapTextureWithTextureSize:(vector_int2)textureSize lightsToConsider:(NSArray<MDLLight *> *)lightsToConsider objectsToConsider:(NSArray<MDLObject *> *)objectsToConsider vertexAttributeNamed:(NSString *)vertexAttributeName
                         materialPropertyNamed:(NSString *)materialPropertyName;
- (BOOL)generateLightMapTextureWithQuality:(float)bakeQuality lightsToConsider:(NSArray<MDLLight *> *)lightsToConsider objectsToConsider:(NSArray<MDLObject *> *)objectsToConsider vertexAttributeNamed:(NSString *)vertexAttributeName
                     materialPropertyNamed:(NSString *)materialPropertyName;
- (BOOL)generateLightMapVertexColorsWithLightsToConsider:(NSArray<MDLLight *> *)lightsToConsider objectsToConsider:(NSArray<MDLObject *> *)objectsToConsider vertexAttributeNamed:(NSString *)vertexAttributeName;
@end

// ---- Textures ----
typedef NS_ENUM(NSInteger, MDLTextureChannelEncoding) {
  MDLTextureChannelEncodingUInt8, MDLTextureChannelEncodingUInt16, MDLTextureChannelEncodingUInt24, MDLTextureChannelEncodingUInt32, MDLTextureChannelEncodingFloat16, MDLTextureChannelEncodingFloat32, MDLTextureChannelEncodingFloat16SR,
  MDLTextureChannelEncodingUint8 = MDLTextureChannelEncodingUInt8, MDLTextureChannelEncodingUint16 = MDLTextureChannelEncodingUInt16, MDLTextureChannelEncodingUint24 = MDLTextureChannelEncodingUInt24,
  MDLTextureChannelEncodingUint32 = MDLTextureChannelEncodingUInt32
};
@protocol MDLAssetResolver <NSObject>
- (BOOL)canResolveAssetNamed:(NSString *)name;
- (NSURL *)resolveAssetNamed:(NSString *)name;
@end
@interface MDLTexture : NSObject <MDLNamed>
+ (nullable instancetype)textureNamed:(NSString *)name;
+ (nullable instancetype)textureNamed:(NSString *)name bundle:(nullable NSBundle *)bundleOrNil;
+ (nullable instancetype)textureNamed:(NSString *)name assetResolver:(id<MDLAssetResolver>)resolver;
+ (nullable instancetype)textureCubeWithImagesNamed:(NSArray<NSString *> *)names;
+ (nullable instancetype)textureCubeWithImagesNamed:(NSArray<NSString *> *)names bundle:(nullable NSBundle *)bundleOrNil;
+ (instancetype)irradianceTextureCubeWithTexture:(MDLTexture *)texture name:(nullable NSString *)name dimensions:(vector_int2)dimensions NS_SWIFT_NAME(irradianceTextureCube(with:name:dimensions:));
+ (instancetype)irradianceTextureCubeWithTexture:(MDLTexture *)texture name:(nullable NSString *)name dimensions:(vector_int2)dimensions roughness:(float)roughness NS_SWIFT_NAME(irradianceTextureCube(with:name:dimensions:roughness:));
- (instancetype)init;
- (instancetype)initWithData:(nullable NSData *)pixelData topLeftOrigin:(BOOL)topLeftOrigin name:(nullable NSString *)name dimensions:(vector_int2)dimensions rowStride:(NSInteger)rowStride channelCount:(NSUInteger)channelCount
             channelEncoding:(MDLTextureChannelEncoding)channelEncoding isCube:(BOOL)isCube;
- (BOOL)writeToURL:(NSURL *)URL;
- (BOOL)writeToURL:(NSURL *)URL level:(NSUInteger)level;
- (BOOL)writeToURL:(NSURL *)nsurl type:(CFStringRef)type;
- (BOOL)writeToURL:(NSURL *)nsurl type:(CFStringRef)type level:(NSUInteger)level;
- (nullable CGImageRef)imageFromTexture;
- (nullable CGImageRef)imageFromTextureAtLevel:(NSUInteger)level;
- (nullable NSData *)texelDataWithTopLeftOrigin;
- (nullable NSData *)texelDataWithBottomLeftOrigin;
- (nullable NSData *)texelDataWithTopLeftOriginAtMipLevel:(NSInteger)level create:(BOOL)create;
- (nullable NSData *)texelDataWithBottomLeftOriginAtMipLevel:(NSInteger)level create:(BOOL)create;
@property(nonatomic, readonly) vector_int2 dimensions;
@property(nonatomic, readonly) NSInteger rowStride;
@property(nonatomic, readonly) NSUInteger channelCount, mipLevelCount;
@property(nonatomic, readonly) MDLTextureChannelEncoding channelEncoding;
@property(nonatomic) BOOL isCube, hasAlphaValues;
@end
@interface MDLURLTexture : MDLTexture
- (instancetype)initWithURL:(NSURL *)URL name:(nullable NSString *)name;
@property(nonatomic, copy) NSURL *URL;
@end
@interface MDLCheckerboardTexture : MDLTexture
- (instancetype)initWithDivisions:(float)divisions name:(nullable NSString *)name dimensions:(vector_int2)dimensions channelCount:(int)channelCount channelEncoding:(MDLTextureChannelEncoding)channelEncoding color1:(CGColorRef)color1 color2:(CGColorRef)color2;
@property(nonatomic, assign) float divisions;
@property(nonatomic, nullable) CGColorRef color1, color2;
@end
@interface MDLSkyCubeTexture : MDLTexture
- (instancetype)initWithName:(nullable NSString *)name channelEncoding:(MDLTextureChannelEncoding)channelEncoding textureDimensions:(vector_int2)textureDimensions turbidity:(float)turbidity sunElevation:(float)sunElevation
   upperAtmosphereScattering:(float)upperAtmosphereScattering groundAlbedo:(float)groundAlbedo;
- (instancetype)initWithName:(nullable NSString *)name channelEncoding:(MDLTextureChannelEncoding)channelEncoding textureDimensions:(vector_int2)textureDimensions turbidity:(float)turbidity sunElevation:(float)sunElevation
                  sunAzimuth:(float)sunAzimuth upperAtmosphereScattering:(float)upperAtmosphereScattering groundAlbedo:(float)groundAlbedo;
- (void)updateTexture;
@property(nonatomic, assign) float turbidity, sunElevation, sunAzimuth, upperAtmosphereScattering, groundAlbedo, horizonElevation, gamma, exposure, brightness, contrast, saturation;
@property(nonatomic, nullable) CGColorRef groundColor;
@property(nonatomic, assign) vector_float2 highDynamicRangeCompression;
@end
@interface MDLColorSwatchTexture : MDLTexture
- (instancetype)initWithColorTemperatureGradientFrom:(float)colorTemperature1 toColorTemperature:(float)colorTemperature2 name:(nullable NSString *)name textureDimensions:(vector_int2)textureDimensions;
- (instancetype)initWithColorGradientFrom:(CGColorRef)color1 toColor:(CGColorRef)color2 name:(nullable NSString *)name textureDimensions:(vector_int2)textureDimensions NS_SWIFT_NAME(init(colorGradientFrom:to:name:textureDimensions:));
@end
@interface MDLNoiseTexture : MDLTexture
- (instancetype)initVectorNoiseWithSmoothness:(float)smoothness name:(nullable NSString *)name textureDimensions:(vector_int2)textureDimensions channelEncoding:(MDLTextureChannelEncoding)channelEncoding;
- (instancetype)initScalarNoiseWithSmoothness:(float)smoothness name:(nullable NSString *)name textureDimensions:(vector_int2)textureDimensions channelCount:(int)channelCount channelEncoding:(MDLTextureChannelEncoding)channelEncoding
                                    grayscale:(BOOL)grayscale;
- (instancetype)initCellularNoiseWithFrequency:(float)frequency name:(nullable NSString *)name textureDimensions:(vector_int2)textureDimensions channelEncoding:(MDLTextureChannelEncoding)channelEncoding;
@end
@interface MDLNormalMapTexture : MDLTexture
- (instancetype)initByGeneratingNormalMapWithTexture:(MDLTexture *)sourceTexture name:(nullable NSString *)name smoothness:(float)smoothness contrast:(float)contrast NS_SWIFT_NAME(init(byGeneratingNormalMapWith:name:smoothness:contrast:));
@end

// ---- Materials ----
typedef NS_ENUM(NSUInteger, MDLMaterialSemantic) {
  MDLMaterialSemanticBaseColor, MDLMaterialSemanticSubsurface, MDLMaterialSemanticMetallic, MDLMaterialSemanticSpecular, MDLMaterialSemanticSpecularExponent, MDLMaterialSemanticSpecularTint, MDLMaterialSemanticRoughness,
  MDLMaterialSemanticAnisotropic, MDLMaterialSemanticAnisotropicRotation, MDLMaterialSemanticSheen, MDLMaterialSemanticSheenTint, MDLMaterialSemanticClearcoat, MDLMaterialSemanticClearcoatGloss, MDLMaterialSemanticEmission,
  MDLMaterialSemanticBump, MDLMaterialSemanticOpacity, MDLMaterialSemanticInterfaceIndexOfRefraction, MDLMaterialSemanticMaterialIndexOfRefraction, MDLMaterialSemanticObjectSpaceNormal, MDLMaterialSemanticTangentSpaceNormal,
  MDLMaterialSemanticDisplacement, MDLMaterialSemanticDisplacementScale, MDLMaterialSemanticAmbientOcclusion, MDLMaterialSemanticAmbientOcclusionScale,
  MDLMaterialSemanticNone = 0x8000, MDLMaterialSemanticUserDefined = 0x8001  // the last one is documented
};
typedef NS_ENUM(NSUInteger, MDLMaterialPropertyType) {
  MDLMaterialPropertyTypeNone, MDLMaterialPropertyTypeString, MDLMaterialPropertyTypeURL, MDLMaterialPropertyTypeTexture, MDLMaterialPropertyTypeColor, MDLMaterialPropertyTypeFloat, MDLMaterialPropertyTypeFloat2,
  MDLMaterialPropertyTypeFloat3, MDLMaterialPropertyTypeFloat4, MDLMaterialPropertyTypeMatrix44, MDLMaterialPropertyTypeBuffer
};
typedef NS_ENUM(NSUInteger, MDLMaterialTextureWrapMode) { MDLMaterialTextureWrapModeClamp, MDLMaterialTextureWrapModeRepeat, MDLMaterialTextureWrapModeMirror };
typedef NS_ENUM(NSUInteger, MDLMaterialTextureFilterMode) { MDLMaterialTextureFilterModeNearest, MDLMaterialTextureFilterModeLinear };
typedef NS_ENUM(NSUInteger, MDLMaterialMipMapFilterMode) { MDLMaterialMipMapFilterModeNearest, MDLMaterialMipMapFilterModeLinear };
typedef NS_ENUM(NSUInteger, MDLMaterialFace) { MDLMaterialFaceFront, MDLMaterialFaceBack, MDLMaterialFaceDoubleSided };
@interface MDLTextureFilter : NSObject
@property(nonatomic, assign) MDLMaterialTextureWrapMode sWrapMode, tWrapMode, rWrapMode;
@property(nonatomic, assign) MDLMaterialTextureFilterMode minFilter, magFilter;
@property(nonatomic, assign) MDLMaterialMipMapFilterMode mipFilter;
@end
@interface MDLTextureSampler : NSObject
@property(nonatomic, retain, nullable) MDLTexture *texture;
@property(nonatomic, retain, nullable) MDLTextureFilter *hardwareFilter;
@property(nonatomic, retain, nullable) MDLTransform *transform;
@end
@interface MDLMaterialProperty : NSObject <MDLNamed, NSCopying>
- (instancetype)initWithName:(NSString *)name semantic:(MDLMaterialSemantic)semantic;
- (instancetype)initWithName:(NSString *)name semantic:(MDLMaterialSemantic)semantic float:(float)value;
- (instancetype)initWithName:(NSString *)name semantic:(MDLMaterialSemantic)semantic float2:(vector_float2)value;
- (instancetype)initWithName:(NSString *)name semantic:(MDLMaterialSemantic)semantic float3:(vector_float3)value;
- (instancetype)initWithName:(NSString *)name semantic:(MDLMaterialSemantic)semantic float4:(vector_float4)value;
- (instancetype)initWithName:(NSString *)name semantic:(MDLMaterialSemantic)semantic matrix4x4:(matrix_float4x4)value;
- (instancetype)initWithName:(NSString *)name semantic:(MDLMaterialSemantic)semantic URL:(nullable NSURL *)URL;
- (instancetype)initWithName:(NSString *)name semantic:(MDLMaterialSemantic)semantic string:(nullable NSString *)string;
- (instancetype)initWithName:(NSString *)name semantic:(MDLMaterialSemantic)semantic textureSampler:(nullable MDLTextureSampler *)textureSampler;
- (instancetype)initWithName:(NSString *)name semantic:(MDLMaterialSemantic)semantic color:(CGColorRef)color;
- (void)setProperties:(MDLMaterialProperty *)property;
@property(nonatomic, assign) MDLMaterialSemantic semantic;
@property(nonatomic, assign) MDLMaterialPropertyType type;
@property(nonatomic, copy) NSString *name;
@property(nonatomic, copy, nullable) NSString *stringValue;
@property(nonatomic, copy, nullable) NSURL *URLValue;
@property(nonatomic, retain, nullable) MDLTextureSampler *textureSamplerValue;
@property(nonatomic, nullable) CGColorRef color;
@property(nonatomic, assign) float floatValue, luminance;
@property(nonatomic, assign) vector_float2 float2Value;
@property(nonatomic, assign) vector_float3 float3Value;
@property(nonatomic, assign) vector_float4 float4Value;
@property(nonatomic, assign) matrix_float4x4 matrix4x4;
@end
@interface MDLMaterialPropertyConnection : NSObject <MDLNamed>
- (instancetype)initWithOutput:(MDLMaterialProperty *)output input:(MDLMaterialProperty *)input;
@property(nonatomic, weak, readonly) MDLMaterialProperty *output, *input;
@end
@interface MDLMaterialPropertyNode : NSObject <MDLNamed>
- (instancetype)initWithInputs:(NSArray<MDLMaterialProperty *> *)inputs outputs:(NSArray<MDLMaterialProperty *> *)outputs evaluationFunction:(void (^)(MDLMaterialPropertyNode *))function;
@property(nonatomic, copy) void (^evaluationFunction)(MDLMaterialPropertyNode *);
@property(nonatomic, readonly) NSArray<MDLMaterialProperty *> *inputs, *outputs;
@end
@interface MDLMaterialPropertyGraph : MDLMaterialPropertyNode
- (instancetype)initWithNodes:(NSArray<MDLMaterialPropertyNode *> *)nodes connections:(NSArray<MDLMaterialPropertyConnection *> *)connections;
- (void)evaluate;
@property(nonatomic, readonly) NSArray<MDLMaterialPropertyNode *> *nodes;
@property(nonatomic, readonly) NSArray<MDLMaterialPropertyConnection *> *connections;
@end
@interface MDLScatteringFunction : NSObject <MDLNamed>
@property(nonatomic, copy) NSString *name;
@property(nonatomic, retain, readonly) MDLMaterialProperty *baseColor, *emission, *specular, *materialIndexOfRefraction, *interfaceIndexOfRefraction, *normal, *ambientOcclusion, *ambientOcclusionScale;
@end
@interface MDLPhysicallyPlausibleScatteringFunction : MDLScatteringFunction
@property(nonatomic, readonly) NSInteger version;
@property(nonatomic, retain, readonly) MDLMaterialProperty *subsurface, *metallic, *specularAmount, *specularTint, *roughness, *anisotropic, *anisotropicRotation, *sheen, *sheenTint, *clearcoat, *clearcoatGloss;
@end
@interface MDLMaterial : NSObject <MDLNamed, NSFastEnumeration>
- (instancetype)initWithName:(NSString *)name scatteringFunction:(MDLScatteringFunction *)scatteringFunction;
- (void)setProperty:(MDLMaterialProperty *)property;
- (void)removeProperty:(MDLMaterialProperty *)property;
- (nullable MDLMaterialProperty *)propertyNamed:(NSString *)name;
- (nullable MDLMaterialProperty *)propertyWithSemantic:(MDLMaterialSemantic)semantic;
- (NSArray<MDLMaterialProperty *> *)propertiesWithSemantic:(MDLMaterialSemantic)semantic;
- (void)removeAllProperties;
- (void)resolveTexturesWithResolver:(id<MDLAssetResolver>)resolver;
- (void)loadTexturesUsingResolver:(id<MDLAssetResolver>)resolver;
@property(nonatomic, retain, readonly) MDLScatteringFunction *scatteringFunction;
@property(nonatomic, copy) NSString *name;
@property(nonatomic, retain, nullable) MDLMaterial *baseMaterial;
- (nullable MDLMaterialProperty *)objectAtIndexedSubscript:(NSUInteger)idx;
- (nullable MDLMaterialProperty *)objectForKeyedSubscript:(NSString *)name;
@property(nonatomic, readonly) NSUInteger count;
@property(nonatomic) MDLMaterialFace materialFace;
@end

// ---- Cameras ----
typedef NS_ENUM(NSUInteger, MDLCameraProjection) { MDLCameraProjectionPerspective, MDLCameraProjectionOrthographic };
@interface MDLCamera : MDLObject
@property(nonatomic, readonly) matrix_float4x4 projectionMatrix;
@property(nonatomic, assign) MDLCameraProjection projection;
- (void)frameBoundingBox:(MDLAxisAlignedBoundingBox)boundingBox setNearAndFar:(BOOL)setNearAndFar;
- (void)lookAt:(vector_float3)focusPosition;
- (void)lookAt:(vector_float3)focusPosition from:(vector_float3)cameraPosition;
- (vector_float3)rayTo:(vector_int2)pixel forViewPort:(vector_int2)size;
@property(nonatomic, assign) float nearVisibilityDistance, farVisibilityDistance, worldToMetersConversionScale, barrelDistortion, fisheyeDistortion, opticalVignetting, chromaticAberration, focalLength, focusDistance, fieldOfView, fStop;
@property(nonatomic, assign) NSUInteger apertureBladeCount;
@property(nonatomic, assign) float maximumCircleOfConfusion;
- (MDLTexture *)bokehKernelWithSize:(vector_int2)size;
@property(nonatomic, assign) NSTimeInterval shutterOpenInterval;
@property(nonatomic, assign) float sensorVerticalAperture, sensorAspect;
@property(nonatomic, assign) vector_float2 sensorEnlargement, sensorShift;
@property(nonatomic, assign) vector_float3 flash, exposure;
@property(nonatomic, assign) vector_float2 exposureCompression;
@end
@interface MDLStereoscopicCamera : MDLCamera
@property(nonatomic, assign) float interPupillaryDistance, leftVergence, rightVergence, overlap;
@property(nonatomic, readonly) matrix_float4x4 leftViewMatrix, rightViewMatrix, leftProjectionMatrix, rightProjectionMatrix;
@end

// ---- Lights ----
typedef NS_ENUM(NSUInteger, MDLLightType) {
  MDLLightTypeUnknown, MDLLightTypeAmbient, MDLLightTypeDirectional, MDLLightTypeSpot, MDLLightTypePoint, MDLLightTypeLinear, MDLLightTypeDiscArea, MDLLightTypeRectangularArea, MDLLightTypeSuperElliptical, MDLLightTypePhotometric,
  MDLLightTypeProbe, MDLLightTypeEnvironment
};
@interface MDLLight : MDLObject
- (CGColorRef)irradianceAtPoint:(vector_float3)point CF_RETURNS_NOT_RETAINED;
- (CGColorRef)irradianceAtPoint:(vector_float3)point colorSpace:(CGColorSpaceRef)colorSpace CF_RETURNS_NOT_RETAINED;
@property(nonatomic, readwrite) MDLLightType lightType;
@property(nonatomic, copy, readwrite) NSString *colorSpace;
@end
@interface MDLPhysicallyPlausibleLight : MDLLight
- (void)setColorByTemperature:(float)temperature;
@property(nonatomic, nullable) CGColorRef color;
@property(nonatomic, readwrite) float lumens, innerConeAngle, outerConeAngle, attenuationStartDistance, attenuationEndDistance;
@end
@interface MDLAreaLight : MDLPhysicallyPlausibleLight
@property(nonatomic, readwrite) float areaRadius;
@property(nonatomic, readwrite) vector_float2 superEllipticPower;
@property(nonatomic, readwrite) float aspect;
@end
@interface MDLPhotometricLight : MDLPhysicallyPlausibleLight
- (nullable instancetype)initWithIESProfile:(NSURL *)URL;
- (void)generateSphericalHarmonicsFromLight:(NSUInteger)sphericalHarmonicsLevel;
- (void)generateCubemapFromLight:(NSUInteger)textureSize;
@property(nonatomic, retain, readonly, nullable) MDLTexture *lightCubeMap;
@property(nonatomic, readonly) NSUInteger sphericalHarmonicsLevel;
@property(nonatomic, copy, readonly, nullable) NSData *sphericalHarmonicsCoefficients;
@end
@interface MDLLightProbe : MDLLight
- (instancetype)initWithReflectiveTexture:(nullable MDLTexture *)reflectiveTexture irradianceTexture:(nullable MDLTexture *)irradianceTexture;
- (void)generateSphericalHarmonicsFromIrradiance:(NSUInteger)sphericalHarmonicsLevel;
@property(nonatomic, retain, readonly, nullable) MDLTexture *reflectiveTexture, *irradianceTexture;
@property(nonatomic, readonly) NSUInteger sphericalHarmonicsLevel;
@property(nonatomic, copy, readonly, nullable) NSData *sphericalHarmonicsCoefficients;
@end
typedef NS_ENUM(NSInteger, MDLProbePlacement) { MDLProbePlacementUniformGrid, MDLProbePlacementIrradianceDistribution };
@protocol MDLLightProbeIrradianceDataSource <NSObject>
@property MDLAxisAlignedBoundingBox boundingBox;
@optional
@property NSUInteger sphericalHarmonicsLevel;
- (NSData *)sphericalHarmonicsCoefficientsAtPosition:(vector_float3)position;
@end

// ---- Skeletons ----
@protocol MDLJointAnimation
@end
@interface MDLSkeleton : MDLObject <NSCopying>
- (instancetype)initWithName:(NSString *)name jointPaths:(NSArray<NSString *> *)jointPaths;
@property(nonatomic, readonly) NSArray<NSString *> *jointPaths;
@property(nonatomic, readonly) MDLMatrix4x4Array *jointBindTransforms, *jointRestTransforms;
@end
@interface MDLPackedJointAnimation : MDLObject <NSCopying, MDLJointAnimation>
- (instancetype)initWithName:(NSString *)name jointPaths:(NSArray<NSString *> *)jointPaths;
@property(nonatomic, readonly) NSArray<NSString *> *jointPaths;
@property(nonatomic, readonly) MDLAnimatedVector3Array *translations, *scales;
@property(nonatomic, readonly) MDLAnimatedQuaternionArray *rotations;
@end
@interface MDLAnimationBindComponent : NSObject <NSCopying, MDLComponent>
@property(nonatomic, retain, nullable) MDLSkeleton *skeleton;
@property(nonatomic, retain, nullable) id<MDLJointAnimation> jointAnimation;
@property(nonatomic, retain, nullable) NSArray<NSString *> *jointPaths;
@property(nonatomic) matrix_double4x4 geometryBindTransform;
@end

// ---- Files ----
@interface MDLRelativeAssetResolver : NSObject <MDLAssetResolver>
- (instancetype)initWithAsset:(MDLAsset *)asset;
@property(nonatomic, weak, readwrite, nullable) MDLAsset *asset;
@end
@interface MDLPathAssetResolver : NSObject <MDLAssetResolver>
- (instancetype)initWithPath:(NSString *)path;
@property(nonatomic, copy, readwrite) NSString *path;
@end
@interface MDLBundleAssetResolver : NSObject <MDLAssetResolver>
- (instancetype)initWithBundle:(NSString *)path;
@property(nonatomic, copy, readwrite) NSString *path;
@end
@interface MDLAsset : NSObject <NSCopying, NSFastEnumeration>
- (instancetype)initWithURL:(NSURL *)URL;
- (instancetype)initWithURL:(nullable NSURL *)URL vertexDescriptor:(nullable MDLVertexDescriptor *)vertexDescriptor bufferAllocator:(nullable id<MDLMeshBufferAllocator>)bufferAllocator;
- (instancetype)initWithBufferAllocator:(nullable id<MDLMeshBufferAllocator>)bufferAllocator;
- (instancetype)initWithURL:(NSURL *)URL vertexDescriptor:(nullable MDLVertexDescriptor *)vertexDescriptor bufferAllocator:(nullable id<MDLMeshBufferAllocator>)bufferAllocator preserveTopology:(BOOL)preserveTopology
                      error:(NSError *_Nullable __autoreleasing *_Nullable)error NS_SWIFT_NOTHROW;
- (BOOL)exportAssetToURL:(NSURL *)URL error:(NSError **)error;
- (nullable MDLObject *)objectAtPath:(NSString *)path;
+ (BOOL)canImportFileExtension:(NSString *)extension;
+ (BOOL)canExportFileExtension:(NSString *)extension;
- (NSArray<MDLObject *> *)childObjectsOfClass:(Class)objectClass;
- (void)loadTextures;
- (MDLAxisAlignedBoundingBox)boundingBoxAtTime:(NSTimeInterval)time;
@property(nonatomic, readonly) MDLAxisAlignedBoundingBox boundingBox;
@property(nonatomic, readwrite) NSTimeInterval frameInterval, startTime, endTime;
@property(nonatomic, readwrite) vector_float3 upAxis;
@property(nonatomic, retain, readonly, nullable) NSURL *URL;
@property(nonatomic, retain, nullable) id<MDLAssetResolver> resolver;
@property(nonatomic, retain, readonly) id<MDLMeshBufferAllocator> bufferAllocator;
@property(nonatomic, retain, readonly, nullable) MDLVertexDescriptor *vertexDescriptor;
- (void)addObject:(MDLObject *)object;
- (void)removeObject:(MDLObject *)object;
@property(nonatomic, readonly) NSUInteger count;
- (nullable MDLObject *)objectAtIndexedSubscript:(NSUInteger)index;
- (MDLObject *)objectAtIndex:(NSUInteger)index;
@property(nonatomic, retain) id<MDLObjectContainerComponent> masters API_DEPRECATED_WITH_REPLACEMENT("originals", ios(9.0, 15.0));
@property(nonatomic, retain) id<MDLObjectContainerComponent> originals, animations;
@end
@interface MDLAsset (LightProbes)
+ (NSArray<MDLLightProbe *> *)placeLightProbesWithDensity:(float)value heuristic:(MDLProbePlacement)type usingIrradianceDataSource:(id<MDLLightProbeIrradianceDataSource>)dataSource;
@end
NS_ASSUME_NONNULL_END
#endif
