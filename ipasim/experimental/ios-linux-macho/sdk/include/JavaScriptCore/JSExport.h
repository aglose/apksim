#ifndef APX_JSEXPORT_H
#define APX_JSEXPORT_H
#include <JavaScriptCore/JavaScript.h>
#if defined(__OBJC__) && JSC_OBJC_API_ENABLED
@protocol JSExport
@end
// Exports a method with at least one argument as PropertyName. An optional second method beside it carries the name. How it is written down
// is not documented, and this form is our own: an app that was built with Apple's SDK has another one (javascriptcore/README.md, "JSExportAs").
#define JSExportAs(PropertyName, Selector) \
  @optional Selector _apxExportedAs_##PropertyName:(id)unused; \
  @required Selector
#endif
#endif
