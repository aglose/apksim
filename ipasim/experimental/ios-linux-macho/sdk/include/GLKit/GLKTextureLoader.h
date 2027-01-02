// GLKit: textures from pictures and PVR files.
#ifndef APX_GLKTEXTURELOADER_H
#define APX_GLKTEXTURELOADER_H
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <OpenGLES/EAGL.h>
#import <OpenGLES/ES3/gl.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const GLKTextureLoaderApplyPremultiplication;
extern NSString *const GLKTextureLoaderGenerateMipmaps;
extern NSString *const GLKTextureLoaderOriginBottomLeft;
extern NSString *const GLKTextureLoaderGrayscaleAsAlpha;
extern NSString *const GLKTextureLoaderSRGB;

extern NSString *const GLKTextureLoaderErrorDomain;
extern NSString *const GLKTextureLoaderErrorKey;
extern NSString *const GLKTextureLoaderGLErrorKey;

// UNDOCUMENTED: the numbers, in the order of the names.
typedef enum __attribute__((ns_error_domain(GLKTextureLoaderErrorDomain), enum_extensibility(open))) GLKTextureLoaderError : GLuint GLKTextureLoaderError;
enum GLKTextureLoaderError : GLuint {
  GLKTextureLoaderErrorAlphaPremultiplicationFailure = 0,
  GLKTextureLoaderErrorCompressedTextureUpload,
  GLKTextureLoaderErrorCubeMapInvalidNumFiles,
  GLKTextureLoaderErrorDataPreprocessingFailure,
  GLKTextureLoaderErrorFileOrURLNotFound,
  GLKTextureLoaderErrorIncompatibleFormatSRGB,
  GLKTextureLoaderErrorInvalidCGImage,
  GLKTextureLoaderErrorInvalidEAGLContext,
  GLKTextureLoaderErrorInvalidNSData,
  GLKTextureLoaderErrorMipmapUnsupported,
  GLKTextureLoaderErrorPVRAtlasUnsupported,
  GLKTextureLoaderErrorReorientationFailure,
  GLKTextureLoaderErrorUncompressedTextureUpload,
  GLKTextureLoaderErrorUnknownFileType,
  GLKTextureLoaderErrorUnknownPathType,
  GLKTextureLoaderErrorUnsupportedBitDepth,
  GLKTextureLoaderErrorUnsupportedCubeMapDimensions,
  GLKTextureLoaderErrorUnsupportedOrientation,
  GLKTextureLoaderErrorUnsupportedPVRFormat,
  GLKTextureLoaderErrorUnsupportedTextureTarget,
};

typedef NS_ENUM(GLint, GLKTextureInfoAlphaState) {
  GLKTextureInfoAlphaStateNone = 0,
  GLKTextureInfoAlphaStateNonPremultiplied,
  GLKTextureInfoAlphaStatePremultiplied,
};
typedef NS_ENUM(GLint, GLKTextureInfoOrigin) { GLKTextureInfoOriginUnknown = 0, GLKTextureInfoOriginTopLeft, GLKTextureInfoOriginBottomLeft };

@interface GLKTextureInfo : NSObject <NSCopying>
@property(readonly) GLuint name;
@property(readonly) GLenum target;
@property(readonly) GLuint width;
@property(readonly) GLuint height;
@property(readonly) GLuint depth;
@property(readonly) GLKTextureInfoAlphaState alphaState;
@property(readonly) GLKTextureInfoOrigin textureOrigin;
@property(readonly) BOOL containsMipmaps;
@property(readonly) GLuint mimapLevelCount;
@property(readonly) GLuint arrayLength;
@end

typedef void (^GLKTextureLoaderCallback)(GLKTextureInfo *_Nullable textureInfo, NSError *_Nullable outError);

@interface GLKTextureLoader : NSObject
- (instancetype)initWithSharegroup:(EAGLSharegroup *)sharegroup;

+ (nullable GLKTextureInfo *)textureWithContentsOfFile:(NSString *)path options:(nullable NSDictionary<NSString *, NSNumber *> *)options error:(NSError *_Nullable *_Nullable)outError;
+ (nullable GLKTextureInfo *)textureWithContentsOfURL:(NSURL *)url options:(nullable NSDictionary<NSString *, NSNumber *> *)options error:(NSError *_Nullable *_Nullable)outError;
+ (nullable GLKTextureInfo *)textureWithName:(NSString *)name scaleFactor:(CGFloat)scaleFactor bundle:(nullable NSBundle *)bundle options:(nullable NSDictionary<NSString *, NSNumber *> *)options error:(NSError *_Nullable *_Nullable)outError;
+ (nullable GLKTextureInfo *)textureWithContentsOfData:(NSData *)data options:(nullable NSDictionary<NSString *, NSNumber *> *)options error:(NSError *_Nullable *_Nullable)outError;
+ (nullable GLKTextureInfo *)textureWithCGImage:(CGImageRef)cgImage options:(nullable NSDictionary<NSString *, NSNumber *> *)options error:(NSError *_Nullable *_Nullable)outError;
+ (nullable GLKTextureInfo *)cubeMapWithContentsOfFiles:(NSArray<id> *)paths options:(nullable NSDictionary<NSString *, NSNumber *> *)options error:(NSError *_Nullable *_Nullable)outError;
+ (nullable GLKTextureInfo *)cubeMapWithContentsOfFile:(NSString *)path options:(nullable NSDictionary<NSString *, NSNumber *> *)options error:(NSError *_Nullable *_Nullable)outError;
+ (nullable GLKTextureInfo *)cubeMapWithContentsOfURL:(NSURL *)url options:(nullable NSDictionary<NSString *, NSNumber *> *)options error:(NSError *_Nullable *_Nullable)outError;

- (void)textureWithContentsOfFile:(NSString *)path options:(nullable NSDictionary<NSString *, NSNumber *> *)options queue:(nullable dispatch_queue_t)queue completionHandler:(GLKTextureLoaderCallback)block;
- (void)textureWithContentsOfURL:(NSURL *)url options:(nullable NSDictionary<NSString *, NSNumber *> *)options queue:(nullable dispatch_queue_t)queue completionHandler:(GLKTextureLoaderCallback)block;
- (void)textureWithName:(NSString *)name scaleFactor:(CGFloat)scaleFactor bundle:(nullable NSBundle *)bundle options:(nullable NSDictionary<NSString *, NSNumber *> *)options queue:(nullable dispatch_queue_t)queue completionHandler:(GLKTextureLoaderCallback)block;
- (void)textureWithContentsOfData:(NSData *)data options:(nullable NSDictionary<NSString *, NSNumber *> *)options queue:(nullable dispatch_queue_t)queue completionHandler:(GLKTextureLoaderCallback)block;
- (void)textureWithCGImage:(CGImageRef)cgImage options:(nullable NSDictionary<NSString *, NSNumber *> *)options queue:(nullable dispatch_queue_t)queue completionHandler:(GLKTextureLoaderCallback)block;
- (void)cubeMapWithContentsOfFiles:(NSArray<id> *)paths options:(nullable NSDictionary<NSString *, NSNumber *> *)options queue:(nullable dispatch_queue_t)queue completionHandler:(GLKTextureLoaderCallback)block;
- (void)cubeMapWithContentsOfFile:(NSString *)path options:(nullable NSDictionary<NSString *, NSNumber *> *)options queue:(nullable dispatch_queue_t)queue completionHandler:(GLKTextureLoaderCallback)block;
- (void)cubeMapWithContentsOfURL:(NSURL *)url options:(nullable NSDictionary<NSString *, NSNumber *> *)options queue:(nullable dispatch_queue_t)queue completionHandler:(GLKTextureLoaderCallback)block;
@end

NS_ASSUME_NONNULL_END
#endif
