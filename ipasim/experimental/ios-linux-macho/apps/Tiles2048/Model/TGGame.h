#import <Foundation/Foundation.h>
#import "TGBoard.h"

typedef NS_ENUM(NSInteger, TGGameState) {
    TGGameStatePlaying,
    TGGameStateWon,        // 2048 was just reached; -continueAfterWin plays on
    TGGameStateOver,
};

extern const NSInteger TGWinningValue;

@class TGGame;

@protocol TGGameDelegate <NSObject>
- (void)game:(TGGame *)game didMakeMove:(TGMoveResult *)move;
/// New game or undo: everything may have changed.
- (void)gameDidReset:(TGGame *)game;
@optional
- (void)game:(TGGame *)game didChangeState:(TGGameState)state;
@end

@interface TGGame : NSObject <NSSecureCoding>

@property (nonatomic, weak) id<TGGameDelegate> delegate;
@property (nonatomic, readonly, strong) TGBoard *board;
@property (nonatomic, readonly) uint64_t seed;
@property (nonatomic, readonly) TGGameState state;
@property (nonatomic, readonly) NSInteger moveCount;
@property (nonatomic, readonly) NSInteger score;       // observable
@property (nonatomic, readonly) NSInteger best;        // observable; challenges do not count
@property (nonatomic, readonly, copy) NSString *challengeName;
@property (nonatomic, readonly) BOOL canUndo;

- (instancetype)initWithSeed:(uint64_t)seed best:(NSInteger)best;

- (void)startWithSeed:(uint64_t)seed;
- (void)startChallenge:(NSDictionary *)challenge;
- (BOOL)moveInDirection:(TGDirection)direction;
- (void)undo;
- (void)continueAfterWin;

@end
