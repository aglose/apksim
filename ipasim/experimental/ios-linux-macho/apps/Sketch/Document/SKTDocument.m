#import "SKTDocument.h"

NSNotificationName const SKTDocumentDidChangeNotification = @"SKTDocumentDidChangeNotification";
NSString *const SKTChangedRectKey = @"rect";

@interface SKTLayer ()
@property (nonatomic) NSMutableArray<SKTStroke *> *mutableStrokes;
@end

@implementation SKTLayer

+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)initWithName:(NSString *)name {
    if (self = [super init]) {
        _name = [name copy];
        _visible = YES;
        _mutableStrokes = [NSMutableArray new];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if (self = [self initWithName:[coder decodeObjectOfClass:NSString.class forKey:@"name"] ?: @"Layer"]) {
        _visible = [coder decodeBoolForKey:@"visible"];
        NSSet *classes = [NSSet setWithObjects:NSArray.class, SKTStroke.class, nil];
        [_mutableStrokes addObjectsFromArray:[coder decodeObjectOfClasses:classes forKey:@"strokes"] ?: @[]];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.name forKey:@"name"];
    [coder encodeBool:self.visible forKey:@"visible"];
    [coder encodeObject:self.strokes forKey:@"strokes"];
}

- (NSArray<SKTStroke *> *)strokes { return [self.mutableStrokes copy]; }

- (NSString *)strokeCountText {
    NSUInteger count = self.mutableStrokes.count;
    return count == 1 ? @"1 stroke" : [NSString stringWithFormat:@"%lu strokes", (unsigned long)count];
}

@end

@implementation SKTSticker

+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)init {
    if (self = [super init]) _scale = 1;
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if (self = [super init]) {
        _center = [coder decodeCGPointForKey:@"center"];
        _scale = [coder decodeDoubleForKey:@"scale"];
        _angle = [coder decodeDoubleForKey:@"angle"];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeCGPoint:self.center forKey:@"center"];
    [coder encodeDouble:self.scale forKey:@"scale"];
    [coder encodeDouble:self.angle forKey:@"angle"];
}

- (id)copyWithZone:(NSZone *)zone {
    SKTSticker *copy = [SKTSticker new];
    copy.center = self.center;
    copy.scale = self.scale;
    copy.angle = self.angle;
    return copy;
}

- (CGAffineTransform)transform {
    return CGAffineTransformScale(CGAffineTransformMakeRotation(self.angle), self.scale, self.scale);
}

@end

@interface SKTDocument ()
@property (nonatomic) NSURL *fileURL;
@property (nonatomic) NSMutableArray<SKTLayer *> *mutableLayers;
@property (nonatomic) NSMutableArray<SKTSticker *> *mutableStickers;
@property (nonatomic) NSUInteger activeIndex;
@property (nonatomic) BOOL dirty;
@end

@implementation SKTDocument

- (instancetype)initWithFileURL:(NSURL *)url {
    if (self = [super init]) {
        _fileURL = url;
        _undoManager = [NSUndoManager new];
        _undoManager.levelsOfUndo = 50;
        if (![self load]) {
            _mutableLayers = [NSMutableArray arrayWithObject:[[SKTLayer alloc] initWithName:@"Layer 1"]];
            _mutableStickers = [NSMutableArray new];
        }
    }
    return self;
}

#pragma mark - File

- (BOOL)load {
    NSData *data = [NSData dataWithContentsOfURL:self.fileURL options:0 error:NULL];
    if (!data) return NO;
    NSError *error;
    NSSet *classes = [NSSet setWithObjects:NSDictionary.class, NSArray.class, NSNumber.class, NSString.class, SKTLayer.class,
                                           SKTSticker.class, nil];
    NSDictionary<NSString *, id> *root = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:&error];
    NSArray<SKTLayer *> *layers = root[@"layers"];
    if (layers.count == 0) {
        NSLog(@"%@ is damaged: %@", self.fileURL.lastPathComponent, error);
        return NO;
    }
    _mutableLayers = [layers mutableCopy];
    _mutableStickers = [root[@"stickers"] ?: @[] mutableCopy];
    _activeIndex = MIN([root[@"active"] unsignedIntegerValue], layers.count - 1);
    return YES;
}

- (void)saveIfNeeded {
    if (!self.dirty) return;
    NSDictionary *root = @{
        @"layers" : self.layers,
        @"stickers" : self.stickers,
        @"active" : @(self.activeIndex),
    };
    NSError *error;
    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:root requiringSecureCoding:YES error:&error];
    if ([data writeToURL:self.fileURL options:NSDataWritingAtomic error:&error]) {
        self.dirty = NO;
    } else {
        NSLog(@"Could not save: %@", error);
    }
}

- (void)noteChangeIn:(CGRect)rect {
    self.dirty = YES;
    NSDictionary *info = CGRectIsInfinite(rect) ? nil : @{SKTChangedRectKey : [NSValue valueWithCGRect:rect]};
    [NSNotificationCenter.defaultCenter postNotificationName:SKTDocumentDidChangeNotification object:self userInfo:info];
}

#pragma mark - Content

- (NSArray<SKTLayer *> *)layers { return [self.mutableLayers copy]; }
- (NSArray<SKTSticker *> *)stickers { return [self.mutableStickers copy]; }
- (SKTLayer *)activeLayer { return self.mutableLayers[self.activeIndex]; }

- (BOOL)hasContent {
    if (self.mutableStickers.count) return YES;
    for (SKTLayer *layer in self.mutableLayers) {
        if (layer.mutableStrokes.count) return YES;
    }
    return NO;
}

- (void)addStroke:(SKTStroke *)stroke {
    [self insertStroke:stroke intoLayer:self.activeLayer];
    [self.undoManager setActionName:@"Draw"];
}

- (void)insertStroke:(SKTStroke *)stroke intoLayer:(SKTLayer *)layer {
    [layer.mutableStrokes addObject:stroke];
    [[self.undoManager prepareWithInvocationTarget:self] removeStroke:stroke fromLayer:layer];
    [self noteChangeIn:stroke.bounds];
}

- (void)removeStroke:(SKTStroke *)stroke fromLayer:(SKTLayer *)layer {
    [layer.mutableStrokes removeObjectIdenticalTo:stroke];
    [[self.undoManager prepareWithInvocationTarget:self] insertStroke:stroke intoLayer:layer];
    [self noteChangeIn:stroke.bounds];
}

- (void)clearActiveLayer {
    if (self.activeLayer.mutableStrokes.count == 0) return;
    [self setStrokes:@[] ofLayer:self.activeLayer];
    [self.undoManager setActionName:@"Clear Layer"];
}

- (void)setStrokes:(NSArray<SKTStroke *> *)strokes ofLayer:(SKTLayer *)layer {
    NSArray<SKTStroke *> *old = layer.strokes;
    [self.undoManager registerUndoWithTarget:self handler:^(SKTDocument *document) {
        [document setStrokes:old ofLayer:layer];
    }];
    [layer.mutableStrokes setArray:strokes];
    [self noteChangeIn:CGRectInfinite];
}

- (void)addLayer {
    NSUInteger highest = 0;
    for (SKTLayer *layer in self.mutableLayers) {
        NSScanner *scanner = [NSScanner scannerWithString:layer.name];
        NSInteger number = 0;
        if ([scanner scanString:@"Layer" intoString:NULL] && [scanner scanInteger:&number]) {
            highest = MAX(highest, (NSUInteger)number);
        }
    }
    SKTLayer *layer = [[SKTLayer alloc] initWithName:[NSString stringWithFormat:@"Layer %lu", (unsigned long)highest + 1]];
    [self insertLayer:layer atIndex:self.activeIndex + 1];
    [self.undoManager setActionName:@"Add Layer"];
}

- (void)removeLayerAtIndex:(NSUInteger)index {
    if (self.mutableLayers.count < 2) return;
    [self takeOutLayerAtIndex:index];
    [self.undoManager setActionName:@"Delete Layer"];
}

- (void)insertLayer:(SKTLayer *)layer atIndex:(NSUInteger)index {
    [self.mutableLayers insertObject:layer atIndex:index];
    self.activeIndex = index;
    [[self.undoManager prepareWithInvocationTarget:self] takeOutLayerAtIndex:index];
    [self noteChangeIn:CGRectInfinite];
}

- (void)takeOutLayerAtIndex:(NSUInteger)index {
    SKTLayer *layer = self.mutableLayers[index];
    [self.mutableLayers removeObjectAtIndex:index];
    if (self.activeIndex > index || self.activeIndex == self.mutableLayers.count) self.activeIndex--;
    [[self.undoManager prepareWithInvocationTarget:self] insertLayer:layer atIndex:index];
    [self noteChangeIn:CGRectInfinite];
}

- (void)addSticker:(SKTSticker *)sticker {
    [self.mutableStickers addObject:sticker];
    [self.undoManager registerUndoWithTarget:self selector:@selector(removeSticker:) object:sticker];
    if (!self.undoManager.isUndoing) [self.undoManager setActionName:@"Add Sticker"];
    [self noteChangeIn:CGRectInfinite];
}

- (void)removeSticker:(SKTSticker *)sticker {
    [self.mutableStickers removeObjectIdenticalTo:sticker];
    [self.undoManager registerUndoWithTarget:self selector:@selector(addSticker:) object:sticker];
    if (!self.undoManager.isUndoing && !self.undoManager.isRedoing) [self.undoManager setActionName:@"Delete Sticker"];
    [self noteChangeIn:CGRectInfinite];
}

- (void)changeSticker:(SKTSticker *)sticker to:(SKTSticker *)state actionName:(NSString *)name {
    SKTSticker *old = [sticker copy];
    [self.undoManager registerUndoWithTarget:self handler:^(SKTDocument *document) {
        [document changeSticker:sticker to:old actionName:name];
    }];
    [self.undoManager setActionName:name];
    sticker.center = state.center;
    sticker.scale = state.scale;
    sticker.angle = state.angle;
    [self noteChangeIn:CGRectInfinite];
}

#pragma mark - Not undoable

- (void)selectLayerAtIndex:(NSUInteger)index {
    self.activeIndex = MIN(index, self.mutableLayers.count - 1);
    self.dirty = YES;
}

- (void)setLayerAtIndex:(NSUInteger)index visible:(BOOL)visible {
    self.mutableLayers[index].visible = visible;
    [self noteChangeIn:CGRectInfinite];
}

@end
