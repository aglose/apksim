#import <CoreHaptics/CoreHaptics.h>
#import <MediaPlayer/MediaPlayer.h>
#import <PassKit/PassKit.h>
#include <assert.h>
#include <stdio.h>

static void haptics(void) {
  assert(![CHHapticEngine capabilitiesForHardware].supportsHaptics);
  NSError *error = nil;
  CHHapticEngine *engine = [[CHHapticEngine alloc] initAndReturnError:&error];
  assert(!engine && [error.domain isEqual:CoreHapticsErrorDomain] && error.code == CHHapticErrorCodeNotSupported);
  CHHapticEventParameter *intensity =
      [[CHHapticEventParameter alloc] initWithParameterID:CHHapticEventParameterIDHapticIntensity value:0.25f];
  CHHapticEvent *event = [[CHHapticEvent alloc] initWithEventType:CHHapticEventTypeHapticContinuous
                                                     parameters:@[intensity] relativeTime:0.5 duration:0.75];
  assert(event.eventParameters.firstObject.value == 0.25f);
  CHHapticPattern *pattern = [[CHHapticPattern alloc] initWithEvents:@[event] parameters:@[] error:NULL];
  assert(pattern.duration == 1.25);
  NSDictionary *ahap = @{@"Version":@1.0, @"Pattern":@[
    @{@"Event":@{@"Time":@0.0, @"EventType":@"HapticTransient", @"EventParameters":@[@{@"ParameterID":@"HapticIntensity", @"ParameterValue":@0.5}]}},
    @{@"ParameterCurve":@{@"ParameterID":@"HapticIntensityControl", @"Time":@1.0, @"ParameterCurveControlPoints":@[@{@"Time":@2.0, @"ParameterValue":@1.0}]}}]};
  pattern = [[CHHapticPattern alloc] initWithDictionary:ahap error:&error];
  assert(pattern.duration == 3 && [[pattern exportDictionaryAndReturnError:NULL] isEqual:ahap]);
  assert(![[CHHapticPattern alloc] initWithDictionary:@{@"Pattern":@"none"} error:&error] && error);
}

static void media(void) {
  MPNowPlayingInfoCenter *info = [MPNowPlayingInfoCenter defaultCenter];
  NSMutableDictionary *values = [NSMutableDictionary dictionary];
  values[MPMediaItemPropertyTitle] = @"Sample";
  info.nowPlayingInfo = values;
  [values removeAllObjects];
  assert([[MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo[@"title"] isEqual:@"Sample"]);
  info.nowPlayingInfo = nil;
  MPRemoteCommandCenter *commands = [MPRemoteCommandCenter sharedCommandCenter];
  commands.skipForwardCommand.preferredIntervals = @[@30];
  assert([[MPRemoteCommandCenter sharedCommandCenter].skipForwardCommand.preferredIntervals.firstObject intValue] == 30);
  commands.likeCommand.active = YES;
  commands.likeCommand.localizedTitle = @"Like";
  commands.ratingCommand.maximumRating = 5;
  commands.changeRepeatModeCommand.currentRepeatType = MPRepeatTypeAll;
  commands.changeShuffleModeCommand.currentShuffleType = MPShuffleTypeItems;
  assert(commands.likeCommand.isActive && !commands.dislikeCommand.isActive);
  MPRemoteCommand *play = commands.playCommand;
  assert(play && play != commands.pauseCommand);
  id token = [play addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *event) {
    assert(0);
  }];
  assert(token);
  [play removeTarget:token];
  [play removeTarget:nil];
}

static void payments(void) {
  assert(![PKPaymentAuthorizationController canMakePayments]);
  PKPaymentRequest *request = [PKPaymentRequest new];
  request.supportedNetworks = @[PKPaymentNetworkAmex, PKPaymentNetworkVisa];
  assert([request.supportedNetworks.firstObject isEqual:@"AmEx"]);
  assert(![PKPaymentAuthorizationViewController canMakePaymentsUsingNetworks:request.supportedNetworks]);
  PKRecurringPaymentSummaryItem *item = [PKRecurringPaymentSummaryItem summaryItemWithLabel:@"Subscription"
                                                                                     amount:NSDecimalNumber.one];
  item.intervalUnit = NSCalendarUnitMonth;
  item.intervalCount = 1;
  request.paymentSummaryItems = @[item];
  assert([request.paymentSummaryItems.firstObject.label isEqual:@"Subscription"]);
  PKPaymentAuthorizationController *controller = [[PKPaymentAuthorizationController alloc] initWithPaymentRequest:request];
  __block BOOL finished = NO;
  [controller presentWithCompletion:^(BOOL success) {
    assert(!success);
    finished = YES;
  }];
  assert(!finished);
  // A button on a screen has a size and answers.
  PKPaymentButton *button = [PKPaymentButton buttonWithType:PKPaymentButtonTypeBuy style:PKPaymentButtonStyleBlack];
  assert(button.enabled && button.intrinsicContentSize.width >= 100 && button.intrinsicContentSize.height > 0);
  while (!finished) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, true);
}

int main(void) {
  @autoreleasepool {
    haptics();
    media();
    payments();
    puts("Device services OK");
  }
  return 0;
}
