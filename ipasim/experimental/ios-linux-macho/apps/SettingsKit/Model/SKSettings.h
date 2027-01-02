#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, SKTheme) { SKThemeSystem, SKThemeLight, SKThemeDark };

/// Posted after any setting has changed, with its key under SKSettingsChangedKey.
extern NSNotificationName const SKSettingsDidChangeNotification;
extern NSString *const SKSettingsChangedKey;

/// The user's settings. Each property is backed by the user default of the same name, and can be observed.
@interface SKSettings : NSObject
@property (nonatomic, copy) NSString *userName;
@property (nonatomic) BOOL passcodeSet;
@property (nonatomic) BOOL soundsEnabled;
@property (nonatomic) double volume;
@property (nonatomic) SKTheme theme;
@property (nonatomic, copy) NSString *accent;
@property (nonatomic) NSInteger textSize;
@property (nonatomic) BOOL quietEnabled;
/// Minutes after midnight.
@property (nonatomic) NSInteger quietStart;
@property (nonatomic) NSInteger deviceCount;

+ (void)registerDefaults;
+ (NSArray<NSString *> *)allKeys;
- (void)reset;
@end
