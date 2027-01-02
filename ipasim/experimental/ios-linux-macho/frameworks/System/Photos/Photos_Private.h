// What the library, its change requests and the pickers share.
#import <Photos/Photos.h>
#import <PhotosUI/PhotosUI.h>
#import "ApxSystem_Private.h"

// The library as it is now: "assets" and "albums", each a list of records as they were added. Never changed, only
// replaced. A record of an asset: id, type (PHAssetMediaType), file, name, uti, width, height, duration, created,
// modified, favorite, hidden, latitude and longitude. An edited one has its last version there, and further: "original" and, if
// the last edit began from an earlier edit, "base", each with file, uti, width, height and duration; "adjustment" with
// formatIdentifier, formatVersion and data; "adjusted", the time. "others" are more files: type, file, uti, name.
// One of an album: id, title, created, assets (their ids).
NSDictionary<NSString *, NSArray<NSDictionary *> *> *ApxPhotos(void);
BOOL ApxPhotosReplace(NSDictionary *with);  // saves it; NO: all is as it was
NSURL *ApxPhotosFolder(void);
extern os_unfair_lock ApxPhotosLock;  // around reading, changing and replacing it

@interface PHObject (Apx)
- (instancetype)_apxInitWithIdentifier:(NSString *)identifier __attribute__((objc_method_family(init)));
@end
@interface PHAsset (Apx)
+ (PHAsset *)_apxWith:(NSDictionary *)record;
- (NSDictionary *)_apxRecord;
- (NSURL *)_apxURL;
- (PHAsset *)_apxVersion:(NSString *)which;  // "original" or "base"; itself if there is none
@end
@interface PHContentEditingOutput (Apx)
- (NSString *)_apxAsset;  // its identifier
- (NSString *)_apxFrom;   // the file that the edit began from, nil: of a new asset
@end
@interface PHAssetCollection (Apx)
- (NSDictionary *)_apxRecord;  // nil for one that is not an album
@end
@interface PHFetchResult (Apx)
+ (PHFetchResult *)_apxOf:(NSArray * (^)(NSDictionary *library))find;  // `find` again tells what a change did to it
- (PHFetchResult *)_apxIn:(NSDictionary *)library;
- (NSArray *)_apxAll;
@end
@interface PHChange (Apx)
- (instancetype)_apxFrom:(NSDictionary *)before to:(NSDictionary *)after __attribute__((objc_method_family(init)));
@end
@interface PHPickerFilter (Apx)
- (BOOL)_apxTakes:(PHAsset *)asset;
@end
// Upright; no side longer than `longest` pixels unless that is 0. nil if it cannot be read, as a video without the
// plugin for them. Any thread.
UIImage *ApxPhotoImage(PHAsset *asset, CGFloat longest);

// All that is in the library and passes, the newest first. It asks for no permission: the app gets what is chosen.
@interface ApxPhotoGrid : UIView
- (instancetype)initWithLimit:(NSInteger)limit chosen:(NSArray<NSString *> *)identifiers
                        takes:(BOOL (^)(PHAsset *asset))takes changed:(void (^)(void))changed;
@property (nonatomic, readonly) BOOL empty;
@property (nonatomic, readonly) NSArray<PHAsset *> *chosen;  // in the order of choosing
@end
