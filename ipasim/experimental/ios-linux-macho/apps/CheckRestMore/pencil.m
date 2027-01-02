// The canvas's lasso and ruler, and the tool picker's state. The page has a canvas that the test's fingers use.
#import "Check.h"
#import <PencilKit/PencilKit.h>

static PKStroke *line(CGPoint a, CGPoint b) {
  NSMutableArray *points = [NSMutableArray array];
  for (int i = 0; i < 2; i++) {
    [points addObject:[[PKStrokePoint alloc] initWithLocation:i ? b : a timeOffset:i size:CGSizeMake(8, 8) opacity:1 force:1 azimuth:0 altitude:M_PI_2]];
  }
  PKStrokePath *path = [[PKStrokePath alloc] initWithControlPoints:points creationDate:NSDate.date];
  return [[PKStroke alloc] initWithInk:[[PKInk alloc] initWithInkType:PKInkTypeMonoline color:UIColor.blackColor] strokePath:path transform:CGAffineTransformIdentity mask:nil];
}

void pencil(void) {
  // The state of a picker comes back with its name, and without a name nothing is kept.
  [NSUserDefaults.standardUserDefaults removeObjectForKey:@"ApxToolPicker check"];
  PKToolPicker *p = [PKToolPicker new];
  p.stateAutosaveName = @"check";
  PKInkingTool *marker = [[PKInkingTool alloc] initWithInkType:PKInkTypeMarker color:UIColor.redColor width:20];
  p.selectedTool = [[PKEraserTool alloc] initWithEraserType:PKEraserTypeBitmap width:33];
  p.selectedTool = marker;
  p.rulerActive = YES;
  PKToolPicker *other = [PKToolPicker new];
  CHECK(!other.rulerActive && ![other.selectedTool isEqual:marker]);
  other.stateAutosaveName = @"check";
  CHECK(other.rulerActive);
  PKInkingTool *got = (PKInkingTool *)other.selectedTool;
  SAME(got.inkType, PKInkTypeMarker);
  NEAR(got.width, 20, 0);
  CGFloat r = 0, g = 1, b = 1, a = 0;
  [got.color getRed:&r green:&g blue:&b alpha:&a];
  CHECK(r == 1 && g == 0 && b == 0 && a == 1);
  other.selectedToolItemIdentifier = @"com.apple.eraser.bitmap";
  NEAR(((PKEraserTool *)other.selectedTool).width, 33, 0);
  [NSUserDefaults.standardUserDefaults setObject:@{@"selected" : @3, @"tools" : @{PKInkTypePen : @[ @"x", @1, @1, @1, @1, @1 ]}} forKey:@"ApxToolPicker bad"];
  other.stateAutosaveName = @"bad";
  CHECK(other.selectedTool != nil);
}

@interface PencilPage : UIViewController <PKCanvasViewDelegate>
@end
@implementation PencilPage {
  PKCanvasView *_canvas;
  UILabel *_says;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.whiteColor;
  _canvas = [[PKCanvasView alloc] initWithFrame:CGRectMake(0, 120, 400, 600)];
  _canvas.delegate = self;
  _canvas.drawing = [[PKDrawing alloc] initWithStrokes:@[ line(CGPointMake(60, 60), CGPointMake(140, 60)), line(CGPointMake(200, 60), CGPointMake(300, 60)) ]];
  _canvas.tool = [PKLassoTool new];
  [self.view addSubview:_canvas];
  _says = [[UILabel alloc] initWithFrame:CGRectMake(20, 60, 100, 30)];
  _says.text = @"2 strokes";
  [self.view addSubview:_says];
  NSArray *names = @[ @"Ruler", @"Undo", @"Leave" ];
  __weak PencilPage *me = self;
  for (int i = 0; i < 3; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem primaryAction:[UIAction actionWithTitle:names[i] image:nil identifier:nil handler:^(UIAction *a) { [me does:i]; }]];
    b.frame = CGRectMake(120 + 80 * i, 60, 76, 40);
    [self.view addSubview:b];
  }
}
- (void)does:(int)i {
  if (i == 1) [_canvas.undoManager undo];
  if (i == 2) [self dismissViewControllerAnimated:NO completion:nil];
  if (i) return;
  _canvas.rulerActive = !_canvas.rulerActive;
  _canvas.tool = [[PKInkingTool alloc] initWithInkType:PKInkTypeMonoline color:UIColor.blackColor width:8];
}
- (void)canvasViewDrawingDidChange:(PKCanvasView *)c { _says.text = [NSString stringWithFormat:@"%d strokes", (int)c.drawing.strokes.count]; }
@end
UIViewController *pencilPage(void) {
  PencilPage *p = [PencilPage new];
  p.modalPresentationStyle = UIModalPresentationFullScreen;
  return p;
}
