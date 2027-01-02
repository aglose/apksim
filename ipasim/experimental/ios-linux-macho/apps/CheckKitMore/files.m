// The document browser, the controller of one document, and a document over Core Data.
#import "more.h"
#import <CoreData/CoreData.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface TextDocument : UIDocument
@property (nonatomic, copy) NSString *text;
@end
@implementation TextDocument
- (BOOL)loadFromContents:(id)contents ofType:(NSString *)type error:(NSError **)error {
  _text = [[NSString alloc] initWithData:contents encoding:NSUTF8StringEncoding];
  return YES;
}
- (id)contentsForType:(NSString *)type error:(NSError **)error { return [_text ?: @"" dataUsingEncoding:NSUTF8StringEncoding]; }
- (void)setText:(NSString *)text {
  [[self.undoManager prepareWithInvocationTarget:self] setText:_text];
  _text = [text copy];
}
@end

static NSURL *documents(void) { return [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject; }

@interface BrowserPage : UIDocumentViewController <UIDocumentBrowserViewControllerDelegate>
@end
@implementation BrowserPage {
  UILabel *_shows;
}
+ (UIViewController *)root {
  for (NSURL *url in [NSFileManager.defaultManager contentsOfDirectoryAtURL:documents() includingPropertiesForKeys:nil options:0 error:NULL]) [NSFileManager.defaultManager removeItemAtURL:url error:NULL];
  [NSFileManager.defaultManager createDirectoryAtURL:[documents() URLByAppendingPathComponent:@"Letters"] withIntermediateDirectories:YES attributes:nil error:NULL];
  [@"dear" writeToURL:[documents() URLByAppendingPathComponent:@"Letters/dear.txt"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  [@"x" writeToURL:[documents() URLByAppendingPathComponent:@"other.png"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  [@"old" writeToURL:[documents() URLByAppendingPathComponent:@"old.txt"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  BrowserPage *page = [[BrowserPage alloc] initWithDocument:nil];
  UIDocumentBrowserViewController *browser = [[UIDocumentBrowserViewController alloc] initForOpeningContentTypes:@[ UTTypePlainText ]];
  browser.delegate = page;
  UIDocumentBrowserAction *count = [[UIDocumentBrowserAction alloc] initWithIdentifier:@"count" localizedTitle:@"Count" availability:UIDocumentBrowserActionAvailabilityMenu | UIDocumentBrowserActionAvailabilityNavigationBar
                                                                               handler:^(NSArray<NSURL *> *urls) { say(@"count %lu", (unsigned long)urls.count); }];
  browser.customActions = @[ count ];
  page.launchOptions.browserViewController = browser;
  page.launchOptions.title = @"My Papers";
  page.launchOptions.subtitle = @"All that I wrote";
  return [[UINavigationController alloc] initWithRootViewController:page];
}
- (void)viewDidLoad {
  [super viewDidLoad];
  _shows = [[UILabel alloc] initWithFrame:CGRectMake(20, 200, 300, 40)];
  [self.view addSubview:_shows];
  UIButton *b = [UIButton systemButtonWithPrimaryAction:[UIAction actionWithTitle:@"Write" image:nil identifier:nil handler:^(UIAction *a) {
    ((TextDocument *)self.document).text = @"changed";
    self->_shows.text = @"changed";
  }]];
  b.frame = CGRectMake(20, 260, 100, 40);
  [self.view addSubview:b];
}
- (void)documentBrowser:(UIDocumentBrowserViewController *)browser didRequestDocumentCreationWithHandler:(void (^)(NSURL *, UIDocumentBrowserImportMode))handler {
  CHECK([browser.activeDocumentCreationIntent isEqual:UIDocumentCreationIntentDefault], "what for");
  NSURL *url = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"new.txt"];
  [@"fresh" writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  handler(url, UIDocumentBrowserImportModeMove);
}
- (void)documentBrowser:(UIDocumentBrowserViewController *)browser didImportDocumentAtURL:(NSURL *)from toDestinationURL:(NSURL *)url {
  say(@"imported %@", url.lastPathComponent);
  self.document = [[TextDocument alloc] initWithFileURL:url];
}
- (void)documentBrowser:(UIDocumentBrowserViewController *)browser didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
  say(@"picked %@", urls.firstObject.lastPathComponent);
  self.document = [[TextDocument alloc] initWithFileURL:urls.firstObject];
}
- (void)documentDidOpen {
  TextDocument *d = self.document;
  _shows.text = d.text;
  say(@"open %@ %@", d.localizedName, d.text);
}
@end

@interface Paper : UIManagedDocument
@end
@implementation Paper
- (NSManagedObjectModel *)managedObjectModel {
  static NSManagedObjectModel *model;
  if (!model) {
    NSAttributeDescription *name = [NSAttributeDescription new];
    name.name = @"name";
    name.attributeType = NSStringAttributeType;
    NSEntityDescription *thing = [NSEntityDescription new];
    thing.name = @"Thing";
    thing.managedObjectClassName = @"NSManagedObject";
    thing.properties = @[ name ];
    model = [NSManagedObjectModel new];
    model.entities = @[ thing ];
  }
  return model;
}
- (id)additionalContentForURL:(NSURL *)url error:(NSError **)error { return @"more"; }
- (BOOL)writeAdditionalContent:(id)content toURL:(NSURL *)url originalContentsURL:(NSURL *)original error:(NSError **)error {
  return [content writeToURL:[url URLByAppendingPathComponent:@"note"] atomically:YES encoding:NSUTF8StringEncoding error:error];
}
- (BOOL)readAdditionalContentFromURL:(NSURL *)url error:(NSError **)error {
  NSString *note = [NSString stringWithContentsOfURL:[url URLByAppendingPathComponent:@"note"] encoding:NSUTF8StringEncoding error:error];
  CHECK([note isEqual:@"more"], "what is not in the store");
  return note != nil;
}
@end
@interface ManagedPage : Page
@end
@implementation ManagedPage {
  Paper *_paper, *_again;
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  NSURL *url = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"paper"];
  [NSFileManager.defaultManager removeItemAtURL:url error:NULL];
  _paper = [[Paper alloc] initWithFileURL:url];
  [_paper saveToURL:url forSaveOperation:UIDocumentSaveForCreating completionHandler:^(BOOL ok) {
    CHECK(ok && self->_paper.documentState == UIDocumentStateNormal, "made");
    NSManagedObject *thing = [NSEntityDescription insertNewObjectForEntityForName:@"Thing" inManagedObjectContext:self->_paper.managedObjectContext];
    [thing setValue:@"one" forKey:@"name"];
    CHECK(self->_paper.hasUnsavedChanges, "it knows of the change");
    [self->_paper closeWithCompletionHandler:^(BOOL closed) {
      CHECK(closed && [NSFileManager.defaultManager fileExistsAtPath:[url URLByAppendingPathComponent:Paper.persistentStoreName].path], "saved and closed");
      self->_again = [[Paper alloc] initWithFileURL:url];
      [self->_again openWithCompletionHandler:^(BOOL opened) {
        NSArray *all = [self->_again.managedObjectContext executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Thing"] error:NULL];
        CHECK(opened && all.count == 1 && [[all.firstObject valueForKey:@"name"] isEqual:@"one"], "and there again");
        say(@"done Managed");
      }];
    }];
  }];
}
@end
