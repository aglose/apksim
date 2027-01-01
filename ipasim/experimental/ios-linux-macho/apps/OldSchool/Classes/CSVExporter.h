//  CSVExporter.h - writes the log as CSV on its own thread, which lives in a run loop until -stop.

@class CSVExporter;

@protocol CSVExporterDelegate <NSObject>
- (void)exporter:(CSVExporter *)exporter didReachPercent:(NSInteger)percent;
- (void)exporter:(CSVExporter *)exporter didFinishAtPath:(NSString *)path rows:(NSInteger)rows;
@optional
- (void)exporter:(CSVExporter *)exporter didFailWithError:(NSError *)error;
@end

@interface CSVExporter : NSObject {
  id<CSVExporterDelegate> delegate_;  // not retained
  NSThread *thread_;
  NSPort *port_;
  BOOL stopped_;
  // The running export; touched only by thread_.
  NSArray *entries_;
  NSFileHandle *file_;
  NSString *path_;
  NSInteger row_, rows_;
  NSInteger copies_;
}

@property (nonatomic, assign) id<CSVExporterDelegate> delegate;

- (void)exportEntries:(NSArray *)entries copies:(NSInteger)copies;
- (void)stop;

@end
