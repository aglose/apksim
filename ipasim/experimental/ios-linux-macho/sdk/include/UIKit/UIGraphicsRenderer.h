#ifndef UIGRAPHICSRENDERER_H
#define UIGRAPHICSRENDERER_H
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
@class UIGraphicsRenderer, UITraitCollection;
@interface UIGraphicsRendererFormat : NSObject <NSCopying>
+ (instancetype)defaultFormat;
+ (instancetype)preferredFormat;
@property(nonatomic, readonly) CGRect bounds;
@end

@interface UIGraphicsRendererContext : NSObject
@property(nonatomic, readonly) CGContextRef CGContext;
- (CGContextRef)CGContext NS_RETURNS_INNER_POINTER CF_RETURNS_NOT_RETAINED;
@property(nonatomic, readonly) __kindof UIGraphicsRendererFormat *format;
- (void)fillRect:(CGRect)rect;
- (void)fillRect:(CGRect)rect blendMode:(CGBlendMode)blendMode;
- (void)strokeRect:(CGRect)rect;
- (void)strokeRect:(CGRect)rect blendMode:(CGBlendMode)blendMode;
- (void)clipToRect:(CGRect)rect;
@end

@interface UIGraphicsRenderer : NSObject
- (instancetype)initWithBounds:(CGRect)bounds;
- (instancetype)initWithBounds:(CGRect)bounds format:(UIGraphicsRendererFormat *)format;
@property(nonatomic, readonly) __kindof UIGraphicsRendererFormat *format;
@property(nonatomic, readonly) BOOL allowsImageOutput;
@end
NS_ASSUME_NONNULL_END
#endif
