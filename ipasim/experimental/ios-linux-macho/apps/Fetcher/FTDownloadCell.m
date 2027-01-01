#import "FTDownloadCell.h"

static void *FTStateContext = &FTStateContext;
static void *FTProgressContext = &FTProgressContext;

@implementation FTDownloadCell {
	UILabel *_nameLabel, *_statusLabel;
	UIProgressView *_progressView;
	UIButton *_button;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
	self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
	if (self) {
		_nameLabel = [[UILabel alloc] init];
		_nameLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
		_nameLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
		_statusLabel = [[UILabel alloc] init];
		_statusLabel.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightRegular];
		_statusLabel.textColor = UIColor.secondaryLabelColor;
		_progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
		_button = [UIButton buttonWithType:UIButtonTypeSystem];
		[_button addTarget:self action:@selector(buttonTapped) forControlEvents:UIControlEventTouchUpInside];
		for (UIView *view in @[_nameLabel, _statusLabel, _progressView, _button]) [self.contentView addSubview:view];
	}
	return self;
}

- (void)dealloc {
	self.download = nil;
}

- (void)prepareForReuse {
	[super prepareForReuse];
	self.download = nil;
	self.buttonHandler = nil;
}

- (void)layoutSubviews {
	[super layoutSubviews];
	CGRect area = UIEdgeInsetsInsetRect(self.contentView.bounds, UIEdgeInsetsMake(10, 16, 10, 8));
	CGFloat side = 44, width = CGRectGetWidth(area) - side - 8;
	_nameLabel.frame = CGRectMake(CGRectGetMinX(area), CGRectGetMinY(area), width, 22);
	_statusLabel.frame = CGRectMake(CGRectGetMinX(area), CGRectGetMinY(area) + 24, width, 18);
	_progressView.frame = CGRectMake(CGRectGetMinX(area), CGRectGetMinY(area) + 48, width, 4);
	_button.frame = CGRectMake(CGRectGetMaxX(area) - side, CGRectGetMidY(self.contentView.bounds) - side / 2, side, side);
}

- (void)setDownload:(FTDownload *)download {
	if (download == _download) return;
	[_download removeObserver:self forKeyPath:@"state" context:FTStateContext];
	[_download removeObserver:self forKeyPath:@"progress.fractionCompleted" context:FTProgressContext];
	_download = download;
	[_download addObserver:self forKeyPath:@"state" options:NSKeyValueObservingOptionInitial context:FTStateContext];
	[_download addObserver:self forKeyPath:@"progress.fractionCompleted" options:NSKeyValueObservingOptionNew context:FTProgressContext];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary<NSKeyValueChangeKey, id> *)change context:(void *)context {
	if (context != FTStateContext && context != FTProgressContext) {
		[super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
		return;
	}
	if (NSThread.isMainThread) {
		[self showDownload];
	} else {
		__weak FTDownloadCell *weakSelf = self;
		dispatch_async(dispatch_get_main_queue(), ^{
			if (weakSelf.download == object) [weakSelf showDownload];
		});
	}
}

- (void)showDownload {
	FTDownload *download = self.download;
	FTDownloadState state = download.state;
	_nameLabel.text = download.fileName;
	_statusLabel.text = download.statusText;
	_statusLabel.textColor = state == FTDownloadStateFailed ? UIColor.systemRedColor : UIColor.secondaryLabelColor;
	_progressView.hidden = state == FTDownloadStateFinished || state == FTDownloadStateFailed;
	[_progressView setProgress:(float)download.progress.fractionCompleted animated:self.window != nil && state == FTDownloadStateRunning];
	_progressView.progressTintColor = state == FTDownloadStatePaused ? UIColor.systemGrayColor : nil;

	NSString *symbol = nil, *label = nil;
	switch (state) {
		case FTDownloadStateWaiting:
		case FTDownloadStateRunning:
			symbol = @"pause.circle";
			label = NSLocalizedString(@"Pause", nil);
			break;
		case FTDownloadStatePaused:
			symbol = @"play.circle";
			label = NSLocalizedString(@"Resume", nil);
			break;
		case FTDownloadStateFailed:
			symbol = @"arrow.clockwise.circle";
			label = NSLocalizedString(@"Retry", nil);
			break;
		case FTDownloadStateChecking:
		case FTDownloadStateFinished:
			break;
	}
	_button.hidden = symbol == nil;
	[_button setImage:symbol ? [UIImage systemImageNamed:symbol] : nil forState:UIControlStateNormal];
	_button.accessibilityLabel = label ? [NSString stringWithFormat:@"%@ %@", label, download.fileName] : nil;
	self.accessoryType = state == FTDownloadStateFinished ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
}

- (void)buttonTapped {
	if (self.buttonHandler) self.buttonHandler(self.download);
}

@end
