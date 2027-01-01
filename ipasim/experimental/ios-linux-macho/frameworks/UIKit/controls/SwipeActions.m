// The buttons behind a table row.
#import "Table_Private.h"

@implementation UIContextualAction
+ (instancetype)contextualActionWithStyle:(UIContextualActionStyle)style title:(NSString *)title
                                  handler:(UIContextualActionHandler)handler {
  UIContextualAction *a = [[self alloc] init];
  a->_style = style, a->_title = [title copy], a->_handler = [handler copy];
  return a;
}
- (UIColor *)backgroundColor {
  if (_backgroundColor) return _backgroundColor;
  return _style == UIContextualActionStyleDestructive ? UIColor.systemRedColor : UIColor.systemGrayColor;
}
@end
@implementation UISwipeActionsConfiguration
+ (instancetype)configurationWithActions:(NSArray<UIContextualAction *> *)actions {
  UISwipeActionsConfiguration *c = [[self alloc] init];
  c->_actions = [actions copy];
  c->_performsFirstActionWithFullSwipe = YES;
  return c;
}
@end

@implementation ApxSwipeActions {
  UISwipeActionsConfiguration *_configuration;
  NSMutableArray<UIButton *> *_buttons;
  void (^_done)(void);
}
static double action_width(UIButton *b) {
  return MAX(74, apx_ceil([b.titleLabel sizeThatFits:CGSizeZero].width) + 30);
}
- (instancetype)initWithConfiguration:(UISwipeActionsConfiguration *)c leading:(BOOL)leading done:(void (^)(void))done {
  if ((self = [super initWithFrame:CGRectZero])) {
    _configuration = c, _leading = leading, _done = [done copy];
    _buttons = [NSMutableArray array];
    self.clipsToBounds = YES;
    for (UIContextualAction *a in c.actions) {
      UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
      if (a.image)
        [b setImage:[a.image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
      else
        [b setTitle:a.title forState:UIControlStateNormal];
      b.tintColor = UIColor.whiteColor;
      b.accessibilityLabel = a.title;
      b.titleLabel.font = [UIFont systemFontOfSize:15];
      b.backgroundColor = a.backgroundColor;
      b.tag = _buttons.count;
      [b addTarget:self action:@selector(_tapped:) forControlEvents:UIControlEventTouchUpInside];
      [self addSubview:b];
      [_buttons addObject:b];
      _wanted += action_width(b);
    }
  }
  return self;
}
- (BOOL)fullSwipe { return _configuration.performsFirstActionWithFullSwipe && _configuration.actions.count; }
- (void)layoutSubviews {
  [super layoutSubviews];
  // The first action is at the outer edge.
  CGSize s = self.bounds.size;
  double x = _leading ? 0 : s.width, k = _wanted > 0 ? s.width / _wanted : 1;
  for (UIButton *b in _buttons) {
    double w = action_width(b) * k;
    if (!_leading) x -= w;
    b.frame = CGRectMake(x, 0, w, s.height);
    if (_leading) x += w;
  }
}
- (void)_perform:(NSInteger)i {
  UIContextualAction *a = _configuration.actions[i];
  void (^done)(void) = _done;
  if (a.handler) a.handler(a, _buttons[i], ^(BOOL performed) { if (done) done(); });
  else if (done) done();
}
- (void)_tapped:(UIButton *)b { [self _perform:b.tag]; }
- (void)performFirst {
  if (_configuration.actions.count) [self _perform:0];
}
@end

@implementation UITableViewRowAction {
 @public
  void (^_handler)(UITableViewRowAction *, NSIndexPath *);
}
+ (instancetype)rowActionWithStyle:(UITableViewRowActionStyle)style title:(NSString *)title
                           handler:(void (^)(UITableViewRowAction *, NSIndexPath *))handler {
  UITableViewRowAction *a = [[self alloc] init];
  a->_style = style, a->_title = [title copy], a->_handler = [handler copy];
  return a;
}
- (UIColor *)backgroundColor {
  if (_backgroundColor) return _backgroundColor;
  return _style == UITableViewRowActionStyleNormal ? UIColor.systemGrayColor : UIColor.systemRedColor;
}
- (id)copyWithZone:(NSZone *)zone {
  UITableViewRowAction *a = [[self class] rowActionWithStyle:_style title:_title handler:_handler];
  a.backgroundColor = _backgroundColor;
  return a;
}
@end

UISwipeActionsConfiguration *apx_row_actions(NSArray<UITableViewRowAction *> *actions, NSIndexPath *path) {
  NSMutableArray *all = [NSMutableArray array];
  for (UITableViewRowAction *a in actions) {
    UIContextualAction *c = [UIContextualAction
        contextualActionWithStyle:a.style == UITableViewRowActionStyleNormal ? UIContextualActionStyleNormal
                                                                             : UIContextualActionStyleDestructive
                            title:a.title
                          handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
                            if (a->_handler) a->_handler(a, path);
                            done(YES);
                          }];
    c.backgroundColor = a.backgroundColor;
    [all addObject:c];
  }
  UISwipeActionsConfiguration *c = [UISwipeActionsConfiguration configurationWithActions:all];
  c.performsFirstActionWithFullSwipe = NO;
  return c;
}
