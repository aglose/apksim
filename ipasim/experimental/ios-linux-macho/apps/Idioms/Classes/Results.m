#import "Idioms.h"
#import <objc/message.h>

@implementation ResultsViewController {
  NSMutableArray *_lines;
}
- (void)show:(NSString *)name as:(id)value {
  if (!_lines) _lines = [NSMutableArray array];
  [_lines addObject:[NSString stringWithFormat:@"%@: %@", name, value]];
  NSLog(@"%@", _lines.lastObject);
  [self.tableView reloadData];
}
- (void)show:(NSString *)name of:(id (^)(void))block {
  id value;
  @try {
    value = block();
  } @catch (NSException *e) {
    value = [@"raised " stringByAppendingString:e.name];
  }
  [self show:name as:value];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _lines.count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  static NSString *identifier = @"line";
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
  if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
  cell.textLabel.text = _lines[indexPath.row];
  cell.textLabel.font = [UIFont systemFontOfSize:13];
  return cell;
}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath { return 26; }
@end

// ---- Private names of UIKit's classes ----

static BOOL hasIvar(Class c, NSString *name) {
  unsigned int count = 0;
  Ivar *ivars = class_copyIvarList(c, &count);
  BOOL found = NO;
  for (unsigned int i = 0; i < count; i++)
    if ([[NSString stringWithUTF8String:ivar_getName(ivars[i])] isEqualToString:name]) found = YES;
  free(ivars);
  return found;
}
static BOOL hasProperty(Class c, NSString *name) {
  unsigned int count = 0;
  objc_property_t *properties = class_copyPropertyList(c, &count);
  BOOL found = NO;
  for (unsigned int i = 0; i < count; i++)
    if (!strcmp(property_getName(properties[i]), name.UTF8String)) found = YES;
  free(properties);
  return found;
}
@implementation KeysViewController
- (void)viewDidLoad {
  [super viewDidLoad];
  [self show:@"UITextView has _placeholderLabel" as:@(hasIvar(UITextView.class, @"_placeholderLabel"))];
  [self show:@"UIAlertAction has _titleTextColor" as:@(hasIvar(UIAlertAction.class, @"_titleTextColor"))];
  [self show:@"UIAlertController has _attributedTitle" as:@(hasIvar(UIAlertController.class, @"_attributedTitle"))];
  [self show:@"UIPageControl has _pageImage" as:@(hasIvar(UIPageControl.class, @"_pageImage"))];
  [self show:@"UITextField has _placeholderLabel"
          as:@(class_getInstanceVariable(UITextField.class, "_placeholderLabel") != NULL)];
  [self show:@"UIDatePicker has textColor" as:@(hasProperty(UIDatePicker.class, @"textColor"))];
  [self show:@"UITextView has font" as:@(hasProperty(UITextView.class, @"font"))];

  UITextField *field = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 200, 40)];
  field.placeholder = @"Name";
  field.text = @"x";
  field.clearButtonMode = UITextFieldViewModeAlways;
  [field layoutIfNeeded];
  [self show:@"field _placeholderLabel.textColor" of:^id {
    [field setValue:[UIColor redColor] forKeyPath:@"_placeholderLabel.textColor"];
    return @"set";
  }];
  [self show:@"field placeholderLabel" of:^id { return [field valueForKey:@"placeholderLabel"]; }];
  [self show:@"field _clearButton"
          of:^id { return @([[field valueForKey:@"_clearButton"] isKindOfClass:UIButton.class]); }];

  UISearchBar *bar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, 320, 56)];
  bar.showsCancelButton = YES;
  [bar layoutIfNeeded];
  [self show:@"search searchField" of:^id { return @([bar valueForKey:@"searchField"] == bar.searchTextField); }];
  [self show:@"search _searchField" of:^id { return [bar valueForKey:@"_searchField"]; }];
  [self show:@"search cancelButton" of:^id { return [[bar valueForKey:@"cancelButton"] currentTitle]; }];
  [self show:@"search _cancelButton" of:^id { return [bar valueForKey:@"_cancelButton"]; }];
  [self show:@"search cancelButtonText" of:^id {
    [bar setValue:@"Enough" forKey:@"cancelButtonText"];
    [bar layoutIfNeeded];
    return [[bar valueForKey:@"cancelButton"] currentTitle];
  }];
  [self show:@"search _cancelButtonText" of:^id {
    [bar setValue:@"Enough" forKey:@"_cancelButtonText"];
    return @"set";
  }];

  UINavigationController *nav = self.navigationController;
  [self show:@"pop targets" of:^id {
    NSArray *targets = [nav.interactivePopGestureRecognizer valueForKey:@"_targets"];
    id target = [targets.firstObject valueForKey:@"target"];
    return @(targets.count == 1 && [target respondsToSelector:NSSelectorFromString(@"handleNavigationTransition:")]);
  }];
  [self show:@"nav _isTransitioning" of:^id { return [nav valueForKey:@"_isTransitioning"]; }];
  [self show:@"tab item view" of:^id { return [[nav.tabBarItem valueForKey:@"view"] class]; }];
  UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithTitle:@"Go"
                                                           style:UIBarButtonItemStylePlain
                                                          target:self
                                                          action:@selector(go)];
  self.navigationItem.rightBarButtonItem = item;
  [nav.navigationBar layoutIfNeeded];
  [self show:@"bar item view" of:^id { return @([[item valueForKey:@"view"] isDescendantOfView:nav.navigationBar]); }];
  [self show:@"app statusBar" of:^id { return [[UIApplication sharedApplication] valueForKey:@"statusBar"]; }];
  [self show:@"bar behind" of:^id { return [nav.navigationBar.subviews.firstObject class]; }];
  [self show:@"nav bar" of:^id { return [nav.navigationBar class]; }];
  [self show:@"tab bar" of:^id { return [self.tabBarController.tabBar class]; }];
  // Private, harmless, and asked for first.
  [self show:@"guarded message" of:^id {
    SEL selector = NSSelectorFromString([@"_apps" stringByAppendingString:@"OwnSecret"]);
    if (![self.view respondsToSelector:selector]) return @"not known";
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    return [self.view performSelector:selector];
#pragma clang diagnostic pop
  }];
}
- (void)go { self.navigationItem.prompt = nil; }
@end

// ---- Does the guard hold? ----

@interface IdiomThing : NSObject
@end
@implementation IdiomThing
@end

@implementation GuardsViewController
- (void)viewDidLoad {
  [super viewDidLoad];
  NSString *nothing = nil, *empty = @"";
  NSUInteger five = 5;
  NSArray *none = @[], *one = @[ @"a" ], *two = @[ @"a", @"b" ];
  NSMutableArray *changing = [two mutableCopy];
  NSMutableDictionary *map = [@{@"k" : @"v"} mutableCopy];
  NSString *made = [NSString stringWithFormat:@"%@ and a longer text %d", @"made", 7],
           *shortOne = [NSString stringWithFormat:@"%d", 7];
  NSMutableString *growing = [NSMutableString stringWithString:@"abc"];
  [self show:@"arrays"
          as:[NSString stringWithFormat:@"%@ %@ %@ %@", [none class], [one class], [two class], [changing class]]];
  [self show:@"dictionaries" as:[NSString stringWithFormat:@"%@ %@", [@{@"a" : @1, @"b" : @2} class], [map class]]];
  [self show:@"strings"
          as:[NSString
                 stringWithFormat:@"%@ %@ %@ %@", [@"literal" class], [made class], [shortOne class], [growing class]]];
  [self show:@"numbers" as:[NSString stringWithFormat:@"%@ %@", [@1.5 class], [@YES class]]];
  int before = guardsTaken();
  [self show:@"empty array" of:^id { return [none objectAtIndex:five]; }];
  [self show:@"array of one" of:^id { return [one objectAtIndex:five]; }];
  [self show:@"array" of:^id { return [two objectAtIndex:five]; }];
  [self show:@"array[]" of:^id { return two[five]; }];
  [self show:@"mutable array[]" of:^id { return changing[five]; }];
  [self show:@"insert nil"
          of:^id {
            [changing addObject:nothing];
            [changing insertObject:nothing atIndex:0];
            return @(changing.count);
          }];
  [self show:@"literal with nil" of:^id { return @([@[ @"a", nothing, @"b" ] count]); }];
  [self show:@"map with nil" of:^id { return @([@{ @"a" : @"b", @"c" : nothing } count]); }];
  [self show:@"set nil" of:^id { [map setObject:nothing forKey:@"x"]; map[@"y"] = nil; return @(map.count); }];
  [self show:@"substring" of:^id { return [made substringFromIndex:99]; }];
  [self show:@"substring of a literal" of:^id { return [@"abc" substringToIndex:9]; }];
  [self show:@"substring of a short one" of:^id { return [shortOne substringToIndex:9]; }];
  [self show:@"mutable string" of:^id {
    [growing appendString:nothing];
    [growing insertString:@"d" atIndex:9];
    [growing deleteCharactersInRange:NSMakeRange(2, 9)];
    [growing replaceCharactersInRange:NSMakeRange(0, 9) withString:empty];
    return growing;
  }];
  [self show:@"number" of:^id { return @([@1 isEqualToNumber:(id)nothing] || [@YES isEqualToNumber:(id)nothing]); }];
  [self show:@"null" of:^id { return @([(NSString *)[NSNull null] length]); }];
  [self show:@"unknown message" of:^id { return [(NSString *)[IdiomThing new] uppercaseString]; }];
  [self show:@"guards taken" as:@(guardsTaken() - before)];
}
@end

// ---- Methods of UIKit exchanged in categories ----

static int loaded, appeared, sent, sentByApp, laidOut, pushed, freed, inherited;
@implementation UIViewController (Idioms)
+ (void)load {
  swizzle(self, @selector(viewDidLoad), @selector(idiom_viewDidLoad));
  swizzle(self, @selector(viewWillAppear:), @selector(idiom_viewWillAppear:));
  swizzle(self, NSSelectorFromString(@"dealloc"), @selector(idiom_dealloc));
}
- (void)idiom_viewDidLoad { loaded++; [self idiom_viewDidLoad]; }
- (void)idiom_viewWillAppear:(BOOL)animated { appeared++; [self idiom_viewWillAppear:animated]; }
- (void)idiom_dealloc { freed++; [self idiom_dealloc]; }
@end
@implementation UINavigationController (Idioms)
+ (void)load { swizzle(self, @selector(pushViewController:animated:), @selector(idiom_pushViewController:animated:)); }
- (void)idiom_pushViewController:(UIViewController *)c animated:(BOOL)animated {
  pushed++;
  [self idiom_pushViewController:c animated:animated];
}
@end
@implementation UIControl (Idioms)
+ (void)load { swizzle(self, @selector(sendAction:to:forEvent:), @selector(idiom_sendAction:to:forEvent:)); }
- (void)idiom_sendAction:(SEL)action to:(id)target forEvent:(UIEvent *)event {
  sent++;
  [self idiom_sendAction:action to:target forEvent:event];
}
@end
@implementation UIApplication (Idioms)
+ (void)load { swizzle(self, @selector(sendAction:to:from:forEvent:), @selector(idiom_sendAction:to:from:forEvent:)); }
- (BOOL)idiom_sendAction:(SEL)action to:(id)target from:(id)sender forEvent:(UIEvent *)event {
  sentByApp++;
  return [self idiom_sendAction:action to:target from:sender forEvent:event];
}
@end
// Methods that the class only inherits: added to it, and the others keep theirs.
@implementation UIButton (Idioms)
+ (void)load { swizzle(self, @selector(pointInside:withEvent:), @selector(idiom_pointInside:withEvent:)); }
- (BOOL)idiom_pointInside:(CGPoint)point withEvent:(UIEvent *)event {
  UIEdgeInsets more = [objc_getAssociatedObject(self, @selector(idiom_more)) UIEdgeInsetsValue];
  if (UIEdgeInsetsEqualToEdgeInsets(more, UIEdgeInsetsZero)) return [self idiom_pointInside:point withEvent:event];
  return CGRectContainsPoint(UIEdgeInsetsInsetRect(self.bounds, more), point);
}
- (void)idiom_more {}
@end
@implementation UILabel (Idioms)
+ (void)load { swizzle(self, @selector(didMoveToWindow), @selector(idiom_didMoveToWindow)); }
- (void)idiom_didMoveToWindow { inherited++; [self idiom_didMoveToWindow]; }
@end
@implementation UITableView (Idioms)
+ (void)load { swizzle(self, @selector(layoutSubviews), @selector(idiom_layoutSubviews)); }
- (void)idiom_layoutSubviews { laidOut++; [self idiom_layoutSubviews]; }
@end

@implementation SwizzlesViewController {
  UIButton *_small;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  _small = [UIButton buttonWithType:UIButtonTypeCustom];
  _small.frame = CGRectMake(SCREEN_WIDTH - 60, 300, 20, 20);
  _small.backgroundColor = kThemeColor;
  objc_setAssociatedObject(_small, @selector(idiom_more),
                           [NSValue valueWithUIEdgeInsets:UIEdgeInsetsMake(-30, -30, -30, -30)],
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  [_small addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:_small];
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  @autoreleasepool {
    [UIViewController new];
  }
  [self show:@"viewDidLoad" as:@(loaded > 0)];
  [self show:@"viewWillAppear" as:@(appeared > 0)];
  [self show:@"pushViewController" as:@(pushed > 0)];
  [self show:@"layoutSubviews" as:@(laidOut > 0)];
  [self show:@"inherited" as:@(inherited > 0 && [UIView instanceMethodForSelector:@selector(didMoveToWindow)] !=
                                                    [UILabel instanceMethodForSelector:@selector(didMoveToWindow)])];
  [self show:@"dealloc" as:@(freed > 0)];
}
- (void)tapped { [self show:@"tapped beside it, sent by control and app" as:@(sent > 0 && sentByApp == sent)]; }
@end
