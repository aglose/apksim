#pragma once
#import <Foundation/Foundation.h>
#import <UIKit/UIGeometry.h>
#import <UIKit/UIView.h>

NS_ASSUME_NONNULL_BEGIN
NS_REFINED_FOR_SWIFT
@interface UICornerRadius : NSObject <NSCopying>
+ (instancetype)fixedRadius:(CGFloat)radius;
+ (instancetype)containerConcentricRadius;
+ (instancetype)containerConcentricRadiusWithMinimum:(CGFloat)minimum NS_SWIFT_NAME(containerConcentric(minimum:));
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end

NS_REFINED_FOR_SWIFT
@interface UICornerConfiguration : NSObject <NSCopying>
+ (instancetype)configurationWithRadius:(UICornerRadius *)radius;
+ (instancetype)configurationWithTopLeftRadius:(nullable UICornerRadius *)topLeftRadius topRightRadius:(nullable UICornerRadius *)topRightRadius
                              bottomLeftRadius:(nullable UICornerRadius *)bottomLeftRadius bottomRightRadius:(nullable UICornerRadius *)bottomRightRadius;
+ (instancetype)capsuleConfiguration;
+ (instancetype)capsuleConfigurationWithMaximumRadius:(CGFloat)maximumRadius NS_SWIFT_NAME(capsule(maximumRadius:));
+ (instancetype)configurationWithUniformRadius:(UICornerRadius *)radius;
+ (instancetype)configurationWithUniformLeftRadius:(UICornerRadius *)leftRadius uniformRightRadius:(UICornerRadius *)rightRadius;
+ (instancetype)configurationWithUniformTopRadius:(UICornerRadius *)topRadius uniformBottomRadius:(UICornerRadius *)bottomRadius;
+ (instancetype)configurationWithUniformBottomRadius:(UICornerRadius *)bottomRadius topLeftRadius:(nullable UICornerRadius *)topLeftRadius
                                      topRightRadius:(nullable UICornerRadius *)topRightRadius;
+ (instancetype)configurationWithUniformLeftRadius:(UICornerRadius *)leftRadius topRightRadius:(nullable UICornerRadius *)topRightRadius
                                 bottomRightRadius:(nullable UICornerRadius *)bottomRightRadius;
+ (instancetype)configurationWithUniformRightRadius:(UICornerRadius *)rightRadius topLeftRadius:(nullable UICornerRadius *)topLeftRadius
                                   bottomLeftRadius:(nullable UICornerRadius *)bottomLeftRadius;
+ (instancetype)configurationWithUniformTopRadius:(UICornerRadius *)topRadius bottomLeftRadius:(nullable UICornerRadius *)bottomLeftRadius
                                bottomRightRadius:(nullable UICornerRadius *)bottomRightRadius;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end

@interface UIView (UICornerConfiguration)
@property(nonatomic, copy) UICornerConfiguration *cornerConfiguration NS_REFINED_FOR_SWIFT;
- (CGFloat)effectiveRadiusForCorner:(UIRectCorner)corner NS_SWIFT_NAME(effectiveRadius(corner:));
@end
NS_ASSUME_NONNULL_END
