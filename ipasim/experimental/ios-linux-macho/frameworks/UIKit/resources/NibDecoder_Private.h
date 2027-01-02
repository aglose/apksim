// The coder that nibs are read with, and the classes only nibs hold.
#import "Resources_Private.h"
#import "../layout/Layout_Private.h"
#import "ApxNib.h"

// The bytes of a nib, parsed once and read by every instantiation.
@interface ApxNibFile : NSObject {
 @package
  NSData *_bytes;
  ApxNib *_nib;
  NSDictionary<NSString *, NSNumber *> *_keys;
}
+ (ApxNibFile *)fileWithData:(NSData *)data;  // nil when it is not a nib
@end

@interface ApxNibDecoder : NSCoder {
 @package
  ApxNibFile *_file;
  NSBundle *_bundle;
  NSString *_table;  // where the texts of NSLocalizableString are translated
  id _owner;
  NSDictionary<NSString *, id> *_externals;
  UIStoryboard *_storyboard;
  uint32_t _creatorObject;  // the object that _creator makes
  NSMutableSet<NSLayoutConstraint *> *_unwanted;  // Interface Builder's own, that nothing should install
  UIStoryboardViewControllerCreator _creator;
}
- (instancetype)initWithFile:(ApxNibFile *)file bundle:(NSBundle *)bundle table:(NSString *)table;
// Every value of the object being decoded that is an object, in order.
- (void)eachObject:(void (^)(NSString *key, id object))block;
// The objects of an array in a nib's root, without the stand-ins for objects outside the nib.
- (NSArray *)rootObjectsForKey:(NSString *)key;
// What the object being decoded will be, for those that refer to it before a creator block has returned it.
- (void)currentObjectIs:(id)object;
// The object of an outlet connection of that name from a proxy, before anything is decoded; UINT32_MAX: none.
- (uint32_t)destinationOfOutlet:(NSString *)label;
@end

// ---- Found in UINibConnectionsKey and the other lists of a nib's root (NibObjects.m) ----
@interface UIRuntimeConnection : NSObject <NSCoding> {
 @package
  id _source, _destination;
  NSString *_label;
}
- (void)connect;
@end
@interface UINibKeyValuePair : NSObject <NSCoding>
- (void)apply;
@end
@interface UIRuntimeAccessibilityConfiguration : NSObject <NSCoding>
- (void)apply;
@end
// What changes with the size classes below one top-level view.
@interface _UITraitStorageList : NSObject <NSCoding> {
 @package
  id _top;
}
- (void)applyTraits:(UITraitCollection *)traits;
- (void)follow;  // applies them now, and whenever the size classes of the top-level view change
@end
// topLayoutGuide and bottomLayoutGuide as old nibs have them: views there, guides here.
@interface _UILayoutGuide : UILayoutGuide {
 @package
  BOOL _bottom;
}
- (void)installIn:(UIView *)view;
@end

// ---- UINib.m ----
@interface UINib () {
 @package
  ApxNibFile *_file;
  NSBundle *_bundle;
  NSString *_table;
  NSMapTable<NSString *, id> *_near;  // external objects of a prototype cell: those that own its table are not kept
  NSMutableDictionary<NSString *, id> *_kept;
}
+ (UINib *)_apxNibAtPath:(NSString *)path bundle:(NSBundle *)bundle table:(NSString *)table;
- (NSArray *)_apxInstantiate:(id)owner
                   externals:(NSDictionary<NSString *, id> *)externals
                  storyboard:(UIStoryboard *)storyboard
                     creator:(UIStoryboardViewControllerCreator)creator;
- (void)_apxKeepObjects:(NSDictionary<NSString *, id> *)externals;
@end
// The nib of that name in a folder of the bundle (nil: anywhere in it), with its ~iphone and ~ipad variants.
NSString *apx_nib_path(NSString *name, NSBundle *bundle, NSString *folder);

// ---- UIStoryboard.m ----
@interface UIStoryboard () {
 @package
  NSString *_folder, *_name;
  NSBundle *_bundle;
  NSDictionary<NSString *, NSString *> *_nibs;  // identifiers of controllers to the names of their nibs
  NSString *_entry;
  NSMutableDictionary<NSString *, UINib *> *_loaded;
}
- (UINib *)_apxNib:(NSString *)name;
- (UIViewController *)_apxController:(NSString *)identifier creator:(UIStoryboardViewControllerCreator)creator;
@end
@interface UIStoryboardSegueTemplate : NSObject <NSCoding> {
 @package
  NSString *_identifier, *_className, *_destination, *_creation;
  __weak UIViewController *_viewController;
  BOOL _onLoad;
}
- (void)perform:(id)sender;
@end
// What a controller keeps from its scene (UIViewController's _storyboardSource).
@interface ApxScene : NSObject {
 @package
  NSDictionary<NSString *, id> *_externals;
  NSArray<NSString *> *_selfNames;  // external objects that are the controller itself: named, not kept
  NSArray<UIStoryboardSegueTemplate *> *_segues;
  NSString *_identifier;
  NSArray *_kept;
  id<ApxStaticTable> _table;
}
@end
