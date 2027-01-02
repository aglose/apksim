#ifndef APX_CFSTRINGTOKENIZER_H
#define APX_CFSTRINGTOKENIZER_H
#include <CoreFoundation/CFLocale.h>
#include <CoreFoundation/CFString.h>
CF_EXTERN_C_BEGIN
CF_IMPLICIT_BRIDGING_ENABLED
typedef struct CF_BRIDGED_MUTABLE_TYPE(id) __CFStringTokenizer *CFStringTokenizerRef;
enum {
  kCFStringTokenizerUnitWord = 0,
  kCFStringTokenizerUnitSentence = 1,
  kCFStringTokenizerUnitParagraph = 2,
  kCFStringTokenizerUnitLineBreak = 3,
  kCFStringTokenizerUnitWordBoundary = 4,
  kCFStringTokenizerAttributeLatinTranscription = 1UL << 16,
  kCFStringTokenizerAttributeLanguage = 1UL << 17,
};
typedef CF_OPTIONS(CFOptionFlags, CFStringTokenizerTokenType) {
  kCFStringTokenizerTokenNone = 0,
  kCFStringTokenizerTokenNormal = 1UL << 0,
  kCFStringTokenizerTokenHasSubTokensMask = 1UL << 1,
  kCFStringTokenizerTokenHasDerivedSubTokensMask = 1UL << 2,
  kCFStringTokenizerTokenHasHasNumbersMask = 1UL << 3,
  kCFStringTokenizerTokenHasNonLettersMask = 1UL << 4,
  kCFStringTokenizerTokenIsCJWordMask = 1UL << 5,
};
CFTypeID CFStringTokenizerGetTypeID(void);
CFStringTokenizerRef CFStringTokenizerCreate(CFAllocatorRef alloc, CFStringRef string, CFRange range, CFOptionFlags options, CFLocaleRef locale);
void CFStringTokenizerSetString(CFStringTokenizerRef tokenizer, CFStringRef string, CFRange range);
CFStringTokenizerTokenType CFStringTokenizerGoToTokenAtIndex(CFStringTokenizerRef tokenizer, CFIndex index);
CFStringTokenizerTokenType CFStringTokenizerAdvanceToNextToken(CFStringTokenizerRef tokenizer);
CFRange CFStringTokenizerGetCurrentTokenRange(CFStringTokenizerRef tokenizer);
CFTypeRef CFStringTokenizerCopyCurrentTokenAttribute(CFStringTokenizerRef tokenizer, CFOptionFlags attribute);
CFStringRef CFStringTokenizerCopyBestStringLanguage(CFStringRef string, CFRange range);
CF_IMPLICIT_BRIDGING_DISABLED
CF_EXTERN_C_END
#endif
