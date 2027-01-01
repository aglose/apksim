#import "Collection_Private.h"
#import "UIKitCore_Private.h"

// An item that follows a finger. The view shows the order as if it had been dropped already; the data source learns of
// it at the end, so until then its own index paths are others (_apxModelPath).
@interface ApxDrag : NSObject {
 @public
  UICollectionReusableView *_view;
  NSIndexPath *_from, *_now;
  CGPoint _at, _grip;
}
@end

// The background of a section, when the layout and not the app draws it.
@interface ApxFillView : UICollectionReusableView
@end

@interface UICollectionView () <UIContextMenuInteractionDelegate, ApxManyList> {
 @package
  UICollectionViewLayout *_layout;
  NSMutableDictionary<NSString *, id> *_makers;  // by pool: a class or a nib
  NSMutableDictionary<NSString *, NSMutableArray<UICollectionReusableView *> *> *_pool;
  NSMutableDictionary<id, UICollectionReusableView *> *_elements;  // what is in sight, by _apxKey
  NSMutableArray<UICollectionReusableView *> *_stale;              // shown before a reload, until the next pass
  NSMutableArray<UICollectionReusableView *> *_idle;               // in a pool, still in the hierarchy
  NSMutableDictionary<NSNumber *, ApxAreaView *> *_areas;
  NSArray<NSNumber *> *_counts;  // nil: the data source is to be asked
  BOOL _ready, _preparing, _showing, _ownBackground;
  CGRect _queried;  // what _answer is about
  NSArray<UICollectionViewLayoutAttributes *> *_answer;
  CGPoint _adjust;
  unsigned _stamp;
  UICollectionViewLayoutAttributes *_making;  // whose view the data source is making
  NSIndexPath *_reconfiguring;
  // Updates
  ApxListUpdates *_updates, *_applying;
  NSMutableArray *_completions, *_reconfigureLater;
  NSMutableDictionary<id, UICollectionViewLayoutAttributes *> *_before, *_arriving;  // places, by old and by new key
  unsigned _updateNumber, _applyingNumber;
  BOOL _reloadedInUpdate;
  id _holding;  // the placeholders of drops (drag/Placeholders.m)
  UICollectionViewTransitionLayout *_transition;  // that follows a finger
  UICollectionViewLayoutInteractiveTransitionCompletion _transitionDone;
  // Prefetching
  NSMutableSet<NSIndexPath *> *_prefetched;
  CGPoint _prefetchedAt;
  BOOL _prefetchPending;
  // CollectionTouch.m
  NSMutableArray<NSIndexPath *> *_selection;
  UICollectionViewCell *_touchedCell;
  UIContextMenuInteraction *_menu;
  ApxDrag *_drag;
  UILongPressGestureRecognizer *_movePress;
  UIPanGestureRecognizer *_swipePan;
  UICollectionViewListCell *_swiped;
  double _swipeFrom;
  ApxManyPan *_many;
  ApxTableIndex *_index;
  BOOL _indexLoaded;
}
- (void)_apxUpdateSight;
- (void)_apxAttach:(UICollectionViewLayout *)layout;
- (void)_apxPut:(UICollectionReusableView *)v at:(UICollectionViewLayoutAttributes *)a;
- (UICollectionViewLayoutAttributes *)_apxPlaceOf:(id)key;
- (void)_apxApply:(ApxListUpdates *)u animated:(BOOL)animated reconfigure:(NSArray<NSIndexPath *> *)again
       completion:(void (^)(BOOL))completion;
- (void)_apxRememberPlaces;
- (void)_apxLoadCounts;
- (void)_apxValidate;
- (ApxListUpdates *)_apxNewUpdates;
@end
@interface UICollectionView (ApxTouch)
- (NSIndexPath *)_apxModelPath:(NSIndexPath *)path;
- (void)_apxForgetDrag;
- (UICollectionViewLayoutAttributes *)_apxDragged:(UICollectionViewLayoutAttributes *)a;
- (void)_apxMenuNeeded;
- (void)_apxDropSelection;
- (void)_apxMovePress:(UILongPressGestureRecognizer *)press;
- (void)_apxCloseSwipe:(BOOL)animated;
- (void)_apxLayoutIndex;
@end
