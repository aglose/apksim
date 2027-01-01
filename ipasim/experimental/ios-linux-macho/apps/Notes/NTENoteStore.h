#import <Foundation/Foundation.h>
#import "NTENote.h"

NS_ASSUME_NONNULL_BEGIN

/// Posted by the scene delegate when unsaved typing has to reach the store at once.
extern NSNotificationName const NTEFlushEditsNotification;

typedef NS_ENUM(NSInteger, NTESortOrder) {
    NTESortOrderDate = 0,
    NTESortOrderTitle,
};

/// A headed group of rows, as the list shows them.
@interface NTESection : NSObject
@property (nonatomic, readonly, copy) NSString *title;
@property (nonatomic, readonly, copy) NSArray<NTENote *> *notes;
@property (nonatomic, readonly, getter=isPinnedSection) BOOL pinnedSection;
- (instancetype)initWithTitle:(NSString *)title notes:(NSArray<NTENote *> *)notes pinned:(BOOL)pinned;
@end

@interface NTENoteStore : NSObject

@property (class, nonatomic, readonly) NTENoteStore *sharedStore;
@property (nonatomic, readonly, copy) NSArray<NTENote *> *notes;
@property (nonatomic) NTESortOrder sortOrder;

- (instancetype)initWithURL:(NSURL *)fileURL NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

- (void)load;
- (void)saveWithCompletion:(nullable void (^)(BOOL saved))completion;

- (NTENote *)addNoteWithText:(NSString *)text date:(NSDate *)date;
- (void)updateNote:(NTENote *)note text:(NSString *)text;
- (void)setPinned:(BOOL)pinned forNote:(NTENote *)note;
- (void)movePinnedNoteFromIndex:(NSUInteger)from toIndex:(NSUInteger)to;
- (void)removeNote:(NTENote *)note;
- (void)restoreNote:(NTENote *)note;
- (void)addSampleNotes;

/// What the list shows for a search text: the pinned notes, then the others by age (or by title).
- (NSArray<NTESection *> *)sectionsMatchingQuery:(nullable NSString *)query;

@end

NS_ASSUME_NONNULL_END
