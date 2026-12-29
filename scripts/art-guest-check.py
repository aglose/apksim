#!/usr/bin/env python3
"""Additional ART AndroidX checks. Build the debug Compose app and its test APK first."""
import argparse
from pathlib import Path
import subprocess

import instrument

ROOT = Path(__file__).resolve().parents[1]
APKS = ROOT / "testapks/composeapp/app/build/outputs/apk"
PACKAGE = "dev.apksim.composeapp."


def check(name, methods, declared=False, flags=()):
    expected = {(PACKAGE + cls, method) for cls, tests in methods.items() for method in tests.split()}
    selector = ",".join(sorted(cls + "#" + method for cls, method in expected))
    cmd = [ROOT / "apksim", "--engine", "art", "--headless", "--no-network", "--no-defaults", "--timeout", "120",
           "--instrument", APKS / "androidTest/debug/app-debug-androidTest.apk", "-e", "class", selector]
    if declared:
        cmd.extend(["--processes", "declared"])
    run = subprocess.run([*cmd, *flags, APKS / "debug/app-debug.apk"], cwd=ROOT, capture_output=True, text=True, timeout=135)
    results, _, unfinished = instrument.parse_all(run.stdout)
    passed = {(cls, method) for cls, method, outcome, _ in results if outcome == "passed"}
    if run.returncode or unfinished or len(results) != len(expected) or passed != expected:
        raise AssertionError(f"{name}: missing or failed {sorted(expected - passed)}, unfinished {unfinished}\n"
                             f"{run.stdout}\n{run.stderr[-1000:]}")
    if declared and f"process {PACKAGE[:-1]}:other started, pid " not in run.stderr:
        raise AssertionError("the other provider process did not start")
    print(f"{name}: {len(passed)} passed", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--descriptors", action="store_true", help="exercise guest Java and translated ARM64 file ownership")
    parser.add_argument("--graphics", action="store_true", help="translate the trusted sample's ARM64 GLES library")
    parser.add_argument("--webview", action="store_true", help="exercise local pages using the offline macOS adapter")
    args = parser.parse_args()
    check("Rendering and input", {
        "ComposeEspressoIdleTest": "espressoWaitsForAComposeAnimation",
        "FrameOrderTest": "aTextSetInOneStepIsLaidOutBeforeItsEffectRuns aViewIsDrawnBeforeAMessageItsFramePosted "
                          "aViewThatInvalidatesItselfIsDrawnOncePerFrame aViewItsMessageInvalidatesIsDrawnOncePerFrame",
        "WindowDrawTest": "viewsDrawOnlyInWindowDraws aScrollerDrivenMoveRunsToItsEnd",
        "HomeScreenTest": "theMenuResetsTheCounterAndShowsAbout",
        "InstrumentationInputTest": "sendPointerSyncClicksAView backKeyReachesTheActivity "
                                    "sendStringSyncTypesIntoTheFocusedEditText backKeyGoesToTheFocusedFrameworkDialog "
                                    "sendCharacterSyncAndKeyDownUpEditTheFocusedEditText",
    })
    check("Providers and services", {
        "BindServiceTest": "bindingAServiceThatIsNotInstalledReturnsFalse bindingThisAppsOwnServiceStillWorks "
                           "aServiceIsBoundWithBindServiceFlags unbindingARefusedConnectionCallsNothing "
                           "aConnectionBoundTwiceThenRefusedUnbindsQuietly "
                           "unbindingAfterARefusedBindStillEndsTheBindingThatSucceeded",
        "ContentProviderStartupTest": "theAppsProvidersAreCreatedBeforeItsOnCreate "
                                      "otherProcessProviderIsNotCreatedInMainProcessOnFirstUse",
        "OnceOnlyProviderTest": "theProviderIsInstalledForTheFirstTest theProviderIsStillInstalledForTheNextTest",
    }, declared=True)

    if args.descriptors:
        check("Guest descriptor ownership", {
            "DescriptorOwnershipTest": (
                "aContentUrisCopyLeavesTheOriginalOpen aCopyGoesThroughAParcel aCopyIsOfTheOpenFileNotOfItsPath "
                "aCopyOfANumberIsADescriptorOfItsOwn aCopyOfAStreamsDescriptorWritesTheSameFile "
                "aDescriptorFromAParcelClosesUnused aDetachedDescriptorIsAdopted "
                "aDetachedDescriptorIsNoLongerItsParcelFileDescriptors "
                "aNativeDescriptorIsAdoptedAndDetachedAgain aParcelKeepsItsOwnDescriptor "
                "aParcelsReaderNeedNotWaitForItsWriter aPipeWithoutAReaderIsBroken aPipesEndClosesWithAnError "
                "aPipesEndWorksOnBothSidesOfAParcel aPipesEndsAreDetached aPipesReaderWaitsForItsWriter "
                "aSocketsDescriptorIsCopied aWrappedDescriptorIsDetachedFromBoth "
                "aWrappedDescriptorTellsItsListener adoptedDescriptorsNobodyHoldsAreClosed "
                "anAdoptedSocketIsClosed anApksDescriptorIsDetachedForNativeCode theCloseListenerIsToldOfADetach "
                "theOffsetGoesWithTheDescriptor"),
        }, flags=("--allow-native", "--translate-arm64"))
    if args.graphics:
        check("Java and ARM graphics", {
            "GlesTest": "aConfigWithoutASurfaceTypeIsFound aMultisampledFramebufferKeepsWhatIsDrawn "
                        "drawsATriangleIntoAPbuffer egl10RendersIntoAWindowSurfaceOfASurfaceTexture "
                        "javaEglDrawsIntoAStandaloneSurfaceTexture javaEglDrawsIntoAnImageReader "
                        "nativeCodeAsksTheContextJavaMadeCurrent nativeCodeDrawsInTheContextJavaMadeCurrent "
                        "theDisplayGoesWithItsLastUser threadsThatComeAndGoEachGetAPbuffer",
        }, flags=("--allow-native", "--translate-arm64"))
    if args.webview:
        check("Offline WebView", {
            "WebViewPageTest": "aJavascriptInterfaceAnswersTheScriptThatWaits aLoadRightAfterAnotherTakesItsPlace "
                               "aPageMovesInItself aScriptNamesAPageNothingWasLoadedInto aboutBlankIsAPage "
                               "callbacksComeInOrder evaluateJavascriptAnswersJson loadDataTakesTextAsItIs "
                               "reloadAndStop withoutJavaScriptNoneRuns",
        }, flags=("--webview", "offline", "-e", "webview", "true"))
        check("Guest cookie storage", {
            "CookieManagerTest": "aCallbackNeedsALooper aCookieThatIsTooLongIsRefused "
                                 "aSecureCookieIsNotForAnAddressWithoutTls acceptCookieDefaultsToTrueAndIsRespected "
                                 "anAddressIsReadAsABrowserReadsIt domainAndPathRulesMatchRfc6265 expiresAndMaxAgeAndSecure "
                                 "flushKeepsCookiesInAppDataDir persistedCookiesLoadBeforeFirstGetInstance "
                                 "removeAllCookiesReportsWhetherAnyWereRemoved "
                                 "removeSessionCookiesLeavesPersistentCookiesAndReportsAccurately",
        }, flags=("--webview", "offline", "-e", "webview", "true"))
        check("Offline provider", {
            "WebViewProviderTest": "aTraceStartsAndEnds serviceWorkerSettingsAreKept currentProviderIsInstalled "
                                   "againAfterTheDeviceWasReset serviceWorkerSettingsStartAfresh darkeningIsKeptForEachView",
        }, flags=("--webview", "offline"))
