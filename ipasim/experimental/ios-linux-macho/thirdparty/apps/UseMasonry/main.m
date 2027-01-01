// Screens laid out with Masonry. Every label on the stage has its own name as its text; check.py compares the frames.
@import UIKit;
#define MAS_SHORTHAND
#import <Masonry/Masonry.h>

@interface StageViewController : UIViewController
@end

@implementation StageViewController {
  UIView *_stage;
  UILabel *_state, *_grow, *_move, *_kept;
  MASConstraint *_width, *_left;
  BOOL _away;
}
- (UILabel *)add:(NSString *)name to:(UIView *)parent {
  UILabel *l = [UILabel new];
  l.text = name;
  l.font = [UIFont systemFontOfSize:12];
  l.adjustsFontSizeToFitWidth = YES;
  l.backgroundColor = [UIColor colorWithHue:(name.hash % 97) / 97.0 saturation:0.3 brightness:0.95 alpha:1];
  [parent addSubview:l];
  l.mas_key = name;
  return l;
}
- (UIButton *)button:(NSString *)title action:(SEL)action {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  [b setTitle:title forState:UIControlStateNormal];
  [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:b];
  return b;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.whiteColor;
  NSArray *buttons = @[ [self button:@"Grow" action:@selector(grow)], [self button:@"Move" action:@selector(move)],
                        [self button:@"Free" action:@selector(free)], [self button:@"Next" action:@selector(next)] ];
  [buttons mas_distributeViewsAlongAxis:MASAxisTypeHorizontal withFixedSpacing:4 leadSpacing:8 tailSpacing:8];
  [buttons makeConstraints:^(MASConstraintMaker *make) {
    make.top.equalTo(self.view.mas_safeAreaLayoutGuideTop);
    make.height.equalTo(@36);
  }];
  _state = [UILabel new];
  _state.numberOfLines = 0;
  [self.view addSubview:_state];
  [_state makeConstraints:^(MASConstraintMaker *make) {
    make.leading.trailing.bottom.equalTo(self.view.mas_safeAreaLayoutGuide).insets(UIEdgeInsetsMake(0, 12, 8, 12));
  }];
  _stage = [UIView new];
  _stage.isAccessibilityElement = NO;
  _stage.accessibilityIdentifier = @"stage";
  _stage.backgroundColor = [UIColor colorWithWhite:0.92 alpha:1];
  [self.view addSubview:_stage];
  [_stage makeConstraints:^(MASConstraintMaker *make) {
    make.top.equalTo(((UIView *)buttons[0]).mas_bottom).offset(4);
    make.centerX.equalTo(self.view);
    make.size.mas_equalTo(CGSizeMake(350, 500));
  }];
  [self relations];
  [self priorities];
  [self arrays];
  [self changing];
  _state.text = @"ready";
}
- (void)relations {
  UIView *stage = _stage;
  UILabel *a = [self add:@"A" to:stage], *in = [self add:@"Ain" to:a], *b = [self add:@"B" to:stage], *c = [self add:@"C" to:stage];
  [a makeConstraints:^(MASConstraintMaker *make) {
    make.left.and.top.equalTo(stage).with.offset(10);
    make.size.mas_equalTo(CGSizeMake(100, 80));
  }];
  [in makeConstraints:^(MASConstraintMaker *make) { make.edges.equalTo(a).insets(UIEdgeInsetsMake(5, 10, 15, 20)); }];
  [b makeConstraints:^(MASConstraintMaker *make) {
    make.left.equalTo(a.mas_right).offset(10);
    make.centerY.equalTo(a);
    make.width.equalTo(a).multipliedBy(0.5);
    make.height.equalTo(a).dividedBy(2);
  }];
  [c makeConstraints:^(MASConstraintMaker *make) {
    make.left.equalTo(b.right).offset(10);
    make.right.equalTo(stage).offset(-10);
    make.top.equalTo(a);
    make.height.equalTo(c.width).dividedBy(2);
  }];
}
- (void)priorities {
  UIView *stage = _stage;
  UILabel *p = [self add:@"P" to:stage], *q = [self add:@"Q" to:stage];
  UILabel *hug = [self add:@"Hugging text" to:stage], *big = [self add:@"Big" to:stage];
  [p makeConstraints:^(MASConstraintMaker *make) {
    make.left.mas_equalTo(10);
    make.top.mas_equalTo(100);
    make.height.equalTo(@30);
    make.width.equalTo(@300).priorityMedium();
    make.width.lessThanOrEqualTo(@120);
  }];
  [q makeConstraints:^(MASConstraintMaker *make) {
    make.left.equalTo(p.mas_right).offset(10);
    make.top.height.equalTo(p);
    make.width.equalTo(@50).priorityLow();
    make.width.greaterThanOrEqualTo(@70).priorityHigh();
  }];
  big.font = [UIFont systemFontOfSize:24];
  [hug makeConstraints:^(MASConstraintMaker *make) {
    make.left.equalTo(q.mas_right).offset(10);
    make.firstBaseline.equalTo(big);
  }];
  [big makeConstraints:^(MASConstraintMaker *make) {
    make.right.equalTo(stage).offset(-10);
    make.top.equalTo(p);
  }];
}
- (void)arrays {
  UIView *stage = _stage;
  NSMutableArray *d = [NSMutableArray array], *e = [NSMutableArray array];
  for (int i = 1; i <= 3; i++) {
    [d addObject:[self add:[NSString stringWithFormat:@"D%d", i] to:stage]];
    [e addObject:[self add:[NSString stringWithFormat:@"E%d", i] to:stage]];
  }
  [d mas_distributeViewsAlongAxis:MASAxisTypeHorizontal withFixedSpacing:10 leadSpacing:10 tailSpacing:10];
  [d makeConstraints:^(MASConstraintMaker *make) {
    make.top.mas_equalTo(140);
    make.height.mas_equalTo(30);
  }];
  [e mas_distributeViewsAlongAxis:MASAxisTypeHorizontal withFixedItemLength:60 leadSpacing:20 tailSpacing:20];
  [e makeConstraints:^(MASConstraintMaker *make) {
    make.top.mas_equalTo(180);
    make.height.mas_equalTo(30);
  }];
  // One view that depends on several, and margins.
  UILabel *f = [self add:@"F" to:stage], *g = [self add:@"G" to:f];
  [f makeConstraints:^(MASConstraintMaker *make) {
    make.left.right.equalTo(stage).insets(UIEdgeInsetsMake(0, 30, 0, 50));
    make.top.greaterThanOrEqualTo(@[ d[0], e[0] ]).offset(40);
    make.top.equalTo(@0).priorityLow();
    make.height.equalTo(@50);
  }];
  f.layoutMargins = UIEdgeInsetsMake(6, 12, 18, 24);
  [g makeConstraints:^(MASConstraintMaker *make) {
    make.left.equalTo(f.mas_leftMargin);
    make.right.equalTo(f.mas_rightMargin);
    make.top.equalTo(f.mas_topMargin);
    make.bottom.equalTo(f.mas_bottomMargin);
  }];
}
- (void)changing {
  UIView *stage = _stage;
  _grow = [self add:@"Grows" to:stage];
  _move = [self add:@"Moves" to:stage];
  _kept = [self add:@"Kept" to:stage];
  [_grow makeConstraints:^(MASConstraintMaker *make) {
    make.left.mas_equalTo(10);
    make.top.mas_equalTo(290);
    make.width.mas_equalTo(40);
    make.height.mas_equalTo(40);
  }];
  [self place];
  [_kept makeConstraints:^(MASConstraintMaker *make) {
    make.top.mas_equalTo(400);
    make.height.mas_equalTo(30);
    self->_left = make.left.mas_equalTo(10);
    self->_width = make.width.mas_equalTo(60);
    make.width.mas_equalTo(200).priority(500);
  }];
}
- (void)place {
  BOOL away = _away;
  [_move remakeConstraints:^(MASConstraintMaker *make) {
    make.size.mas_equalTo(CGSizeMake(60, 30));
    if (away) make.right.bottom.equalTo(self->_stage).offset(-10);
    else {
      make.left.mas_equalTo(10);
      make.top.mas_equalTo(340);
    }
  }];
}

- (void)grow {
  [_grow updateConstraints:^(MASConstraintMaker *make) { make.width.mas_equalTo(self->_grow.frame.size.width == 40 ? 240 : 40); }];
  NSUInteger constraints = _stage.constraints.count;
  __block CGFloat middle = 0;
  CGFloat before = _grow.frame.size.width;
  [UIView animateWithDuration:0.6 animations:^{ [self->_stage layoutIfNeeded]; } completion:^(BOOL finished) {
    CGFloat now = self->_grow.frame.size.width;
    BOOL between = middle > MIN(before, now) && middle < MAX(before, now);
    self->_state.text = [NSString stringWithFormat:@"grown %.0f to %.0f, %@, %@", before, now, between ? @"animated" : [NSString stringWithFormat:@"%.1f", middle],
                                                   constraints == self->_stage.constraints.count ? @"same constraints" : @"more constraints"];
  }];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{
    middle = self->_grow.layer.presentationLayer.frame.size.width;
  });
}
- (void)move {
  _away = !_away;
  [self place];
  [UIView animateWithDuration:0.2 animations:^{ [self->_stage layoutIfNeeded]; } completion:^(BOOL finished) {
    self->_state.text = self->_away ? @"moved away" : @"moved back";
  }];
}
- (void)free {
  if (_width) {
    [_width uninstall];
    _width = nil;
    _left.offset(50);
  } else _left.offset(10);
  [_stage layoutIfNeeded];
  NSLayoutConstraint *one = _kept.constraints.firstObject;
  _state.text = [NSString stringWithFormat:@"freed: %@", [one.description containsString:@"Kept"] ? @"described by key" : one.description];
}
- (void)next { [self presentViewController:[NSClassFromString(@"ScrollViewController") new] animated:YES completion:nil]; }
@end

// A scroll view whose content has the height of its labels, which wrap; cells of a table that find their own height.
@interface NoteCell : UITableViewCell
@property (nonatomic, strong) UILabel *title, *body;
@end
@implementation NoteCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
  if (!(self = [super initWithStyle:style reuseIdentifier:identifier])) return nil;
  _title = [UILabel new];
  _body = [UILabel new];
  _body.numberOfLines = 0;
  [self.contentView addSubview:_title];
  [self.contentView addSubview:_body];
  [_title mas_makeConstraints:^(MASConstraintMaker *make) { make.top.left.right.equalTo(self.contentView).insets(UIEdgeInsetsMake(10, 16, 0, 16)); }];
  [_body mas_makeConstraints:^(MASConstraintMaker *make) {
    make.top.equalTo(self->_title.mas_bottom).offset(6);
    make.left.right.equalTo(self->_title);
    make.bottom.equalTo(self.contentView).offset(-10);
  }];
  return self;
}
@end
@interface ScrollViewController : UIViewController <UITableViewDataSource>
@end
@implementation ScrollViewController {
  UILabel *_said;
  UIScrollView *_scroll;
  UITableView *_table;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.whiteColor;
  _scroll = [UIScrollView new];
  _said = [UILabel new];
  _table = [UITableView new];
  _table.dataSource = self;
  _table.rowHeight = UITableViewAutomaticDimension;
  _table.estimatedRowHeight = 44;
  [_table registerClass:[NoteCell class] forCellReuseIdentifier:@"note"];
  UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
  [close setTitle:@"Close" forState:UIControlStateNormal];
  [close addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
  UIView *content = [UIView new];
  for (UIView *v in @[ _said, close, _scroll, _table ]) [self.view addSubview:v];
  [_scroll addSubview:content];
  [close mas_makeConstraints:^(MASConstraintMaker *make) { make.top.right.equalTo(self.view.mas_safeAreaLayoutGuide).insets(UIEdgeInsetsMake(8, 0, 0, 12)); }];
  [_said mas_makeConstraints:^(MASConstraintMaker *make) {
    make.left.equalTo(self.view).offset(12);
    make.centerY.equalTo(close);
    make.right.lessThanOrEqualTo(close.mas_left).offset(-8);
  }];
  [_scroll mas_makeConstraints:^(MASConstraintMaker *make) {
    make.top.equalTo(close.mas_bottom).offset(8);
    make.left.right.equalTo(self.view);
    make.height.equalTo(self.view).multipliedBy(0.3);
  }];
  [content mas_makeConstraints:^(MASConstraintMaker *make) {
    make.edges.equalTo(self->_scroll);
    make.width.equalTo(self->_scroll);
  }];
  UIView *above = nil;
  for (int i = 1; i <= 12; i++) {
    UILabel *l = [UILabel new];
    l.numberOfLines = 0;
    l.text = [[@"" stringByPaddingToLength:(NSUInteger)i * 12 withString:@"word " startingAtIndex:0] stringByAppendingFormat:@"%d", i];
    [content addSubview:l];
    [l mas_makeConstraints:^(MASConstraintMaker *make) {
      make.left.right.equalTo(content).insets(UIEdgeInsetsMake(0, 12, 0, 12));
      make.top.equalTo(above ? above.mas_bottom : content.mas_top).offset(8);
    }];
    above = l;
  }
  [above mas_makeConstraints:^(MASConstraintMaker *make) { make.bottom.equalTo(content).offset(-8); }];
  [_table mas_makeConstraints:^(MASConstraintMaker *make) {
    make.top.equalTo(self->_scroll.mas_bottom);
    make.left.right.bottom.equalTo(self.view);
  }];
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  CGFloat sum = 8;
  for (UILabel *l in _scroll.subviews.firstObject.subviews) sum += l.frame.size.height + 8;
  UITableViewCell *first = [_table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
  UITableViewCell *third = [_table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:2 inSection:0]];
  _said.text = [NSString stringWithFormat:@"%@, %@", fabs(_scroll.contentSize.height - sum) < 1 && sum > _scroll.frame.size.height ? @"content fits" : @"content is wrong",
                                          third.frame.size.height > first.frame.size.height + 20 ? @"rows grow" : @"rows are wrong"];
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)section { return 8; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)path {
  NoteCell *cell = [t dequeueReusableCellWithIdentifier:@"note" forIndexPath:path];
  cell.title.text = [NSString stringWithFormat:@"Note %ld", (long)path.row + 1];
  cell.body.text = [@"" stringByPaddingToLength:(NSUInteger)(path.row + 1) * 40 withString:@"some text " startingAtIndex:0];
  return cell;
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [StageViewController new];
  [self.window makeKeyAndVisible];
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class])); }
}
