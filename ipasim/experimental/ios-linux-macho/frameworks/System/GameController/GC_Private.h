// Controllers, a keyboard and a mouse that the control command `gamepad` connects and moves.
#ifndef APX_GC_PRIVATE_H
#define APX_GC_PRIVATE_H
#import <GameController/GameController.h>
#import "ApxSystem_Private.h"

// An element's state is a list of numbers: an axis has one, a button its value and whether it is touched, a pad x and y.
@interface GCControllerElement () {
 @package
  BOOL _analog;
  NSString *_name;
  NSSet<NSString *> *_aliases;
  __weak GCControllerElement *_collection;
  __weak GCPhysicalInputProfile *_profile;
}
- (NSArray<NSNumber *> *)_apxState;
- (void)_apxPut:(NSArray<NSNumber *> *)state;
- (void)_apxTell:(NSArray<NSNumber *> *)before;  // calls the handlers for what has changed
- (BOOL)_apxFree;                                // an app may set it: it is of a snapshot
@end
@interface GCPhysicalInputProfile () {
 @package
  NSMutableDictionary<NSString *, GCControllerElement *> *_named;
  NSMutableArray<GCControllerElement *> *_top;  // those that are in no other
  __weak id<GCDevice> _device;
  BOOL _free, _full;  // is a snapshot; has the elements that only some of its kind have
  NSTimeInterval _lastEventTimestamp;
}
+ (instancetype)_apxOf:(id<GCDevice>)device full:(BOOL)full;
- (void)_apxBuild;
- (void)_apxTell:(GCControllerElement *)element;
@end
@interface GCControllerDirectionPad ()
- (void)_apxMake;  // its parts, once it has a name
- (NSArray<GCControllerElement *> *)_apxParts;
@end
// Later, on the device's queue: gives the element that state and tells of it.
void ApxGCChange(GCControllerElement *element, NSArray<NSNumber *> *state);
GCControllerElement *ApxGCElement(GCPhysicalInputProfile *profile, Class kind, NSString *name, BOOL analog);

@interface GCControllerInputState () {
 @package
  GCPhysicalInputProfile *_profile;
  NSMutableDictionary<NSString *, id<GCPhysicalInputElement>> *_wrapped;
}
- (instancetype)initApxProfile:(GCPhysicalInputProfile *)profile;
@end
@interface GCControllerLiveInput ()
- (void)_apxChanged:(GCControllerElement *)element;  // on the queue
@end
@interface GCController ()
- (instancetype)initApxProfile:(GCPhysicalInputProfile *)profile category:(NSString *)category vendor:(NSString *)vendor;
- (void)_apxUsed;  // it is the current one now
@end
void ApxGCConnect(GCController *controller, BOOL connect);
#endif
