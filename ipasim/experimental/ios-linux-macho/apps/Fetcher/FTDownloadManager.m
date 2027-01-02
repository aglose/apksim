#import "FTDownloadManager.h"
#import "FTDigest.h"

NSNotificationName const FTDownloadsDidChangeNotification = @"FTDownloadsDidChangeNotification";

static const NSUInteger FTMaxRunning = 2;

@interface FTDownloadManager () <NSURLSessionDownloadDelegate>
@end

@implementation FTDownloadManager {
	NSMutableArray<FTDownload *> *_downloads;
	NSMutableDictionary<NSString *, NSURLSessionDownloadTask *> *_tasks;	// by the download's identifier
	NSMutableSet<NSString *> *_suspended;	// were running when the app went away
	NSMutableSet<NSString *> *_pausing;	// paused, but the resume data is not here yet
	NSURLSession *_session;
	NSURL *_support;
	dispatch_source_t _saveTimer;
	BOOL _busy;
}

+ (FTDownloadManager *)defaultManager {
	static FTDownloadManager *manager;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		manager = [[FTDownloadManager alloc] init];
	});
	return manager;
}

- (instancetype)init {
	self = [super init];
	if (self) {
		NSFileManager *files = NSFileManager.defaultManager;
		NSURL *documents = [files URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
		_folder = [documents URLByAppendingPathComponent:@"Downloads" isDirectory:YES];
		_support = [files URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
		for (NSURL *folder in @[_folder, _support]) {
			NSError *error;
			if (![files createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&error]) NSLog(@"Fetcher: %@", error);
		}

		NSArray *saved = [NSArray arrayWithContentsOfURL:[self listURL]];
		_downloads = [NSMutableArray array];
		for (NSDictionary *entry in saved) {
			FTDownload *download = [[FTDownload alloc] initWithPropertyList:entry];
			if (download) [_downloads addObject:download];
		}
		_tasks = [NSMutableDictionary dictionary];
		_suspended = [NSMutableSet set];
		_pausing = [NSMutableSet set];
		_overallProgress = [NSProgress discreteProgressWithTotalUnitCount:0];

		NSOperationQueue *queue = [[NSOperationQueue alloc] init];
		queue.name = @"Downloads";
		queue.maxConcurrentOperationCount = 1;
		_session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.defaultSessionConfiguration delegate:self delegateQueue:queue];
		dispatch_async(dispatch_get_main_queue(), ^{
			[self startWaiting];
		});
	}
	return self;
}

- (NSArray<FTDownload *> *)downloads {
	return [_downloads copy];
}

- (NSUInteger)countOfState:(FTDownloadState)state {
	NSIndexSet *found = [_downloads indexesOfObjectsPassingTest:^BOOL(FTDownload *download, NSUInteger i, BOOL *stop) {
		return download.state == state;
	}];
	return found.count;
}

- (NSUInteger)activeCount {
	return [self countOfState:FTDownloadStateWaiting] + [self countOfState:FTDownloadStateRunning] + [self countOfState:FTDownloadStateChecking];
}

#pragma mark - The saved list

- (NSURL *)listURL {
	return [_support URLByAppendingPathComponent:@"Downloads.plist"];
}

- (void)save {
	NSArray *list = [_downloads valueForKey:@"propertyList"];
	if (![list writeToURL:[self listURL] atomically:YES]) NSLog(@"Fetcher: the list could not be saved");
}

/// States change in bursts: saves once, a moment after the last change.
- (void)didChange {
	NSAssert(NSThread.isMainThread, @"the list belongs to the main thread");
	if (!_saveTimer) {
		_saveTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
		dispatch_source_set_event_handler(_saveTimer, ^{
			[self save];
		});
		dispatch_resume(_saveTimer);
	}
	dispatch_source_set_timer(_saveTimer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), DISPATCH_TIME_FOREVER, NSEC_PER_SEC / 20);
	[NSNotificationCenter.defaultCenter postNotificationName:FTDownloadsDidChangeNotification object:self];
}

#pragma mark - Commands

- (void)addURL:(NSURL *)URL {
	[_downloads insertObject:[[FTDownload alloc] initWithURL:URL] atIndex:0];
	[self startWaiting];
}

- (void)startWaiting {
	if (self.activeCount > 0 && !_busy) {
		[self willChangeValueForKey:@"overallProgress"];
		_overallProgress = [NSProgress discreteProgressWithTotalUnitCount:0]; // a new batch
		[self didChangeValueForKey:@"overallProgress"];
	}
	// The oldest is at the end.
	for (FTDownload *download in _downloads.reverseObjectEnumerator) {
		if ([self countOfState:FTDownloadStateRunning] >= FTMaxRunning) break;
		if (download.state == FTDownloadStateWaiting && ![_pausing containsObject:download.identifier]) [self start:download];
	}
	_busy = self.activeCount > 0;
	[self didChange];
}

- (void)start:(FTDownload *)download {
	NSURLSessionDownloadTask *task;
	[download renewProgressKeepingAmount:download.resumeData != nil];
	if (download.resumeData) {
		task = [_session downloadTaskWithResumeData:download.resumeData];
		download.resumeData = nil;
	} else {
		task = [_session downloadTaskWithURL:download.URL];
	}
	task.taskDescription = download.identifier;
	_tasks[download.identifier] = task;
	_overallProgress.totalUnitCount += 100;
	[_overallProgress addChild:download.progress withPendingUnitCount:100];
	download.problem = nil;
	download.state = FTDownloadStateRunning;
	[task resume];
}

- (void)pause:(FTDownload *)download {
	[self pause:download completion:nil];
}

- (void)pause:(FTDownload *)download completion:(dispatch_block_t)completion {
	NSURLSessionDownloadTask *task = _tasks[download.identifier];
	[_tasks removeObjectForKey:download.identifier];
	if (task) [_pausing addObject:download.identifier];
	if (download.state == FTDownloadStateWaiting || download.state == FTDownloadStateRunning) download.state = FTDownloadStatePaused;
	[self startWaiting];
	if (!task) {
		if (completion) completion();
		return;
	}
	[task cancelByProducingResumeData:^(NSData *resumeData) {
		dispatch_async(dispatch_get_main_queue(), ^{
			// nil when the server cannot continue a transfer: it starts again from the beginning then.
			download.resumeData = resumeData;
			[self->_pausing removeObject:download.identifier];
			[self startWaiting]; // it may have been resumed in the meantime
			if (completion) completion();
		});
	}];
}

- (void)resume:(FTDownload *)download {
	if (download.state != FTDownloadStatePaused && download.state != FTDownloadStateFailed) return;
	download.state = FTDownloadStateWaiting;
	[self startWaiting];
}

- (void)remove:(FTDownload *)download {
	[_tasks[download.identifier] cancel];
	[_tasks removeObjectForKey:download.identifier];
	[_downloads removeObject:download];
	[self startWaiting];
}

- (void)removeFinished {
	[_downloads filterUsingPredicate:[NSPredicate predicateWithFormat:@"state != %ld", (long)FTDownloadStateFinished]];
	[self didChange];
}

- (void)suspendWithCompletion:(void (^)(void))completion {
	dispatch_group_t group = dispatch_group_create();
	for (FTDownload *download in self.downloads) {
		if (download.state != FTDownloadStateRunning && download.state != FTDownloadStateWaiting) continue;
		[_suspended addObject:download.identifier];
		if (download.state == FTDownloadStateWaiting) download.state = FTDownloadStatePaused; // before its turn comes
	}
	for (FTDownload *download in self.downloads) {
		if (download.state != FTDownloadStateRunning) continue;
		dispatch_group_enter(group);
		[self pause:download completion:^{
			dispatch_group_leave(group);
		}];
	}
	dispatch_group_notify(group, dispatch_get_main_queue(), ^{
		[self save];
		completion();
	});
}

- (void)wake {
	for (FTDownload *download in _downloads) {
		if ([_suspended containsObject:download.identifier] && download.state == FTDownloadStatePaused) download.state = FTDownloadStateWaiting;
	}
	[_suspended removeAllObjects];
	[self startWaiting];
}

#pragma mark - Transfers (on the session's queue)

/// The download a task works for; nil when it was paused or removed meanwhile.
- (FTDownload *)downloadForTask:(NSURLSessionTask *)task {
	__block FTDownload *found;
	dispatch_sync(dispatch_get_main_queue(), ^{
		for (FTDownload *download in self->_downloads) {
			if (self->_tasks[download.identifier] == task) found = download;
		}
	});
	return found;
}

- (void)download:(FTDownload *)download didEndInState:(FTDownloadState)state problem:(NSString *)problem {
	dispatch_async(dispatch_get_main_queue(), ^{
		download.problem = problem;
		download.state = state;
		[self->_tasks removeObjectForKey:download.identifier];
		[self startWaiting];
	});
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didWriteData:(int64_t)written totalBytesWritten:(int64_t)total totalBytesExpectedToWrite:(int64_t)expected {
	FTDownload *download = [self downloadForTask:task];
	if (download.progress.totalUnitCount != expected) download.progress.totalUnitCount = expected; // -1 when the server does not tell
	download.progress.completedUnitCount = total;
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didResumeAtOffset:(int64_t)offset expectedTotalBytes:(int64_t)expected {
	FTDownload *download = [self downloadForTask:task];
	download.progress.totalUnitCount = expected;
	download.progress.completedUnitCount = offset;
}

- (NSURL *)freeURLForName:(NSString *)name {
	NSString *base = name.stringByDeletingPathExtension, *extension = name.pathExtension;
	NSURL *URL = [_folder URLByAppendingPathComponent:name];
	for (NSUInteger n = 2; [URL checkResourceIsReachableAndReturnError:NULL]; n++) {
		NSString *next = [NSString stringWithFormat:@"%@ %lu", base, (unsigned long)n];
		URL = [_folder URLByAppendingPathComponent:extension.length ? [next stringByAppendingPathExtension:extension] : next];
	}
	return URL;
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didFinishDownloadingToURL:(NSURL *)location {
	FTDownload *download = [self downloadForTask:task];
	if (!download) return;
	NSInteger status = [task.response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)task.response).statusCode : 200;
	if (status >= 400) { // the error page came, not the file
		[self download:download didEndInState:FTDownloadStateFailed problem:[NSString stringWithFormat:NSLocalizedString(@"The server answered with error %ld", nil), (long)status]];
		return;
	}
	NSFileManager *files = NSFileManager.defaultManager;
	NSError *error;
	if (download.expectedDigest) {
		download.state = FTDownloadStateChecking;
		NSString *digest = FTDigestOfFile(location, &error);
		if (![digest isEqualToString:download.expectedDigest]) {
			[self download:download didEndInState:FTDownloadStateFailed problem:NSLocalizedString(@"The checksum does not match", nil)];
			return;
		}
	}
	// The temporary file is gone when this method returns: move it now.
	NSURL *target = [self freeURLForName:task.response.suggestedFilename ?: download.fileName];
	if (![files moveItemAtURL:location toURL:target error:&error]) {
		[self download:download didEndInState:FTDownloadStateFailed problem:error.localizedDescription];
		return;
	}
	unsigned long long size = [files attributesOfItemAtPath:target.path error:NULL].fileSize;
	download.fileName = target.lastPathComponent;
	download.progress.totalUnitCount = (int64_t)size;
	download.progress.completedUnitCount = (int64_t)size;
	[self download:download didEndInState:FTDownloadStateFinished problem:nil];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
	FTDownload *download = error ? [self downloadForTask:task] : nil;
	if (!download) return;
	download.resumeData = error.userInfo[NSURLSessionDownloadTaskResumeData];
	[self download:download didEndInState:FTDownloadStateFailed problem:error.localizedDescription];
}

@end
