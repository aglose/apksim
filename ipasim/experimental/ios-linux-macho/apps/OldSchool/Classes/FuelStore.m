#import "FuelStore.h"
#import "FuelEntry.h"

NSString *const FuelStoreDidChangeNotification = @"FuelStoreDidChangeNotification";

static FuelStore *sharedStore = nil;

@interface FuelStore ()
- (void)load;
- (void)changed;
- (void)insertEntry:(FuelEntry *)entry atIndex:(NSUInteger)index;
- (void)saveReason:(NSString *)reason force:(BOOL)force;
@end

@implementation FuelStore

@synthesize undoManager = undoManager_, saveCount = saveCount_;

#pragma mark -
#pragma mark Singleton

+ (FuelStore *)sharedStore {
  @synchronized(self) {
    if (sharedStore == nil) {
      sharedStore = [[super allocWithZone:NULL] init];
    }
  }
  return sharedStore;
}

+ (id)allocWithZone:(NSZone *)zone { return [[self sharedStore] retain]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (id)retain { return self; }
- (NSUInteger)retainCount { return NSUIntegerMax; }  // denotes an object that cannot be released
- (oneway void)release { /* do nothing */ }
- (id)autorelease { return self; }

- (id)init {
  if ((self = [super init])) {
    undoManager_ = [[NSUndoManager alloc] init];
    entries_ = [[NSMutableArray alloc] init];
    [self load];
  }
  return self;
}

#pragma mark -
#pragma mark Persistence

- (NSString *)path {
  NSArray *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
  return [[paths objectAtIndex:0] stringByAppendingPathComponent:@"fuel.plist"];
}

- (void)load {
  NSArray *stored = nil;
  if ([[NSFileManager defaultManager] fileExistsAtPath:[self path]]) {
    NSDictionary *file = [NSDictionary dictionaryWithContentsOfFile:[self path]];
    stored = [file objectForKey:@"entries"];
    saveCount_ = [[file objectForKey:@"saves"] integerValue];
  } else {
    stored = [NSArray arrayWithContentsOfFile:[[NSBundle mainBundle] pathForResource:@"DefaultEntries" ofType:@"plist"]];
  }
  NSEnumerator *enumerator = [stored objectEnumerator];
  NSDictionary *dictionary;
  while ((dictionary = [enumerator nextObject])) {
    FuelEntry *entry = [[FuelEntry alloc] initWithDictionary:dictionary];
    [entries_ addObject:entry];
    [entry release];
  }
}

- (void)save { [self saveReason:@"explicit" force:YES]; }

- (void)saveReason:(NSString *)reason force:(BOOL)force {
  if (saveTimer_ == nil && !force) return;
  [saveTimer_ invalidate];
  RELEASE_SAFELY(saveTimer_);
  saveCount_++;
  NSArray *list = [entries_ valueForKey:@"dictionaryRepresentation"];
  NSDictionary *file = [NSDictionary dictionaryWithObjectsAndKeys:list, @"entries", [NSNumber numberWithInteger:saveCount_],
                                                                  @"saves", @"1.4", @"version", reason, @"reason", nil];
  if (![file writeToFile:[self path] atomically:YES]) NSLog(@"FuelStore: could not write %@", [self path]);
}

// Coalesces bursts of changes into one write, 0.3 s after the last one.
- (void)changed {
  SEL selector = @selector(saveReason:force:);
  NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:[self methodSignatureForSelector:selector]];
  NSString *reason = @"timer";
  BOOL force = NO;
  [invocation setTarget:self];
  [invocation setSelector:selector];
  [invocation setArgument:&reason atIndex:2];
  [invocation setArgument:&force atIndex:3];
  [invocation retainArguments];
  [saveTimer_ invalidate];
  [saveTimer_ release];
  saveTimer_ = [[NSTimer scheduledTimerWithTimeInterval:0.3 invocation:invocation repeats:NO] retain];
  [[NSNotificationCenter defaultCenter] postNotificationName:FuelStoreDidChangeNotification object:self];
}

#pragma mark -
#pragma mark Queries

- (NSArray *)entries { return [NSArray arrayWithArray:entries_]; }

- (NSArray *)vehicles {
  NSSet *names = [NSSet setWithArray:[entries_ valueForKey:@"vehicle"]];
  return [[names allObjects] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

- (NSArray *)entriesForVehicle:(NSString *)vehicle {
  NSPredicate *predicate = [NSPredicate predicateWithFormat:@"vehicle == %@", vehicle];
  return [[entries_ filteredArrayUsingPredicate:predicate] sortedArrayUsingSelector:@selector(compareByDate:)];
}

- (double)economyForVehicle:(NSString *)vehicle {
  NSArray *entries = [self entriesForVehicle:vehicle];
  double litres = [[entries valueForKeyPath:@"@sum.litres"] doubleValue];
  double distance = [[entries valueForKeyPath:@"@sum.distance"] doubleValue];
  return distance > 0 ? litres / distance * 100.0 : 0;
}

#pragma mark -
#pragma mark Changes, each with its undo

- (void)insertEntry:(FuelEntry *)entry atIndex:(NSUInteger)index {
  [[undoManager_ prepareWithInvocationTarget:self] removeEntry:entry];
  [entries_ insertObject:entry atIndex:MIN(index, [entries_ count])];
  [self changed];
}

- (void)addEntry:(FuelEntry *)entry {
  [self insertEntry:entry atIndex:[entries_ count]];
  if (![undoManager_ isUndoing]) [undoManager_ setActionName:@"Add"];
}

- (void)removeEntry:(FuelEntry *)entry {
  NSUInteger index = [entries_ indexOfObjectIdenticalTo:entry];
  if (index == NSNotFound) return;
  [[undoManager_ prepareWithInvocationTarget:self] insertEntry:entry atIndex:index];
  [entries_ removeObjectAtIndex:index];
  if (![undoManager_ isUndoing]) [undoManager_ setActionName:@"Delete"];
  [self changed];
}

- (void)removeEntriesForVehicle:(NSString *)vehicle {
  NSArray *doomed = vehicle ? [self entriesForVehicle:vehicle] : [self entries];
  [undoManager_ beginUndoGrouping];
  for (FuelEntry *entry in doomed) [self removeEntry:entry];
  [undoManager_ endUndoGrouping];
}

- (void)renameVehicle:(NSString *)vehicle to:(NSString *)name {
  if ([vehicle isEqualToString:name]) return;
  [[undoManager_ prepareWithInvocationTarget:self] renameVehicle:name to:vehicle];
  [[self entriesForVehicle:vehicle] makeObjectsPerformSelector:@selector(setVehicle:) withObject:name];
  if (![undoManager_ isUndoing]) [undoManager_ setActionName:@"Rename"];
  [self changed];
}

@end
