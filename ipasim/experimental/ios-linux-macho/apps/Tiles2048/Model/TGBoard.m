#import "TGBoard.h"

const NSInteger TGBoardSide = 4;
const NSInteger TGCellCount = 16;

// SplitMix64: a game's tiles depend on its seed alone, on every device.
static uint64_t TGNextRandom(uint64_t *state) {
    uint64_t z = (*state += 0x9E3779B97F4A7C15ULL);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    return z ^ (z >> 31);
}

@interface TGSlide ()
- (instancetype)initWithTileID:(NSUInteger)tileID toIndex:(NSInteger)index absorbed:(BOOL)absorbed;
@end

@implementation TGSlide

- (instancetype)initWithTileID:(NSUInteger)tileID toIndex:(NSInteger)index absorbed:(BOOL)absorbed {
    if ((self = [super init])) {
        _tileID = tileID;
        _toIndex = index;
        _absorbed = absorbed;
    }
    return self;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@ %p: #%lu -> %ld%@>", NSStringFromClass([self class]), self,
                                      (unsigned long)_tileID, (long)_toIndex, _absorbed ? @" absorbed" : @""];
}

@end

@interface TGMoveResult ()
- (instancetype)initWithDirection:(TGDirection)direction
                           slides:(NSArray<TGSlide *> *)slides
                    mergedIndexes:(NSIndexSet *)merged
                           points:(NSInteger)points;
@end

@implementation TGMoveResult

- (instancetype)initWithDirection:(TGDirection)direction
                           slides:(NSArray<TGSlide *> *)slides
                    mergedIndexes:(NSIndexSet *)merged
                           points:(NSInteger)points {
    if ((self = [super init])) {
        _direction = direction;
        _slides = [slides copy];
        _mergedIndexes = [merged copy];
        _points = points;
        _spawnedIndex = NSNotFound;
    }
    return self;
}

@end

@implementation TGBoard {
    NSInteger _values[16];
    NSUInteger _tileIDs[16];
    NSUInteger _lastTileID;
    uint64_t _random;
}

+ (BOOL)supportsSecureCoding {
    return YES;
}

- (instancetype)initWithSeed:(uint64_t)seed {
    if ((self = [super init])) {
        _random = seed;
        [self spawnTile];
        [self spawnTile];
    }
    return self;
}

- (instancetype)initWithValues:(NSArray<NSNumber *> *)values seed:(uint64_t)seed {
    NSParameterAssert((NSInteger)values.count == TGCellCount);
    if ((self = [super init])) {
        _random = seed;
        [values enumerateObjectsUsingBlock:^(NSNumber *value, NSUInteger i, BOOL *stop) {
            self->_values[i] = value.integerValue;
            self->_tileIDs[i] = value.integerValue ? ++self->_lastTileID : 0;
        }];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        NSUInteger length = 0;
        const uint8_t *bytes = [coder decodeBytesForKey:@"values" returnedLength:&length];
        if (length != sizeof(uint32_t) * TGCellCount) {
            return nil;
        }
        for (NSInteger i = 0; i < TGCellCount; i++) {
            uint32_t value;
            memcpy(&value, bytes + i * sizeof value, sizeof value);
            _values[i] = CFSwapInt32LittleToHost(value);
            _tileIDs[i] = value ? ++_lastTileID : 0;
        }
        _random = (uint64_t)[coder decodeInt64ForKey:@"random"];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    uint32_t values[16];
    for (NSInteger i = 0; i < TGCellCount; i++) {
        values[i] = CFSwapInt32HostToLittle((uint32_t)_values[i]);
    }
    [coder encodeBytes:(const uint8_t *)values length:sizeof values forKey:@"values"];
    [coder encodeInt64:(int64_t)_random forKey:@"random"];
}

- (id)copyWithZone:(NSZone *)zone {
    TGBoard *copy = [[[self class] allocWithZone:zone] init];
    memcpy(copy->_values, _values, sizeof _values);
    memcpy(copy->_tileIDs, _tileIDs, sizeof _tileIDs);
    copy->_lastTileID = _lastTileID;
    copy->_random = _random;
    return copy;
}

- (BOOL)isEqual:(id)object {
    if (![object isKindOfClass:[TGBoard class]]) {
        return NO;
    }
    TGBoard *other = object;
    return memcmp(_values, other->_values, sizeof _values) == 0;
}

- (NSUInteger)hash {
    NSUInteger hash = 0;
    for (NSInteger i = 0; i < TGCellCount; i++) {
        hash = hash * 31 + (NSUInteger)_values[i];
    }
    return hash;
}

- (NSInteger)valueAtIndex:(NSInteger)index {
    NSParameterAssert(index >= 0 && index < TGCellCount);
    return _values[index];
}

- (NSUInteger)tileIDAtIndex:(NSInteger)index {
    NSParameterAssert(index >= 0 && index < TGCellCount);
    return _tileIDs[index];
}

- (NSInteger)largestValue {
    NSInteger largest = 0;
    for (NSInteger i = 0; i < TGCellCount; i++) {
        largest = MAX(largest, _values[i]);
    }
    return largest;
}

- (BOOL)hasMoves {
    for (NSInteger i = 0; i < TGCellCount; i++) {
        NSInteger row = i / TGBoardSide, column = i % TGBoardSide, value = _values[i];
        if (value == 0 || (column + 1 < TGBoardSide && _values[i + 1] == value) ||
            (row + 1 < TGBoardSide && _values[i + TGBoardSide] == value)) {
            return YES;
        }
    }
    return NO;
}

// The cell `step` cells away from the edge the tiles move to, in one of the four lines across the move.
static NSInteger TGCellInLine(TGDirection direction, NSInteger line, NSInteger step) {
    NSInteger far = TGBoardSide - 1 - step;
    switch (direction) {
        case TGDirectionUp: return step * TGBoardSide + line;
        case TGDirectionDown: return far * TGBoardSide + line;
        case TGDirectionLeft: return line * TGBoardSide + step;
        case TGDirectionRight: return line * TGBoardSide + far;
    }
    return NSNotFound;
}

- (TGMoveResult *)slideInDirection:(TGDirection)direction {
    NSInteger values[16] = {0};
    NSUInteger tileIDs[16] = {0};
    NSMutableArray<TGSlide *> *slides = [NSMutableArray array];
    NSMutableIndexSet *merged = [NSMutableIndexSet indexSet];
    NSInteger points = 0;
    BOOL changed = NO;

    for (NSInteger line = 0; line < TGBoardSide; line++) {
        NSInteger target = -1;   // steps from the edge of the last tile placed in this line
        BOOL canMerge = NO;
        for (NSInteger step = 0; step < TGBoardSide; step++) {
            NSInteger from = TGCellInLine(direction, line, step);
            NSInteger value = _values[from];
            if (value == 0) {
                continue;
            }
            NSInteger last = target >= 0 ? TGCellInLine(direction, line, target) : NSNotFound;
            BOOL merges = canMerge && values[last] == value;
            NSInteger to = merges ? last : TGCellInLine(direction, line, ++target);
            if (merges) {
                values[to] = value * 2;
                points += value * 2;
                [merged addIndex:(NSUInteger)to];
            } else {
                values[to] = value;
                tileIDs[to] = _tileIDs[from];
            }
            canMerge = !merges;   // a tile that was just made does not merge again in the same move
            changed = changed || to != from;
            [slides addObject:[[TGSlide alloc] initWithTileID:_tileIDs[from] toIndex:to absorbed:merges]];
        }
    }
    if (!changed) {
        return nil;
    }
    memcpy(_values, values, sizeof _values);
    memcpy(_tileIDs, tileIDs, sizeof _tileIDs);
    return [[TGMoveResult alloc] initWithDirection:direction slides:slides mergedIndexes:merged points:points];
}

- (NSInteger)spawnTile {
    NSInteger free[16], count = 0;
    for (NSInteger i = 0; i < TGCellCount; i++) {
        if (_values[i] == 0) {
            free[count++] = i;
        }
    }
    if (count == 0) {
        return NSNotFound;
    }
    NSInteger index = free[TGNextRandom(&_random) % (uint64_t)count];
    _values[index] = TGNextRandom(&_random) % 10 == 0 ? 4 : 2;
    _tileIDs[index] = ++_lastTileID;
    return index;
}

- (NSString *)debugDescription {
    NSMutableString *text = [NSMutableString stringWithString:[super description]];
    for (NSInteger row = 0; row < TGBoardSide; row++) {
        [text appendString:@"\n"];
        for (NSInteger column = 0; column < TGBoardSide; column++) {
            [text appendFormat:@"%6ld", (long)_values[row * TGBoardSide + column]];
        }
    }
    return text;
}

@end
