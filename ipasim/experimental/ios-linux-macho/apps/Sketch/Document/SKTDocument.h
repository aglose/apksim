#import <UIKit/UIKit.h>

#import "SKTStroke.h"

NS_ASSUME_NONNULL_BEGIN

/// Posted on the main thread with the document as object. SKTChangedRectKey holds the CGRect to draw again, or is missing.
extern NSNotificationName const SKTDocumentDidChangeNotification;
extern NSString *const SKTChangedRectKey;

@interface SKTLayer : NSObject <NSSecureCoding>
@property (nonatomic, copy) NSString *name;
@property (nonatomic, getter=isVisible) BOOL visible;
@property (nonatomic, readonly) NSArray<SKTStroke *> *strokes;
@property (nonatomic, readonly) NSString *strokeCountText;  // "1 stroke", "2 strokes"
- (instancetype)initWithName:(NSString *)name;
@end

@interface SKTSticker : NSObject <NSSecureCoding, NSCopying>
@property (nonatomic) CGPoint center;
@property (nonatomic) CGFloat scale;
@property (nonatomic) CGFloat angle;  // radians
@property (nonatomic, readonly) CGAffineTransform transform;
@end

@interface SKTDocument : NSObject

@property (nonatomic, readonly) NSUndoManager *undoManager;
@property (nonatomic, readonly) NSArray<SKTLayer *> *layers;      // bottom first, never empty
@property (nonatomic, readonly) SKTLayer *activeLayer;
@property (nonatomic, readonly) NSArray<SKTSticker *> *stickers;  // above all layers
@property (nonatomic, readonly) BOOL hasContent;

- (instancetype)initWithFileURL:(NSURL *)url;
- (void)saveIfNeeded;

// Undoable.
- (void)addStroke:(SKTStroke *)stroke;
- (void)clearActiveLayer;
- (void)addLayer;
- (void)removeLayerAtIndex:(NSUInteger)index;
- (void)addSticker:(SKTSticker *)sticker;
- (void)removeSticker:(SKTSticker *)sticker;
- (void)changeSticker:(SKTSticker *)sticker to:(SKTSticker *)state actionName:(NSString *)name;

// Not undoable, as in other drawing apps.
- (void)selectLayerAtIndex:(NSUInteger)index;
- (void)setLayerAtIndex:(NSUInteger)index visible:(BOOL)visible;

@end

NS_ASSUME_NONNULL_END
