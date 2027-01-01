#ifndef APX_UIREFERENCELIBRARYVIEWCONTROLLER_H
#define APX_UIREFERENCELIBRARYVIEWCONTROLLER_H
#import <UIKit/UIViewController.h>
NS_ASSUME_NONNULL_BEGIN
// The dictionaries of the device. There are none here, as on an iPhone that has downloaded none.
@interface UIReferenceLibraryViewController : UIViewController
+ (BOOL)dictionaryHasDefinitionForTerm:(NSString *)term;
- (instancetype)initWithTerm:(NSString *)term NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithNibName:(NSString *)name bundle:(NSBundle *)bundle NS_UNAVAILABLE;
@end
NS_ASSUME_NONNULL_END
#endif
