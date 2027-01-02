// Categories that exchange class methods and settings for the whole app, another language while the app runs, and a
// button with its picture above the title.
#import <objc/runtime.h>
#import "Idioms.h"

static int gFonts;
@implementation UIFont (Own)
+ (void)load {
  Method a = class_getClassMethod(self, @selector(systemFontOfSize:)),
         b = class_getClassMethod(self, @selector(own_systemFontOfSize:));
  method_exchangeImplementations(a, b);
}
+ (UIFont *)own_systemFontOfSize:(CGFloat)size {
  gFonts++;
  return [UIFont fontWithName:@"NoSuchFont-Regular" size:size] ?: [self own_systemFontOfSize:size];
}
@end

// As written for iOS 13, which presents as a card that can be pulled down.
@implementation UIViewController (FullScreen)
+ (void)load {
  method_exchangeImplementations(class_getInstanceMethod(self, @selector(presentViewController:animated:completion:)),
                                 class_getInstanceMethod(self, @selector(full_presentViewController:
                                                                                           animated:completion:)));
}
- (void)full_presentViewController:(UIViewController *)vc
                          animated:(BOOL)animated
                        completion:(void (^)(void))completion {
  if (vc.modalPresentationStyle == UIModalPresentationPageSheet ||
      vc.modalPresentationStyle == UIModalPresentationAutomatic)
    vc.modalPresentationStyle = UIModalPresentationFullScreen;
  [self full_presentViewController:vc animated:animated completion:completion];
}
@end

// Another language without a new start.
static const char kLanguage = 0;
@interface LanguageBundle : NSBundle
@end
@implementation LanguageBundle
- (NSString *)localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)table {
  NSBundle *bundle = objc_getAssociatedObject(self, &kLanguage);
  return bundle ? [bundle localizedStringForKey:key value:value table:table]
                : [super localizedStringForKey:key value:value table:table];
}
@end
@implementation NSBundle (Language)
+ (void)setLanguage:(NSString *)language {
  static dispatch_once_t once;
  dispatch_once(&once, ^{ object_setClass([NSBundle mainBundle], [LanguageBundle class]); });
  NSString *path = language ? [[NSBundle mainBundle] pathForResource:language ofType:@"lproj"] : nil;
  objc_setAssociatedObject([NSBundle mainBundle], &kLanguage, path ? [NSBundle bundleWithPath:path] : nil,
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
@end

@interface UIButton (Above)
- (void)imageAboveTitle:(CGFloat)space;
@end
@implementation UIButton (Above)
- (void)imageAboveTitle:(CGFloat)space {
  CGFloat imageWidth = self.imageView.frame.size.width, imageHeight = self.imageView.frame.size.height;
  // The label has no size yet, iOS 8 and later.
  CGFloat labelWidth = self.titleLabel.intrinsicContentSize.width,
          labelHeight = self.titleLabel.intrinsicContentSize.height;
  self.imageEdgeInsets = UIEdgeInsetsMake(-labelHeight - space / 2, 0, 0, -labelWidth);
  self.titleEdgeInsets = UIEdgeInsetsMake(0, -imageWidth, -imageHeight - space / 2, 0);
}
@end

@interface InsetCell : UITableViewCell
@end
@implementation InsetCell
- (void)setFrame:(CGRect)frame {
  frame.origin.x += 10;
  frame.size.width -= 20;
  frame.size.height -= 6;
  [super setFrame:frame];
}
@end

@interface MoreViewController () <UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate>
@end
@implementation MoreViewController {
  UILabel *_label;
  UITableView *_table;
  int _rows;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor whiteColor];
  _label = [[UILabel alloc] initWithFrame:CGRectMake(20, 10, 350, 30)];
  _label.text = NSLocalizedString(@"hello", nil);
  [self.view addSubview:_label];
  NSArray *titles = @[ @"French", @"Present", @"Add" ];
  SEL actions[] = {@selector(french), @selector(present), @selector(add)};
  for (int i = 0; i < 3; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(20 + 110 * i, 50, 100, 80);
    b.backgroundColor = RGB(240, 240, 240);
    b.titleLabel.font = [UIFont systemFontOfSize:14];
    [b setTitle:titles[i] forState:UIControlStateNormal];
    [b setTitleColor:[UIColor blackColor] forState:UIControlStateNormal];
    [b setImage:disc(kThemeColor, 30) forState:UIControlStateNormal];
    [b addTarget:self action:actions[i] forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:b];
    [b imageAboveTitle:6];
  }
  _rows = 2;
  _table = [[UITableView alloc] initWithFrame:CGRectMake(0, 140, SCREEN_WIDTH, SCREEN_HEIGHT - 300)];
  _table.backgroundColor = RGB(230, 230, 230);
  _table.separatorStyle = UITableViewCellSeparatorStyleNone;
  _table.dataSource = self;
  _table.delegate = self;
  _table.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
  [self.view addSubview:_table];
  NSLog(@"fonts asked for: %d", gFonts > 0);
  UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(outside)];
  tap.delegate = self;
  [self.view addGestureRecognizer:tap];
}
// A tap anywhere ends the typing, but the rows still get theirs.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
  return ![NSStringFromClass([touch.view class]) isEqualToString:@"UITableViewCellContentView"];
}
- (void)outside { _label.text = @"tapped outside"; }
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
  [table deselectRowAtIndexPath:path animated:YES];
  _label.text = [NSString stringWithFormat:@"chose %d", (int)path.row];
}
- (void)french {
  [NSBundle setLanguage:@"fr"];
  _label.text = NSLocalizedString(@"hello", nil);
}
- (void)present {
  UIViewController *next = [UIViewController new];
  next.view.backgroundColor = [UIColor whiteColor];
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  b.frame = CGRectMake(20, 60, 100, 40);
  [b setTitle:@"Go back" forState:UIControlStateNormal];
  [b addTarget:next action:@selector(dismissModalViewControllerAnimated:) forControlEvents:UIControlEventTouchUpInside];
  [next.view addSubview:b];
  [self presentViewController:next
                     animated:YES
                   completion:^{
                     NSLog(@"presented with %d over %d", (int)next.modalPresentationStyle,
                           (int)(next.view.window.bounds.size.height - next.view.frame.size.height));
                   }];
}
- (void)add {
  _rows++;
  [_table insertRowsAtIndexPaths:@[ [NSIndexPath indexPathForRow:_rows - 1 inSection:0] ]
                withRowAnimation:UITableViewRowAnimationBottom];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return _rows; }
- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)path { return 60; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
  InsetCell *cell = [table dequeueReusableCellWithIdentifier:@"card"];
  if (!cell) {
    cell = [[InsetCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"card"];
    cell.layer.cornerRadius = 8;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = CGRectMake(200, 7, 100, 40);
    [b addTarget:self action:@selector(row:) forControlEvents:UIControlEventTouchUpInside];
    [cell.contentView addSubview:b];
  }
  [cell.contentView.subviews.firstObject class];
  for (UIButton *b in cell.contentView.subviews)
    if ([b isKindOfClass:[UIButton class]])
      [b setTitle:[NSString stringWithFormat:@"Which %d", (int)path.row] forState:UIControlStateNormal];
  cell.textLabel.text = [NSString stringWithFormat:@"Card %d", (int)path.row];
  return cell;
}
- (void)row:(UIButton *)b {
  UITableViewCell *cell = (UITableViewCell *)b.superview.superview;
  NSIndexPath *path = [_table indexPathForCell:cell], *same = [_table indexPathForRowAtPoint:[b convertPoint:CGPointZero
                                                                                                      toView:_table]];
  _label.text =
      [NSString stringWithFormat:@"row %d, %d, %@", (int)path.row, (int)same.row, NSStringFromCGRect(cell.frame)];
}
@end
