#ifndef APX_OPENGLES_EAGL_H
#define APX_OPENGLES_EAGL_H
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, EAGLRenderingAPI) {
  kEAGLRenderingAPIOpenGLES1 = 1,
  kEAGLRenderingAPIOpenGLES2 = 2,
  kEAGLRenderingAPIOpenGLES3 = 3,
};

FOUNDATION_EXPORT NSString *const kEAGLDrawablePropertyRetainedBacking;
FOUNDATION_EXPORT NSString *const kEAGLDrawablePropertyColorFormat;
FOUNDATION_EXPORT NSString *const kEAGLColorFormatRGBA8;
FOUNDATION_EXPORT NSString *const kEAGLColorFormatRGB565;
FOUNDATION_EXPORT NSString *const kEAGLColorFormatSRGBA8;

@protocol EAGLDrawable
@property(nullable, copy) NSDictionary<NSString *, id> *drawableProperties;
@property BOOL presentsWithTransaction;
@end

@interface EAGLSharegroup : NSObject
@property(nullable, copy, nonatomic) NSString *debugLabel;
@end

@interface EAGLContext : NSObject
- (instancetype)init NS_UNAVAILABLE;
- (nullable instancetype)initWithAPI:(EAGLRenderingAPI)api;
- (nullable instancetype)initWithAPI:(EAGLRenderingAPI)api sharegroup:(EAGLSharegroup *)sharegroup NS_DESIGNATED_INITIALIZER;
+ (BOOL)setCurrentContext:(nullable EAGLContext *)context;
+ (nullable EAGLContext *)currentContext;
@property(readonly) EAGLRenderingAPI API;
@property(readonly) EAGLSharegroup *sharegroup;
@property(nullable, copy, nonatomic) NSString *debugLabel;
@property(getter=isMultiThreaded, nonatomic) BOOL multiThreaded;
- (BOOL)renderbufferStorage:(NSUInteger)target fromDrawable:(nullable id<EAGLDrawable>)drawable;
- (BOOL)presentRenderbuffer:(NSUInteger)target;
- (BOOL)presentRenderbuffer:(NSUInteger)target atTime:(CFTimeInterval)presentationTime;
- (BOOL)presentRenderbuffer:(NSUInteger)target afterMinimumDuration:(CFTimeInterval)duration;
@end

NS_ASSUME_NONNULL_END
#endif
