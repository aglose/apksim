//  FuelStore.h - the one list of fill-ups, kept in Documents/fuel.plist.

@class FuelEntry;

extern NSString *const FuelStoreDidChangeNotification;

@interface FuelStore : NSObject {
  NSMutableArray *entries_;
  NSUndoManager *undoManager_;
  NSTimer *saveTimer_;
  NSInteger saveCount_;
}

@property (nonatomic, readonly) NSUndoManager *undoManager;
@property (nonatomic, readonly) NSInteger saveCount;

+ (FuelStore *)sharedStore;

- (NSArray *)entries;
- (NSArray *)vehicles;
- (NSArray *)entriesForVehicle:(NSString *)vehicle;
- (double)economyForVehicle:(NSString *)vehicle;
- (void)addEntry:(FuelEntry *)entry;
- (void)removeEntry:(FuelEntry *)entry;
- (void)removeEntriesForVehicle:(NSString *)vehicleOrNil;
- (void)renameVehicle:(NSString *)vehicle to:(NSString *)name;
- (void)save;

@end
