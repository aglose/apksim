#import "FTPreviewViewController.h"
#import "FTDigest.h"
#import "FTDownload.h"

static const NSUInteger FTMaxTextLength = 200 * 1024, FTMaxDumpLength = 1024;

@implementation FTPreviewViewController {
	NSURL *_file;
	UITextView *_textView;
	UILabel *_sizeLabel, *_digestLabel;
}

- (instancetype)initWithFile:(NSURL *)file {
	self = [super initWithNibName:nil bundle:nil];
	if (self) {
		_file = file;
		self.title = file.lastPathComponent;
		self.hidesBottomBarWhenPushed = YES;
	}
	return self;
}

/// 00000000  62 69 6e 61 72 79 00 01                          |binary..|
static NSString *FTHexDump(NSData *data) {
	NSMutableString *dump = [NSMutableString string];
	const uint8_t *bytes = data.bytes;
	for (NSUInteger line = 0; line < data.length; line += 8) {
		NSMutableString *hex = [NSMutableString string], *text = [NSMutableString string];
		for (NSUInteger i = line; i < MIN(line + 8, data.length); i++) {
			[hex appendFormat:@"%02x ", bytes[i]];
			[text appendFormat:@"%c", isprint(bytes[i]) ? bytes[i] : '.'];
		}
		[dump appendFormat:@"%06lx  %@ %@\n", (unsigned long)line, [hex stringByPaddingToLength:24 withString:@" " startingAtIndex:0], text];
	}
	return dump;
}

/// nil for what is not text.
static NSString *FTTextOfData(NSData *data) {
	if (memchr(data.bytes, 0, data.length)) return nil;
	NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
	return text ?: [[NSString alloc] initWithData:data encoding:NSWindowsCP1252StringEncoding];
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.backgroundColor = UIColor.systemBackgroundColor;
	_textView = [[UITextView alloc] init];
	_textView.editable = NO;
	_textView.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
	_textView.textContainerInset = UIEdgeInsetsMake(12, 12, 12, 12);
	_textView.accessibilityIdentifier = @"preview";
	_sizeLabel = [[UILabel alloc] init];
	_sizeLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
	_digestLabel = [[UILabel alloc] init];
	_digestLabel.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
	_digestLabel.textColor = UIColor.secondaryLabelColor;
	_digestLabel.numberOfLines = 0;
	_digestLabel.text = NSLocalizedString(@"SHA-256: \u2026", nil);
	UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[_textView, _sizeLabel, _digestLabel]];
	stack.axis = UILayoutConstraintAxisVertical;
	stack.spacing = 6;
	stack.translatesAutoresizingMaskIntoConstraints = NO;
	stack.layoutMarginsRelativeArrangement = YES;
	stack.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(0, 16, 12, 16);
	[self.view addSubview:stack];
	UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
	[NSLayoutConstraint activateConstraints:@[
		[stack.topAnchor constraintEqualToAnchor:safe.topAnchor],
		[stack.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
		[stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
		[stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
	]];
	UIBarButtonItem *share = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction target:self action:@selector(share:)];
	self.navigationItem.rightBarButtonItem = share;
	[self load];
}

- (void)load {
	NSURL *file = _file;
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		NSError *error;
		NSFileHandle *handle = [NSFileHandle fileHandleForReadingFromURL:file error:&error];
		NSData *start = [handle readDataOfLength:FTMaxTextLength];
		unsigned long long size = [handle seekToEndOfFile];
		[handle closeFile];
		NSString *text = handle ? FTTextOfData(start) : error.localizedDescription;
		BOOL binary = text == nil;
		if (binary) text = FTHexDump([start subdataWithRange:NSMakeRange(0, MIN(start.length, FTMaxDumpLength))]);
		dispatch_async(dispatch_get_main_queue(), ^{
			if (binary) self->_textView.font = [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];
			self->_textView.text = text;
			self->_sizeLabel.text = FTStringFromByteCount((long long)size);
		});
	});
	[FTFileInspector.sharedInspector digestOfFile:file completion:^(NSString *digest) {
		self->_digestLabel.text = digest ? [@"SHA-256: " stringByAppendingString:digest] : NSLocalizedString(@"SHA-256: unknown", nil);
	}];
}

- (void)share:(UIBarButtonItem *)sender {
	UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[_file] applicationActivities:nil];
	activity.popoverPresentationController.barButtonItem = sender;
	[self presentViewController:activity animated:YES completion:nil];
}

@end
