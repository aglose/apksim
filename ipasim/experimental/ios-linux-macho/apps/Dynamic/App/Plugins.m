#import "Plugins.h"
#import "Deal.h"

static NSMutableArray<Class> *sRegistered;  // +load runs before main, one class at a time

@implementation DYPluginRegistry

+ (void)registerClass:(Class)cls {
  if (!sRegistered) sRegistered = [NSMutableArray array];
  [sRegistered addObject:cls];
}

+ (NSInteger)priorityOf:(Class<DYPlugin>)cls { return [cls respondsToSelector:@selector(priority)] ? [cls priority] : 0; }

+ (NSArray<Class> *)plugins {
  static NSArray *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableOrderedSet *classes = [NSMutableOrderedSet orderedSetWithArray:sRegistered ?: @[]];
    for (NSString *name in [NSBundle.mainBundle objectForInfoDictionaryKey:@"DYPlugins"]) {
      Class cls = NSClassFromString(name);
      if ([cls conformsToProtocol:@protocol(DYPlugin)]) [classes addObject:cls];
    }
    all = [classes.array sortedArrayWithOptions:NSSortStable
                                usingComparator:^NSComparisonResult(Class a, Class b) {
                                  return [@([self priorityOf:b]) compare:@([self priorityOf:a])];
                                }];
  });
  return all;
}

@end

@interface DYCsvPlugin : NSObject <DYPlugin>
@end
@implementation DYCsvPlugin
+ (NSString *)displayName { return @"CSV"; }
- (NSString *)exportDeals:(NSArray<Deal *> *)deals {
  NSMutableString *csv = [NSMutableString string];
  for (Deal *deal in deals) {
    if (csv.length) [csv appendString:@" | "];
    [csv appendFormat:@"%@,%g", deal.title, deal.amount];
  }
  return csv;
}
@end

@interface DYMarkdownPlugin : NSObject <DYPlugin>
@end
@implementation DYMarkdownPlugin
+ (NSString *)displayName { return @"Markdown"; }
+ (NSInteger)priority { return -1; }
- (NSString *)exportDeals:(NSArray<Deal *> *)deals {
  return [NSString stringWithFormat:@"- %@", [[deals valueForKeyPath:@"@distinctUnionOfObjects.owner.name"] sortedArrayUsingSelector:@selector(compare:)].firstObject];
}
@end

@interface DYSummaryPlugin : NSObject <DYPlugin>
@end
@implementation DYSummaryPlugin
DY_EXPORT_PLUGIN()
+ (NSString *)displayName { return @"Summary"; }
+ (NSInteger)priority { return 10; }
- (NSString *)exportDeals:(NSArray<Deal *> *)deals {
  return [NSString stringWithFormat:@"%lu deals, average %.2f, largest %.0f", (unsigned long)deals.count,
                                    [[deals valueForKeyPath:@"@avg.amount"] doubleValue], [[deals valueForKeyPath:@"@max.amount"] doubleValue]];
}
@end
