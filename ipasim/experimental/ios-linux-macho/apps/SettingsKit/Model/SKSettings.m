#import "SKSettings.h"
#import <objc/runtime.h>

NSNotificationName const SKSettingsDidChangeNotification = @"SKSettingsDidChangeNotification";
NSString *const SKSettingsChangedKey = @"key";

/// The accessors are made when the class is first used: reading and writing the user default with the property's name.
@implementation SKSettings

@dynamic userName, passcodeSet, soundsEnabled, volume, theme, accent, textSize, quietEnabled, quietStart, deviceCount;

+ (void)initialize {
    if (self != [SKSettings class]) return;
    unsigned int count = 0;
    objc_property_t *properties = class_copyPropertyList(self, &count);
    for (unsigned int i = 0; i < count; i++) {
        NSString *key = @(property_getName(properties[i]));
        char *type = property_copyAttributeValue(properties[i], "T");
        [self addAccessorsForKey:key type:type];
        free(type);
    }
    free(properties);
}

+ (void)addAccessorsForKey:(NSString *)key type:(const char *)type {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id getter = nil, setter = nil;
    if (type[0] == '@') {
        getter = ^id(SKSettings *settings) { return [defaults objectForKey:key]; };
        setter = ^(SKSettings *settings, id value) { [settings store:[value copy] forKey:key]; };
    } else if (type[0] == 'B' || type[0] == 'c') {  // BOOL is a bool on 64-bit devices and a char on older ones
        getter = ^BOOL(SKSettings *settings) { return [defaults boolForKey:key]; };
        setter = ^(SKSettings *settings, BOOL value) { [settings store:@(value) forKey:key]; };
    } else if (type[0] == 'q') {
        getter = ^NSInteger(SKSettings *settings) { return [defaults integerForKey:key]; };
        setter = ^(SKSettings *settings, NSInteger value) { [settings store:@(value) forKey:key]; };
    } else if (type[0] == 'd') {
        getter = ^double(SKSettings *settings) { return [defaults doubleForKey:key]; };
        setter = ^(SKSettings *settings, double value) { [settings store:@(value) forKey:key]; };
    } else {
        [NSException raise:NSInternalInconsistencyException format:@"%@ has the type %s, which cannot be stored", key, type];
    }
    NSString *setterName = [NSString stringWithFormat:@"set%@%@:", [key substringToIndex:1].uppercaseString, [key substringFromIndex:1]];
    char types[8];
    snprintf(types, sizeof types, "%c@:", type[0]);
    class_addMethod(self, NSSelectorFromString(key), imp_implementationWithBlock(getter), types);
    snprintf(types, sizeof types, "v@:%c", type[0]);
    class_addMethod(self, NSSelectorFromString(setterName), imp_implementationWithBlock(setter), types);
}

+ (void)registerDefaults {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{
        @"userName" : @"",
        @"soundsEnabled" : @YES,
        @"volume" : @0.5,
        @"accent" : @"blue",
        @"textSize" : @3,
        @"quietStart" : @(22 * 60),
        @"deviceCount" : @3,
    }];
}

+ (NSArray<NSString *> *)allKeys {
    return @[ @"userName", @"passcodeSet", @"soundsEnabled", @"volume", @"theme", @"accent", @"textSize", @"quietEnabled",
              @"quietStart", @"deviceCount" ];
}

- (void)store:(id)value forKey:(NSString *)key {
    [NSUserDefaults.standardUserDefaults setObject:value forKey:key];
    [NSNotificationCenter.defaultCenter postNotificationName:SKSettingsDidChangeNotification
                                                      object:self
                                                    userInfo:@{ SKSettingsChangedKey : key }];
}

- (void)reset {
    for (NSString *key in SKSettings.allKeys) [self willChangeValueForKey:key];
    [NSUserDefaults.standardUserDefaults removePersistentDomainForName:NSBundle.mainBundle.bundleIdentifier];
    for (NSString *key in SKSettings.allKeys.reverseObjectEnumerator) [self didChangeValueForKey:key];
    [NSNotificationCenter.defaultCenter postNotificationName:SKSettingsDidChangeNotification object:self];
}

@end
