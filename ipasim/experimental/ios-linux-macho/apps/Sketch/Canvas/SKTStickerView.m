#import "SKTStickerView.h"

#import "SKTDocument.h"

static const CGFloat SKTMinimumScale = 0.4, SKTMaximumScale = 4;

@interface SKTStickerView () <UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate>
@property (nonatomic, nullable) SKTSticker *moving;  // where the fingers have it now
@property (nonatomic) NSInteger activeGestures;
@end

@implementation SKTStickerView

+ (Class)layerClass { return CAShapeLayer.class; }

+ (UIBezierPath *)starPath {
    UIBezierPath *path = [UIBezierPath bezierPath];
    for (NSInteger i = 0; i < 10; i++) {
        CGFloat radius = i % 2 ? 20 : 48, angle = -M_PI_2 + i * M_PI / 5;
        CGPoint p = CGPointMake(50 + radius * cos(angle), 50 + radius * sin(angle));
        i ? [path addLineToPoint:p] : [path moveToPoint:p];
    }
    [path closePath];
    return path;
}

- (instancetype)initWithSticker:(SKTSticker *)sticker {
    if (self = [super initWithFrame:CGRectMake(0, 0, 100, 100)]) {
        _sticker = sticker;
        CAShapeLayer *shape = (CAShapeLayer *)self.layer;
        shape.path = SKTStickerView.starPath.CGPath;
        shape.fillColor = UIColor.systemYellowColor.CGColor;
        shape.strokeColor = UIColor.systemOrangeColor.CGColor;
        shape.lineWidth = 3;
        shape.lineJoin = kCALineJoinRound;

        self.isAccessibilityElement = YES;
        self.accessibilityLabel = @"Star";
        self.accessibilityTraits = UIAccessibilityTraitImage | UIAccessibilityTraitAdjustable;

        NSArray<UIGestureRecognizer *> *recognizers = @[
            [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(panned:)],
            [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(pinched:)],
            [[UIRotationGestureRecognizer alloc] initWithTarget:self action:@selector(turned:)],
        ];
        for (UIGestureRecognizer *recognizer in recognizers) {
            recognizer.delegate = self;
            [self addGestureRecognizer:recognizer];
        }
        self.multipleTouchEnabled = YES;
        [self addInteraction:[[UIContextMenuInteraction alloc] initWithDelegate:self]];
        [self update];
    }
    return self;
}

- (void)update {
    SKTSticker *state = self.moving ?: self.sticker;
    self.center = state.center;
    self.transform = state.transform;
    self.accessibilityValue = [NSString stringWithFormat:@"%.0f percent, %.0f degrees", state.scale * 100,
                                                         state.angle * 180 / M_PI];
}

- (void)accessibilityIncrement { [self scaleBy:1.25]; }
- (void)accessibilityDecrement { [self scaleBy:0.8]; }

- (void)scaleBy:(CGFloat)factor {
    SKTSticker *state = [self.sticker copy];
    state.scale = MIN(MAX(state.scale * factor, SKTMinimumScale), SKTMaximumScale);
    [self.delegate stickerView:self didMoveTo:state];
}

#pragma mark - Gestures

- (void)gesture:(UIGestureRecognizer *)gesture changes:(void (^)(SKTSticker *state))change {
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
            if (self.activeGestures++ == 0) self.moving = [self.sticker copy];
            change(self.moving);
            break;
        case UIGestureRecognizerStateChanged:
            change(self.moving);
            break;
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed: {
            if (--self.activeGestures > 0) break;
            // One undo step for everything two fingers did together.
            SKTSticker *final = self.moving;
            self.moving = nil;
            if (final) [self.delegate stickerView:self didMoveTo:final];
            break;
        }
        default:
            break;
    }
    [self update];
}

- (void)panned:(UIPanGestureRecognizer *)pan {
    CGPoint by = [pan translationInView:self.superview];
    [pan setTranslation:CGPointZero inView:self.superview];
    [self gesture:pan changes:^(SKTSticker *state) {
        state.center = CGPointMake(state.center.x + by.x, state.center.y + by.y);
    }];
}

- (void)pinched:(UIPinchGestureRecognizer *)pinch {
    CGFloat by = pinch.scale;
    pinch.scale = 1;
    [self gesture:pinch changes:^(SKTSticker *state) {
        state.scale = MIN(MAX(state.scale * by, SKTMinimumScale), SKTMaximumScale);
    }];
}

- (void)turned:(UIRotationGestureRecognizer *)rotation {
    CGFloat by = rotation.rotation;
    rotation.rotation = 0;
    [self gesture:rotation changes:^(SKTSticker *state) { state.angle += by; }];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return gestureRecognizer.view == self && other.view == self && ![other isKindOfClass:UILongPressGestureRecognizer.class];
}

#pragma mark - Menu

- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction
                        configurationForMenuAtLocation:(CGPoint)location {
    __weak typeof(self) weakSelf = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil
                                                   previewProvider:nil
                                                    actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
        return [weakSelf.delegate menuForStickerView:weakSelf];
    }];
}

@end
