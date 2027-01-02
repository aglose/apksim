// The calls of the phone: those of the app's providers, and those that the command `call phone` plays as cellular ones.
#import <CallKit/CallKit.h>
#import "ApxSystem_Private.h"
@interface ApxCall : NSObject {
 @package
  NSUUID *_uuid, *_group;       // calls with the same group are one conference
  CXCallUpdate *_update;        // everything that is known about it
  __weak CXProvider *_provider;  // nil: a cellular call
  BOOL _outgoing, _connected, _ended, _onHold, _muted, _cellular;
  NSDate *_started, *_answered;
}
- (NSString *)_apxCaller;  // its name, or what the call directory says, or its handle
@end
// All of these are to be called under the lock.
void ApxCallsLock(void);
void ApxCallsUnlock(void);
NSArray<ApxCall *> *ApxCallsNow(void);  // those that have not ended, in the order they came
// Posted on the main thread, whenever a call begins, changes or ends. object: the ApxCall.
extern NSNotificationName const ApxCallsChanged;
NSUInteger ApxCallsReported(void);  // how many incoming calls the app has reported since it started

@interface CXCallUpdate ()
- (void)_apxMerge:(CXCallUpdate *)other;  // only what was set in it
@end
@interface CXAction () {
 @package
  __weak CXProvider *_provider;
  NSDate *_when;     // that an action was fulfilled with
  id _timer;
}
- (void)_apxFill:(CXAction *)copy;
- (void)_apxEncode:(NSCoder *)coder;
- (void)_apxDecode:(NSCoder *)coder;
- (void)_apxBegin:(CXProvider *)provider seconds:(double)seconds timedOut:(void (^)(void))timedOut;
@end
@interface CXCall ()
- (instancetype)initApxCall:(ApxCall *)call;
@end
void ApxActionSettled(CXAction *action, BOOL fulfilled);  // CXProvider.m

// The call directory (CXCallDirectory.m). A number with its country code and without its plus sign.
NSString *ApxDirectoryLabel(NSString *number);
BOOL ApxDirectoryBlocks(NSString *number);
char *ApxDirectoryCommand(NSArray<NSString *> *words);
