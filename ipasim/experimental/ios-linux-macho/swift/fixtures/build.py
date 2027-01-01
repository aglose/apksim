#!/usr/bin/env python3
"""Builds the Swift fixture apps with Xcode, on a Mac: `build.py [--targets 15.0 17.0] [--out DIR] [NAME...]`

Each app is built for the device (arm64) in Release, optimized and stripped as an archive is, without a signature, once for every
deployment target that it can have (or else for the first iOS that has what it uses), and packed as DIR/NAME-ios15.ipa; those of DEBUG are built in Debug as well, as DIR/NAME-ios15-debug.ipa,
since such a build calls functions that an optimized one has inside. An app that does not compile does not stop the others; the exit
status is 1 then. LayoutProbe names more of the interface than any one Xcode has: what does not compile is taken out of a copy, a line
at a time, and named. The Xcode project is written anew each time (`--project-only` ends there, on any system).

Nothing of Apple's may be in the packages: one with a library beside the app (Xcode puts Swift's into apps for older systems) is
refused. That is why the Debug builds do not have the layout that Xcode 16 and later gives them by itself: all of the app's code in
NAME.debug.dylib, and a program that starts it, which has a piece of Xcode inside. `--debug-dylib` builds those of DEBUG that way too, as
DIR/NAME-ios15-debug-dylib.ipa: for the Mac that they are built on, not to be passed on.
"""
import argparse
import hashlib
import json
import pathlib
import plistlib
import re
import shutil
import subprocess
import sys
import zipfile

HERE = pathlib.Path(__file__).resolve().parent
# The first iOS that has what the app uses.
APPS = {"HelloSwift": 15, "HelloUI": 15, "SwiftCheck": 15, "Counter": 15, "Feed": 15, "Classic": 15, "Quotes": 15, "Ledger": 15,
        "Todo": 17, "Layouts": 17, "Notebook": 17, "CheckSwiftDataModel": 17, "CheckLedger": 15, "CheckCryptoKit": 15,
        "CheckSignposts": 15, "CheckWidgets": 17, "CheckUIBridges": 17, "CheckReader": 18, "CheckPDFKit": 16, "CheckTabs": 18.4, "CheckMedia": 17, "CheckCharts": 18, "CheckDeviceAudio": 15, "CheckActivities": 17, "CheckIntents": 18, "CheckStore": 15, "CheckNW": 15, "CheckCompressionSwift": 15, "LayoutProbe": 15,
        "CheckShaders": 15, "CheckEffects": 17, "CheckShaderArguments": 17, "MetalNumbers": 15,
        "ShaderMaths": 15, "ShaderTextures": 15, "ShaderSamplers": 15, "ShaderBorders": 15, "ShaderStages": 15,
        "ShaderOld": 15, "ShaderOld21": 15, "ShaderOld11": 15}
DEBUG = ("Counter", "Layouts")
PROBE = "LayoutProbe"
ANY_VERSION = ("MetalNumbers",)  # it only reads numbers, those of a newer system too

# Shaders in an older version of the language, as engines have them: one text (ShaderOld) in three ways.
METAL_FLAGS = {"ShaderOld": "-std=ios-metal1.2", "ShaderOld21": "-std=ios-metal2.1", "ShaderOld11": "-std=ios-metal1.2"}
# And for older systems, for which calls take another form. Xcode gives the compiler its own deployment target, whatever MTL_COMPILER_FLAGS say, so
# these are compiled beside it, with the flags of Flutter's public build (impeller/tools/metal_library.py). The first becomes default.metallib,
# the others iosN.metallib.
METAL_SYSTEMS = {"ShaderOld11": (11, 12, 13, 14)}


def project(folder):
    """An Xcode project with a target per app."""
    objects = {}

    def add(kind, what, /, **fields):
        key = hashlib.sha256(f"{kind} {what}".encode()).hexdigest()[:24].upper()
        objects[key] = {"isa": kind, **fields}
        return key

    def configurations(name, settings, **more):
        c = [add("XCBuildConfiguration", f"{name} {n}", name=n, buildSettings={**settings, **more.get(n, {})}) for n in ("Release", "Debug")]
        return add("XCConfigurationList", name, buildConfigurations=c, defaultConfigurationIsVisible="0", defaultConfigurationName="Release")

    targets, products, groups = [], [], []
    for app, first in APPS.items():
        files = []
        for p in sorted((copied(folder) if app == PROBE else HERE / app).glob("*.swift")):
            files.append(add("PBXFileReference", f"{app}/{p.name}", lastKnownFileType="sourcecode.swift", path=str(p), sourceTree="<absolute>"))
        for p in sorted((HERE / app).glob("*.metal")):  # shaders, which Xcode compiles into default.metallib
            files.append(add("PBXFileReference", f"{app}/{p.name}", lastKnownFileType="sourcecode.metal", path=str(p), sourceTree="<absolute>"))
        groups.append(add("PBXGroup", app, children=files, name=app, sourceTree="<group>"))
        product = add("PBXFileReference", f"{app}.app", explicitFileType="wrapper.application", includeInIndex="0", path=f"{app}.app",
                      sourceTree="BUILT_PRODUCTS_DIR")
        products.append(product)
        sources = add("PBXSourcesBuildPhase", app, buildActionMask="2147483647", runOnlyForDeploymentPostprocessing="0",
                      files=[add("PBXBuildFile", f, fileRef=f) for f in files])
        frameworks = add("PBXFrameworksBuildPhase", app, buildActionMask="2147483647", files=[], runOnlyForDeploymentPostprocessing="0")
        settings = {"PRODUCT_NAME": app, "PRODUCT_BUNDLE_IDENTIFIER": f"dev.apksim.fixtures.{app}", "GENERATE_INFOPLIST_FILE": "YES",
                    "INFOPLIST_KEY_UILaunchScreen_Generation": "YES", "INFOPLIST_KEY_UISupportedInterfaceOrientations":
                    "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight",
                    "MARKETING_VERSION": "1.0", "CURRENT_PROJECT_VERSION": "1", "TARGETED_DEVICE_FAMILY": "1,2",
                    "IPHONEOS_DEPLOYMENT_TARGET": f"{first}.0"}
        if (HERE / app / "Info.plist").exists():
            settings["INFOPLIST_FILE"] = str(HERE / app / "Info.plist")
        if app in ANY_VERSION:
            settings["OTHER_SWIFT_FLAGS"] = "$(inherited) -Xfrontend -disable-availability-checking"
        if app in METAL_FLAGS:
            settings["MTL_COMPILER_FLAGS"] = METAL_FLAGS[app]
        targets.append(add("PBXNativeTarget", app, name=app, productName=app, productType="com.apple.product-type.application",
                           productReference=product, buildPhases=[sources, frameworks], buildRules=[], dependencies=[],
                           buildConfigurationList=configurations(app, settings)))
    products = add("PBXGroup", "Products", children=products, name="Products", sourceTree="<group>")
    root = add("PBXProject", "Fixtures", attributes={"BuildIndependentTargetsInParallel": "1"}, compatibilityVersion="Xcode 14.0",
               developmentRegion="en", hasScannedForEncodings="0", knownRegions=["en", "Base"], projectDirPath="", projectRoot="",
               mainGroup=add("PBXGroup", "main", children=[*groups, products], sourceTree="<group>"), productRefGroup=products, targets=targets,
               buildConfigurationList=configurations("project", {
                   "SDKROOT": "iphoneos", "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator", "SWIFT_VERSION": "5.0",
                   "ALWAYS_SEARCH_USER_PATHS": "NO", "CLANG_ENABLE_MODULES": "YES", "DEAD_CODE_STRIPPING": "YES",
                   "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym", "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
                   "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks"},
                   Release={"SWIFT_OPTIMIZATION_LEVEL": "-O", "SWIFT_COMPILATION_MODE": "wholemodule", "ENABLE_NS_ASSERTIONS": "NO"},
                   # No library of the app's own code beside a program that starts it: that program has a piece of Xcode's in it.
                   Debug={"SWIFT_OPTIMIZATION_LEVEL": "-Onone", "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG", "GCC_OPTIMIZATION_LEVEL": "0",
                          "ENABLE_TESTABILITY": "YES", "ENABLE_DEBUG_DYLIB": "NO"}))
    out = folder / "Fixtures.xcodeproj" / "project.pbxproj"
    out.parent.mkdir(parents=True, exist_ok=True)
    data = {"archiveVersion": "1", "classes": {}, "objectVersion": "56", "objects": objects, "rootObject": root}
    out.write_text("// !$*UTF8*$!\n" + openstep(data) + "\n")
    return out.parent


def openstep(v, depth=0):
    """The old text form of property lists, which Xcode writes its projects in."""
    tab = "\t" * (depth + 1)
    if isinstance(v, dict):
        return "{\n" + "".join(f"{tab}{json.dumps(k)} = {openstep(x, depth + 1)};\n" for k, x in v.items()) + tab[1:] + "}"
    if isinstance(v, list):
        return "(\n" + "".join(f"{tab}{openstep(x, depth + 1)},\n" for x in v) + tab[1:] + ")"
    return json.dumps(v, ensure_ascii=False)


def copied(folder):
    """A fresh copy of the probe's sources, from which lines may be taken."""
    to = folder / PROBE
    to.mkdir(parents=True, exist_ok=True)
    for p in (HERE / PROBE).glob("*.swift"):
        shutil.copyfile(p, to / p.name)
    return to


def drop(folder, log):
    """Takes out of the probe's copy what the compiler's `log` complains of: a line `type("X", ...)` or `value("x") ...`, which becomes
    `dropped("x")`, or a declaration below `// DROP`. Returns what it took, with the reason; nothing when an error is anywhere else."""
    errors = re.findall(r"^(\S.*?/([\w+]+\.swift)):(\d+):\d+: error: (.*)$", log, re.M)
    if not errors:  # the compiler itself fell over: its last words name the place
        errors = [(*m, "the compiler crashed") for m in re.findall(r"((?:/[^:\s\[\]]*)?/([\w+]+\.swift)):(\d+):\d+", log[log.rfind("Stack dump"):] if "Stack dump" in log else "")[-1:]]
    gone = {}
    for _, name, number, why in errors:
        if not (folder / name).exists():
            return {}
        lines, n = (folder / name).read_text().split("\n"), int(number) - 1
        step = re.match(r'    (?:type|value)\((#".*?"#|"[^"]*")', lines[n])
        if step:
            gone[step[1].strip('#"')] = why
            lines[n] = f"    dropped({step[1]})"
        elif lines[n].startswith("    dropped(") or not lines[n]:
            continue  # its second error
        else:
            first = last = n
            while first and lines[first]:
                first -= 1
            while last < len(lines) and lines[last]:
                last += 1
            if "// DROP" not in lines[first : last]:
                return {}
            gone[f"declaration at {name}:{first + 2}"] = why
            keep = [x for x in lines[first : last] if x.startswith("#")]  # its `#if` may stand right above it
            lines[first : last] = keep + [""] * (last - first - len(keep))
        (folder / name).write_text("\n".join(lines))
    return gone


def pack(app, ipa, own=()):
    foreign = [str(p.relative_to(app)) for p in app.rglob("*") if p.suffix in (".dylib", ".framework", ".swiftinterface", ".tbd") and p.name not in own]
    if foreign:
        raise RuntimeError(f"{app.name} brings libraries: {', '.join(foreign)}")
    with zipfile.ZipFile(ipa, "w", zipfile.ZIP_DEFLATED) as z:
        for p in sorted(app.rglob("*")):
            if p.is_file():
                z.write(p, pathlib.Path("Payload") / app.name / p.relative_to(app))


def build(xcodeproj, name, configuration, target, out, label, *settings):
    """Runs Xcode and returns the app's folder; the probe is built again without what did not compile, until it does."""
    work, probe = out / "work" / label, copied(xcodeproj.parent) if name == PROBE else None
    strip = ["DEPLOYMENT_POSTPROCESSING=YES", "STRIP_INSTALLED_PRODUCT=YES"] if configuration == "Release" else []
    for attempt in range(12):
        shutil.rmtree(work, ignore_errors=True)
        r = subprocess.run(["xcodebuild", "-project", xcodeproj, "-target", name, "-configuration", configuration, "-sdk", "iphoneos",
                            "ARCHS=arm64", f"IPHONEOS_DEPLOYMENT_TARGET={target}", f"SYMROOT={work}/products", f"OBJROOT={work}/objects",
                            "CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO", *strip, *settings, "build"],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        (out / f"{label}.log").write_text(r.stdout)
        if not r.returncode:
            return work / "products" / f"{configuration}-iphoneos" / f"{name}.app"
        gone = drop(probe, r.stdout) if probe else {}
        if not gone:
            break
        print(f"{label}: built again without {len(gone)}:", *(f"\n  {what}: {why}" for what, why in gone.items()), flush=True)
    lines = [x for x in dict.fromkeys(r.stdout.splitlines()) if "error:" in x] or r.stdout.splitlines()[-20:]
    raise RuntimeError("\n  ".join(["it does not build:", *lines[:40]]))


def for_older_systems(name, app):
    for system in METAL_SYSTEMS.get(name, ()):
        to = app / ("default.metallib" if system == METAL_SYSTEMS[name][0] else f"ios{system}.metallib")
        r = subprocess.run(["xcrun", "-sdk", "iphoneos", "metal", "-Oz", "-ffast-math", METAL_FLAGS[name], f"-mios-version-min={system}.0", "-o", to, *sorted((HERE / name).glob("*.metal"))],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if r.returncode:
            raise RuntimeError(f"its shaders for iOS {system}: {r.stdout}")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("apps", nargs="*", metavar="NAME", help=", ".join(APPS))
    p.add_argument("--targets", nargs="+", default=["15.0", "17.0"], help="deployment targets (default: 15.0 17.0)")
    p.add_argument("--out", type=pathlib.Path, default=HERE / "build")
    p.add_argument("--debug-dylib", action="store_true", help="the Debug builds in Xcode's own layout as well: they are not to be passed on")
    p.add_argument("--project-only", action="store_true")
    a = p.parse_args()
    unknown = set(a.apps) - set(APPS)
    if unknown:
        p.error(f"no such app: {', '.join(sorted(unknown))}")
    a.out = a.out.resolve()
    a.out.mkdir(parents=True, exist_ok=True)
    xcodeproj = project(a.out / "project")
    if a.project_only:
        return print(xcodeproj)
    failed = []
    for name in a.apps or APPS:
        # One that needs a newer iOS than all of the targets is built for the first that it runs on.
        for target in [t for t in a.targets if float(t) >= APPS[name]] or [f"{APPS[name]:.1f}"]:
            for kind in ("", "-debug", *(["-debug-dylib"] if a.debug_dylib else [])) if name in DEBUG else ("",):
                configuration, split = "Debug" if kind else "Release", kind == "-debug-dylib"
                label = f"{name}-ios{target.removesuffix('.0')}{kind}"
                try:
                    built = build(xcodeproj, name, configuration, target, a.out, label, *(["ENABLE_DEBUG_DYLIB=YES"] if split else []))
                    for_older_systems(name, built)
                    info = plistlib.loads((built / "Info.plist").read_bytes())
                    pack(built, a.out / f"{label}.ipa", (f"{name}.debug.dylib", "__preview.dylib") if split else ())
                    print(f"{label}: {(a.out / f'{label}.ipa').stat().st_size >> 10} KB, SDK {info.get('DTSDKName')}, Xcode {info.get('DTXcode')}", flush=True)
                except (RuntimeError, OSError) as e:
                    failed.append(label)
                    print(f"{label}: {e}", flush=True)
    if failed:
        sys.exit(f"{len(failed)} not built: {' '.join(failed)}")


if __name__ == "__main__":
    main()
