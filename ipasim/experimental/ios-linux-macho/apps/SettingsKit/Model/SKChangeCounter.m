#import "SKChangeCounter.h"
#import "SKSettings.h"

static NSInteger SKCount;
static id<NSObject> SKObserver;

@implementation SKChangeCounter

+ (NSInteger)count {
    return SKCount;
}

+ (void)startCounting {
    if (SKObserver) return;
    SKObserver = [NSNotificationCenter.defaultCenter addObserverForName:SKSettingsDidChangeNotification
                                                                 object:nil
                                                                  queue:NSOperationQueue.mainQueue
                                                             usingBlock:^(NSNotification *notification) {
                                                                 SKCount++;
                                                             }];
}

@end
