// What is tied to a scroll view: to the part that is seen, or to its content, whose size is the app's, the constraints' or
// the view's own.
#import "check.h"

@interface Rows : NSObject <UITableViewDataSource, UICollectionViewDataSource>
@end
@implementation Rows
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)section { return 20; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)path {
  return [t dequeueReusableCellWithIdentifier:@"row" forIndexPath:path];
}
- (NSInteger)collectionView:(UICollectionView *)v numberOfItemsInSection:(NSInteger)section { return 20; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)v cellForItemAtIndexPath:(NSIndexPath *)path {
  return [v dequeueReusableCellWithReuseIdentifier:@"row" forIndexPath:path];
}
@end

static void corner(UIView *v, UILayoutGuide *g) {
  [NSLayoutConstraint activateConstraints:@[
    [v.trailingAnchor constraintEqualToAnchor:g.trailingAnchor], [v.bottomAnchor constraintEqualToAnchor:g.bottomAnchor]
  ]];
}
// A header over the content that is as wide as it, tied to the edges of the view itself.
static Box *header(UIScrollView *s) {
  Box *b = in(s, UIViewNoIntrinsicMetric, 30);
  [NSLayoutConstraint activateConstraints:@[
    [b.leadingAnchor constraintEqualToAnchor:s.leadingAnchor], [b.trailingAnchor constraintEqualToAnchor:s.trailingAnchor],
    [b.topAnchor constraintEqualToAnchor:s.topAnchor]
  ]];
  return b;
}
static void size(UIScrollView *s, double w, double h, const char *name) {
  CHECK(CGSizeEqualToSize(s.contentSize, CGSizeMake(w, h)), name, "%g x %g, expected %g x %g", s.contentSize.width,
        s.contentSize.height, w, h);
}

// Counts how often constraints are solved with it: each time it is asked how firmly it keeps its size.
@interface Asked : Box
@property(nonatomic) int times;
@end
@implementation Asked
- (UILayoutPriority)contentHuggingPriorityForAxis:(UILayoutConstraintAxis)axis {
  _times++;
  return [super contentHuggingPriorityForAxis:axis];
}
@end

// Content that comes, grows and goes after the first layout.
static void filled(BOOL wide) {
  UIScrollView *s = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, 200, 300)];
  Box *b = in(s, UIViewNoIntrinsicMetric, UIViewNoIntrinsicMetric);
  NSLayoutConstraint *h = [b.heightAnchor constraintEqualToConstant:0];
  [NSLayoutConstraint activateConstraints:@[
    [b.leadingAnchor constraintEqualToAnchor:s.leadingAnchor], [b.topAnchor constraintEqualToAnchor:s.topAnchor],
    [b.bottomAnchor constraintEqualToAnchor:s.bottomAnchor], [b.widthAnchor constraintEqualToAnchor:s.widthAnchor], h
  ]];
  if (wide) [b.trailingAnchor constraintEqualToAnchor:s.trailingAnchor].active = YES;
  int heights[] = {0, 500, 100, 900, 0};
  for (int i = 0; i < 5; i++) {
    h.constant = heights[i];
    [s layoutIfNeeded];
    FRAME(b, 0, 0, 200, heights[i], wide ? "content that fills later" : "content open to the right that fills later");
    size(s, wide ? 200 : 0, heights[i], "the size of content that fills later");
    if (i == 3) s.contentOffset = CGPointMake(0, 600);  // the end of what goes away next
  }
}
// A scroll view that constraints place, in a view with more of them.
static void outside(void) {
  UIView *top = root(200, 300);
  UIScrollView *s = [[UIScrollView alloc] init];
  s.translatesAutoresizingMaskIntoConstraints = NO;
  s.layoutMargins = UIEdgeInsetsMake(10, 10, 10, 10);
  [top addSubview:s];
  Box *b = in(s, UIViewNoIntrinsicMetric, 900), *button = in(top, 40, 20), *line = in(top, 40, 5);
  Asked *asked = [Asked box:10 height:10];
  asked.translatesAutoresizingMaskIntoConstraints = NO;
  [top addSubview:asked];
  [NSLayoutConstraint activateConstraints:@[
    [s.leadingAnchor constraintEqualToAnchor:top.leadingAnchor], [s.topAnchor constraintEqualToAnchor:top.topAnchor constant:50],
    [s.widthAnchor constraintEqualToConstant:200], [s.heightAnchor constraintEqualToConstant:200],
    [b.leadingAnchor constraintEqualToAnchor:s.leadingAnchor], [b.topAnchor constraintEqualToAnchor:s.topAnchor],
    [b.trailingAnchor constraintEqualToAnchor:s.trailingAnchor], [b.bottomAnchor constraintEqualToAnchor:s.bottomAnchor],
    [b.widthAnchor constraintEqualToAnchor:s.layoutMarginsGuide.widthAnchor],
    [line.widthAnchor constraintEqualToAnchor:s.safeAreaLayoutGuide.widthAnchor],
    [line.topAnchor constraintEqualToAnchor:s.frameLayoutGuide.bottomAnchor],
    [button.bottomAnchor constraintEqualToAnchor:s.safeAreaLayoutGuide.bottomAnchor constant:-10],
    [button.trailingAnchor constraintEqualToAnchor:s.layoutMarginsGuide.trailingAnchor],
  ]];
  [top layoutIfNeeded];
  [top layoutIfNeeded];
  int before = asked.times;
  CHECK(before > 0, "constraints that are solved ask", "%d", before);
  for (int y = 100; y <= 300; y += 100) {
    s.contentOffset = CGPointMake(0, y);
    [top layoutIfNeeded];
    FRAME(button, 150, 220, 40, 20, "what is outside a scroll view and tied to what is seen of it");
    CHECK(line.frame.origin.y == 250, "and to its frame", "%g", line.frame.origin.y);
  }
  CHECK(asked.times == before, "a guide's width asks for nothing while it scrolls", "%d times", asked.times - before);
  [asked setNeedsLayout], [top setNeedsUpdateConstraints], [asked invalidateIntrinsicContentSize];
  [top layoutIfNeeded];
  FRAME(button, 150, 220, 40, 20, "and solved again while it is scrolled");
  CHECK(line.frame.origin.y == 250, "and the frame's", "%g", line.frame.origin.y);
}

void scrolled(void) {
  filled(NO), filled(YES);
  outside();
  UIScrollView *s = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, 200, 100)];
  s.contentSize = CGSizeMake(200, 700);
  s.layoutMargins = UIEdgeInsetsMake(10, 10, 10, 10);
  Box *margin = in(s, 40, 20), *safe = in(s, 40, 20), *keyboard = in(s, 40, 20), *top = header(s);
  corner(margin, s.layoutMarginsGuide);
  corner(safe, s.safeAreaLayoutGuide);
  corner(keyboard, s.keyboardLayoutGuide);
  [keyboard.bottomAnchor constraintEqualToAnchor:s.keyboardLayoutGuide.topAnchor].active = YES;
  for (int y = 0; y <= 150; y += 50) {
    s.contentOffset = CGPointMake(0, y);
    [s layoutIfNeeded];
    FRAME(margin, 150, y + 70, 40, 20, "the margins' guide stays in sight");
    CGRect f = s.layoutMarginsGuide.layoutFrame;
    CHECK(f.origin.y == y + 10, "and its frame says so", "%g at %d", f.origin.y, y);
    FRAME(safe, 160, y + 80, 40, 20, "the safe area's guide stays in sight");
    NEAR(CGRectGetMaxY(keyboard.frame), y + 100, 0.01, "the keyboard's guide stays in sight");
    FRAME(top, 0, 0, 200, 30, "an edge is the content's");
  }
  size(s, 200, 700, "the app's content size, where no constraint gives one");
  s.contentSize = CGSizeMake(300, 800);
  [s layoutIfNeeded];
  FRAME(top, 0, 0, 300, 30, "as wide as the content is now");
  size(s, 300, 800, "the app's new one");

  Rows *rows = [[Rows alloc] init];
  UITableView *t = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, 200, 300) style:UITableViewStylePlain];
  t.rowHeight = 50;
  [t registerClass:[UITableViewCell class] forCellReuseIdentifier:@"row"];
  t.dataSource = rows;
  t.contentInset = UIEdgeInsetsMake(30, 0, 0, 0);
  Box *b = header(t);
  [t layoutIfNeeded];
  size(t, 200, 1000, "a table sizes its content");
  FRAME(b, 0, 0, 200, 30, "a header tied to a table's edges");

  UICollectionViewFlowLayout *flow = [[UICollectionViewFlowLayout alloc] init];
  flow.itemSize = CGSizeMake(200, 50);
  flow.minimumLineSpacing = 0;
  UICollectionView *c = [[UICollectionView alloc] initWithFrame:CGRectMake(0, 0, 200, 300) collectionViewLayout:flow];
  [c registerClass:[UICollectionViewCell class] forCellWithReuseIdentifier:@"row"];
  c.dataSource = rows;
  b = header(c);
  Box *end = in(c, UIViewNoIntrinsicMetric, 25), *held = in(c, 60, 40);
  [NSLayoutConstraint activateConstraints:@[
    [end.leadingAnchor constraintEqualToAnchor:c.contentLayoutGuide.leadingAnchor],
    [end.trailingAnchor constraintEqualToAnchor:c.contentLayoutGuide.trailingAnchor],
    [end.topAnchor constraintEqualToAnchor:c.contentLayoutGuide.bottomAnchor],
  ]];
  corner(held, c.safeAreaLayoutGuide);
  c.contentOffset = CGPointMake(0, 120);
  [c layoutIfNeeded];
  size(c, 200, 1000, "a collection sizes its content");
  FRAME(b, 0, 0, 200, 30, "a header tied to a collection's edges");
  FRAME(end, 0, 1000, 200, 25, "a footer after its content");
  FRAME(held, 140, 380, 60, 40, "and what stays in sight");
  flow.itemSize = CGSizeMake(200, 40);
  [c layoutIfNeeded];
  FRAME(end, 0, 800, 200, 25, "the footer after less content");

  UITextView *text = [[UITextView alloc] initWithFrame:CGRectMake(0, 0, 200, 100)];
  text.text = @"One\nTwo\nThree\nFour\nFive\nSix\nSeven\nEight\nNine\nTen";
  double height = text.contentSize.height;
  b = header(text);
  [text layoutIfNeeded];
  CHECK(height > 100 && text.contentSize.height == height, "a text view sizes its content", "%g, before %g",
        text.contentSize.height, height);
  FRAME(b, 0, 0, 200, 30, "a header tied to a text's edges");
}
