#import "SKSwatchControl.h"

static const CGFloat SKDisc = 26, SKGap = 10, SKRing = 3;

@implementation SKSwatchControl {
    NSArray<UIColor *> *_colors;
    NSArray<UIAccessibilityElement *> *_elements;
    NSInteger _trackedIndex;
}

- (instancetype)initWithColors:(NSArray<UIColor *> *)colors names:(NSArray<NSString *> *)names {
    if ((self = [super initWithFrame:CGRectZero])) {
        _colors = [colors copy];
        _trackedIndex = NSNotFound;
        self.opaque = NO;
        self.contentMode = UIViewContentModeRedraw;
        NSMutableArray *elements = [NSMutableArray array];
        [names enumerateObjectsUsingBlock:^(NSString *name, NSUInteger index, BOOL *stop) {
            UIAccessibilityElement *element = [[UIAccessibilityElement alloc] initWithAccessibilityContainer:self];
            element.accessibilityLabel = name;
            element.accessibilityFrameInContainerSpace = [self discAtIndex:index];
            [elements addObject:element];
        }];
        _elements = elements;
        self.accessibilityElements = elements;
        [self updateTraits];
        [self sizeToFit];
    }
    return self;
}

- (CGSize)intrinsicContentSize {
    return CGSizeMake(_colors.count * SKDisc + (_colors.count - 1) * SKGap + 2 * SKRing, SKDisc + 2 * SKRing);
}

- (CGSize)sizeThatFits:(CGSize)size {
    return self.intrinsicContentSize;
}

- (CGRect)discAtIndex:(NSInteger)index {
    return CGRectMake(SKRing + index * (SKDisc + SKGap), SKRing, SKDisc, SKDisc);
}

- (void)setSelectedIndex:(NSInteger)selectedIndex {
    if (_selectedIndex == selectedIndex) return;
    _selectedIndex = selectedIndex;
    [self updateTraits];
    [self setNeedsDisplay];
}

- (void)updateTraits {
    [_elements enumerateObjectsUsingBlock:^(UIAccessibilityElement *element, NSUInteger index, BOOL *stop) {
        BOOL selected = (NSInteger)index == self.selectedIndex;
        element.accessibilityTraits = UIAccessibilityTraitButton | (selected ? UIAccessibilityTraitSelected : 0);
    }];
}

- (void)drawRect:(CGRect)rect {
    [_colors enumerateObjectsUsingBlock:^(UIColor *color, NSUInteger index, BOOL *stop) {
        CGRect disc = [self discAtIndex:index];
        [color setFill];
        [[UIBezierPath bezierPathWithOvalInRect:(NSInteger)index == self->_trackedIndex ? CGRectInset(disc, 2, 2) : disc] fill];
        if ((NSInteger)index != self.selectedIndex) return;
        [UIColor.labelColor setStroke];
        UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(disc, -1.5, -1.5)];
        ring.lineWidth = 2;
        [ring stroke];
    }];
}

#pragma mark - Tracking

- (NSInteger)indexAtPoint:(CGPoint)point {
    for (NSUInteger i = 0; i < _colors.count; i++) {
        if (CGRectContainsPoint(CGRectInset([self discAtIndex:i], -SKGap / 2, -10), point)) return i;
    }
    return NSNotFound;
}

- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    _trackedIndex = [self indexAtPoint:[touch locationInView:self]];
    [self setNeedsDisplay];
    return _trackedIndex != NSNotFound;
}

- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    return [self indexAtPoint:[touch locationInView:self]] == _trackedIndex;
}

- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    NSInteger index = [self indexAtPoint:[touch locationInView:self]];
    BOOL chosen = index != NSNotFound && index == _trackedIndex && index != self.selectedIndex;
    _trackedIndex = NSNotFound;
    [self setNeedsDisplay];
    if (!chosen) return;
    self.selectedIndex = index;
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}

- (void)cancelTrackingWithEvent:(UIEvent *)event {
    _trackedIndex = NSNotFound;
    [self setNeedsDisplay];
}

@end
