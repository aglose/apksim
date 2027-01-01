// What the animator, its behaviors and the fields share.
#pragma once
#import "../core/UIKitCore_Private.h"
#include "Physics.h"

@interface ApxItem : NSObject {  // what an animator knows of an item
 @package
  id<UIDynamicItem> _item;
  ApxBody _b;
  CGAffineTransform _upright;  // the item's transform without the turn that the animator gave it
  double _written, _density, _resistance, _angularResistance, _charge;
  BOOL _anchored, _upOnly;
}
@end
@interface UIDynamicAnimator ()
- (ApxItem *)_apxOf:(id<UIDynamicItem>)item;
- (void)_apxWake;  // something changed: go on
- (void)_apxLeft:(NSArray<id<UIDynamicItem>> *)items;  // by a behavior
- (void)_apxFrame:(CADisplayLink *)link;
- (CGRect)_apxBounds;
- (void)_apxAfter:(dispatch_block_t)block;  // the frame
- (ApxRow *)_apxRoom:(int)rows;
- (void)_apxApart:(ApxItem *)a from:(ApxItem *)b along:(ApxV2)away gap:(double)gap;
@end
@interface UIDynamicBehavior () {
 @package
  __weak UIDynamicAnimator *_animator;
  NSMutableArray<UIDynamicBehavior *> *_children;
  NSMutableArray<id<UIDynamicItem>> *_all;
}
- (void)_apxAdd:(id<UIDynamicItem>)item;
- (void)_apxRemove:(id<UIDynamicItem>)item;
- (void)_apxMove:(UIDynamicAnimator *)animator;
- (void)_apxDescribe:(ApxItem *)item;             // what the items are like
- (void)_apxPush:(double)h;                       // forces of the next step
- (void)_apxRule:(double)h;                       // velocities that no force changes
- (void)_apxTie:(double)h;                        // rows of the next step
@end
