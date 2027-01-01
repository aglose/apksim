#import "CSVExporter.h"
#import "EntryEditController.h"

@class EconomyGraphView;

@interface RootViewController : UITableViewController <UIActionSheetDelegate, CSVExporterDelegate, EntryEditControllerDelegate> {
  NSArray *vehicles_;            // section titles
  NSMutableDictionary *groups_;  // vehicle -> entries
  EconomyGraphView *graphView_;
  UILabel *statusLabel_;
  UISegmentedControl *sortControl_;
  UIBarButtonItem *undoItem_;
  UIBarButtonItem *trashItem_;
  CSVExporter *exporter_;
  NSNumberFormatter *economyFormatter_;
  NSDateFormatter *dateFormatter_;
}
@end
