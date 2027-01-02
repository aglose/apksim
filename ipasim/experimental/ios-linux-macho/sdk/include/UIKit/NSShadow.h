#ifndef NSSHADOW_H
#define NSSHADOW_H
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
@interface NSShadow : NSObject <NSCopying, NSSecureCoding>
@property(nonatomic, assign) CGSize shadowOffset;
@property(nonatomic, assign) CGFloat shadowBlurRadius;
@property(nonatomic, strong, nullable) id shadowColor;  // UIColor, or a CGColorRef as an object
@end
NS_ASSUME_NONNULL_END
#endif
