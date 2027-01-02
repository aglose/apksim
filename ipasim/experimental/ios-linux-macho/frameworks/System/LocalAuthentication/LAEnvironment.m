// What the phone could recognise its user by: Face ID, enrolled or not, and a passcode, which is always set. No Mac or headset is near.
#import <LocalAuthentication/LocalAuthentication.h>
#import "ApxSystem_Private.h"
#import "Biometrics_Private.h"

@implementation LAEnvironmentMechanism
- (instancetype)initApxUsable:(BOOL)usable name:(NSString *)name icon:(NSString *)icon {
  if ((self = [super init])) {
    _isUsable = usable;
    _localizedName = name;
    _iconSystemName = icon;
  }
  return self;
}
@end
@implementation LAEnvironmentMechanismBiometry
- (instancetype)initApxEnrolled:(BOOL)enrolled {
  if ((self = [super initApxUsable:enrolled name:@"Face ID" icon:@"faceid"])) {
    _biometryType = LABiometryTypeFaceID;
    _isEnrolled = enrolled;
    _stateHash = [LAContext new].domainState.biometry.stateHash ?: [NSData data];  // UNDOCUMENTED: empty without a face
  }
  return self;
}
@end
@implementation LAEnvironmentMechanismCompanion
@end
@implementation LAEnvironmentMechanismUserPassword
- (instancetype)initApx {
  if ((self = [super initApxUsable:YES name:@"Passcode" icon:@"lock"])) _isSet = YES;
  return self;
}
@end
@implementation LAEnvironmentState
- (instancetype)initApxEnrolled:(BOOL)enrolled {
  if ((self = [super init])) {
    _biometry = [[LAEnvironmentMechanismBiometry alloc] initApxEnrolled:enrolled];
    _userPassword = [[LAEnvironmentMechanismUserPassword alloc] initApx];
    _companions = @[];
    _allMechanisms = @[ _biometry, _userPassword ];
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation LAEnvironment {
  NSHashTable<id<LAEnvironmentObserver>> *_observers;
  LAEnvironmentState *_state;
}
+ (LAEnvironment *)currentUser {
  static LAEnvironment *user;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    user = [[LAEnvironment alloc] initApx];
    ApxBiometricsObserve(^(BOOL enrolled) { [user _apxChanged:enrolled]; });
  });
  return user;
}
- (instancetype)initApx {
  if ((self = [super init])) {
    _observers = [NSHashTable weakObjectsHashTable];  // UNDOCUMENTED: that they are not kept
    _state = [[LAEnvironmentState alloc] initApxEnrolled:ApxBiometricsEnrolled()];
  }
  return self;
}
- (LAEnvironmentState *)state { @synchronized(self) { return _state; } }
- (void)addObserver:(id<LAEnvironmentObserver>)observer { @synchronized(self) { [_observers addObject:observer]; } }
- (void)removeObserver:(id<LAEnvironmentObserver>)observer { @synchronized(self) { [_observers removeObject:observer]; } }
- (void)_apxChanged:(BOOL)enrolled {
  LAEnvironmentState *new = [[LAEnvironmentState alloc] initApxEnrolled:enrolled], *old;
  NSArray *all;
  @synchronized(self) {
    old = _state;
    _state = new;
    all = _observers.allObjects;
  }
  ApxOnMain(^{
    for (id<LAEnvironmentObserver> o in all)
      if ([o respondsToSelector:@selector(environment:stateDidChangeFromOldState:)]) [o environment:self stateDidChangeFromOldState:old];
  });
}
@end
