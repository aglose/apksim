#ifndef APX_NSDATAASSET_H
#define APX_NSDATAASSET_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
typedef NSString *NSDataAssetName NS_TYPED_EXTENSIBLE_ENUM;
@interface NSDataAsset : NSObject <NSCopying>
- (nullable instancetype)initWithName:(NSDataAssetName)name;
- (nullable instancetype)initWithName:(NSDataAssetName)name bundle:(nullable NSBundle *)bundle;
@property(nonatomic, readonly, copy) NSDataAssetName name;
@property(nonatomic, readonly, copy) NSData *data;
@property(nonatomic, readonly, copy) NSString *typeIdentifier;
@end
NS_ASSUME_NONNULL_END
#endif
