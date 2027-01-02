// Face ID as --biometrics and the `biometrics` command play it: enrolled, unenrolled (or enroll, unenroll), auto
// (every prompt matches), and match, nomatch, cancel, which answer the prompt that waits, or else the next one.
#import <Foundation/Foundation.h>
typedef NS_ENUM(NSInteger, ApxBiometricsResult) {
  ApxBiometricsUnenrolled,
  ApxBiometricsMatch,
  ApxBiometricsNoMatch,
  ApxBiometricsCancel,
  ApxBiometricsAppCancel,
};
BOOL ApxBiometricsEnrolled(void);
void ApxBiometricsObserve(void (^changed)(BOOL enrolled));  // once, on the thread of the command
// passcode: works without an enrolled face as well. The reply comes on any thread, later or at once.
void ApxBiometricsPrompt(id owner, BOOL passcode, void (^reply)(ApxBiometricsResult result));
void ApxBiometricsWithdraw(id owner);  // its prompts get ApxBiometricsAppCancel
ApxBiometricsResult ApxBiometricsWait(void);  // asks and waits, on the main thread with the main loop running
