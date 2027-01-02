#import "TGBoardView.h"
#import "TGBoard.h"
#import "TGTheme.h"
#import "TGTileView.h"

static const NSTimeInterval TGSlideDuration = 0.12;
static const NSTimeInterval TGPopDuration = 0.35;

@implementation TGBoardView {
    NSArray<UIView *> *_cells;
    NSMutableDictionary<NSNumber *, TGTileView *> *_tiles;    // by tile ID
    NSMutableArray<TGTileView *> *_leaving;                   // absorbed, still sliding
    NSUInteger _generation;                                   // of the move being animated
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _tiles = [NSMutableDictionary dictionary];
        _leaving = [NSMutableArray array];
        self.backgroundColor = [UIColor tg_board];
        self.layer.cornerRadius = 10.0;
        self.accessibilityIdentifier = @"board";

        NSMutableArray<UIView *> *cells = [NSMutableArray arrayWithCapacity:TGCellCount];
        for (NSInteger i = 0; i < TGCellCount; i++) {
            UIView *cell = [[UIView alloc] init];
            cell.backgroundColor = [UIColor tg_emptyCell];
            cell.layer.cornerRadius = 6.0;
            [self addSubview:cell];
            [cells addObject:cell];
        }
        _cells = [cells copy];
    }
    return self;
}

#pragma mark - Geometry

- (CGSize)intrinsicContentSize {
    return CGSizeMake(340.0, 340.0);
}

- (CGFloat)gap {
    return round(CGRectGetWidth(self.bounds) * 0.03);
}

- (CGFloat)cellSide {
    return (CGRectGetWidth(self.bounds) - self.gap * (TGBoardSide + 1)) / TGBoardSide;
}

- (CGPoint)centerOfCell:(NSInteger)index {
    CGFloat pitch = self.cellSide + self.gap;
    NSInteger row = index / TGBoardSide, column = index % TGBoardSide;
    return CGPointMake(self.gap + self.cellSide / 2 + column * pitch, self.gap + self.cellSide / 2 + row * pitch);
}

- (void)place:(UIView *)view inCell:(NSInteger)index {
    // Tiles have transforms while they pop: bounds and center stay valid, frame does not.
    view.bounds = CGRectMake(0, 0, self.cellSide, self.cellSide);
    view.center = [self centerOfCell:index];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [_cells enumerateObjectsUsingBlock:^(UIView *cell, NSUInteger i, BOOL *stop) {
        [self place:cell inCell:(NSInteger)i];
    }];
    for (TGTileView *tile in _tiles.allValues) {
        [self place:tile inCell:tile.index];
    }
}

#pragma mark - Tiles

- (TGTileView *)addTileWithID:(NSUInteger)tileID value:(NSInteger)value index:(NSInteger)index {
    TGTileView *tile = [[TGTileView alloc] initWithTileID:tileID value:value];
    tile.index = index;
    [self place:tile inCell:index];
    [self addSubview:tile];
    _tiles[@(tileID)] = tile;
    return tile;
}

- (void)finishRunningMove {
    _generation++;
    for (TGTileView *tile in _leaving) {
        [tile removeFromSuperview];
    }
    [_leaving removeAllObjects];
    for (TGTileView *tile in _tiles.allValues) {
        [tile.layer removeAllAnimations];
        tile.transform = CGAffineTransformIdentity;
        tile.alpha = 1.0;
    }
}

- (void)showBoard:(TGBoard *)board {
    [self finishRunningMove];
    [_tiles.allValues makeObjectsPerformSelector:@selector(removeFromSuperview)];
    [_tiles removeAllObjects];
    for (NSInteger i = 0; i < TGCellCount; i++) {
        if ([board valueAtIndex:i] != 0) {
            [self addTileWithID:[board tileIDAtIndex:i] value:[board valueAtIndex:i] index:i];
        }
    }
}

- (void)animateMove:(TGMoveResult *)move onBoard:(TGBoard *)board completion:(void (^)(BOOL finished))completion {
    [self finishRunningMove];
    NSUInteger generation = _generation;

    NSMutableArray<TGTileView *> *popping = [NSMutableArray array];
    for (TGSlide *slide in move.slides) {
        TGTileView *tile = _tiles[@(slide.tileID)];
        tile.index = slide.toIndex;
        if (slide.isAbsorbed) {
            [_leaving addObject:tile];
            [_tiles removeObjectForKey:@(slide.tileID)];
            tile.isAccessibilityElement = NO;
            [self insertSubview:tile aboveSubview:_cells.lastObject];
        } else if ([move.mergedIndexes containsIndex:(NSUInteger)slide.toIndex]) {
            [popping addObject:tile];
        }
    }

    TGTileView *spawned = nil;
    if (move.spawnedIndex != NSNotFound) {
        spawned = [self addTileWithID:[board tileIDAtIndex:move.spawnedIndex]
                                value:[board valueAtIndex:move.spawnedIndex]
                                index:move.spawnedIndex];
        spawned.transform = CGAffineTransformMakeScale(0.1, 0.1);
        spawned.alpha = 0.0;
    }

    [UIView animateWithDuration:TGSlideDuration
        delay:0.0
        options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionAllowUserInteraction
        animations:^{
            for (TGSlide *slide in move.slides) {
                TGTileView *tile = self->_tiles[@(slide.tileID)];
                tile.center = [self centerOfCell:slide.toIndex];
            }
            for (TGTileView *tile in self->_leaving) {
                tile.center = [self centerOfCell:tile.index];
            }
        }
        completion:^(BOOL finished) {
            // An interrupted slide completes too, after the next move has begun.
            for (TGTileView *tile in popping) {
                NSInteger value = [self valueOfTile:tile onBoard:board fallback:tile.value * 2];
                if (tile.superview && tile.value != value) {
                    tile.value = value;
                }
            }
            if (generation != self->_generation) {
                if (completion) {
                    completion(NO);
                }
                return;
            }
            for (TGTileView *tile in self->_leaving) {
                [tile removeFromSuperview];
            }
            [self->_leaving removeAllObjects];
            [self popTiles:popping spawned:spawned completion:completion];
        }];
}

- (NSInteger)valueOfTile:(TGTileView *)tile onBoard:(TGBoard *)board fallback:(NSInteger)fallback {
    for (NSInteger i = 0; i < TGCellCount; i++) {
        if ([board tileIDAtIndex:i] == tile.tileID) {
            return [board valueAtIndex:i];
        }
    }
    return fallback;
}

/// Above the other tiles, but below what covers the board when the game ends.
- (void)bringTileToFront:(TGTileView *)tile {
    for (UIView *view in self.subviews.reverseObjectEnumerator) {
        if (![view isKindOfClass:[TGTileView class]]) {
            continue;
        }
        if (view != tile) {
            [self insertSubview:tile aboveSubview:view];
        }
        return;
    }
}

- (void)popTiles:(NSArray<TGTileView *> *)popping
         spawned:(TGTileView *)spawned
      completion:(void (^)(BOOL finished))completion {
    for (TGTileView *tile in popping) {
        tile.transform = CGAffineTransformMakeScale(1.18, 1.18);
        [self bringTileToFront:tile];
    }
    [UIView animateWithDuration:TGPopDuration
                          delay:0.0
         usingSpringWithDamping:0.55
          initialSpringVelocity:0.0
                        options:UIViewAnimationOptionAllowUserInteraction
                     animations:^{
                         for (TGTileView *tile in popping) {
                             tile.transform = CGAffineTransformIdentity;
                         }
                         spawned.transform = CGAffineTransformIdentity;
                         spawned.alpha = 1.0;
                     }
                     completion:completion];
}

@end
