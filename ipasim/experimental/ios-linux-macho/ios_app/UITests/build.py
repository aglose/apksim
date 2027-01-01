#!/usr/bin/env python3
"""The UI test fixture, on a Mac with Xcode: `build.py [--out DIR] [--install] [--record DEVICE]`

Xcode builds the app (App/) and its UI test bundle (Tests/) for the simulator, as it does for anybody's project:
  UITestApp.ipa           the app
  UITestAppUITests.zip    UITestAppUITests.xctest, as Xcode made it
--install puts both into ../../fixtures, where tests/fixtures/UITestApp.py runs them on Linux. --record runs the same two on a simulator of that
name or UDID, without a window, and writes what became of every test to ../../tests/fixtures/UITestApp.json, which that check compares with.

The runner app that Xcode puts around the bundle (UITestAppUITests-Runner.app) has Apple's program and frameworks in it. It stays here: only
the bundle, which is our code alone, is packed, and one with a library inside is refused.
"""
import argparse
import importlib.util
import json
import pathlib
import plistlib
import re
import subprocess
import sys
import zipfile

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent.parent
APP, TESTS = "UITestApp", "UITestAppUITests"
# The sources are compiled from here, as a test bundle has the paths of its files (#filePath): none of the Mac that builds it.
SOURCES = pathlib.Path("/tmp/apksim-ui-test-fixture")

spec = importlib.util.spec_from_file_location("fixtures_build", ROOT / "swift" / "fixtures" / "build.py")
fixtures = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixtures)

def project(folder):
    objects = {}

    def add(kind, what, /, **fields):
        key = fixtures.hashlib.sha256(f"{kind} {what}".encode()).hexdigest()[:24].upper()
        objects[key] = {"isa": kind, **fields}
        return key

    def configurations(name, settings):
        c = [add("XCBuildConfiguration", f"{name} {n}", name=n, buildSettings=settings) for n in ("Release", "Debug")]
        return add("XCConfigurationList", name, buildConfigurations=c, defaultConfigurationIsVisible="0", defaultConfigurationName="Release")

    def target(name, sources, kind, file_type, extension, settings, dependencies=()):
        files = [add("PBXFileReference", str(p), lastKnownFileType="sourcecode.swift" if p.suffix == ".swift" else "sourcecode.c.objc",
                     path=str(p), sourceTree="<absolute>") for p in sorted(sources.glob("*.*"))]
        product = add("PBXFileReference", name + extension, explicitFileType=file_type, includeInIndex="0", path=name + extension,
                      sourceTree="BUILT_PRODUCTS_DIR")
        phase = add("PBXSourcesBuildPhase", name, buildActionMask="2147483647", runOnlyForDeploymentPostprocessing="0",
                    files=[add("PBXBuildFile", f, fileRef=f) for f in files])
        key = add("PBXNativeTarget", name, name=name, productName=name, productType=kind, productReference=product, buildPhases=[phase],
                  buildRules=[], dependencies=list(dependencies),
                  buildConfigurationList=configurations(name, {"PRODUCT_NAME": name, "GENERATE_INFOPLIST_FILE": "YES",
                                                               "PRODUCT_BUNDLE_IDENTIFIER": f"dev.apksim.fixtures.{name}", **settings}))
        return key, product, add("PBXGroup", name, children=files, name=name, sourceTree="<group>")

    app, app_product, app_files = target(APP, SOURCES / "App", "com.apple.product-type.application", "wrapper.application", ".app", {
        "INFOPLIST_KEY_UILaunchScreen_Generation": "YES", "INFOPLIST_KEY_NSCameraUsageDescription": "To see",
        "INFOPLIST_KEY_NSLocationWhenInUseUsageDescription": "To show the coordinates supplied by the test",
        "INFOPLIST_KEY_UISupportedInterfaceOrientations":
        "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"})
    root = fixtures.hashlib.sha256(f"PBXProject {TESTS}".encode()).hexdigest()[:24].upper()
    proxy = add("PBXContainerItemProxy", APP, containerPortal=root, proxyType="1", remoteGlobalIDString=app, remoteInfo=APP)
    tests, tests_product, tests_files = target(
        TESTS, SOURCES / "Tests", "com.apple.product-type.bundle.ui-testing", "wrapper.cfbundle", ".xctest", {"TEST_TARGET_NAME": APP},
        [add("PBXTargetDependency", APP, target=app, targetProxy=proxy)])
    products = add("PBXGroup", "Products", children=[app_product, tests_product], name="Products", sourceTree="<group>")
    assert root == add("PBXProject", TESTS, attributes={"TargetAttributes": {tests: {"TestTargetID": app}}}, compatibilityVersion="Xcode 14.0",
                       developmentRegion="en", hasScannedForEncodings="0", knownRegions=["en", "Base"], projectDirPath="", projectRoot="",
                       mainGroup=add("PBXGroup", "main", children=[app_files, tests_files, products], sourceTree="<group>"),
                       productRefGroup=products, targets=[app, tests],
                       buildConfigurationList=configurations("project", {
                           "SDKROOT": "iphoneos", "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator", "SWIFT_VERSION": "5.0",
                           "IPHONEOS_DEPLOYMENT_TARGET": "17.0", "TARGETED_DEVICE_FAMILY": "1", "CLANG_ENABLE_MODULES": "YES",
                           "CLANG_ENABLE_OBJC_ARC": "YES", "OTHER_CFLAGS": "-fno-caret-diagnostics",
                           "OTHER_SWIFT_FLAGS": "-Xcc -fno-caret-diagnostics",
                           "COMPILER_INDEX_STORE_ENABLE": "NO", "MARKETING_VERSION": "1.0", "CURRENT_PROJECT_VERSION": "1",
                           "ENABLE_DEBUG_DYLIB": "NO", "GCC_GENERATE_DEBUGGING_SYMBOLS": "NO", "SWIFT_OPTIMIZATION_LEVEL": "-O"}))
    out = folder / f"{APP}.xcodeproj"
    out.mkdir(parents=True, exist_ok=True)
    data = {"archiveVersion": "1", "classes": {}, "objectVersion": "56", "objects": objects, "rootObject": root}
    (out / "project.pbxproj").write_text("// !$*UTF8*$!\n" + fixtures.openstep(data) + "\n")
    return out


def plan(products):
    """What `build-for-testing` writes beside its products (man xcodebuild.xctestrun)."""
    target = {"BlueprintName": TESTS, "ProductModuleName": TESTS, "IsUITestBundle": True, "TestHostPath": f"__TESTROOT__/{TESTS}-Runner.app",
              "TestBundlePath": f"__TESTHOST__/PlugIns/{TESTS}.xctest", "UITargetAppPath": f"__TESTROOT__/{APP}.app",
              "TestHostBundleIdentifier": f"dev.apksim.fixtures.{TESTS}.xctrunner", "UITargetAppBundleIdentifier": f"dev.apksim.fixtures.{APP}",
              "DependentProductPaths": [f"__TESTROOT__/{APP}.app", f"__TESTROOT__/{TESTS}-Runner.app"],
              "TestingEnvironmentVariables": {"DYLD_FRAMEWORK_PATH": "__TESTROOT__", "DYLD_LIBRARY_PATH": "__TESTROOT__"}}
    file = products / f"{TESTS}.xctestrun"
    file.write_bytes(plistlib.dumps({"__xctestrun_metadata__": {"FormatVersion": 2}, "TestConfigurations": [
        {"Name": "Default", "TestTargets": [target]}]}))
    return file


# Only single-line diagnostics located in our staged files. Drop source excerpts, continuation lines,
# compiler invocations and diagnostics from imported modules. Probe output is accepted only during execution.
DIAGNOSTIC = re.compile(re.escape(str(SOURCES)) + r"/(?:App|Tests)/[^/:]+\.(?:swift|m):[0-9]+(?::[0-9]+)?: (?:fatal error|error|warning|note): ")


def xcodebuild(log, *arguments, experiment=False):
    values = experiment and arguments[0] == "test-without-building"
    with log.open("w") as f:
        with subprocess.Popen(["xcodebuild", *map(str, arguments)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              text=True, errors="replace") as r:
            for line in r.stdout:
                if DIAGNOSTIC.match(line) or (values and line.startswith("value ")):
                    f.write(line)
            return r.wait()


def pack(folder, archive, inside=""):
    foreign = [str(p.relative_to(folder)) for p in folder.rglob("*") if p.suffix in (".dylib", ".framework", ".swiftinterface", ".tbd")]
    if foreign:
        sys.exit(f"build.py: {folder.name} brings libraries: {', '.join(foreign)}")
    private = [p.name for p in folder.rglob("*") if p.is_file() and str(pathlib.Path.home()).encode() in p.read_bytes()]
    if private:
        sys.exit(f"build.py: a path of this Mac is in {', '.join(private)}")
    with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as z:
        for p in sorted(folder.rglob("*")):
            if p.is_file() and "_CodeSignature" not in p.parts:
                info = zipfile.ZipInfo(f"{inside}{folder.name}/{p.relative_to(folder)}", (2026, 1, 1, 0, 0, 0))
                info.external_attr, info.compress_type = p.stat().st_mode << 16, zipfile.ZIP_DEFLATED
                z.writestr(info, p.read_bytes())


def outcomes(result):
    """{"Class/test": "Passed" | "Failed" | "Skipped"} of an .xcresult."""
    r = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", result], capture_output=True, text=True, check=True)
    found = {}

    def walk(node):
        if node.get("nodeType") == "Test Case":
            found[node["nodeIdentifier"].removesuffix("()")] = node["result"]
        for child in node.get("children", ()):
            walk(child)
    for node in json.loads(r.stdout)["testNodes"]:
        walk(node)
    return dict(sorted(found.items()))


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--out", type=pathlib.Path, default=HERE / "build")
    p.add_argument("--install", action="store_true")
    p.add_argument("--record", metavar="DEVICE", help="a simulator's UDID")
    p.add_argument("--experiment", action="store_true", help="build Experiments/OnDevice instead of the tests; with --record: print what it says")
    p.add_argument("--only", action="append", default=[], metavar="CLASS[/TEST]", help="with --record: only these, and nothing is written")
    a = p.parse_args()
    if a.experiment and a.install:
        p.error("--experiment is nothing to install")
    out = a.out.resolve() / "experiment" if a.experiment else a.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    fixtures.shutil.rmtree(SOURCES, ignore_errors=True)
    for part, source in ("App", HERE / "App"), ("Tests", HERE / "Experiments" / "OnDevice" if a.experiment else HERE / "Tests"):
        fixtures.shutil.copytree(source, SOURCES / part)
    # By target and not by scheme: that needs no destination, which Xcode has only while a simulator of exactly its own build is installed.
    products = out / "products" / "Release-iphonesimulator"
    if xcodebuild(out / "build.log", "build", "-project", project(out), "-target", TESTS, "-configuration", "Release", "-sdk", "iphonesimulator",
                  f"SYMROOT={out / 'products'}", f"OBJROOT={out / 'objects'}", "ARCHS=arm64", "ONLY_ACTIVE_ARCH=NO", "CODE_SIGN_IDENTITY=-"):
        errors = [x for x in (out / "build.log").read_text().splitlines() if "error:" in x]
        sys.exit("build.py: it does not build:\n  " + "\n  ".join(errors[:30] or ["no diagnostic from the fixture sources"]))
    pack(products / f"{APP}.app", out / f"{APP}.ipa", "Payload/")
    pack(products / f"{TESTS}-Runner.app" / "PlugIns" / f"{TESTS}.xctest", out / f"{TESTS}.zip")
    if a.install:
        for name in f"{APP}.ipa", f"{TESTS}.zip":
            (ROOT / "fixtures" / name).write_bytes((out / name).read_bytes())
    if a.record:
        result = out / "run.xcresult"
        fixtures.shutil.rmtree(result, ignore_errors=True)
        subprocess.run(["xcrun", "simctl", "bootstatus", a.record, "-b"], capture_output=True, check=True)
        subprocess.run(["xcrun", "simctl", "uninstall", a.record, f"dev.apksim.fixtures.{APP}"], capture_output=True)  # it was asked for its permission before
        status = xcodebuild(out / "test.log", "test-without-building", "-xctestrun", plan(products), "-destination", f"id={a.record}", "-resultBundlePath", result,
                            "-parallel-testing-enabled", "NO", f"-skip-testing:{TESTS}/CrashingTests", f"-skip-testing:{TESTS}/LinuxOnlyTests",
                            *(f"-only-testing:{TESTS}/{x}" for x in a.only),
                            experiment=a.experiment)
        found = outcomes(result)
        print("\n".join(f"{v:8}{k}" for k, v in found.items()))
        if a.experiment:
            print("\n".join(x for x in (out / "test.log").read_text(errors="replace").splitlines() if x.startswith("value ")))
        if not found:
            sys.exit(f"build.py: no test ran, status {status}: see {out / 'test.log'}")
        if not a.only and not a.experiment:
            (ROOT / "tests" / "fixtures" / f"{APP}.json").write_text(json.dumps(found, indent=1) + "\n")


if __name__ == "__main__":
    main()
