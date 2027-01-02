#import <UIKit/UIKit.h>

@class NTENote, NTEEditorViewController;

NS_ASSUME_NONNULL_BEGIN

@protocol NTEEditorViewControllerDelegate <NSObject>
- (void)editor:(NTEEditorViewController *)editor didChangeText:(NSString *)text ofNote:(NTENote *)note;
- (void)editor:(NTEEditorViewController *)editor didFinishWithNote:(NTENote *)note;
@optional
- (void)editor:(NTEEditorViewController *)editor deleteNote:(NTENote *)note;
@end

/// Edits one note, and reports its text to the delegate a moment after the typing stops.
@interface NTEEditorViewController : UIViewController
@property (nonatomic, weak, nullable) id<NTEEditorViewControllerDelegate> delegate;
@property (nonatomic) BOOL startsEditing;
- (instancetype)initWithNote:(NTENote *)note;
@end

NS_ASSUME_NONNULL_END
