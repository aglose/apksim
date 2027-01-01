// What a keyboard hands to the text besides letters: suggestions and dictated phrases. They come from the control server.
#import <UIKit/UIKit.h>
#import "../core/UIKitCore_Private.h"
#import "../layout/UIKitBridge_Private.h"

@implementation UIInputSuggestion
@end
@implementation UISmartReplySuggestion {
 @package
  NSString *_reply;
}
- (NSString *)smartReply { return _reply; }
@end
@implementation UIPhotoSearchSuggestion {
 @package
  NSArray<NSString *> *_who, *_what, *_where, *_when;
}
@synthesize whoValues = _who, whatValues = _what, whereValues = _where, whenValues = _when;
@end
@implementation UIDictationPhrase {
 @package
  NSString *_text;
  NSArray<NSString *> *_others;
}
@synthesize text = _text, alternativeInterpretations = _others;
@end

static NSString *string(const char *s) { return [NSString stringWithUTF8String:s ?: ""] ?: @""; }
static UIResponder<UITextInput> *focused(void) {
  UIResponder *r = ApxFirstResponder();
  return [r conformsToProtocol:@protocol(UITextInput)] ? (id)r : nil;
}
// dictate fail|TEXT[|OTHER...]
char *ApxDictateCommand(const char *raw) {
  NSString *line = string(raw);
  if (!line.length) return strdup("error: dictate fail|TEXT[|OTHER...]");
  UIResponder<UITextInput> *r = focused();
  if (!r) return strdup("error: no focused text input");
  NSArray<NSString *> *all = [line isEqualToString:@"fail"] ? nil : [line componentsSeparatedByString:@"|"];
  // Documented: placeholders and phrases are only for a text view and what is made from it.
  BOOL view = [r isKindOfClass:UITextView.class];
  id place = view && [r respondsToSelector:@selector(insertDictationResultPlaceholder)] && [r respondsToSelector:@selector(removeDictationResultPlaceholder:willInsertResult:)] ? r.insertDictationResultPlaceholder : nil;
  if (place && [r respondsToSelector:@selector(frameForDictationResultPlaceholder:)]) [r frameForDictationResultPlaceholder:place];
  if ([r respondsToSelector:@selector(dictationRecordingDidEnd)]) [r dictationRecordingDidEnd];
  dispatch_async(dispatch_get_main_queue(), ^{
    if (place) [r removeDictationResultPlaceholder:place willInsertResult:all != nil];
    if (!all) {
      if ([r respondsToSelector:@selector(dictationRecognitionFailed)]) [r dictationRecognitionFailed];
      return;
    }
    if (view && [r respondsToSelector:@selector(insertDictationResult:)]) {
      UIDictationPhrase *p = [(id)[UIDictationPhrase alloc] init];
      p->_text = all[0], p->_others = all.count > 1 ? [all subarrayWithRange:NSMakeRange(1, all.count - 1)] : nil;
      [r insertDictationResult:@[ p ]];
    } else apx_type_text(r, all[0]);
  });
  return strdup("ok");
}
// suggest reply TEXT, or suggest photos who=NAME[,NAME] what=... where=... when=...
char *ApxSuggestCommand(int argc, char **argv, const char *raw) {
  static const char *usage = "error: suggest reply TEXT|photos [who=A,B] [what=A] [where=A] [when=A]";
  if (argc < 3) return strdup(usage);
  UIResponder<UITextInput> *r = focused();
  if (!r) return strdup("error: no focused text input");
  UIInputSuggestion *given;
  NSString *reply = nil;
  if (!strcmp(argv[1], "reply")) {
    UISmartReplySuggestion *s = [(id)[UISmartReplySuggestion alloc] init];
    given = s, s->_reply = reply = string(raw);
  } else if (!strcmp(argv[1], "photos")) {
    UIPhotoSearchSuggestion *s = [(id)[UIPhotoSearchSuggestion alloc] init];
    s->_who = s->_what = s->_where = s->_when = @[];
    for (int i = 2; i < argc; i++) {
      char *is = strchr(argv[i], '=');
      if (!is || !is[1]) return strdup(usage);
      NSArray *values = [string(is + 1) componentsSeparatedByString:@","];
      NSString *key = [string(argv[i]) componentsSeparatedByString:@"="][0];
      if ([key isEqualToString:@"who"]) s->_who = values;
      else if ([key isEqualToString:@"what"]) s->_what = values;
      else if ([key isEqualToString:@"where"]) s->_where = values;
      else if ([key isEqualToString:@"when"]) s->_when = values;
      else return strdup(usage);
    }
    given = s;
  } else return strdup(usage);
  id d = [r isKindOfClass:UITextField.class] ? (id)((UITextField *)r).delegate : [r isKindOfClass:UITextView.class] ? (id)((UITextView *)r).delegate : nil;
  if ([r isKindOfClass:UITextField.class] && [d respondsToSelector:@selector(textField:insertInputSuggestion:)]) [d textField:(UITextField *)r insertInputSuggestion:given];
  else if ([r isKindOfClass:UITextView.class] && [d respondsToSelector:@selector(textView:insertInputSuggestion:)]) [d textView:(UITextView *)r insertInputSuggestion:given];
  else if ([r respondsToSelector:@selector(insertInputSuggestion:)]) [r insertInputSuggestion:given];
  else if (reply) apx_type_text(r, reply);  // UNDOCUMENTED: a reply that the app does not take is typed
  else return strdup("error: the app takes no suggestion there");
  return strdup("ok");
}
