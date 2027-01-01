#!/usr/bin/env python3
"""Compares the SDK's headers with what the frameworks implement: `tests/headers.py` after `build.py frameworks`.

A method that a header declares needs an implementation. And a private method of a public class has to have `apx` in its name
(`_apxLayOut`, or `_initApx...`, which ARC takes for an initializer): an app's subclass or category with the same selector would
take its place, as an app's -layoutSegments once did in UISegmentedControl.
Each header has to compile alone, as it may be the only one that a file includes. And no two places may declare the same
protocol, category or macro: what is added to one of them later would be missing where the other is read first. (clang does
not tell of a function, constant or type that is declared twice, nor of a method in a class and in its category.)
"""
import collections
import concurrent.futures
import os
import pathlib
import re
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent.parent
OUT = pathlib.Path(os.environ.get("APKSIM_IOS_BUILD", HERE / "build"))
LLVM = "/usr/lib/llvm-18/bin/"
SDK = HERE / "sdk" / "include"
PARTS = ("frameworks", "javascriptcore")  # of the kit, and in a library of its own
# Called by the Objective-C runtime, by Swift's library or by compiled code, or Apple's own names that frameworks, old nibs and many apps use.
KNOWN = {".cxx_destruct", "_tryRetain", "rangeCount", "_indexOfRangeContainingIndex:", "getObjects:count:", "newTaggedNSStringWithASCIIBytes_:length_:", "_fastCStringContents:", "_fastCharacterContents",
         "_cfTypeID", "attributedMessage", "setAttributedMessage:", "titleTextColor",
         "setTitleTextColor:", "_isTransitioning", "_setTabBar:", "_setNavigationBar:", "_clearButton",
         "_setCancelButtonText:", "imageTintColor", "setImageTintColor:", "highlightsToday", "setHighlightsToday:",
         "statusBar", "statusBarWindow", "textInputTraits", "setAccessoryActionSegueTemplate:",
         "setAccessoryActionSegueTemplateStorage:", "setSelectionSegueTemplate:", "encodedConstant",
         "setEncodedConstant:", "invokeUsingIMP:", "allWindowsIncludingInternalWindows:onlyVisibleWindows:",
         "firstResponder", "_searchBarTextField", "_setWidth:", "_setHidesShadow:", "_hidesShadow", "_backgroundView",
         "setChecked:", "setTitleTextAlignment:", "keyCommandInput", "setKeyCommandInput:", "_alertController",
         "_isPreferred", "activityItems", "setActivityItems:", "applicationActivities", "setApplicationActivities:",
         "allowFileAccessFromFileURLs", "setAllowFileAccessFromFileURLs:", "developerExtrasEnabled",
         "setDeveloperExtrasEnabled:", "allowUniversalAccessFromFileURLs", "setAllowUniversalAccessFromFileURLs:",
         "_feedbackSupportLevel",
         "initWithMachServiceName:options:"}  # documented, but for macOS alone


def headers():
    """{class: {"-selector"}}, {class: superclass}, {setters of all properties}."""
    names = re.findall(r"^module (\w+) \[system\] \{ umbrella", (SDK / "module.modulemap").read_text(), re.M)
    source = "".join(f"#import <{n}/{n}.h>\n" for n in names) + "#import <UIKit/UIGestureRecognizerSubclass.h>\n#import <CoreImage/CIFilterBuiltins.h>\n#import <SceneKit/ModelIO.h>\n#import <objc/runtime.h>\n"
    r = subprocess.run([LLVM + "clang", "-target", "arm64-apple-ios15.0", "-fblocks", "-w", "-isysroot", SDK.parent, "-isystem", SDK, "-x",
                        "objective-c", "-fsyntax-only", "-fno-color-diagnostics", "-Xclang", "-ast-dump", "-"],
                       input=source, capture_output=True, text=True)
    if r.returncode:
        sys.exit("tests/headers.py: the SDK's headers do not compile together:\n" + r.stderr[-3000:])
    declared, above, setters, cls = collections.defaultdict(set), {}, set(), None
    for line in r.stdout.splitlines():
        if m := re.match(r"[|`]-(\w+) 0x", line):
            cls = line.split()[-1] if m[1] in ("ObjCInterfaceDecl", "ObjCProtocolDecl", "ObjCCategoryDecl") else None
            if m[1] == "ObjCInterfaceDecl":
                declared[cls]
            elif cls:
                cls = "?" + cls  # a protocol, or a category until the line that names its class
        elif not cls:
            continue
        elif m := re.match(r"[| ] [|`]-(super )?ObjCInterface 0x\w+ '(\w+)'", line):
            if m[1]:
                above[cls] = m[2]
            else:
                cls = m[2]
        elif m := re.match(r"[| ] [|`]-ObjCMethodDecl .*? ([-+]) (\S+) '", line):
            declared[cls].add(m[1] + m[2])
        elif m := re.match(r"[| ] [|`]-ObjCPropertyDecl .*? (\w+) '", line):  # the kit has a setter where the headers say readonly
            setters.add(f"set{m[1][0].upper()}{m[1][1:]}:")
    return declared, above, setters


def bare_properties():
    """Properties of a category that no @implementation names: class_getProperty would not find them (CategoryProperties.m)."""
    named = {m.groups() for folder in PARTS for p in (HERE / folder).rglob("*.m") for m in re.finditer(r"@implementation\s+(\w+)\s*\(\s*(\w+)\s*\)", p.read_text())}
    return [f"@property of {m[1]} ({m[2]})" for p in sorted(SDK.rglob("*.h"))
            for m in re.finditer(r"@interface\s+(\w+)(?:<[^>]*>)?\s*\(\s*(\w+)\s*\)(.*?)@end", p.read_text(), re.S)
            if "@property" in m[3] and (m[1], m[2]) not in named]


def faults():
    """What clang says about the headers alone, and about all of them together."""
    names = sorted(p.relative_to(SDK) for p in SDK.rglob("*.h"))
    twice = ("duplicate-protocol", "duplicate-method-match", "objc-duplicate-category-definition", "macro-redefined")
    # Not -isystem, as clang is silent about such headers.
    clang = [LLVM + "clang", "-target", "arm64-apple-ios15.0", "-fblocks", "-isysroot", SDK.parent, "-I", SDK, "-fsyntax-only",
             "-Wno-everything", *(f"-Werror={w}" for w in twice), "-ferror-limit=0", "-fno-color-diagnostics"]

    def said(language, included):
        source = "".join(f"#include <{n}>\n" for n in included)
        r = subprocess.run([*clang, "-x", language, "-"], input=source, capture_output=True, text=True)
        return [s.replace(f"{SDK}/", "") for s in r.stderr.splitlines() if " error: " in s]
    c = [n for n in names if n.parts[0][0].islower()]  # the C library's, which serve C++ as well
    jobs = [(lang, [n]) for n in c for lang in ("c", "c++")] + [("objective-c", [n]) for n in names if n not in c]
    jobs += [("objective-c", names), ("objective-c++", names)]
    with concurrent.futures.ThreadPoolExecutor(int(os.environ.get("JOBS", os.cpu_count() or 2))) as pool:
        return len(names), sorted({s for found in pool.map(lambda job: said(*job), jobs) for s in found})


def same_names():
    """Classes that two of our libraries have, which an app may load together: by name only the first is found."""
    where = {}
    for library in sorted(OUT.glob("*.dylib")):
        names = subprocess.run([LLVM + "llvm-nm", "--defined-only", "-j", library], capture_output=True, text=True, check=True).stdout
        for c in set(re.findall(r"^_OBJC_CLASS_\$_(\w+)$", names, re.M)):
            where.setdefault(c, []).append(library.name)
    return sorted((c, libraries) for c, libraries in where.items() if len(libraries) > 1)


def main():
    declared, above, setters = headers()
    kit = subprocess.run([LLVM + "llvm-nm", "--defined-only", "-j", *(p for folder in PARTS for p in (OUT / folder).rglob("*.o"))], capture_output=True, text=True, check=True)
    methods = collections.defaultdict(set)
    for m in re.finditer(r"^([-+])\[(\w+)(?:\(\w*\))? (\S+)\]$", kit.stdout, re.M):
        methods[m[2]].add(m[1] + m[3])

    def implemented(cls, method):
        while cls:
            if method in methods[cls]:
                return True
            cls = above.get(cls)
        return "-" + method[1:] in methods["NSObject"]  # a class is an object as well
    public = [c for c in sorted(declared) if c[0] != "?"]
    missing = [f"{m[0]}[{c} {m[1:]}]" for c in public for m in sorted(declared[c]) if not implemented(c, m)] + bare_properties()
    said = {m[1:] for ms in declared.values() for m in ms} | setters | KNOWN
    private = [f"{m[0]}[{c} {m[1:]}]" for c in public for m in sorted(methods[c]) if m[1:] not in said and not re.match(r"[-+]_?(set_?|init(With)?)?[aA]px|\+automaticallyNotifiesObserversOf", m)]
    print(f"{len(public)} public classes with {sum(len(declared[c]) for c in public)} methods: {len(missing)} not implemented, "
          f"and {len(private)} private ones without `_apx`")
    for title, those in (("declared, not implemented", missing), ("private, without `_apx`", private)):
        print("".join(f"  {title}: {m}\n" for m in those), end="")
    count, wrong = faults()
    print(f"{count} headers: {len(wrong)} errors where one is compiled alone or two declare the same")
    print("".join(f"  {s}\n" for s in wrong), end="")
    twice = same_names()
    print("".join(f"  a class of this name is in {' and '.join(libraries)}: {c}\n" for c, libraries in twice), end="")
    return bool(missing or private or wrong or twice)


if __name__ == "__main__":
    sys.exit(main())
