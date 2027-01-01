#!/usr/bin/env python3
"""Checks what is built as SwiftUI against what apps expect of the name.

  swift/check_swiftui.py [--library FILE] [--shrink]

FILE is the object file or the library (default: build/swift/lib/SwiftUI.dylib); without one, only the sources are looked at.
It fails when
  - a name of swiftui-names.txt is not exported and swiftui-missing.txt does not have it, or has it although it is there by now: that list
    only gets shorter (--shrink takes out what is there now);
  - a type is @frozen though apps ask for its metadata with a function, or the other way round: the sources say `@frozen`, the names tell
    what apps know (3.3.1 of the design);
  - a frozen type holds an Objective-C object: apps copy such a value with swift_retain.
It counts the layouts that are still guesses. What LayoutProbe prints is compared by ../tests/layouts.py, and that
no app names a requirement of ours by the build (SwiftUI/build.py, check_app)."""
import argparse
import pathlib
import re
import subprocess
import sys

import surface

MISSING = surface.MISSING
# No app imports the metadata of these, and yet apps make or keep values of them: so they know the size.
FROZEN_BY_USE = set("""Alignment Angle AnyTransition Animation Axis Axis.Set Edge Edge.Set EventModifiers FillStyle Font.Weight GestureMask Gradient
HorizontalAlignment HorizontalEdge MatchedGeometryProperties ProposedViewSize SafeAreaRegions StrokeStyle TextAlignment ContentMode UnitPoint
VerticalAlignment VerticalEdge VerticalEdge.Set Visibility""".split())
# Apps ask for its metadata although it is frozen: a field is of a type of another library that is not (TaskPriority), so no compiler knows
# the size (TaskPriority, and BlendMode of this one). They do write its fields themselves, and our build of an app that uses it imports the same.
FROZEN_AND_ASKED = {"_TaskModifier", "_BlendModeEffect"}
# Objective-C classes, and what CoreGraphics and CoreText make: neither is a Swift object.
OBJECTIVE_C = re.compile(r"\b(?:UI(?!Int\b|Int\d)[A-Z]\w+|NS[A-Z]\w+|CA[A-Z]\w+|CG(?:Color|Path|MutablePath|Image|Context|Gradient|Font|ColorSpace)|CTFont|CFString|AnyObject|Bundle|UserDefaults)\b")
VALUES = {"UIEdgeInsets", "UIRectEdge", "NSRange", "UIUserInterfaceSizeClass", "UILayoutPriority", "NSDirectionalEdgeInsets"}


def tool(name):
    return surface.builder()[0].b.tool(name)


def exported(library):
    out = subprocess.run([tool("llvm-nm"), "--defined-only", "--extern-only", "-j", library], text=True, capture_output=True, check=True).stdout
    return set(out.split())


def types():
    """{type: (is it frozen, its fields, its kind)} of all public types, `Alert.Button` for one inside, and the set of the generic ones."""
    out, generic = {}, set()

    def walk(text, code, a, b, where):
        for u in surface.units(text, code, a, b):
            kind, name = surface.kind_name(u)
            if kind == "extension" and u.body:
                walk(text, code, *u.body, tuple(name.split(".")))
            elif kind in ("struct", "enum", "class") and u.body:
                here = where + (name,)
                if re.search(rf"\b{re.escape(name)} ?<", u.head) or ".".join(where) in generic:
                    generic.add(".".join(here))
                fields = []
                for v in surface.units(text, code, *u.body):
                    if re.search(r"\b(var|let) ", v.head) and not re.search(r"\bstatic\b", v.head) and (not v.body or "=" in v.head):
                        fields.append(code[v.first:v.end])
                    elif re.match(r"(indirect )?case\b", v.head):
                        fields.append(v.head if "indirect" not in v.head and "indirect" not in u.head else "")
                if re.search(r"\bpublic\b", u.head) or "@usableFromInline" in u.head:
                    out[".".join(here)] = ("@frozen" in u.head, " ".join(fields), kind)
                walk(text, code, *u.body, here)
    for p in surface.FOLDER.rglob("*.swift"):
        text = p.read_text()
        try:
            walk(text, surface.blank(text), 0, len(text), ())
        except ValueError as e:
            sys.exit(f"check_swiftui.py: {p.relative_to(surface.HERE)}: {e}")
    return out, generic


def known_to_apps(names):
    """What the names say: types whose metadata apps import (they know the layout), types that they ask a function for, enums with cases by name."""
    said = subprocess.run([surface.demangler()], input="\n".join(names), text=True, capture_output=True, check=True).stdout.split("\n")
    find = {"direct": re.compile(r"^type metadata for SwiftUI\.([\w.]+)$"), "asked": re.compile(r"^type metadata accessor for SwiftUI\.([\w.]+)$"),
            "cases": re.compile(r"^enum case for SwiftUI\.([\w.]+)\.\w+\(")}
    return {kind: {m[1] for s in said if (m := pattern.match(s))} for kind, pattern in find.items()}


def main():
    args = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    args.add_argument("--library")
    args.add_argument("--shrink", action="store_true")
    args = args.parse_args()
    wrong, names = [], surface.NAMES.read_text().split()
    library = pathlib.Path(args.library) if args.library else surface.HERE.parent / "build" / "swift" / "lib" / "SwiftUI.dylib"
    if args.library or library.exists():
        there = exported(library)
        listed = {line.split()[0] for line in MISSING.read_text().split("\n") if line and not line.startswith("#")} if MISSING.exists() else set()
        gone, back = [n for n in names if n not in there and n not in listed], sorted(listed & there)
        wrong += [f"not exported: {n}  {surface_name(n)}" for n in gone]
        if back and args.shrink:
            MISSING.write_text("".join(line + "\n" for line in MISSING.read_text().split("\n")[:-1] if line.split()[:1] != [] and line.split()[0] not in back))
            print(f"{MISSING.name}: {len(back)} fewer")
        elif back:
            wrong += [f"is there now, take it out of {MISSING.name} (--shrink): {n}" for n in back]
        print(f"SwiftUI: {sum(n in there for n in names)} of {len(names)} names that apps import are there, {len(listed)} are known to be missing")
    said, (ours, generic) = known_to_apps(names), types()
    for t in sorted(said["direct"] | FROZEN_BY_USE):
        if t in ours and not ours[t][0]:
            wrong.append(f"apps know the layout of {t}: it has to be @frozen")
    # The metadata of a generic type is always asked for: there the names say nothing.
    for t in sorted((said["asked"] - said["direct"] - generic | said["cases"]) - FROZEN_BY_USE - FROZEN_AND_ASKED):
        if t in ours and ours[t][0] and ours[t][2] != "class":
            wrong.append(f"apps ask for the metadata of {t}, or for its cases by name: it must not be @frozen")
    for t, (frozen, fields, kind) in sorted(ours.items()):
        if frozen and (held := set(OBJECTIVE_C.findall(re.sub(r"\([^()]*\) *(?:throws *)?->.*", "", fields))) - VALUES):
            wrong.append(f"{t} is frozen and holds {', '.join(sorted(held))}: to be put into a Swift object")
    guesses = sum(p.read_text().count("// LAYOUT: guess") for p in surface.FOLDER.rglob("*.swift"))
    print(f"SwiftUI: {len(ours)} public types, {sum(f for f, _, _ in ours.values())} of them frozen; the layouts of {guesses} are a guess until LayoutProbe has run")
    if wrong:
        sys.exit("\n".join(wrong) + f"\nswift/check_swiftui.py: {len(wrong)} things are wrong")


def surface_name(n):
    return subprocess.run([surface.demangler(), "--compact", n], text=True, capture_output=True).stdout.strip()[:200]


if __name__ == "__main__":
    main()
