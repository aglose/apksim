#import "NTENoteStore.h"

NSNotificationName const NTEFlushEditsNotification = @"NTEFlushEditsNotification";

static NSString *const kNotesKey = @"notes";
static NSString *const kVersionKey = @"version";
static NSString *const kSortOrderDefault = @"NTESortOrder";
static const NSInteger kCurrentVersion = 2;

@implementation NTESection

- (instancetype)initWithTitle:(NSString *)title notes:(NSArray<NTENote *> *)notes pinned:(BOOL)pinned {
    if ((self = [super init])) {
        _title = [title copy];
        _notes = [notes copy];
        _pinnedSection = pinned;
    }
    return self;
}

@end

@interface NTENoteStore ()
@property (nonatomic, strong) NSURL *fileURL;
@property (nonatomic, strong) NSMutableArray<NTENote *> *mutableNotes;
@property (nonatomic, strong) dispatch_queue_t ioQueue;
@end

@implementation NTENoteStore

+ (NTENoteStore *)sharedStore {
    static NTENoteStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *support = [[NSFileManager defaultManager] URLForDirectory:NSApplicationSupportDirectory
                                                                inDomain:NSUserDomainMask
                                                       appropriateForURL:nil
                                                                  create:YES
                                                                   error:NULL];
        store = [[NTENoteStore alloc] initWithURL:[support URLByAppendingPathComponent:@"notes.archive"]];
    });
    return store;
}

- (instancetype)initWithURL:(NSURL *)fileURL {
    if ((self = [super init])) {
        _fileURL = fileURL;
        _mutableNotes = [NSMutableArray array];
        _ioQueue = dispatch_queue_create("dev.apksim.test.notes.io", DISPATCH_QUEUE_SERIAL);
        _sortOrder = [[NSUserDefaults standardUserDefaults] integerForKey:kSortOrderDefault];
    }
    return self;
}

- (NSArray<NTENote *> *)notes {
    return [self.mutableNotes copy];
}

- (void)setSortOrder:(NTESortOrder)sortOrder {
    _sortOrder = sortOrder;
    [[NSUserDefaults standardUserDefaults] setInteger:sortOrder forKey:kSortOrderDefault];
}

#pragma mark - Files

- (void)load {
    NSError *error = nil;
    NSData *data = [NSData dataWithContentsOfURL:self.fileURL options:0 error:&error];
    if (!data) {
        BOOL firstLaunch = [error.domain isEqualToString:NSCocoaErrorDomain] && error.code == NSFileReadNoSuchFileError;
        if (!firstLaunch) NSLog(@"Notes: cannot read %@: %@", self.fileURL.lastPathComponent, error);
        return;
    }
    NSKeyedUnarchiver *unarchiver = [[NSKeyedUnarchiver alloc] initForReadingFromData:data error:&error];
    NSArray<NTENote *> *notes = nil;
    if (unarchiver) {
        unarchiver.decodingFailurePolicy = NSDecodingFailurePolicySetErrorAndReturn;
        notes = [unarchiver decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [NTENote class], nil] forKey:kNotesKey];
        if (!notes) error = unarchiver.error;
        [unarchiver finishDecoding];
    }
    if (notes) {
        [self.mutableNotes setArray:notes];
        return;
    }
    // Keep what cannot be read for support, and start with an empty library.
    NSURL *aside = [self.fileURL URLByAppendingPathExtension:@"damaged"];
    [[NSFileManager defaultManager] removeItemAtURL:aside error:NULL];
    BOOL moved = [[NSFileManager defaultManager] moveItemAtURL:self.fileURL toURL:aside error:NULL];
    NSLog(@"Notes: damaged library %@: %@", moved ? @"set aside" : @"left in place", error);
}

- (void)saveWithCompletion:(void (^)(BOOL))completion {
    NSArray<NTENote *> *snapshot = [[NSArray alloc] initWithArray:self.mutableNotes copyItems:YES];
    NSURL *url = self.fileURL;
    dispatch_async(self.ioQueue, ^{
        NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
        [archiver encodeObject:snapshot forKey:kNotesKey];
        [archiver encodeInteger:kCurrentVersion forKey:kVersionKey];
        [archiver finishEncoding];
        NSError *error = nil;
        BOOL saved = [archiver.encodedData writeToURL:url options:NSDataWritingAtomic error:&error];
        if (!saved) NSLog(@"Notes: cannot save: %@", error.localizedDescription);
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(saved); });
    });
}

#pragma mark - Changes

- (NTENote *)addNoteWithText:(NSString *)text date:(NSDate *)date {
    NTENote *note = [[NTENote alloc] initWithText:text date:date];
    [self.mutableNotes addObject:note];
    return note;
}

- (void)updateNote:(NTENote *)note text:(NSString *)text {
    if ([note.text isEqualToString:text]) return;
    note.text = text;
    note.modified = [NSDate date];
    [self saveWithCompletion:nil];
}

- (NSArray<NTENote *> *)pinnedNotes {
    NSPredicate *pinned = [NSPredicate predicateWithFormat:@"pinned == YES"];
    NSSortDescriptor *byOrder = [NSSortDescriptor sortDescriptorWithKey:@"pinnedOrder" ascending:YES];
    return [[self.mutableNotes filteredArrayUsingPredicate:pinned] sortedArrayUsingDescriptors:@[ byOrder ]];
}

- (void)setPinned:(BOOL)pinned forNote:(NTENote *)note {
    if (note.pinned == pinned) return;
    NSNumber *last = [[self pinnedNotes] valueForKeyPath:@"@max.pinnedOrder"];
    note.pinned = pinned;
    note.pinnedOrder = pinned ? last.integerValue + 1 : 0;
    [self saveWithCompletion:nil];
}

- (void)movePinnedNoteFromIndex:(NSUInteger)from toIndex:(NSUInteger)to {
    NSMutableArray<NTENote *> *pinned = [[self pinnedNotes] mutableCopy];
    NTENote *moved = pinned[from];
    [pinned removeObjectAtIndex:from];
    [pinned insertObject:moved atIndex:to];
    [pinned enumerateObjectsUsingBlock:^(NTENote *note, NSUInteger index, BOOL *stop) {
        note.pinnedOrder = (NSInteger)index + 1;
    }];
    [self saveWithCompletion:nil];
}

- (void)removeNote:(NTENote *)note {
    [self.mutableNotes removeObject:note];
    [self saveWithCompletion:nil];
}

- (void)restoreNote:(NTENote *)note {
    if ([self.mutableNotes containsObject:note]) return;
    [self.mutableNotes addObject:note];
    [self saveWithCompletion:nil];
}

- (void)addSampleNotes {
    // Text and age in days.
    NSArray<NSArray *> *samples = @[
        @[ @"Groceries\nMilk\nCoffee beans\nTwo lemons", @0 ],
        @[ @"Café ideas\nA corner table, no music before noon, and pastry from the baker across the street", @0 ],
        @[ @"Call the plumber\nKitchen tap", @1 ],
        @[ @"Zürich trip\n\nTrain at 8:14, platform 5", @4 ],
        @[ @"Books to read\nThe Dispossessed\nPiranesi", @19 ],
        @[ @"A very long title that goes on and on, because its writer never pressed Return and the list has to cut it", @400 ],
    ];
    NSCalendar *calendar = [NSCalendar currentCalendar];
    NSDate *now = [NSDate date];
    [samples enumerateObjectsUsingBlock:^(NSArray *sample, NSUInteger index, BOOL *stop) {
        NSDate *day = [calendar dateByAddingUnit:NSCalendarUnitDay value:-[sample[1] integerValue] toDate:now options:0];
        // Each one a second older than the one before it, so that their order is certain.
        [self addNoteWithText:sample[0] date:[day dateByAddingTimeInterval:-(NSTimeInterval)index]];
    }];
    [self saveWithCompletion:nil];
}

#pragma mark - Sections

- (NSString *)ageTitleForDate:(NSDate *)date calendar:(NSCalendar *)calendar today:(NSDate *)today {
    if ([calendar isDateInToday:date] || [date compare:today] == NSOrderedDescending) return NSLocalizedString(@"Today", nil);
    if ([calendar isDateInYesterday:date]) return NSLocalizedString(@"Yesterday", nil);
    NSInteger days = [calendar components:NSCalendarUnitDay fromDate:[calendar startOfDayForDate:date] toDate:today options:0].day;
    if (days <= 7) return NSLocalizedString(@"Previous 7 Days", nil);
    if (days <= 30) return NSLocalizedString(@"Previous 30 Days", nil);
    return NSLocalizedString(@"Older", nil);
}

- (NSArray<NTESection *> *)sectionsMatchingQuery:(NSString *)query {
    NSArray<NTENote *> *matching = self.mutableNotes;
    if (query.length > 0) {
        matching = [matching filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"text CONTAINS[cd] %@", query]];
    }
    NSMutableArray<NTESection *> *sections = [NSMutableArray array];
    NSArray<NTENote *> *pinned = [[self pinnedNotes] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF IN %@", matching]];
    if (pinned.count > 0) {
        [sections addObject:[[NTESection alloc] initWithTitle:NSLocalizedString(@"Pinned", nil) notes:pinned pinned:YES]];
    }
    NSArray<NTENote *> *others = [matching filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"pinned == NO"]];

    if (self.sortOrder == NTESortOrderTitle) {
        others = [others sortedArrayUsingComparator:^NSComparisonResult(NTENote *a, NTENote *b) {
            return [a.title localizedStandardCompare:b.title];
        }];
        if (others.count > 0) {
            [sections addObject:[[NTESection alloc] initWithTitle:NSLocalizedString(@"By Title", nil) notes:others pinned:NO]];
        }
        return sections;
    }

    others = [others sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"modified" ascending:NO] ]];
    NSCalendar *calendar = [NSCalendar currentCalendar];
    NSDate *today = [calendar startOfDayForDate:[NSDate date]];
    NSMutableArray<NTENote *> *group = [NSMutableArray array];
    NSString *groupTitle = nil;
    for (NTENote *note in others) {
        NSString *title = [self ageTitleForDate:note.modified calendar:calendar today:today];
        if (groupTitle && ![title isEqualToString:groupTitle]) {
            [sections addObject:[[NTESection alloc] initWithTitle:groupTitle notes:group pinned:NO]];
            [group removeAllObjects];
        }
        groupTitle = title;
        [group addObject:note];
    }
    if (groupTitle) [sections addObject:[[NTESection alloc] initWithTitle:groupTitle notes:group pinned:NO]];
    return sections;
}

@end
