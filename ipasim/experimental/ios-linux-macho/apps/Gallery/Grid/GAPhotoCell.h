#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface GAPhotoCell : UICollectionViewCell
@property (class, nonatomic, readonly) NSString *reuseIdentifier;
@property (nonatomic, copy, nullable) NSString *photoIdentifier;  // whose image the cell waits for
- (void)setImage:(nullable UIImage *)image animated:(BOOL)animated;
@property (nonatomic, readonly) UIImageView *imageView;
@end

@interface GAAlbumHeader : UICollectionReusableView
@property (class, nonatomic, readonly) NSString *reuseIdentifier;
@property (nonatomic, readonly) UILabel *titleLabel, *countLabel;
@end

NS_ASSUME_NONNULL_END
