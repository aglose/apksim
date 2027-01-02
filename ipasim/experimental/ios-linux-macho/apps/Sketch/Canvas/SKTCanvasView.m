#import "SKTCanvasView.h"

#import "SKTDocument.h"

@interface SKTCanvasView ()
@property (nonatomic) SKTDocument *document;
@property (nonatomic, nullable) SKTStroke *current;       // under the finger
@property (nonatomic, weak, nullable) UITouch *drawingTouch;
@property (nonatomic, nullable) UIImage *finished;        // all visible layers, drawn once
@property (nonatomic) id observer;
@end

@implementation SKTCanvasView

- (instancetype)initWithDocument:(SKTDocument *)document {
    if (self = [super initWithFrame:CGRectZero]) {
        _document = document;
        _strokeColor = UIColor.blackColor;
        _strokeWidth = 8;
        self.backgroundColor = UIColor.whiteColor;
        self.contentMode = UIViewContentModeRedraw;
        self.accessibilityIdentifier = @"canvas";

        __weak typeof(self) weakSelf = self;
        _observer = [NSNotificationCenter.defaultCenter addObserverForName:SKTDocumentDidChangeNotification
                                                                    object:document
                                                                     queue:nil
                                                                usingBlock:^(NSNotification *note) {
            NSValue *rect = note.userInfo[SKTChangedRectKey];
            weakSelf.finished = nil;
            if (rect) {
                [weakSelf setNeedsDisplayInRect:rect.CGRectValue];
            } else {
                [weakSelf setNeedsDisplay];
            }
        }];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:_observer];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!CGSizeEqualToSize(self.finished.size, self.bounds.size)) self.finished = nil;
}

#pragma mark - Drawing

- (UIImage *)finished {
    if (!_finished && !CGRectIsEmpty(self.bounds)) {
        UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat formatForTraitCollection:self.traitCollection];
        format.opaque = NO;
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:self.bounds format:format];
        _finished = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            for (SKTLayer *layer in self.document.layers) {
                if (layer.isVisible) [layer.strokes makeObjectsPerformSelector:@selector(draw)];
            }
        }];
    }
    return _finished;
}

- (void)drawRect:(CGRect)rect {
    [self.finished drawAtPoint:CGPointZero];
    if (self.current && CGRectIntersectsRect(rect, self.current.bounds)) [self.current draw];
}

#pragma mark - Touches

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *touch = touches.anyObject;
    // Touches on a sticker come here too, up the responder chain.
    if (self.current || touch.view != self) return;
    self.drawingTouch = touch;
    self.current = [[SKTStroke alloc] initWithColor:self.strokeColor width:self.strokeWidth];
    [self setNeedsDisplayInRect:[self.current addPoint:[touch locationInView:self]]];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *touch = self.drawingTouch;
    if (!touch || ![touches containsObject:touch]) return;
    CGRect dirty = CGRectNull;
    for (UITouch *sample in [event coalescedTouchesForTouch:touch] ?: @[ touch ]) {
        dirty = CGRectUnion(dirty, [self.current addPoint:[sample preciseLocationInView:self]]);
    }
    if (!CGRectIsNull(dirty)) [self setNeedsDisplayInRect:dirty];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *touch = self.drawingTouch;
    if (!touch || ![touches containsObject:touch]) return;
    SKTStroke *stroke = self.current;
    CGPoint end = [touch locationInView:self];
    if (!CGPointEqualToPoint(end, [touch previousLocationInView:self])) [stroke addPoint:end];
    self.current = nil;
    self.drawingTouch = nil;
    [self.delegate canvasView:self didFinishStroke:stroke];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!self.current) return;
    CGRect dirty = self.current.bounds;
    self.current = nil;
    self.drawingTouch = nil;
    [self setNeedsDisplayInRect:dirty];
}

@end
