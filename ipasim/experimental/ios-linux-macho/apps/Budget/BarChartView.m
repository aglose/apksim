#import "BarChartView.h"

#define LABEL_HEIGHT 20.0f
#define TOP_MARGIN 6.0f
#define BAR_FRACTION 0.6f
#define GRID_LINES 4

@implementation BarChartView

@synthesize values = _values, labels = _labels, selectedIndex = _selectedIndex, delegate = _delegate;

- (id)initWithFrame:(CGRect)frame
{
	if ((self = [super initWithFrame:frame])) {
		[self setContentMode:UIViewContentModeRedraw];
		[self setOpaque:NO];
		[self setBackgroundColor:[UIColor clearColor]];
		[self setIsAccessibilityElement:YES];
		[self setAccessibilityTraits:UIAccessibilityTraitImage];
	}
	return self;
}

- (void)dealloc
{
	[_values release];
	[_labels release];
	[super dealloc];
}

- (void)setValues:(NSArray *)newValues
{
	if (_values != newValues) {
		[_values release];
		_values = [newValues copy];
		[self setNeedsDisplay];
	}
}

- (void)setSelectedIndex:(NSUInteger)index
{
	_selectedIndex = index;
	[self setNeedsDisplay];
}

- (void)tintColorDidChange
{
	[super tintColorDidChange];
	[self setNeedsDisplay];
}

- (CGRect)rectForBarAtIndex:(NSUInteger)index scale:(CGFloat)scale
{
	CGRect bounds = [self bounds];
	CGFloat slot = CGRectGetWidth(bounds) / [_values count];
	CGFloat bottom = CGRectGetHeight(bounds) - LABEL_HEIGHT;
	CGFloat height = roundf([[_values objectAtIndex:index] doubleValue] * scale);
	return CGRectMake(roundf(slot * index + slot * (1.0f - BAR_FRACTION) / 2.0f), bottom - height, roundf(slot * BAR_FRACTION), height);
}

- (void)drawRect:(CGRect)rect
{
	if ([_values count] == 0)
		return;

	CGContextRef context = UIGraphicsGetCurrentContext();
	CGRect bounds = [self bounds];
	CGFloat bottom = CGRectGetHeight(bounds) - LABEL_HEIGHT;
	double maximum = [[_values valueForKeyPath:@"@max.doubleValue"] doubleValue];
	CGFloat scale = maximum > 0.0 ? (bottom - TOP_MARGIN) / maximum : 0.0f;
	int i;

	CGContextSaveGState(context);
	CGFloat dashes[2] = { 2.0f, 3.0f };
	CGContextSetLineDash(context, 0.0f, dashes, 2);
	CGContextSetLineWidth(context, 0.5f);
	CGContextSetStrokeColorWithColor(context, [[UIColor separatorColor] CGColor]);
	for (i = 1; i <= GRID_LINES; i++) {
		CGFloat y = roundf(bottom - (bottom - TOP_MARGIN) * i / GRID_LINES) + 0.25f;
		CGContextMoveToPoint(context, 0.0f, y);
		CGContextAddLineToPoint(context, CGRectGetMaxX(bounds), y);
	}
	CGContextStrokePath(context);
	CGContextRestoreGState(context);

	UIFont *font = [UIFont systemFontOfSize:11.0f];
	for (i = 0; i < (int)[_values count]; i++) {
		BOOL selected = (NSUInteger)i == _selectedIndex;
		CGRect bar = [self rectForBarAtIndex:i scale:scale];
		UIColor *color = selected ? [self tintColor] : [[self tintColor] colorWithAlphaComponent:0.35f];
		if (CGRectGetHeight(bar) > 0.0f) {
			UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:bar
			                                           byRoundingCorners:UIRectCornerTopLeft | UIRectCornerTopRight
			                                                 cornerRadii:CGSizeMake(4.0f, 4.0f)];
			[color setFill];
			[path fill];
		}

		NSDictionary *attributes = [NSDictionary dictionaryWithObjectsAndKeys:
			font, NSFontAttributeName,
			selected ? [UIColor labelColor] : [UIColor secondaryLabelColor], NSForegroundColorAttributeName,
			nil];
		NSString *label = [_labels objectAtIndex:i];
		CGSize size = [label sizeWithAttributes:attributes];
		[label drawAtPoint:CGPointMake(CGRectGetMidX(bar) - size.width / 2.0f, bottom + (LABEL_HEIGHT - size.height) / 2.0f)
		    withAttributes:attributes];
	}

	/* The base line, over the bars' feet */
	CGContextSetFillColorWithColor(context, [[UIColor separatorColor] CGColor]);
	CGContextFillRect(context, CGRectMake(0.0f, bottom, CGRectGetWidth(bounds), 1.0f));
}

- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event
{
	CGPoint point = [[touches anyObject] locationInView:self];
	if ([_values count] == 0 || !CGRectContainsPoint([self bounds], point))
		return;
	NSUInteger index = (NSUInteger)(point.x / (CGRectGetWidth([self bounds]) / [_values count]));
	[_delegate barChartView:self didSelectBarAtIndex:MIN(index, [_values count] - 1)];
}

@end
