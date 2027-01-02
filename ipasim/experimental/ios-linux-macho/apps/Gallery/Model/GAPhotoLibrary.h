#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, GAPhotoKind) {
  GAPhotoKindBars,      // colours and greys with exact values
  GAPhotoKindBlend,     // one colour over another in eight blend modes
  GAPhotoKindClip,      // clipping and transforms
  GAPhotoKindDunes,
  GAPhotoKindHarbour,
  GAPhotoKindAurora,
};

@interface GAPhoto : NSObject
@property (nonatomic, readonly, copy) NSString *identifier;
@property (nonatomic, readonly, copy) NSString *title;
@property (nonatomic, readonly) NSDate *date;
@property (nonatomic, readonly) GAPhotoKind kind;
@property (nonatomic, readonly) uint32_t seed;
@property (nonatomic, readonly) CGSize pixelSize;
@end

@interface GAAlbum : NSObject
@property (nonatomic, readonly, copy) NSString *title;
@property (nonatomic, readonly, copy) NSArray<GAPhoto *> *photos;
@end

@interface GAPhotoLibrary : NSObject
@property (class, nonatomic, readonly) GAPhotoLibrary *sharedLibrary;
@property (nonatomic, readonly, copy) NSArray<GAAlbum *> *albums;
@property (nonatomic, readonly, copy) NSArray<GAPhoto *> *allPhotos;
- (nullable NSIndexPath *)indexPathOfPhoto:(GAPhoto *)photo;
@end

NS_ASSUME_NONNULL_END
