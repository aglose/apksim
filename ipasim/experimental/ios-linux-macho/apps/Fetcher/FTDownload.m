#import "FTDownload.h"

NSString *FTStringFromByteCount(long long count) {
	return [NSByteCountFormatter stringFromByteCount:count countStyle:NSByteCountFormatterCountStyleFile];
}

@interface FTDownload ()
@property (atomic, strong, readwrite) NSProgress *progress;
@end

@implementation FTDownload

- (instancetype)initWithIdentifier:(NSString *)identifier URL:(NSURL *)URL {
	self = [super init];
	if (self) {
		_identifier = [identifier copy];
		_URL = URL;
		_fileName = URL.lastPathComponent.length > 1 ? URL.lastPathComponent : (URL.host ?: @"download");
		[self renewProgressKeepingAmount:NO];
	}
	return self;
}

- (void)renewProgressKeepingAmount:(BOOL)keep {
	NSProgress *old = keep ? self.progress : nil, *progress = [[NSProgress alloc] initWithParent:nil userInfo:nil];
	progress.kind = NSProgressKindFile;
	progress.totalUnitCount = old ? old.totalUnitCount : -1; // not known yet
	progress.completedUnitCount = old.completedUnitCount;
	self.progress = progress;
}

- (instancetype)initWithURL:(NSURL *)URL {
	return [self initWithIdentifier:NSUUID.UUID.UUIDString URL:URL];
}

- (instancetype)initWithPropertyList:(NSDictionary *)list {
	NSURL *URL = [NSURL URLWithString:list[@"url"] ?: @""];
	if (!URL || !list[@"id"]) return nil;
	self = [self initWithIdentifier:list[@"id"] URL:URL];
	if (self) {
		_fileName = [list[@"name"] copy] ?: _fileName;
		_problem = [list[@"problem"] copy];
		_resumeData = [list[@"resume"] copy];
		_progress.totalUnitCount = [list[@"total"] longLongValue];
		_progress.completedUnitCount = [list[@"done"] longLongValue];
		_state = [list[@"state"] integerValue];
		// Nothing runs any more after a launch.
		if (_state == FTDownloadStateRunning || _state == FTDownloadStateChecking) _state = FTDownloadStatePaused;
	}
	return self;
}

- (NSDictionary *)propertyList {
	NSMutableDictionary *list = [NSMutableDictionary dictionary];
	list[@"id"] = self.identifier;
	list[@"url"] = self.URL.absoluteString;
	list[@"name"] = self.fileName;
	list[@"problem"] = self.problem;
	list[@"resume"] = self.resumeData;
	list[@"total"] = @(self.progress.totalUnitCount);
	list[@"done"] = @(self.progress.completedUnitCount);
	list[@"state"] = @(self.state);
	return list;
}

- (NSString *)expectedDigest {
	NSString *fragment = self.URL.fragment.lowercaseString;
	return [fragment hasPrefix:@"sha256="] ? [fragment substringFromIndex:7] : nil;
}

- (NSString *)amountText {
	int64_t done = self.progress.completedUnitCount, total = self.progress.totalUnitCount;
	if (total <= 0) return FTStringFromByteCount(done);
	return [NSString stringWithFormat:NSLocalizedString(@"%@ of %@", @"bytes loaded, bytes in all"), FTStringFromByteCount(done), FTStringFromByteCount(total)];
}

- (NSString *)statusText {
	switch (self.state) {
		case FTDownloadStateWaiting:
			return NSLocalizedString(@"Waiting", nil);
		case FTDownloadStateRunning:
			return self.progress.completedUnitCount > 0 ? [self amountText] : NSLocalizedString(@"Connecting\u2026", nil);
		case FTDownloadStatePaused:
			return [NSString stringWithFormat:NSLocalizedString(@"Paused at %@", nil), [self amountText]];
		case FTDownloadStateChecking:
			return NSLocalizedString(@"Checking\u2026", nil);
		case FTDownloadStateFinished: {
			NSString *size = FTStringFromByteCount(self.progress.completedUnitCount);
			return self.expectedDigest ? [size stringByAppendingString:NSLocalizedString(@", checksum verified", nil)] : size;
		}
		case FTDownloadStateFailed:
			return self.problem ?: NSLocalizedString(@"Failed", nil);
	}
}

- (NSString *)description {
	return [NSString stringWithFormat:@"<%@: %p; %@; state = %ld; %.0f%%>", self.class, self, self.fileName, (long)self.state, self.progress.fractionCompleted * 100];
}

@end
