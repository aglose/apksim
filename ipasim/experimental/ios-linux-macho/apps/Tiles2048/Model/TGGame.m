#import "TGGame.h"

const NSInteger TGWinningValue = 2048;
static const NSUInteger TGMaxUndo = 20;

/// What undo goes back to.
@interface TGSnapshot : NSObject <NSSecureCoding>
@property (nonatomic, strong) TGBoard *board;
@property (nonatomic) NSInteger score;
@property (nonatomic) BOOL playsOn;
@end

@implementation TGSnapshot

+ (BOOL)supportsSecureCoding {
    return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        _board = [coder decodeObjectOfClass:[TGBoard class] forKey:@"board"];
        _score = [coder decodeIntegerForKey:@"score"];
        _playsOn = [coder decodeBoolForKey:@"playsOn"];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_board forKey:@"board"];
    [coder encodeInteger:_score forKey:@"score"];
    [coder encodeBool:_playsOn forKey:@"playsOn"];
}

@end

@interface TGGame ()
@property (nonatomic, readwrite, strong) TGBoard *board;
@property (nonatomic, readwrite) uint64_t seed;
@property (nonatomic, readwrite) TGGameState state;
@property (nonatomic, readwrite) NSInteger moveCount;
@property (nonatomic, readwrite) NSInteger score;
@property (nonatomic, readwrite) NSInteger best;
@property (nonatomic, readwrite, copy) NSString *challengeName;
@property (nonatomic, strong) NSMutableArray<TGSnapshot *> *history;
@property (nonatomic) BOOL playsOn;   // went on after 2048
@end

@implementation TGGame

+ (BOOL)supportsSecureCoding {
    return YES;
}

+ (NSSet<NSString *> *)keyPathsForValuesAffectingCanUndo {
    return [NSSet setWithObject:@"moveCount"];
}

- (instancetype)initWithSeed:(uint64_t)seed best:(NSInteger)best {
    if ((self = [super init])) {
        _seed = seed;
        _best = best;
        _board = [[TGBoard alloc] initWithSeed:seed];
        _history = [NSMutableArray array];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        _board = [coder decodeObjectOfClass:[TGBoard class] forKey:@"board"];
        if (!_board) {
            return nil;
        }
        _seed = (uint64_t)[coder decodeInt64ForKey:@"seed"];
        _state = [coder decodeIntegerForKey:@"state"];
        _moveCount = [coder decodeIntegerForKey:@"moveCount"];
        _score = [coder decodeIntegerForKey:@"score"];
        _best = [coder decodeIntegerForKey:@"best"];
        _playsOn = [coder decodeBoolForKey:@"playsOn"];
        _challengeName = [coder decodeObjectOfClass:[NSString class] forKey:@"challenge"];
        NSSet *classes = [NSSet setWithObjects:[NSArray class], [TGSnapshot class], nil];
        _history = [[coder decodeObjectOfClasses:classes forKey:@"history"] mutableCopy] ?: [NSMutableArray array];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.board forKey:@"board"];
    [coder encodeInt64:(int64_t)self.seed forKey:@"seed"];
    [coder encodeInteger:self.state forKey:@"state"];
    [coder encodeInteger:self.moveCount forKey:@"moveCount"];
    [coder encodeInteger:self.score forKey:@"score"];
    [coder encodeInteger:self.best forKey:@"best"];
    [coder encodeBool:self.playsOn forKey:@"playsOn"];
    [coder encodeObject:self.challengeName forKey:@"challenge"];
    [coder encodeObject:[self.history copy] forKey:@"history"];
}

- (BOOL)canUndo {
    return self.history.count > 0;
}

- (void)setState:(TGGameState)state {
    if (_state == state) {
        return;
    }
    _state = state;
    id<TGGameDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(game:didChangeState:)]) {
        [delegate game:self didChangeState:state];
    }
}

- (void)resetWithBoard:(TGBoard *)board score:(NSInteger)score {
    self.board = board;
    [self.history removeAllObjects];
    self.moveCount = 0;
    self.score = score;
    self.playsOn = NO;
    [self.delegate gameDidReset:self];
    self.state = board.hasMoves ? TGGameStatePlaying : TGGameStateOver;
}

- (void)startWithSeed:(uint64_t)seed {
    self.seed = seed;
    self.challengeName = nil;
    [self resetWithBoard:[[TGBoard alloc] initWithSeed:seed] score:0];
}

- (void)startChallenge:(NSDictionary *)challenge {
    self.seed = [challenge[@"seed"] unsignedLongLongValue];
    self.challengeName = challenge[@"name"];
    [self resetWithBoard:[[TGBoard alloc] initWithValues:challenge[@"cells"] seed:self.seed]
                   score:[challenge[@"score"] integerValue]];
}

- (BOOL)moveInDirection:(TGDirection)direction {
    if (self.state != TGGameStatePlaying) {
        return NO;
    }
    TGSnapshot *before = [[TGSnapshot alloc] init];
    before.board = [self.board copy];
    before.score = self.score;
    before.playsOn = self.playsOn;

    TGMoveResult *move = [self.board slideInDirection:direction];
    if (!move) {
        return NO;
    }
    move.spawnedIndex = [self.board spawnTile];
    [self.history addObject:before];
    if (self.history.count > TGMaxUndo) {
        [self.history removeObjectAtIndex:0];
    }
    self.moveCount += 1;
    if (move.points > 0) {
        self.score += move.points;
        if (!self.challengeName && self.score > self.best) {
            self.best = self.score;
        }
    }
    [self.delegate game:self didMakeMove:move];

    if (!self.playsOn && self.board.largestValue >= TGWinningValue) {
        self.state = TGGameStateWon;
    } else if (!self.board.hasMoves) {
        self.state = TGGameStateOver;
    }
    return YES;
}

- (void)undo {
    TGSnapshot *last = self.history.lastObject;
    if (!last) {
        return;
    }
    [self.history removeLastObject];
    self.board = last.board;
    self.playsOn = last.playsOn;
    self.moveCount -= 1;
    self.score = last.score;
    [self.delegate gameDidReset:self];
    self.state = TGGameStatePlaying;
}

- (void)continueAfterWin {
    if (self.state == TGGameStateWon) {
        self.playsOn = YES;
        self.state = self.board.hasMoves ? TGGameStatePlaying : TGGameStateOver;
    }
}

@end
