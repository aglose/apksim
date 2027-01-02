#import <Foundation/Foundation.h>

@class TGGame;

/// Keeps the running game in Application Support and the best score in the defaults, which survive a damaged game file.
@interface TGGameStore : NSObject

@property (nonatomic, readonly, copy) NSArray<NSDictionary *> *challenges;

- (instancetype)initWithUserDefaults:(NSUserDefaults *)defaults;
- (TGGame *)loadGame;
- (BOOL)saveGame:(TGGame *)game;

@end
