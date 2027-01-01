// Collection views, their layouts and their cells: what they know about each other.
#import "Snapshot_Private.h"
#import "Table_Private.h"

// A section that scrolls by itself, across the direction of the layout. Kept by the layout, so that a section that
// comes back is where it was; the collection view makes the scroll view for it.
@interface ApxScrollArea : NSObject {
 @public
  CGRect _frame;      // in the collection view
  CGSize _content;
  CGPoint _offset;
  int _paging;        // UICollectionLayoutSectionOrthogonalScrollingBehavior
  NSArray<NSNumber *> *_stops;  // offsets where groups begin, for the behaviours that stop there
  double _rate;
  BOOL _down, _bounces, _always;  // _always: also when everything fits
}
@end

// What identifies an element of the view in its dictionaries: a cell's index path, or this.
@interface ApxElementKey : NSObject <NSCopying> {
 @public
  NSString *_kind;
  NSIndexPath *_path;
  UICollectionElementCategory _category;
}
+ (instancetype)kind:(NSString *)kind path:(NSIndexPath *)path category:(UICollectionElementCategory)category;
@end

@interface UICollectionViewLayoutAttributes () {
 @package
  CGPoint _center;
  CGSize _size;
  CATransform3D _transform3D;
  double _alpha;
  NSInteger _zIndex;
  NSIndexPath *_indexPath;
  UICollectionElementCategory _category;
  NSString *_kind;
  BOOL _hidden, _turned;            // _turned: the transform is not the identity
  BOOL _fitsWidth, _fitsHeight;     // the size is an estimate: the view is asked for its own
  BOOL _ofItem;                     // a supplementary view that belongs to an item, not to a section
  NSInteger _area;                  // the section whose scroll area it is in, or -1
  struct ApxListPlace {             // how a list cell looks where it is
    BOOL inList, header, footer, first, last, line, topLine;  // first and last apart from a header
    UICollectionLayoutListAppearance appearance;
    double lineLeading, lineTrailing, topLeading, topTrailing;  // CGFLOAT_MAX: where the text begins
  } _list;
  UIColor *_lineColor;
  UIColor *_fill;                   // of a decoration UIKit draws itself
}
- (id)_apxKey;
@end

@interface UICollectionViewLayoutInvalidationContext () {
 @package
  BOOL _everything, _counts, _light;  // _light: only what depends on the offset, or sizes the layout knows already
  NSMutableArray<NSIndexPath *> *_items;
  NSMutableDictionary<NSString *, NSMutableArray<NSIndexPath *> *> *_supplementary, *_decorations;
  NSArray<NSIndexPath *> *_movingFrom, *_movingTo;
  CGPoint _movingAt;
}
@end

@interface UICollectionViewUpdateItem () {
 @package
  NSIndexPath *_before, *_after;
  UICollectionUpdateAction _action;
}
@end

@interface UICollectionViewLayout () {
 @package
  __unsafe_unretained UICollectionView *_collection;
  NSMutableDictionary<NSString *, id> *_registered;  // decoration views: class or nib
  NSMutableDictionary<id, NSValue *> *_measured;     // element key: size its view asked for
  CGPoint _shift;  // set while preparing: how far to scroll so that what is in sight stays where it is
}
- (BOOL)_apxAsksViews:(UICollectionViewLayoutAttributes *)attributes;  // for the size they prefer
- (void)_apxDataChanged:(ApxListUpdates *)updates;  // index paths mean something else now; nil: nothing is known
- (void)_apxRemember:(UICollectionViewLayoutAttributes *)preferred;
- (ApxScrollArea *)_apxArea:(NSInteger)section;
- (void)_apxAreaScrolled:(NSInteger)section;
- (void)_apxComplete;       // prepareLayout of the class and all its subclasses is done
- (void)_apxInsetsChanged;  // the content inset or the safe area
- (void)_apxAttached;       // it has a collection view now
- (UICollectionLayoutListConfiguration *)_apxListOf:(NSInteger)section;
@end

@interface UICollectionView (ApxChosen)
- (void)_apxTapped:(NSIndexPath *)path;  // as by the user
@end
@interface UICollectionReusableView () {
 @package
  __weak UICollectionView *_collection;
  UICollectionViewLayoutAttributes *_attributes;
  NSString *_reuseIdentifier, *_queue;  // _queue: the name of the pool it goes back to
  BOOL _dequeued, _shown;
  unsigned _stamp, _moving;  // _moving: the update that animates it, so that it stays though it may be out of sight
  CGSize _askedAt, _fitted;             // the size at which it was asked for its own, and the answer
}
- (void)_apxApply:(UICollectionViewLayoutAttributes *)attributes;
- (void)_apxConfigure;
@end
@interface UICollectionViewCell ()
- (void)_apxSetExpanded:(BOOL)expanded;  // its item in an outline
- (void)_apxDressFor:(UICellConfigurationState *)state;  // what a kind of cell adds to a new state
- (UIView *)_apxConfigured;               // the content view, when a configuration made it
- (void)_apxChanged;                     // something about it that may want another size
- (void)_apxPlaceFill:(double)shift;     // the backgrounds, moved aside
- (CGSize)_apxSizeFor:(CGSize)size width:(BOOL)fitsWidth height:(BOOL)fitsHeight;
@end
@interface UICollectionViewListCell ()
@property(nonatomic, readonly) double _apxShift;
@property(nonatomic, readonly) ApxSwipeActions *_apxButtons;
- (void)_apxSetShift:(double)shift actions:(ApxSwipeActions *)actions;
- (BOOL)_apxTappedAsHeader;  // a tap opens or closes it instead of selecting it
@end
@interface UICellAccessory ()
@property(nonatomic, readonly) BOOL _apxLeads;
@property(nonatomic, readonly) void (^_apxAction)(void);
@property(nonatomic, readonly) NSString *_apxLabel;  // of one that can be tapped
- (double)_apxWidth:(double)own;
- (UIView *)_apxView:(UIView *)old state:(UICellConfigurationState *)state cell:(UICollectionViewListCell *)cell;
@end
@interface UICollectionViewDiffableDataSource (ApxOutline)
- (BOOL)_apxToggle:(NSIndexPath *)path;  // expands or collapses an item; NO when it is in no outline
@end

@interface UICollectionViewCellRegistration ()
@property(nonatomic, readonly) NSString *_apxIdentifier;
@end
@interface UICollectionViewSupplementaryRegistration ()
@property(nonatomic, readonly) NSString *_apxIdentifier;
@property(nonatomic, readonly) UINib *_apxNib;
@end

@interface UICollectionView (ApxInternal)
- (void)_apxInvalidated:(UICollectionViewLayoutInvalidationContext *)context;
- (void)_apxRefit:(UICollectionReusableView *)view;  // its content changed: ask it for its size again
- (UICollectionViewLayoutAttributes *)_apxInitial:(UICollectionElementCategory)category kind:(NSString *)kind
                                               at:(NSIndexPath *)path;
- (UICollectionViewLayoutAttributes *)_apxFinal:(UICollectionElementCategory)category kind:(NSString *)kind
                                             at:(NSIndexPath *)path;
- (void)_apxAreaScrolled:(NSInteger)section to:(CGPoint)offset;
- (BOOL)_apxHasItem:(NSIndexPath *)path;
- (BOOL)_apxEdits:(NSIndexPath *)path;  // the view is being edited, and the delegate lets this item be
- (void)_apxStandardMovement:(BOOL)on;  // items move after a long press: of UICollectionViewController
- (void)_apxSwipesNeeded:(BOOL)on;       // a list has swipe actions
- (void)_apxRevealSwipe:(UICollectionViewListCell *)cell;
- (void)_apxSuggestBackground:(UIColor *)color;  // counts when the app sets none
@end

// The scroll view of an ApxScrollArea.
@interface ApxAreaView : UIScrollView
- (instancetype)initWithCollection:(UICollectionView *)collection section:(NSInteger)section;
@property(nonatomic) NSInteger section;
- (void)place:(ApxScrollArea *)area;
@end

// Sizes a view asks for: along an axis that is not flexible the given length stays.
CGSize apx_fitting_size(UIView *content, UIView *configured, CGSize size, BOOL fitsWidth, BOOL fitsHeight);
