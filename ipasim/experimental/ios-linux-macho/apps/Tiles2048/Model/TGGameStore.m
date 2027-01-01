#import "TGGameStore.h"
#import "TGGame.h"

static NSString *const TGBestScoreKey = @"TGBestScore";

@implementation TGGameStore {
    NSUserDefaults *_defaults;
    NSURL *_fileURL;
}

@synthesize challenges = _challenges;

- (instancetype)initWithUserDefaults:(NSUserDefaults *)defaults {
    if ((self = [super init])) {
        _defaults = defaults;
        [_defaults registerDefaults:@{TGBestScoreKey : @0}];
        NSFileManager *files = [NSFileManager defaultManager];
        NSError *error = nil;
        NSURL *support = [files URLForDirectory:NSApplicationSupportDirectory
                                       inDomain:NSUserDomainMask
                              appropriateForURL:nil
                                         create:YES
                                          error:&error];
        if (!support) {
            NSLog(@"No Application Support: %@", error);
        }
        _fileURL = [support URLByAppendingPathComponent:@"game.archive" isDirectory:NO];
    }
    return self;
}

- (NSArray<NSDictionary *> *)challenges {
    if (!_challenges) {
        NSString *path = [[NSBundle mainBundle] pathForResource:@"Challenges" ofType:@"plist"];
        _challenges = [NSArray arrayWithContentsOfFile:path] ?: @[];
    }
    return _challenges;
}

- (TGGame *)loadGame {
    NSData *data = [NSData dataWithContentsOfURL:_fileURL];
    if (!data) {
        return nil;
    }
    NSError *error = nil;
    TGGame *game = [NSKeyedUnarchiver unarchivedObjectOfClass:[TGGame class] fromData:data error:&error];
    if (!game) {
        NSLog(@"The saved game cannot be read: %@", error.localizedDescription);
        return [[TGGame alloc] initWithSeed:1 best:[_defaults integerForKey:TGBestScoreKey]];
    }
    return game;
}

- (BOOL)saveGame:(TGGame *)game {
    [_defaults setInteger:game.best forKey:TGBestScoreKey];
    NSError *error = nil;
    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:game requiringSecureCoding:YES error:&error];
    if (!data || ![data writeToURL:_fileURL options:NSDataWritingAtomic error:&error]) {
        NSLog(@"The game was not saved: %@", error);
        return NO;
    }
    return YES;
}

@end
