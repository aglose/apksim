#import <Foundation/Foundation.h>

extern const NSInteger TGBoardSide;   // 4
extern const NSInteger TGCellCount;   // 16

typedef NS_ENUM(NSInteger, TGDirection) {
    TGDirectionUp = 0,
    TGDirectionRight,
    TGDirectionDown,
    TGDirectionLeft,
};

/// One tile's way through a move, for the animation.
@interface TGSlide : NSObject

@property (nonatomic, readonly) NSUInteger tileID;
@property (nonatomic, readonly) NSInteger toIndex;
/// The tile ends below its equal and disappears there.
@property (nonatomic, readonly, getter=isAbsorbed) BOOL absorbed;

@end

/// What a move did to the board.
@interface TGMoveResult : NSObject

@property (nonatomic, readonly) TGDirection direction;
@property (nonatomic, readonly, copy) NSArray<TGSlide *> *slides;
@property (nonatomic, readonly, copy) NSIndexSet *mergedIndexes;
@property (nonatomic, readonly) NSInteger points;
/// Cell of the new tile; NSNotFound before it is placed.
@property (nonatomic) NSInteger spawnedIndex;

@end

/// The cells and the rules. Knows nothing of scores or turns.
@interface TGBoard : NSObject <NSCopying, NSSecureCoding>

- (instancetype)initWithSeed:(uint64_t)seed;
- (instancetype)initWithValues:(NSArray<NSNumber *> *)values seed:(uint64_t)seed;

- (NSInteger)valueAtIndex:(NSInteger)index;
- (NSUInteger)tileIDAtIndex:(NSInteger)index;
- (NSInteger)largestValue;
- (BOOL)hasMoves;

/// Slides and merges; nil, with the board untouched, when nothing can move that way.
- (TGMoveResult *)slideInDirection:(TGDirection)direction;
/// Puts a 2 (or, one time in ten, a 4) on a free cell. NSNotFound on a full board.
- (NSInteger)spawnTile;

@end
