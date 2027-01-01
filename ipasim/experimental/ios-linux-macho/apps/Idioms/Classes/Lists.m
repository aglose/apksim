// A list with a pull to refresh written by hand, a picture above it that grows, and separators over the whole width;
// and a banner that turns its pages by a timer, without an end.
#import "Idioms.h"

// Pull to refresh the way it was written before UIRefreshControl was good enough: a view above the rows that observes
// the table.
@interface PullHeader : UIView
@property(nonatomic, copy) void (^refresh)(void);
@property(nonatomic, strong) UILabel *label;
- (void)end;
@end
@implementation PullHeader {
  __weak UIScrollView *_scroll;
  UIPanGestureRecognizer *_pan;
  UIEdgeInsets _inset;
  BOOL _refreshing, _ready;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _label = [[UILabel alloc] initWithFrame:self.bounds];
    _label.textAlignment = NSTextAlignmentCenter;
    _label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _label.text = @"Pull down";
    [self addSubview:_label];
  }
  return self;
}
- (void)willMoveToSuperview:(UIView *)superview {
  [super willMoveToSuperview:superview];
  [_scroll removeObserver:self forKeyPath:@"contentOffset"];
  [_pan removeObserver:self forKeyPath:@"state"];
  _scroll = (UIScrollView *)superview;
  _pan = _scroll.panGestureRecognizer;
  if (!superview) return;
  _inset = _scroll.contentInset;
  [_scroll addObserver:self forKeyPath:@"contentOffset" options:NSKeyValueObservingOptionNew context:nil];
  [_pan addObserver:self forKeyPath:@"state" options:NSKeyValueObservingOptionNew context:nil];
}
- (void)observeValueForKeyPath:(NSString *)path
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
  if (_refreshing) return;
  if ([path isEqualToString:@"state"]) {
    if (_pan.state != UIGestureRecognizerStateEnded || !_ready) return;
    _refreshing = YES;
    _label.text = @"Loading...";
    [UIView animateWithDuration:0.25 animations:^{
      UIEdgeInsets inset = self->_inset;
      inset.top += self.frame.size.height;
      self->_scroll.contentInset = inset;
      self->_scroll.contentOffset = CGPointMake(0, -inset.top);
    } completion:^(BOOL done) { if (self.refresh) self.refresh(); }];
    return;
  }
  CGFloat pulled = -[change[NSKeyValueChangeNewKey] CGPointValue].y - _inset.top;
  if (!_scroll.isDragging) return;
  _ready = pulled > self.frame.size.height;
  _label.text = _ready ? @"Let go" : @"Pull down";
}
- (void)end {
  [UIView animateWithDuration:0.25 animations:^{ self->_scroll.contentInset = self->_inset; }
                   completion:^(BOOL done) { self->_refreshing = self->_ready = NO; self.label.text = @"Pull down"; }];
}
@end

@interface OldListViewController () <UITableViewDataSource, UITableViewDelegate>
@end
@implementation OldListViewController {
  UITableView *_table;
  UIView *_picture;
  PullHeader *_header;
  UIActivityIndicatorView *_spinner;
  NSMutableArray *_rows;
  int _times;
  BOOL _loading;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.edgesForExtendedLayout = UIRectEdgeNone;
  self.view.backgroundColor = [UIColor whiteColor];
  _rows = [NSMutableArray array];
  for (int i = 0; i < 20; i++) [_rows addObject:[NSString stringWithFormat:@"Row %d", i]];
  _table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
  _table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _table.dataSource = self;
  _table.delegate = self;
  _table.tableHeaderView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, SCREEN_WIDTH, 120)];
  _picture = [[UIView alloc] initWithFrame:_table.tableHeaderView.bounds];
  _picture.backgroundColor = RGB(60, 60, 160);
  [_table.tableHeaderView addSubview:_picture];
  _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
  _spinner.frame = CGRectMake(0, 0, SCREEN_WIDTH, 44);
  _table.tableFooterView = _spinner;
  [self.view addSubview:_table];
  _header = [[PullHeader alloc] initWithFrame:CGRectMake(0, -60, SCREEN_WIDTH, 60)];
  __weak typeof(self) weakSelf = self;
  _header.refresh = ^{ [weakSelf performSelector:@selector(refreshed) withObject:nil afterDelay:0.5]; };
  [_table addSubview:_header];
}
- (void)dealloc {
  [_header removeFromSuperview];
  NSLog(@"the list is gone");
}
- (void)refreshed {
  [_rows insertObject:[NSString stringWithFormat:@"New %d", ++_times] atIndex:0];
  [_table reloadData];
  [_header end];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _rows.count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  static NSString *const ID = @"row";
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:ID];
  if (cell == nil) {
    cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:ID];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
  }
  cell.textLabel.text = _rows[indexPath.row];
  cell.detailTextLabel.text = [@(indexPath.row) stringValue];
  return cell;
}
- (void)tableView:(UITableView *)tableView
      willDisplayCell:(UITableViewCell *)cell
    forRowAtIndexPath:(NSIndexPath *)indexPath {
  if ([cell respondsToSelector:@selector(setSeparatorInset:)]) [cell setSeparatorInset:UIEdgeInsetsZero];
  if ([cell respondsToSelector:@selector(setPreservesSuperviewLayoutMargins:)])
    [cell setPreservesSuperviewLayoutMargins:NO];
  if ([cell respondsToSelector:@selector(setLayoutMargins:)]) [cell setLayoutMargins:UIEdgeInsetsZero];
}
- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
  CGFloat y = scrollView.contentOffset.y;
  _picture.frame = y < 0 ? CGRectMake(0, y, SCREEN_WIDTH, 120 - y) : CGRectMake(0, 0, SCREEN_WIDTH, 120);
  _header.hidden = NO;
  [scrollView bringSubviewToFront:_header];
  CGFloat bottom = scrollView.contentSize.height - scrollView.frame.size.height;
  if (y < bottom - 10 || _loading || _rows.count > 30) return;
  _loading = YES;
  [_spinner startAnimating];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    [self->_spinner stopAnimating];
    NSMutableArray *paths = [NSMutableArray array];
    for (int i = 0; i < 10; i++) {
      [paths addObject:[NSIndexPath indexPathForRow:self->_rows.count inSection:0]];
      [self->_rows addObject:[NSString stringWithFormat:@"More %d", i]];
    }
    [self->_table insertRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationFade];
    self->_loading = NO;
  });
}
@end

@implementation BannerViewController {
  UIScrollView *_scroll;
  UIPageControl *_pages;
  NSTimer *_timer;
  UILabel *_log;
  UIButton *_code;
  int _left;
}
static NSArray *colours(void) { return @[ RGB(200, 60, 60), RGB(60, 160, 60), RGB(60, 60, 200) ]; }
- (void)viewDidLoad {
  [super viewDidLoad];
  self.automaticallyAdjustsScrollViewInsets = NO;
  self.view.backgroundColor = [UIColor whiteColor];
  // The last picture, all, the first one again: at either end it jumps to the same picture inside.
  _scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, SCREEN_WIDTH, 160)];
  _scroll.pagingEnabled = YES;
  _scroll.showsHorizontalScrollIndicator = NO;
  _scroll.delegate = (id)self;
  NSArray *all = colours();
  for (int i = 0; i < 5; i++) {
    UILabel *page = [[UILabel alloc] initWithFrame:CGRectMake(SCREEN_WIDTH * i, 0, SCREEN_WIDTH, 160)];
    page.backgroundColor = all[(i + 2) % 3];
    page.text = [NSString stringWithFormat:@"Banner %d", (i + 2) % 3 + 1];
    page.textAlignment = NSTextAlignmentCenter;
    page.tag = i;
    page.userInteractionEnabled = YES;
    [page addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)]];
    [_scroll addSubview:page];
  }
  _scroll.contentSize = CGSizeMake(SCREEN_WIDTH * 5, 0);
  _scroll.contentOffset = CGPointMake(SCREEN_WIDTH, 0);
  [self.view addSubview:_scroll];
  _pages = [[UIPageControl alloc] initWithFrame:CGRectMake(0, 130, SCREEN_WIDTH, 30)];
  _pages.numberOfPages = 3;
  _pages.userInteractionEnabled = NO;
  [self.view addSubview:_pages];
  _log = [[UILabel alloc] initWithFrame:CGRectMake(20, 180, SCREEN_WIDTH - 40, 30)];
  [self.view addSubview:_log];
  _code = [UIButton buttonWithType:UIButtonTypeCustom];
  _code.frame = CGRectMake(20, 230, 160, 40);
  [_code setTitle:@"Send a code" forState:UIControlStateNormal];
  [_code setTitleColor:kThemeColor forState:UIControlStateNormal];
  [_code setTitleColor:[UIColor grayColor] forState:UIControlStateDisabled];
  _code.layer.borderWidth = 1;
  _code.layer.borderColor = kThemeColor.CGColor;
  [_code addTarget:self action:@selector(send) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:_code];
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  [self start];
}
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  [_timer invalidate];
  _timer = nil;
}
- (void)start {
  [_timer invalidate];
  _timer = [NSTimer timerWithTimeInterval:1 target:self selector:@selector(next) userInfo:nil repeats:YES];
  [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
}
- (void)next {
  [_scroll setContentOffset:CGPointMake(SCREEN_WIDTH * (round(_scroll.contentOffset.x / SCREEN_WIDTH) + 1), 0)
                   animated:YES];
}
- (void)around {
  int page = (int)round(_scroll.contentOffset.x / SCREEN_WIDTH);
  if (page == 0) _scroll.contentOffset = CGPointMake(SCREEN_WIDTH * 3, 0);
  if (page == 4) _scroll.contentOffset = CGPointMake(SCREEN_WIDTH, 0);
  _pages.currentPage = (page + 2) % 3;
  NSLog(@"banner on page %d", (int)_pages.currentPage + 1);
}
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
  [_timer invalidate];
  _timer = nil;
}
- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
  if (!decelerate) [self around];
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView { [self around]; }
- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scrollView { [self around]; }
- (void)tapped:(UITapGestureRecognizer *)tap {
  _log.text = [NSString stringWithFormat:@"tapped banner %d", (int)(tap.view.tag + 2) % 3 + 1];
}
- (void)send {
  _left = 3;
  _code.enabled = NO;
  dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                                   dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0));
  dispatch_source_set_timer(timer, dispatch_walltime(NULL, 0), (uint64_t)(0.5 * NSEC_PER_SEC), 0);
  dispatch_source_set_event_handler(timer, ^{
    int left = self->_left--;
    if (left <= 0) dispatch_source_cancel(timer);
    dispatch_async(dispatch_get_main_queue(), ^{
      if (left <= 0) self->_code.enabled = YES;
      else [self->_code setTitle:[NSString stringWithFormat:@"%d s", left] forState:UIControlStateDisabled];
    });
  });
  dispatch_resume(timer);
}
@end
