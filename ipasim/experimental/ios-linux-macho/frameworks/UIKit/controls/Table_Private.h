// Table views and what their cells and headers know about them.
#import "Controls_Private.h"
#import "ListUpdates_Private.h"

// YES when Auto Layout decides the size of a view's content.
BOOL apx_has_constraints(UIView *view);
// The height of a cell's content view for a width, from its constraints or its configuration; 0 when neither says.
double apx_content_height(UIView *content, UIView *configured, double width);

@interface ApxSwipeActions : UIView
@property(nonatomic, readonly) double wanted;  // width of the buttons
@property(nonatomic, readonly) BOOL leading, fullSwipe;
// done runs when the action's handler calls its completion: the row closes.
- (instancetype)initWithConfiguration:(UISwipeActionsConfiguration *)c leading:(BOOL)leading done:(void (^)(void))done;
- (void)performFirst;
@end

UISwipeActionsConfiguration *apx_row_actions(NSArray<UITableViewRowAction *> *actions, NSIndexPath *path);

// Two fingers that select many (SelectMany.m).
@protocol ApxManyList <NSObject>
- (NSIndexPath *)_apxManyAt:(CGPoint)p;
- (NSInteger)numberOfSections;
- (NSInteger)_apxManyIn:(NSInteger)section;
- (NSArray<NSIndexPath *> *)_apxManySelected;
- (BOOL)_apxManyMayBegin:(NSIndexPath *)path;  // asks the delegate
- (void)setEditing:(BOOL)editing;
- (void)_apxManyBegan:(NSIndexPath *)path;
- (void)_apxMany:(NSIndexPath *)path selected:(BOOL)selected;  // by the user: the delegate is asked and told
- (void)_apxManyEnded;
@end
@interface ApxManyPan : UIPanGestureRecognizer
- (instancetype)initWithList:(UIScrollView<ApxManyList> *)list;
- (BOOL)_apxMayBegin;
@end

// The letters at the right edge, of a table or a collection view.
extern const double ApxIndexWidth;
@interface ApxTableIndex : UIView {
 @package
  void (^_chosen)(NSInteger title);
  NSArray<NSString *> *_titles;
  UIColor *_color, *_restColor, *_trackingColor;
  NSInteger _at;
}
@end

@interface ApxTableSection : NSObject {
 @package
  NSInteger rows;
  double *heights, *tops;  // tops: rows + 1 of them, from the first row's top
  BOOL *known;             // measured or given; otherwise heights holds an estimate
  double top, pad;         // where the section starts, and the room above its header
  double header, footer;
  BOOL headerKnown, footerKnown, placed;
  UIView *headerView, *footerView;  // while they are on the screen
}
- (instancetype)initWithRows:(NSInteger)rows;
@end

@interface UIScrollView (ApxTable)  // core/UIScrollView.m
- (void)_apxAnimationOver;         // an animated change of the offset has arrived
@end

@interface UITableView () {
 @package
  UITableViewStyle _style;
  NSMutableArray<ApxTableSection *> *_sections;
  BOOL _loaded, _placed, _rowsDirty, _laying, _dressAll;
  double _laidWidth, _total;
  NSMutableDictionary<NSIndexPath *, UITableViewCell *> *_cells;  // on the screen
  NSMutableDictionary<NSIndexPath *, UITableViewCell *> *_ready;  // made early, to be measured
  NSMutableDictionary<NSString *, NSMutableArray *> *_pool, *_headerPool;
  NSMutableDictionary<NSString *, id> *_registered, *_registeredHeaders;  // a class or a UINib
  NSMutableArray<UITableViewHeaderFooterView *> *_titlePool;
  NSMutableArray<NSIndexPath *> *_selection;
  NSIndexPath *_pressed, *_scrollingTo;
  UITableViewScrollPosition _scrollingAt;
  int _updateDepth;
  ApxListUpdates *_updates;
  NSIndexPath *_reconfiguring;  // the row whose cell dequeueReusableCell... hands back
  // Editing (TableEditing.m)
  NSIndexPath *_swiped, *_moving, *_proposed, *_movingTo;
  UIPanGestureRecognizer *_swipe;
  double _swipeFrom, _dragY;
  UIGestureRecognizer *_dragger;
  CADisplayLink *_dragLink;
  ApxTableIndex *_index;
  BOOL _indexLoaded;
  ApxManyPan *_many;
  id _holding;               // the placeholders of drops (drag/Placeholders.m)
  NSIndexPath *_prefetched;  // the last row the data source was asked to prepare
}
- (void)_apxLoadIfNeeded;
- (void)_apxPlace;
- (void)_apxLayoutNow;                       // the rows on the screen are up to date
- (UITableViewCell *)_apxShown:(NSIndexPath *)path;
- (BOOL)_apxHas:(NSIndexPath *)path;
- (CGRect)_apxRect:(NSIndexPath *)path;
- (void)_apxDress:(UITableViewCell *)cell at:(NSIndexPath *)path;
- (void)_apxUserSelects:(NSIndexPath *)path;  // or, of many, takes it out
- (void)_apxRestyle;                         // dresses what is on the screen again
@end
@interface UITableView (ApxEditing) <ApxManyList>  // TableEditing.m
- (void)_apxSetUpEditing;
- (void)_apxCloseSwipe;
- (void)_apxDressEditing:(UITableViewCell *)cell at:(NSIndexPath *)path;
- (double)_apxAside:(NSIndexPath *)path;     // how far a row makes room for the one being dragged
- (void)_apxStopDrag;
- (void)_apxLayoutIndex;
- (void)_apxReloadIndex;
- (double)_apxIndexRoom;
- (void)_apxIndexed:(NSInteger)title;
@end
@interface UITableView (ApxMenus)  // TableMenus.m
- (void)_apxSetUpMenus;
@end

@interface UITableView (ApxCells)
- (void)_apxSignTapped:(UITableViewCell *)cell;       // the minus or plus in front of a row being edited
- (void)_apxAccessoryTapped:(UITableViewCell *)cell;
- (void)_apxReorder:(UIGestureRecognizer *)g cell:(UITableViewCell *)cell;
- (void)_apxRefit:(UITableViewCell *)cell;
@end

@interface UITableViewCell () {
 @package
  __weak UITableView *_table;
  NSIndexPath *_path;
  BOOL _grouped, _first, _last, _lines, _canMove, _wantsSelect, _ownInset, _ownBackground;
  double _margin, _shift;     // side margin; how far a swipe moved the content
  NSDirectionalEdgeInsets _givenMargins;  // what the content view has from here, unless the app sets others
  UIEdgeInsets _safe, _tableInset;
  UIColor *_lineColor;
  ApxSwipeActions *_actions;
  UITableViewCellEditingStyle _editStyle;
  int _corners;               // of an inset section: 1 top, 2 bottom
}
- (void)_apxSetReuseIdentifier:(NSString *)identifier;
- (void)_apxTableChanged;     // after any of these changed
- (void)_apxConfigure;        // runs a pending configuration update
- (double)_apxLine;           // height of the separator, 0 without one
@end

@interface UITableViewHeaderFooterView () {
 @package
  BOOL _grouped, _footer, _titled;
  double _margin;
  UIEdgeInsets _safe;  // what its content leaves free at the sides
}
- (void)_apxSetTitle:(NSString *)title;
- (double)_apxHeightFor:(double)width;  // 0: its content does not say
@end
