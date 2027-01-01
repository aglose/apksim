// What the files of ARKit share.
#import <ARKit/ARKit.h>
NSError *ApxARError(ARErrorCode code);

@protocol ApxARWatcher <NSObject>  // a view with a session, whose delegate hears of it
- (id<ARSessionObserver>)_apxObserver;
@end
@interface ARSession ()
- (void)_apxAddView:(id<ApxARWatcher>)view;
- (void)_apxRemoveView:(id<ApxARWatcher>)view;
@end
