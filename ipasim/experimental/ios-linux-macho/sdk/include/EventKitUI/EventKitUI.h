#ifndef APX_EVENTKITUI_H
#define APX_EVENTKITUI_H
#import <EventKit/EventKit.h>
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@class EKEventViewController, EKEventEditViewController, EKCalendarChooser;
FOUNDATION_EXPORT NSBundle *EventKitUIBundle(void);
typedef NS_ENUM(NSInteger, EKEventViewAction) { EKEventViewActionDone, EKEventViewActionResponded, EKEventViewActionDeleted };
@protocol EKEventViewDelegate <NSObject>
@required
- (void)eventViewController:(EKEventViewController *)controller didCompleteWithAction:(EKEventViewAction)action;
@end
// An event to look at, with a button for the editor.
@interface EKEventViewController : UIViewController
@property(nonatomic, weak, nullable) id<EKEventViewDelegate> delegate;
@property(nonatomic, retain, null_unspecified) EKEvent *event;
@property(nonatomic) BOOL allowsEditing;
@property(nonatomic) BOOL allowsCalendarPreview;
@end
typedef NS_ENUM(NSInteger, EKEventEditViewAction) {
  EKEventEditViewActionCanceled,
  EKEventEditViewActionSaved,
  EKEventEditViewActionDeleted,
  EKEventEditViewActionCancelled = EKEventEditViewActionCanceled
};
@protocol EKEventEditViewDelegate <NSObject>
@required
- (void)eventEditViewController:(EKEventEditViewController *)controller didCompleteWithAction:(EKEventEditViewAction)action;
@optional
- (EKCalendar *)eventEditViewControllerDefaultCalendarForNewEvents:(EKEventEditViewController *)controller;
@end
// Makes a new event, or changes the one that it was given, and saves it in `eventStore`.
@interface EKEventEditViewController : UINavigationController
@property(nonatomic, weak, nullable) id<EKEventEditViewDelegate> editViewDelegate;
@property(nonatomic, retain, null_unspecified) EKEventStore *eventStore;
@property(nonatomic, retain, nullable) EKEvent *event;
- (void)cancelEditing;
@end
typedef NS_ENUM(NSInteger, EKCalendarChooserSelectionStyle) { EKCalendarChooserSelectionStyleSingle, EKCalendarChooserSelectionStyleMultiple };
typedef NS_ENUM(NSInteger, EKCalendarChooserDisplayStyle) { EKCalendarChooserDisplayAllCalendars, EKCalendarChooserDisplayWritableCalendarsOnly };
@protocol EKCalendarChooserDelegate <NSObject>
@optional
- (void)calendarChooserSelectionDidChange:(EKCalendarChooser *)calendarChooser;
- (void)calendarChooserDidFinish:(EKCalendarChooser *)calendarChooser;
- (void)calendarChooserDidCancel:(EKCalendarChooser *)calendarChooser;
@end
@interface EKCalendarChooser : UIViewController
- (id)initWithSelectionStyle:(EKCalendarChooserSelectionStyle)selectionStyle
                displayStyle:(EKCalendarChooserDisplayStyle)displayStyle
                  eventStore:(EKEventStore *)eventStore;
- (id)initWithSelectionStyle:(EKCalendarChooserSelectionStyle)style
                displayStyle:(EKCalendarChooserDisplayStyle)displayStyle
                  entityType:(EKEntityType)entityType
                  eventStore:(EKEventStore *)eventStore;
@property(nonatomic, readonly) EKCalendarChooserSelectionStyle selectionStyle;
@property(nonatomic, weak, nullable) id<EKCalendarChooserDelegate> delegate;
@property(nonatomic) BOOL showsDoneButton;
@property(nonatomic) BOOL showsCancelButton;
@property(nonatomic, copy) NSSet<EKCalendar *> *selectedCalendars;
@end
NS_ASSUME_NONNULL_END
#endif
