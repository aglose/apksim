#import <Foundation/Foundation.h>
@class Deal;

@protocol DYPlugin <NSObject>
+ (NSString *)displayName;
- (NSString *)exportDeals:(NSArray<Deal *> *)deals;
@optional
+ (NSInteger)priority;  // higher first; 0 without it
@end

// Classes that register themselves in +load, and those Info.plist names.
@interface DYPluginRegistry : NSObject
+ (void)registerClass:(Class)cls;
+ (NSArray<Class> *)plugins;
@end
#define DY_EXPORT_PLUGIN() + (void)load { [DYPluginRegistry registerClass:self]; }
