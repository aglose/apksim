#ifndef APX_URLSESSION_PRIVATE_H
#define APX_URLSESSION_PRIVATE_H
#import "URLLoading_Private.h"
#include "../../../runtime/apx.h"

@interface NSURLSession ()
- (BOOL)_apxIsShared;
- (Class)_apxProtocolClassForTask:(NSURLSessionTask *)task;
// Runs the task on a thread of its own once its host has a connection free.
- (void)_apxStart:(NSURLSessionTask *)task;
- (void)_apxConnectionFreed:(NSURLSessionTask *)task;
// Around the last call about a task. Once no task is left and no last call runs, an invalidated session tells its delegate.
- (void)_apxTasksFinish:(NSArray<NSURLSessionTask *> *)tasks;  // the session does not list them any more
- (void)_apxTaskEnded;
- (void)_apxAdopt:(NSURLSessionTask *)task;  // gives it the next identifier
- (id)_apxTask:(Class)cls request:(NSURLRequest *)request handler:(id)handler;
- (void)_apxInvalidated;                      // tells the delegate, once no task is left
- (void)_apxEnqueue:(dispatch_block_t)block;  // on the delegate queue; a task has its own
- (NSURLSessionConfiguration *)_apxConfig;    // the session's own, not a copy
// Which open connections serve its requests when the delegate hears of certificates: a number of its own, as sessions
// share none of these on iOS, unless it was given one. 0 is what everybody shares, where nobody is asked.
- (int64_t)_apxConnections;
- (void)_apxSetConnections:(int64_t)number;
// The same for requests that ask this delegate alone: what one has let in says nothing about what another would.
- (int64_t)_apxConnectionsOf:(id)delegate;
// The Authorization header that a protection space on this origin accepted before.
- (NSURLCredential *)_apxCredentialForOrigin:(NSString *)origin;
- (void)_apxSetCredential:(NSURLCredential *)credential forOrigin:(NSString *)origin;
@end

enum { APXTaskData, APXTaskUpload, APXTaskDownload };

@interface NSURLSessionTask () {
 @package
  NSUInteger _identifier;
  NSURLSession *_session;
  NSString *_hostKey;  // while it holds a connection or waits for one
}
- (instancetype)_initApxWithSession:(NSURLSession *)session request:(NSURLRequest *)request handler:(id)handler;
- (void)_apxSetUploadData:(NSData *)data file:(NSURL *)file streamed:(BOOL)streamed;
- (void)_apxSetResume:(NSDictionary *)info;
- (void)_apxRun;  // on a worker thread
// For a subclass with a load of its own.
- (BOOL)_apxBegins;  // NO: it is over already; else a cancel leaves the end to the worker from now on
- (BOOL)_apxCommits;  // NO: it was cancelled; else no cancel counts any more
// Starts a task that is another class's own affair: apps replace -resume to see the tasks they made, and only those.
- (void)_apxResume;
// What is a web socket's own way: the transfer itself, and its end.
- (int)_apxTransfer:(const ApxHttpRequest *)q stream:(const ApxHttpStream *)s cancelled:(volatile int *)cancelled text:(char *)text capacity:(size_t)cap;
- (void)_apxFinish:(NSError *)error;
- (NSError *)_apxErrorFor:(NSError *)error resumeData:(NSData *)resume;
- (BOOL)_apxWasCancelled;
- (void)_apxSetCurrent:(NSURLRequest *)request;
- (id)_apxDelegateFor:(SEL)method;
- (void)_apxEnqueue:(dispatch_block_t)block;  // on the delegate queue, after what the task put there before
@end

@interface NSURLSessionStreamTask ()
- (void)_apxSetHost:(NSString *)host port:(NSInteger)port;
@end

@interface NSURLSessionTaskTransactionMetrics () {
 @package
  NSURLRequest *_request;
  NSURLResponse *_response;
  NSDate *_start, *_firstByte, *_end;
  BOOL _fromCache;
  int64_t _sent, _received;
}
@end
@interface NSURLSessionTaskMetrics () {
 @package
  NSMutableArray<NSURLSessionTaskTransactionMetrics *> *_all;
  NSDate *_created;
}
@end
#endif
