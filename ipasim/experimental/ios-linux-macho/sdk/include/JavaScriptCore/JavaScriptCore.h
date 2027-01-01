#ifndef APX_JAVASCRIPTCORE_H
#define APX_JAVASCRIPTCORE_H
// JavaScriptCore as Apple documents it, over QuickJS-ng: ../../../javascriptcore/README.md.
#include <JavaScriptCore/JavaScript.h>
#include <JavaScriptCore/JSStringRefCF.h>
#if defined(__OBJC__) && JSC_OBJC_API_ENABLED
#import <JavaScriptCore/JSContext.h>
#import <JavaScriptCore/JSValue.h>
#import <JavaScriptCore/JSManagedValue.h>
#import <JavaScriptCore/JSVirtualMachine.h>
#import <JavaScriptCore/JSExport.h>
#endif
#endif
