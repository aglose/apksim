#!/usr/bin/env python3
"""Additional ART AndroidX checks. Build the debug Compose app and its test APK first."""
import argparse
from functools import partial
import json
import os
import platform
import runpy
import sys
import tempfile
from pathlib import Path
import subprocess

import instrument

ROOT = Path(__file__).resolve().parents[1]
APKS = ROOT / "testapks/composeapp/app/build/outputs/apk"
PACKAGE = "dev.apksim.composeapp."
INTERPRETED = {"flags": ("--allow-native", "--translate-arm64")}
# The Mac's own processor (docs/art-jni.md). It cannot be offline. libpagefixturefar.so, which these tests do not use, is
# the library whose data cannot be moved: with it in the app every library would be interpreted.
NATIVE = {"flags": ("--allow-native", "--move-shared-data", "--skip-library", "pagefixturefar"), "network": True}
RUNS_NATIVELY = "[apksim] art: running ARM64 Android libraries natively"
# What of the loader's tests the engine passes with the libraries run natively. The others need what the engine does not
# have either way: child processes, a FILE's rarer functions, system files, a native Choreographer, signals from timers.
LOADER = {
    "NativeLoaderTest": (
        "jniOnLoadRunsForALibraryFirstLoadedAsADependency jniOnLoadOfADependencyRunsForALibraryWithout "
        "aJniOnLoadThatFailsFailsTheLoad criticalNativesGetTheirArgumentsAlone "
        "aCriticalNativeThatCannotBeCalledIsRefused javaSymbolsInDtNeededDependenciesAreBound "
        "rebindingDependencyDoesNotOverwriteRegisterNatives findClassFromANativeMethodDoesNotInitialize "
        "aNativeMethodsArrayDoesNotInitializeItsClass forwardedJniTableAvoidsVariadicCalls "
        "findClassDoesNotWaitForAnotherThreadsInitializer "
        "aSubclassIsNotUsableWhileItsBaseRegistersItsNatives "
        "dtNeededAndDlopenMatchLoadedLibrariesBySoname rtldNextSkipsTheCallersOwnDefinition "
        "importsAreLookedUpInWhatTheLibraryNeeds aLoadsLibrariesFindEachOther "
        "anAddressAloneMayBeAVariables nativeLibraryDirAndLibraryNamesAreAndroids "
        "nativeEntryRebuildsStackArguments tailCallFromNativeToClassLoader ownLoadersFindClassesByJniName "
        "nonvirtualLoadClassSkipsTheLoadersOverride loadClassKeepsResolveForAnOverride "
        "loadClassThroughAnInterfaceTakesJniNames reflectiveLoadClassKeepsMethodInvokesRules "
        "relocatedStringsOnNativeThread stackGuardIsStableOnEveryThread "
        "threadLocalsArePerThreadAndKeepRegisters mutexesWorkAtFourModEight "
        "conditionVariablesWorkAtFourModEight threadAttributesReachTheThread "
        "barriersCanBeReusedAndDestroyedAtOnce semaphoresBlockUntilPostedAtFourModEight "
        "setjmpStaysInsideItsBuffer longjmpReachesAnotherStack zlibRoundTripsThroughTheHostsLibz timerfdCountsLikeLinux "
        "setpriorityOnOwnThreadsSucceeds aLibrarysConstantsOutlastMadvise pipe2TakesLinuxFlags "
        "eventfdCountsLikeLinux epollLevelEdgeAndOneShot closeOfANegativeDescriptorWritesNothing "
        "systemPropertiesFindAndReadBack bionicOnlyLibcNamesWork ioctlCloexecIgnoresItsThirdArgument "
        "bionicFortifyHErrnoAndATraceWork unameIsLinux statfsAndStatvfsStayInsideTheirStructs "
        "timevalsAndRusageAreLinuxs tcgetattrStaysInsideTermios sigaltstackReportsWhatWasSet "
        "multibyteConversionsStayInsideMbstate fileFlagsAreLinuxs signalNumbersAreLinuxs "
        "dlopenFailsForALibraryThatIsNotThere missingImportsFailAsTheFunctionDoes "
        "anAsyncRuntimesPollerAndWakersAreBuilt futexWaitsUntilADeadlineOrAWake "
        "piFutexesKeepTheirOwnerInTheWord aPiFutexIsHandedToTheThreadThatWaits "
        "contendedPiFutexesLetOneThreadIn numbersAndLongDoublesAreAndroids localeFunctionsAreAndroids "
        "aLibraryReadsItsOwnProcessInProc aThreadHasTheNameItWasGivenLast theProcessorsFilesAreThere "
        "javaReadsTheSameProcessors theProcessorsFilesCannotBeChanged "
        "aLibraryCanAskWhetherAnAddressIsReadable aNativeRegionIsASharedMemory "
        "aThreadRunsWhatItPushedAsItEnds anotherThreadsNumberIsItsGettid signalMasksAreKeptByThread "
        "aBlockedSignalWaitsUntilItIsTaken javaRunsOnAThreadThatBlocksEverySignal "
        "overloadedNativesWithANestedClassInTheSignatureAreBound isAssignableFromFollowsTheJniSpec "
        "assetsReadThroughLibandroid aNativeThreadsLooperRunsATimerfdAndPipes "
        "codeSharingAPageWithRelroLoadsAndRuns writableDataSharingAPageWithCodeLoadsAndRuns "
        "aCppExceptionIsCaughtWithItsPersonalitySlotMoved theCacheLineSizesCanBeRead "
        "codeWrittenAgainRunsAsLastWritten aSystemCallKeepsRegistersAndTheStack "
        "everyThreadHasItsOwnThreadSlot rawFutexesWaitAndWake rawPiFutexesAgreeWithMainThreadTid "
        "rawCallsAnswerAsTheKernelNotTheCLibrary aFaultInTheLibraryReachesItsHandlerAndNoOther "
        "rawEpollAndEventfd goGetsAThreadSlotOfItsOwnOnX86 loggingGoesOnWithGosPipeOverStderrOnX86 "
        "lastWordsAreNotLeftInGosPipeOnX86 exceptionsPassThroughALibraryWithoutAnUnwinder "
        "anExceptionsDestructorMayHaveOneOfItsOwn theUnwinderOfAndroidsLibcWalksAndCleansUp"),
    "ProcFilesTest": (
        "theFilesAreThereBeforeTheApplicationIsMade everyWayOfOpeningItReadsTheSameProcess "
        "theStartTimeIsTheProcesss theCpuTimeGrowsWithWork statusStatmAndCommAgreeWithTheFramework "
        "procSelfIsThisProcesssFolder exeLeadsToAppProcess aLinkToAProgramSaysWhatItWasGiven "
        "theMachinesMemoryAndProcessorsCanBeRead nothingThereCanBeWritten aCopyHoldsWhatAReadDoes "
        "sysconfTellsOfTheSameMemory aFileThatNoDeviceHasIsNotFound theLimitsAreATable "
        "theBytesReadAndWrittenAreCounted anOpenFileIsListedWithItsPath "
        "lookingAtTheOpenFilesChangesNothing theThreadsAreListedByTheirIds threadNumbersAreWithinLinuxsRange "
        "thereIsNoThreadZero aThreadsPriorityIsFoundByItsId aPriorityOutOfRangeIsTheNearest aThreadsFolderIsInProcToo "
        "osStatTellsALinkFromWhatItLeadsTo mapsAndSmapsDescribeTheLoadedLibrary"),
    "CaFolderTest": (
        "theConscryptModulesFolderHasTheRoots theSystemsFolderHasTheRoots neitherFolderCanBeChanged"),
    "DexLoadingTest": (
        "dexClassLoaderLoadsAnApk pathClassLoaderLoadsAnApk dexClassLoaderLoadsBareDexFiles "
        "filesOfOnePathNeedEachOther inMemoryLoaderLoadsHeapBuffers inMemoryLoaderLoadsDirectBuffers "
        "inMemoryLoaderReadsFromABuffersPosition aBrokenFileIsPassedOver eachLoaderHasItsOwnClasses "
        "aFailingInitializerIsTriedOncePerLoader otherDexLoadersKeepFailedInitApart aParentIsAskedFirst "
        "delegateLastAsksItsOwnFilesFirst withoutAParentOnlyThePlatformIsSeen aMissingClassIsNotFound "
        "aPluginExceptionKeepsItsClass theApksJavaResourcesAreFound dexFileListsItsClasses "
        "theAppsOwnApkListsItsClasses aWritableFileIsRefused loadersTakeNamesWithSlashes "
        "theAppsLoaderIsAPathClassLoader anAppClassHasTheContextsLoader anAppClassHasTheContextsLoaderByReflection filesPutOnTheAppsPathAreFound "
        "multiDexHasNothingToInstall filesPutFirstReplaceClasses theSystemLoaderHasNothingOfTheApp "
        "aPluginsOwnCopyOfALibrary aDamagedFileIsRefused aContainerHoldsSeveralFiles aClosedFile"),
}


def attempt_group(cmd, cwd, env, name, expected):
    """One run of a group: what is wrong with it, or None, and its error output."""
    try:
        run = subprocess.run(cmd, cwd=cwd, env=env, capture_output=True, text=True, errors="replace", timeout=135)
    except subprocess.TimeoutExpired as e:
        said = [(part or b"").decode(errors="replace")[-12000:] for part in (e.stdout, e.stderr)]
        return f"{name}: no end after {e.timeout} s\n" + "\n".join(said), said[1]
    if env is not None and "[apksim] experimental art engine" not in run.stderr:
        raise AssertionError(f"{name}: installed ART did not start\n{run.stderr[-1000:]}")
    results, _, unfinished = instrument.parse_all(run.stdout)
    results = [result for result in results if result[0]]  # not what a test reports of itself (Instrumentation.sendStatus)
    passed = {(cls, method) for cls, method, outcome, _ in results if outcome == "passed"}
    if run.returncode or unfinished or len(results) != len(expected) or passed != expected:
        return (f"{name}: missing or failed {sorted(expected - passed)}, unfinished {unfinished}\n"
                f"{run.stdout}\n{run.stderr[-12000:]}"), run.stderr  # a run that hangs ends with its threads
    return None, run.stderr


def run_group(command, cwd, env, name, methods, declared=False, flags=(), network=False, fixture=False):
    if fixture:
        with tempfile.TemporaryDirectory(prefix="art-web-fixture-") as td:
            out = Path(td)
            proc = subprocess.Popen([sys.executable, "-I", str(ROOT / "scripts/webview-fixture.py"), str(out)],
                                    stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
            try:
                ports = json.loads(proc.stdout.readline())
                hosts = {"plain": ports["http"], "web": ports["https"], "xn--bcher-kva": ports["https"],
                         "other": ports["https"], "bad": ports["bad"], "refused": 1}
                host_flags = tuple(a for h, p in hosts.items() for a in ("--network-host", f"{h}.apksim.test=127.0.0.1:{p}"))
                extra = (*host_flags, "--network-trust", str(out / "cert.pem"), "-e", "webviewWeb", str(ports["http"]))
                run_group(command, cwd, env, name, methods, declared=declared, flags=(*flags, *extra), network=network, fixture=False)
                return
            finally:
                proc.stdin.close()
                proc.wait(timeout=10)
    expected = {(PACKAGE + cls, method) for cls, tests in methods.items() for method in tests.split()}
    selector = ",".join(sorted(cls + "#" + method for cls, method in expected))
    cmd = [*command, "--headless", *(() if network else ("--no-network",)), "--timeout", "120",
           "--instrument", APKS / "androidTest/debug/app-debug-androidTest.apk", "-e", "class", selector]
    if declared:
        cmd.extend(["--processes", "declared"])
    # As scripts/art-suite-check.py: a busy machine makes a test late, so a failure has to happen twice. The log says when it did.
    for attempt in 1, 2:
        failure, errors = attempt_group([*cmd, *flags, APKS / "debug/app-debug.apk"], cwd, env, name, expected)
        if failure is None:
            break
        if attempt == 2:
            raise AssertionError(failure)
        print(f"{'::warning::' if os.environ.get('GITHUB_ACTIONS') else ''}{name}: failed once, trying again\n{failure}", flush=True)
    if flags == NATIVE["flags"] and RUNS_NATIVELY not in errors:
        raise AssertionError(f"{name}: the libraries did not run natively\n{errors[-1000:]}")
    if declared and f"process {PACKAGE[:-1]}:other started, pid " not in errors:
        raise AssertionError("the other provider process did not start")
    print(f"{name}: {len(expected)} passed", flush=True)


def webview_files(check):
    check("WebView local files and providers", {
        "WebViewFilesTest": "aPageFromAssetsHasItsParts linksReloadAndBackStayAmongAssets "
                            "aTextWithTheAddressOfAssetsHasThem whatIsNotThereIsAnError "
                            "filesAreForAnAppThatAllowsThem contentIsTheProviders aProvidersVideoPlays "
                            "aLargeFileArrivesWholeAndIsLetGo aTextOfAnyAddressShowsFiles "
                            "aTextWithFilesSaysWhatItSaid aFileInATextsFrameReadsNone aTextOfAnyAddressGoesToFiles "
                            "aTextThatComesAgainHasNoFiles aDrawingInATextKeepsItsFiles",
    }, flags=("--webview", "offline", "-e", "webview", "true"))
    # Offline a page of the web has nothing in it that could ask for a file.
    check("WebView files (pages of the web)", {
        "WebViewFilesTest": "otherPagesHaveNoFiles whatAProviderSaidIsNotAnothersToHave aTextOfAnyAddressShowsFiles",
    }, flags=("--webview", "on", "-e", "webview", "true"))


def webview_messages(check):
    # The rest of the class fails on ART: its listeners differ in other ways (#1860).
    check("WebView message listeners", {
        "WebViewMessageListenerTest": "repliesReachThePageThatAsked onlyTheOriginsNamedHaveTheObject "
                                      "aPageCannotReadTheKeyOrForgeAReply aRemovedListenerHearsNoMore "
                                      "aPageIsHeardAfterGoingBackToIt aMessageSentWithAPortComesWithoutIt "
                                      "aReplyIsNotForThePageAfter aReplyIsNotForTheNextPageOfTheSite",
    }, flags=("--webview", "on", "-e", "webview", "true"))


def webview_navigation(check):
    check("WebView navigation (callbacks and history)", {
        "WebViewNavigationTest": "callbacksComeInChromiumsOrder "
                                 "theAppIsAskedAsAndroidAsks "
                                 "aPlaceInAPageFromMemoryIsNotAsked aFrameIsAskedForOnlyWhereItIsNoWebAddress "
                                 "aNavigationTheAppTakesLeavesThePageAsItWas backWithoutANetwork "
                                 "theAppLoadsFromWithinTheQuestion",
    }, flags=("--webview", "on", "-e", "webview", "true"))
    check("WebView navigation (lifecycle and changed loads)", {
        "WebViewNavigationTest": "aViewThatGoesAnswersWhatIsOpen aViewThatIsForgottenAnswersWhatIsOpen "
                                 "aPageThatChangesItsMindSettles aPageThatIsRefusedAnAddressWhileItLoadsSettles "
                                 "theAppGoesToAPlaceInThePage",
    }, flags=("--webview", "on", "-e", "webview", "true"))
    check("WebView navigation (80 stopped loads)", {
        "WebViewNavigationTest": "aStoppedLoadIsThereOrIsNot",
    }, flags=("--webview", "on", "-e", "webview", "true"))
    # A group's tests share one --timeout, which all of these together exceed: hence the groups, the long
    # loops of loads each apart.
    check("WebView navigation (load races)", {
        "WebViewNavigationTest": "aRefusedLoadEndsTheOneBefore aStoppedLoadLeavesNoPlaceBehind "
                                 "aTextAtAScriptsAddressIsAPage theLastOfManyLoadsIsThere "
                                 "aPagesOwnReloadOfWhatTheAppLoadedIsAsked",
    }, flags=("--webview", "on", "-e", "webview", "true"))
    check("WebView navigation (a load as another ends)", {
        "WebViewNavigationTest": "aLoadAsAnotherEndsIsStillTheAppsOwn",
    }, flags=("--webview", "on", "-e", "webview", "true"))
    check("WebView navigation (error pages)", {
        "WebViewNavigationTest": "aFailedLoadHasAnErrorPage theAppsOwnErrorPageStays "
                                 "aFallbackThatAlsoFailsHasItsOwnErrorPage "
                                 "returningFromAnErrorRestoresTheTitleToTheApp "
                                 "aViewDestroyedInAFailedLoadIsSilent aRestoredErrorPageHasItsTitleSaid "
                                 "theErrorPageIsNamedInTheAppsLanguage",
    }, flags=("--webview", "on", "-e", "webview", "true"))


def offline_child_libraries(check):
    # Child JNI requires both translation and an offline launch. run_group supplies --no-network.
    check("Offline child loader libraries", {
        "DexLoadingTest": (
            "aLoadersLibraryPathIsLookedIn aLibraryInsideTheApkIsLoaded aLibraryIsLoadedByItsPath "
            "aLibraryNotOnTheLoadersPathIsNotFound oneLoaderHasALibraryAtATime "
            "aNativeMethodCalledByJniOnLoadFindsItsOwnLoadersClasses aPluginsPathDlopenDistinguishesDirectories "
            "nativeInitializersRun"),
    }, flags=("--translate-arm64",))


def suite(args, check):
    if getattr(args, "offline_child_only", False):
        offline_child_libraries(check)
        return
    if getattr(args, "webview_callbacks_only", False):
        webview_files(check)
        webview_messages(check)
        webview_navigation(check)
        return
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
    check("PDF files", {
        "PdfDocumentTest": "pagesOfSeveralSizesAreWritten textAndBitmapsAreWritten aContentRectMovesAndClipsTheDrawing "
                           "aMatrixIsInPointsOfTheContent aHairlinePointIsOnePixelOfTheFile aPictureOnAPageKeepsItsMatrices "
                           "aBitmapChangedAfterADrawStaysAsItWasDrawn aMovedShaderAndARecycledBitmapStayAsTheyWereDrawn "
                           "theCanvasHasTheScreensDensity aDrawOnAFinishedPageIsIgnored "
                           "aDocumentIsWrittenAgainWithMorePages aPrintJobsPageHasItsMargins callsInTheWrongOrderThrow",
    })
    check("Real-time clock and swipe", {
        "RealTimeClockTest": (
            "aBannerThatClosesItselfAfter5sIsShownUntilThen elapsedRealtimeMovesWhileTheMainThreadPollsIt "
            "concurrentSleepsOverlap aWorkersTimeIsNeverAheadOfTheMainThreads "
            "anIdleWaitsForAFewSlowFrames eachIdleWaitsForItsOwnLayout "
            "aLaunchWaitsForItsFirstFrameWhileAWorkerAnswers asyncPostsFromAWorkerDoNotBreakActivityLaunch"),
        "RealTimeSwipeTest": (
            "aSwipeOverAnEndlessAnimationReturns aSwipeOverA16msHandlerTickerReturns "
            "aSwipeOverAPostFromEachFrameReturns"),
    }, flags=("--realtime-clock", "-e", "realtimeClock", "true"))
    check("UI Automation and windows", {
        "CoveredWindowsTest": "withNoDialogTheActivityIsReported aFullScreenDialogHidesTheActivity "
                              "aPopupOpenedBeforeAFullScreenDialogIsCoveredToo aPopupOpenedAfterAFullScreenDialogStaysUnderIt "
                              "aSmallModalDialogHidesTheActivity aNonModalDialogLeavesTheActivityReported "
                              "aCentredDialogsNodesAreOnTheScreenWhereItIs aComposeDialogsButtonTakesAClick",
        "ToastListenerTest": "a_aToastReachesTheListenerOfTheTestsUiAutomation "
                             "b_aLaterTestThatNeverUsedUiAutomationDoesNotFeedThatListener",
        "UiaEngineTest": "accessibilityIsOnOnceUiAutomationIsUsed aFilterGetsTheClicksOwnEvent "
                         "aFilterGetsAnEventThatComesLater aWaitGivesAWorkerTheTimeItNeeds "
                         "aTapOnAViewStillSlidingInLandsOnIt looksAtAScreenThatNeverStopsAnimating",
    }, flags=("-e", "uiaEngine", "true"))
    check("UI Automator conformance", {
        "conformance.UiAutomatorConformanceTest": (
            "aClickByTextLands setTextFillsAField scrollUntilFindsARowFarDown "
            "aScrollEventsSourceIsTheScrolledView untilGoneWaitsForARemoval pressBackClosesADialog "
            "theDisplaySizeIsTheAppsDisplay setOrientationLeftTurnsTheActivity "
            "theHierarchyDumpHasTheTexts executeShellCommandReturnsItsOutput"),
    }, flags=("-e", "uiaEngine", "true"))
    # Each swipe short of a list's end waits out UiAutomator's second for the end's event, as on a phone,
    # so the RecyclerView ones need a time limit of their own on GitHub's Mac.
    check("UI Automator RecyclerView scrolling", {
        "conformance.UiAutomatorConformanceTest": (
            "scrollUntilFindsARecyclerViewRowFarDown scrollUntilGoesThroughTallRecyclerViewItems"),
    }, flags=("-e", "uiaEngine", "true"))
    check("AndroidX activity and fragment conformance", {
        "conformance.ActivityConformanceTest": (
            "backGoesToTheLastAddedEnabledCallback registeringForAResultAfterStartThrows "
            "recreateKeepsTheViewModelAndItsSavedState closingTheScenarioClearsViewModels "
            "savedStateRegistryProviderRoundTrips fullyDrawnReporterCallsItsListenersWhenTheLastReporterLeaves "
            "lifecycleEventsArriveInOrder rootWindowInsetsExistAfterLayout recreateSavesStateAfterStop "
            "recreateUsesAppComponentFactoryForConstructorInjectedActivity"),
        "conformance.FragmentConformanceTest": (
            "createdStateDestroysTheView recreateRestoresArgumentsAndState backPopsTheBackStack "
            "fragmentResultReachesItsListener fragmentResultWaitsForStarted dialogFragmentShowsAndBackDismissesIt "
            "childFragmentFollowsItsParent nonCancelableDialogIgnoresBack backCallbackFollowsTheViewLifecycle"),
    })
    check("AndroidX lifecycle and navigation conformance", {
        "conformance.LifecycleConformanceTest": (
            "processLifecycleIsResumedWithAnActivity processLifecycleStopsAfterItsDelay "
            "repeatOnLifecycleRestartsItsBlock lifecycleScopeEndsWithTheActivity "
            "withStartedWaitsForStarted currentStateFlowFollowsTheLifecycle"),
        "conformance.NavigationConformanceTest": (
            "fragmentNavigationAndBack popUpToInclusiveReplacesTheStart deepLinkReachesItsDestination "
            "fragmentBackStackSurvivesRecreate resultThroughSavedStateHandle navigateUpPops"),
        "conformance.NavigationComposeConformanceTest": (
            "composeNavigationKeepsSaveableStateAcrossBack predictiveBackCancelledThenCompleted"),
        "conformance.RotationConformanceTest": "aRotationWhileStoppedDoesNotPauseAgain",
    })
    check("AndroidX Compose UI and Foundation conformance", {
        "conformance.ComposeUiConformanceTest": (
            "positionInWindowFollowsOffsetAndDensity compositionLocalsMatchResources aRequestedFocusTakesKeyEvents "
            "aLongPressIsNotATap derivedStateRecomposesOnlyOnChange anAndroidViewTakesClicks "
            "systemBarInsetsMatchTheView backHandlerTakesBackWhileEnabled lifecycleOwnerIsTheActivityResumed "
            "anAnimationFollowsThePausedClock saveableStateIsRestored "
            "anImeActionRunsTheKeyboardAction windowInfoContainerSizeIsTheWindows"),
        "conformance.ComposeFoundationConformanceTest": (
            "scrollToIndexMakesItFirstVisible aSwipeFlingsAndSettles keyedItemsKeepStateWhenReordered "
            "aPagerSwipeSettlesOnTheNextPage animateScrollToPageEndsThere typedTextReachesTheState "
            "aClickEmitsPressAndRelease performScrollToMovesTheScrollState"),
    })
    check("AndroidX Material 3 conformance", {
        "conformance.Material3ConformanceTest": (
            "aSnackbarActionIsReported aShortSnackbarTimesOut aDropdownItemIsPickedAndTheMenuCloses "
            "backDismissesADropdownMenu aSliderFollowsDragAndSemantics switchAndCheckboxToggle "
            "anAlertDialogConfirms aBottomSheetShowsAndHides aTabRowSelectsTheClickedTab "
            "aTooltipShowsAndHides aPullDownRefreshes aSwipeDismisses aDrawerClosesOnAScrimTap "
            "aMenuInsideADialogTakesClicks"),
    })
    check("AndroidX Espresso and RecyclerView conformance", {
        "conformance.EspressoConformanceTest": (
            "typeTextAndClick anIdlingResourceHoldsEspresso onIdleDoesNotWaitForADelayedPost "
            "onDataClicksARowOffScreen aSpinnerDropdownIsAPlatformPopup aDialogsButtonsAreInItsRoot "
            "scrollToReachesAFarButton missingAndAmbiguousMatches intentsStubAndRecordStarts replaceTextSetsTheField"),
        "conformance.RecyclerViewConformanceTest": (
            "onlyVisibleRowsAreBound espressoScrollsToAndClicksARow aSwipeFlingsAndSettles "
            "smoothScrollEndsOnTheRow submitListCommitsOnTheMainThread aRemovalAnimationFinishes "
            "itemTouchHelperSwipeDismisses scrollPositionSurvivesRecreate aGridSpanLookupLaysOutRows "
            "anAccessibilityScrollPagesTheList aSwipeOnANestedListScrollsOnlyIt"),
    })
    check("AndroidX threading and Room conformance", {
        "conformance.ChoreographerThreadConformanceTest": (
            "aThreadsChoreographerHasFrameAfterFrame threadsAndTheMainThreadHaveTheirFramesSideBySide "
            "aThreadThatRunsLateKeepsHavingFrames aThreadThatEndsWithAFrameAskedForLeavesTheOthersTheirs"),
        "conformance.LatchConformanceTest": (
            "aTimedAwaitSeesAPostToTheMainThread aTimedAwaitSeesADelayedPost anUntimedAwaitSeesAPostToTheMainThread "
            "aLatchNobodyCountsDownTimesOut aWorkerCountingDownEndsTheWait anInterruptEndsTheWait "
            "fullyDrawnReporterListenerAwaited aWorkerEndsTheWaitDuringAnEndlessFrameLoop "
            "aWaitTimesOutDuringAnEndlessFrameLoop aWorkerEndsTheWaitWhileARunnableRepostsItself"),
        "conformance.RoomConformanceTest": (
            "aBlockingQueryFromTheTestBodyWorks aBlockingQueryOnTheMainThreadThrows "
            "aBlockingQueryInALifecycleCallbackThrows aBlockingQueryInRunOnUiThreadThrows "
            "suspendInsertsAndQueries aFlowQueryEmitsAgainAfterAnInsert anInvalidationObserverHearsAWrite "
            "aTransactionRollsBackOnException aFileDatabaseKeepsItsRowsAcrossReopen "
            "aMigrationRunsWhenAnOlderVersionIsOpened aDestructiveFallbackStartsEmpty aMissingMigrationThrows"),
    })
    check("AndroidX DataStore, Animator, and WorkManager conformance", {
        "conformance.DataStoreConformanceTest": (
            "anEditIsReadBack dataEmitsEachEdit aNewStoreOnTheFileReadsWhatTheLastWrote "
            "twoActiveStoresOnOneFileFail aFailedEditLeavesTheOldValue aCorruptFileThrowsWithoutAHandler "
            "aCorruptFileIsReplacedByTheHandler theDelegateIsOneStorePerProcess"),
        "conformance.ValueAnimatorConformanceTest": (
            "anInfiniteRepeatCountReadsBackAsInfinite anInfiniteAnimatorKeepsRepeating"),
        "conformance.WorkManagerConformanceTest": (
            "aOneTimeRequestSucceedsWithItsOutput aChainPassesOutputOn aFailureFailsItsDependents "
            "aRetryRunsAgainAfterItsBackoff uniqueWorkKeepKeepsTheFirst uniqueWorkReplaceCancelsTheFirst "
            "cancellingStopsACoroutineWorker unmetConstraintsKeepWorkEnqueued anInitialDelayHoldsTheWorkFirst"),
    })
    check("Core framework lifecycle, focus, and broadcasts", {
        "FinishLifecycleTest": (
            "closeWithAParkInOnStopDestroysOnceAfterTheStop moveToDestroyedWithAParkInOnStopDestroysOnceAfterTheStop "
            "finishInOnResumeWaitsForTheResumeToEnd closeAfterFinishDestroysOnce finishAndRemoveTaskDestroysOnce "
            "recreateInOnResumeWaitsForTheResumeToEnd aStartForTheActivityInOnResumeWaitsForTheResumeToEnd "
            "backOnALauncherRootInOnPauseWaitsForThePauseToEnd"),
        "DialogFocusTest": (
            "aDialogTakesTheFocusAndGivesItBack aWindowDyingInItsTraversalIsNotGivenTheFocus "
            "aWindowBeingRemovedIsNotGivenTheFocus aDialogShownBeforeTheActivitysWindowIsAboveIt"),
        "BroadcastQueueTest": (
            "twoPlainBroadcastsAreBothDelivered twoOrderedBroadcastsAreBothDelivered "
            "orderedBroadcastsAfterAStickyOneReachTheirResultReceivers "
            "aPlainBroadcastAheadOfAnOrderedOneLeavesItsResultAlone anExplicitBroadcastReachesOnlyItsComponent"),
    })
    check("Core framework IME and compat", {
        "InputConnectionTest": (
            "theFocusedViewHasOneOpenConnection restartInputAsksAgain "
            "aDialogsEditorTakesTheConnectionAndGivesItBack aViewThatGoesClosesItsConnection"),
        "InputMethodManagerTest": (
            "listsDefaultKeyboardSubtypeAndShortcutMap isActiveIsTrueWhenAnActivityWindowHasFocus "
            "aFocusedTextFieldIsTheCurrentFocusAndAcceptsText"),
        "CompatChangeTest": (
            "changeEnabledSinceTheAppsTargetIsOn changeEnabledSinceALaterTargetIsOff disabledChangeIsOff "
            "uidAndPackageOverloadsAgree compatCommandListsWhatWasAsked chmodAppliesTheMode "
            "gapsCommandAnswers hiddenApiExemptionsIsNotAGap"),
    })
    check("App journeys upgrade (part 1)", {
        "upgrade.AppJourneyUpgradeTest": (
            "searchAndTheSavedFilterNarrowTheListTogether recreationKeepsTheCounterTheSearchTheFilterAndTheSavedPlaces "
            "recreationForgetsWhatIsOnlyRemembered aHalfFilledBookingAndItsDialogSurviveRecreation "
            "aDateTypedThenPickedOnTheCalendar theBudgetSliderFollowsTheFingerToBothEnds "
            "theStepperStopsAtItsLimitsAndOneTransportIsChosen bookingFromTheEndOfThePageShowsASnackbar "
            "theListKeepsItsPlaceWhileAPageIsOpen"),
    })
    check("App journeys upgrade (part 2)", {
        "upgrade.AppJourneyUpgradeTest": (
            "theLastRowScrollsClearOfTheFabAndTheNavigationBar "
            "theMenuFollowsWhatThereIsToClear aRenamedTripIsThereForTheNextActivity "
            "aHardwareKeyboardEditsTheTripNote anInputMethodComposesTheSearch "
            "aNightConfigurationPaintsTheDarkPalette eachCaptureShowsTheContentSetLast "
            "landscapeHasARailAndAGridAndPortraitTheBarAgain controlsHaveRolesStatesAndLabels"),
    })
    check("Activity stack", {
        "StackWindowsTest": "aTaskSentToTheBackShowsNoWindow aTaskBroughtBackShowsItsWindow "
                            "aStoppedActivityRotatedAndResumedShowsItsWindow onlyTheTopActivitysWindowIsShown "
                            "aTopThatHidItselfStillUncoversTheOneBelow aStoppedActivitysDialogIsHiddenWithIt "
                            "secondaryWindowFollowsActivityOnItsOwnLooper aFloatingActivityLeavesTheOneBelowVisible "
                            "aRotationKeepsTheStackOrder aStoppedActivityFollowsARotation",
        "StartActivityTest": "anIntentSenderKeepsToItsFlags aHandOffStaysInTheTask aFinishingActivityStartsTheNextInItsTask aHandOffFromTheApplicationStaysInTheTask "
                             "aHandOffKeepsTheTasksIntent aNewTaskStartFromTheLastFinishingActivityIsANewTask "
                             "aStartAfterTheTaskWasRemovedIsANewTask aFinishingActivityThatAClearTaskStartEndsIsDestroyedOnce "
                             "anActivityIsStartedOnlyIfNeeded theNextMatchingActivityIsStarted theNextMatchingActivityAnswersForItsCaller anActivityThatFinishesInOnCreateIsNotStarted "
                             "anActivityThatFinishesInOnStartIsNotResumed anActivityThatFinishesAsItIsRecreatedIsNotStarted "
                             "anIntentSendersFillInIntentReachesTheActivity",
        "FinishTaskTest": "finishAffinityEndsThoseBelow finishAffinityLeavesThoseAbove finishAffinityStopsAtAnotherAffinity "
                          "finishAffinityWithAResultIsRefused finishAndRemoveTaskOfTheRootEndsTheTask "
                          "finishAndRemoveTaskOfAnotherEndsThatOne finishAndRemoveTaskSendsItsResult "
                          "finishAffinityLeavesAnotherTask finishAndRemoveTaskOfTheRootLeavesAnotherTask "
                          "finishAndRemoveTaskOfARootThatHasFinishedLeavesTheOthers anIntentSendersActivityIsInTheTaskOfItsCaller "
                          "anotherThreadMayCallFinishAffinity anotherThreadMayCallFinishAndRemoveTask "
                          "oneThatWasMadeAgainStillEndsItsTask theResultIsTheOneThatTheCallerHasSet finishAsItIsMadeAgainEndsTheNewOne "
                          "whatAnotherThreadEndsIsFinishingAtOnce whatTheCallerStartsNextOnAnotherThreadStays aRootThatHasFinishedOnAnotherThreadLeavesTheOthersToo",
        "NavigateUpTest": "aStandardParentIsMadeAgain oneThatWasMadeAgainStillGoesUp anotherThreadGetsTheAnswerToo theNearestOneIsTheParent theUpArrowOfAnEmbeddedOneIsItsParents theUpArrowGoesToTheParentInTheManifest "
                          "whatIsOverTheCallerStays withClearTopWhatIsOverTheCallerGoes "
                          "withSingleTopTheParentGetsTheIntent withoutAParentInTheManifestTheUpArrowDoesNothing "
                          "withoutTheParentOnlyTheCallerEnds "
                          "oneThatHasFinishedStillGoesUpInItsOnDestroy",
    }, flags=("-e", "startActivities", "true"))
    check("Lifecycle order", {
        "LifecycleOrderTest": (
            "aSplashThatClearsItsTaskAndFinishesInOnResume aSplashThatFinishesFirstAndThenClearsItsTask "
            "aSplashThatClearsItsTaskInOnCreate aSplashThatClearsItsTaskInOnStart "
            "aFinishedActivityAboveTheOneThatComesBack finishInOnPauseWhileItIsMadeAgain "
            "finishInOnStopWhileItIsMadeAgain finishInOnDestroyWhileItIsMadeAgain "
            "finishOfTheOldOneAfterItWasMadeAgain recreateAndThenFinish recreateAndThenFinishInOnCreate "
            "finishAndThenRecreate finishInOnActivityResult finishInOnRestart finishInOnNewIntent "
            "finishInEachCallbackOfItsEnd finishAffinityOfTheOldOneAfterItWasMadeAgain "
            "finishAndRemoveTaskOfTheOldOneAfterItWasMadeAgain anOldOneKeepsNoneMadeAfterIt finishOfTheWholeTaskAfterARotation "
            "aNewIntentForAnAppBehindTheHomeScreen aStartOverAnAppBehindTheHomeScreen "
            "finishAffinityOfTheOldOneEndsThoseBelow finishAffinityInOnStopWhileItIsMadeAgainEndsThoseBelow "
            "finishAffinityInOnDestroyWhileItIsMadeAgainEndsThoseBelow finishAndRemoveTaskOfTheOldRootEndsThoseAbove "
            "navigateUpToOfTheOldOneAfterItWasMadeAgain navigateUpToInOnStopWhileItIsMadeAgain navigateUpToInOnDestroyWhileItIsMadeAgain "
            "finishActivityOfTheOldOne finishActivityOfWhatTheOldOneStarted finishAffinityEndsThoseBelow finishAffinityStopsAtAnotherAffinity "
            "finishAffinityAfterFinish finishAffinityAfterAStart finishAffinityCancelsTheResultOfOneBelow "
            "finishAffinityTellsNoneThatEndsOfItsResult finishAndRemoveTaskOfTheRoot finishAndRemoveTaskOfAnother"),
    }, flags=("-e", "startActivities", "true"))
    check("UI Automator app journeys", {
        "upgrade.AppUiAutomatorUpgradeTest": (
            "aBookingIsMadeThroughTheAccessibilityTree aDeepLinkOpensItsTab signingInIsRememberedUntilSigningOut "
            "theAccountScreenCoversTheSignedInOneUntilBack aPasswordIsDotsToAccessibility "
            "aFocusedEditTextTakesAKeyboardsEditing keysInjectedWithoutWaitingForAnimationsAreTyped "
            "aDrawerTakesItsItemsTheScrimAndASwipe aPropertyChangeAloneReachesTheScreen aProgressBarTurnsBetweenScreenshots"),
    }, flags=("-e", "startActivities", "true"))
    check("UI Automator list scrolling", {
        "upgrade.AppUiAutomatorUpgradeTest": "theLongListScrollsByAccessibilityActions",
    }, flags=("-e", "startActivities", "true"))
    check("Providers and services", {
        "BindServiceTest": "bindingAServiceThatIsNotInstalledReturnsFalse bindingThisAppsOwnServiceStillWorks "
                           "aServiceIsBoundWithBindServiceFlags unbindingARefusedConnectionCallsNothing "
                           "aConnectionBoundTwiceThenRefusedUnbindsQuietly "
                           "unbindingAfterARefusedBindStillEndsTheBindingThatSucceeded",
        "ContentProviderStartupTest": "theAppsProvidersAreCreatedBeforeItsOnCreate "
                                      "otherProcessProviderIsNotCreatedInMainProcessOnFirstUse",
        "OnceOnlyProviderTest": "theProviderIsInstalledForTheFirstTest theProviderIsStillInstalledForTheNextTest",
    }, declared=True)

    check("Biometrics without enrollment", {
        "BiometricsTest": "noSecureLockMeansNoFingerprint identityCheckIsNotActive aPromptForIdentityCheckAloneIsRefused",
    })
    check("Biometrics with enrollment", {
        "BiometricsTest": "anEnrolledFingerprintMeansASecureLock theConfirmCredentialIntentOfASecureLockCanBeStarted "
                          "identityCheckIsNotActive aPromptForIdentityCheckAloneIsRefused",
    }, flags=("--biometrics", "enrolled", "-e", "biometrics", "enrolled"))
    check("Device identity at launch", {
        "DeviceIdentityTest": (
            "theSerialLooksLikeADevicesAndIsThereBeforeTheApplicationStarts "
            "aFeatureGivenAtLaunchIsThereBeforeTheApplicationStarts "
            "aDefaultFeatureTakenAwayAtLaunchIsGone bluetoothOffAtLaunchIsOffBeforeTheApplicationStarts "
            "aBuildFieldGivenAtLaunchIsThereBeforeTheApplicationStarts"),
        "BuildOverridesTest": "buildTimeAndSecurityPatchHaveTheirDeclaredTypes",
    }, flags=("--serial", "R5CT20ABCDE", "--feature", "android.hardware.camera.any",
              "--feature", "android.hardware.wifi=false", "--bluetooth", "off",
              "--build", "MODEL=SimPhone9", "--build", "TIME=1704106800123",
              "--build", "VERSION.SECURITY_PATCH=2024-01-05",
              "-e", "serial", "R5CT20ABCDE", "-e", "feature", "android.hardware.camera.any",
              "-e", "absentFeature", "android.hardware.wifi", "-e", "bluetooth", "off",
              "-e", "model", "SimPhone9", "-e", "buildTime", "1704106800123",
              "-e", "securityPatch", "2024-01-05"))
    check("Settings at launch and test isolation", {
        "SlotStateTest": (
            "a_whatATestWritesIsGoneForTheNext b_aTestStartsWithNothingInSdcardOrTheSettingsButTheSeed "
            "c_aSeededSettingIsThereForEveryTest d_aSeedForADeviceControlsKeyGoesThroughThatControl "
            "e_aSeededFontScaleReachesTheTestsActivities"),
    }, flags=("--setting", "global:apksim_slot_seed=seeded", "--setting", "global:animator_duration_scale=0.5",
              "--setting", "system:font_scale=1.15", "--setting", "system:font_scale=1.3",
              "-e", "settingSeed", "seeded", "-e", "animSeed", "0.5", "-e", "fontSeed", "1.3"))
    check("Settings changes from the shell", {
        "SlotStateTest": "f_aShellFontScaleUpdatesTheSettingAndObservers",
    })
    check("Guest system services", {
        "SystemServiceManagersTest": (
            "theGameServiceTakesAnAppsState appLinksListTheManifestsWebHosts appLinksTakeTheShellsVerification "
            "midiHasNoDevicesAndTakesCallbacks aConversationKeepsItsStatusesWhileItsShortcutLasts "
            "lightsAreNotAnAppsToSet aBlobIsWrittenFromAnOffset aCommittedBlobIsReadAndLeased "
            "aBlobWithAnotherDigestIsRefused theSecurityStateIsTheBuilds "
            "theSdkSandboxLoadsNothingAndKeepsTheAppsInterfaces theDeviceLockAnswersOnlyItsOwnApp "
            "aFileOperationWithoutPrivateComputeStorageFails aHintSessionTakesReportsUntilClosed"),
        "PermissionGuardsTest": (
            "telephonyAnswersFollowReadPhoneState line1NumberFollowsReadPhoneNumbers "
            "overlappingTelephonyCallsDoNotLeakAGrant networkTypesAcceptReadBasicPhoneState "
            "phoneAccountFollowsReadPhoneNumbersFromTarget31 placeCallAcceptsManageOwnCallsOnly "
            "telephonyFollowsInstallAndMaestroRestart telecomAndSubscriptionsFollowReadPhoneState "
            "ownSelfManagedPhoneAccountsNeedManageOwnCalls bluetoothAdapterGettersNeedConnectOrScan "
            "passwordComplexityNeedsItsPermission contactKeysNeedReadContacts "
            "advancedProtectionNeedsItsPermission biometricCanAuthenticateNeedsUseBiometric"),
        "NoSimTelephonyTest": "noSimAnswersAreConsistentAndNonNull",
        "BleAdvertisingTest": "extendedAdvertisingLoopsBackToExtendedScans",
    })
    check("App tasks, widgets, keystore, and display details", {
        "AppTaskTest": (
            "theTaskIsTheActivitys theTaskIsThereInOnCreate excludeFromRecentsIsInTheTasksIntent "
            "finishAndRemoveTaskDestroysTheActivities taskRemovalGivesNewTaskId appTaskRemovalGivesNewTaskId "
            "aLaunchAfterTheLastActivityFinishedIsANewTask aLaunchRightAfterTheLastActivityFinishedIsANewTask "
            "recreateKeepsTheTask"),
        "AppWidgetTest": (
            "theManifestsWidgetsAreInstalled aBoundWidgetIsUpdatedDrawnClickedAndDeleted "
            "aHostHearsWhatItMissedWhileItDidNotListen allHostsAreDeletedAtOnce "
            "aWidgetIsUpdatedOnceItsSettingsAreDone aListsRowsComeFromItsServiceAndChange "
            "bitmapsOverTheLimitAreRefused aDisabledProviderIsNotInstalledUntilItIsEnabled "
            "aProviderChangesItsInfoWhileItRuns aPreviewIsKeptUntilItIsRemoved"),
        "KeyStoreTest": (
            "theDefaultKeyStoreTypeIsBksAndLoads androidKeyStoreSecretKeyEntryRoundTripsWithoutPassword "
            "androidKeyStorePrivateKeyEntryRoundTripsWithoutPassword "
            "androidKeyStoreSetEntryImportsSecretKeyAndTrustedCertificate "
            "androidKeyStorePrivateKeyKeepsItsCertificateChainAndIsFoundByIt "
            "keystoreKeysWorkWithTheWorkaroundProvidersCiphers "
            "aKeyNoCipherTakesIsRefusedAndAKeyOneTakesWorks"),
        "DisplayDetailsTest": "theModeCanBeNamed theShapeCoversTheDisplay",
    })
    check("Watch display details", {
        "DisplayDetailsTest": "aSquareDisplayStartsUpright",
        "WearAmbientTest": "sdkVersionAndPhoneFeatureGuard ambientManagerLifecycleNoDupDestroyAndReset",
    }, flags=("--device", "watch"))
    check("Tablet display details", {
        "DisplayDetailsTest": "aWideDisplayStartsUpright",
    }, flags=("--device", "tablet"))
    check("Foldables (phone)", {
        "FoldTest": "aDeviceThatDoesNotFoldReportsNoFold",
    })
    check("Foldables (open)", {
        "FoldTest": "openItReportsAFlatVerticalFoldAcrossTheMiddle halfOpenReachesARunningActivityAndTheNextTestStartsOpenAgain",
    }, flags=("--device", "pixel-10-pro-fold", "-e", "fold", "open"))
    check("Foldables (closed)", {
        "FoldTest": "closedTheCoverDisplayHasNoFold",
    }, flags=("--device", "pixel-10-pro-fold", "--fold", "closed", "-e", "fold", "closed"))
    check("System bars, touch mode, pinch, and wear ambient", {
        "SystemBarsTest": "barsTheDeviceLacksHaveNoInsets threeButtonNavigationIsA48dpBar hidingSystemBarsTakesTheirInsetsAway legacyFullscreenFlagsHideTheBars",
        "TouchModeTest": "noViewIsFocusedWhenTheScreenOpensOrComesBack focusIsNotAlwaysAssignedForThisAppsTarget",
        "TouchModeInputTest": "aClickableTakesRequestFocusOnlyOutOfTouchMode keyboardModeCarriesIntoADialog uiDeviceClickReentersTouchMode espressoKeysLeaveTouchModeAndClicksEnterIt espressoClickInAPopupWindowReentersTouchMode anInjectedKeyLeavesTouchModeInEveryWindow composeTestInputLeavesTouchModeAlone aLaterActivityStartsInTheDisplaysMode setInTouchModeReachesOpenWindows",
        "PinchTest": "pinchOpenEndsWithBothFingersLifted pinchCloseEndsWithBothFingersLifted",
        "WearAmbientTest": "sdkVersionAndPhoneFeatureGuard ambientManagerLifecycleNoDupDestroyAndReset",
    })
    check("System sources", {
        "SystemSourcesTest": (
            "networkStatsService everySourceAnswers wifiSignalLevelsAreADevicesZeroToFour "
            "apksimWifiIsAConnectedDevicesWifi offlineWifiIsDisconnected aStartupProviderReadsTheBattery "
            "requestNetworkGetsOneNetwork aRequestNothingSatisfiesTimesOut anExpiredRequestIsNotSatisfiedLater "
            "aRequestSatisfiedBeforeItsDeadlineOnABusyHandlerNeverExpires aSatisfiedRequestSurvivesALossPastItsDeadline "
            "offlineAndOnlineBeforeTheFirstCallbackArriveInOrder goingOfflineFromOnAvailableKeepsTheOrder "
            "theBatteryIsAStickyBroadcast offlineTheStickyConnectivityBroadcastSaysSo "
            "aCallbackWithoutAHandlerArrivesWhileTheMainThreadWaits"),
    }, network=True)
    check("Proc files", {
        "ProcFilesTest": (
            "theFilesAreThereBeforeTheApplicationIsMade everyWayOfOpeningItReadsTheSameProcess "
            "theStartTimeIsTheProcesss theCpuTimeGrowsWithWork statusStatmAndCommAgreeWithTheFramework "
            "procSelfIsThisProcesssFolder exeLeadsToAppProcess aLinkToAProgramSaysWhatItWasGiven "
            "theMachinesMemoryAndProcessorsCanBeRead nothingThereCanBeWritten aCopyHoldsWhatAReadDoes "
            "sysconfTellsOfTheSameMemory aFileThatNoDeviceHasIsNotFound theLimitsAreATable "
            "theBytesReadAndWrittenAreCounted anOpenFileIsListedWithItsPath lookingAtTheOpenFilesChangesNothing "
            "theThreadsAreListedByTheirIds threadNumbersAreWithinLinuxsRange thereIsNoThreadZero "
            "aThreadsPriorityIsFoundByItsId "
            "aPriorityOutOfRangeIsTheNearest aThreadsFolderIsInProcToo osStatTellsALinkFromWhatItLeadsTo"),
    })
    check("Simulated location", {
        "LocationUpdatesTest": "movingFixHasSpeedAndBearing requestUpdatesAndFlushOnExecutor",
    })
    check("Network stack, TLS, and CA folders", {
        "ConnectivityTest": "theActiveNetworkIsValidated",
        "TlsAlpnTest": "platformTlsSocketsAreSupportedAndTakeAlpn",
        "TrustManagerExtensionsTest": (
            "wrapsTheDefaultTrustManagerAndReturnsTheChainToItsAnchor rejectsAnUntrustedChain "
            "acceptsGenericTlsAuthTypeForDefaultTrustManager rejectsAnUntrustedChainWithGenericTlsAuthType "
            "genericTlsAcceptsEcAndEnciphermentOnlyRsaLeaves aSigningOnlyLeafPassesWithTheRsaAuthType "
            "callsATrustManagersOwnHostOverload callsATrustManagersOwnOcspOverload "
            "passesOnTheExceptionsOfATrustManagersOwnOverload rejectsANullTrustManager"),
        "CaFolderTest": "theSystemsFolderHasTheRoots theConscryptModulesFolderHasTheRoots neitherFolderCanBeChanged",
    })
    check("Network radios, details, and traffic stats", {
        "TrafficStatsTest": "countersAreNonNegativeAndIncrementOnSocketTraffic",
        "RadiosTest": (
            "a_wifiOffWithoutMobileDataLeavesNoNetwork b_mobileDataTakesOverWhenWifiGoesOff "
            "c_theWifiSignalReachesWifiInfoCapabilitiesAndRssiChanged d_wifiStateChangedSaysDisablingThenDisabled "
            "e_svcAndCmdSwitchTheRadiosAsOnADevice f_theAppsOwnSetWifiEnabledSwitchesIt "
            "z_eachTestStartsWithTheLaunchRadios"),
        "NetworkDetailsTest": (
            "a_theLeaseIsTheWifiNetworks b_bandwidthFollowsTheConditions "
            "c_mobileDataHasItsOwnDetails d_scanResultsNeedLocationAndWifi"),
    }, network=True)
    check("Network launch radios", {
        "RadiosTest": "y_theLaunchOptionsSetTheRadios",
    }, flags=("--cellular", "on", "--wifi-signal", "level:1", "-e", "radios", "launch"), network=True)
    check("Network replay", {
        "NetworkReplayTest": (
            "okHttpGetsTheRecordedAnswer httpUrlConnectionGetsTheRecordedAnswer "
            "offlineFailsLookupsAndTakesTheNetworkAway p_aTestStartsOnline "
            "anUnmatchedRequestIsAnswered599AndListed"),
    }, flags=("--network", "replay", ROOT / "testapks/composeapp/app/src/androidTest/network/greeting.har",
              "-e", "networkReplay", "true"), network=True)
    check("Network replay offline start", {
        "NetworkReplayTest": "startsOfflineWhenTheProfileSaysSo",
    }, flags=("--network", "replay", ROOT / "testapks/composeapp/app/src/androidTest/network/greeting.har",
              "--network-profile", "offline", "-e", "networkReplay", "true", "-e", "networkProfile", "offline"), network=True)
    check("Simulated camera disabled", {
        "CameraTest": ("theCameraFeaturesFollowTheOption aCameraAppIsThereOnlyWithACamera "
                       "cameraManagerListsABackAndAFrontCameraOrNone legacyCamerasFollowTheOptionAndNeedPermission"),
    }, flags=("--camera", "off", "-e", "camera", "off"))
    # Recorder and encoder surface tests run on macOS ARM64 below.
    check("Simulated camera", {
        "CameraTest": (
            "recordingProfilesMatchTheFakeCameras theCameraFeaturesFollowTheOption "
            "aCameraAppIsThereOnlyWithACamera cameraManagerListsABackAndAFrontCameraOrNone "
            "legacyCamerasFollowTheOptionAndNeedPermission camera2TakesOverALegacyCameraWithoutAFreeInterval "
            "legacyPreviewUsesTheSuppliedBufferAndRestartsAfterTheJpeg aLegacyPreviewGoesOnWhenTheAppReleasesItsSurface "
            "switchingCameraOffAndBackToPatternRecoversInSameSession "
            "availabilityCallbacksReportEveryCameraThenOpenAndClose openingTheCameraNeedsThePermission "
            "aPreviewFillsAnOpaqueReaderAndASurfaceTexture aPreviewGoesOnWhenTheAppReleasesItsSurfaces "
            "aRepeatingRequestFillsAnImageReaderWithChangingFrames "
            "cameraXBindsAPreviewAndAnAnalysisAndGetsFrames "
            "cameraXBindsAPreviewThatRequiresAFourByThreeSize "
            "cameraXAnalysesFramesAtARequiredFourByThreeSize"),
    }, flags=("--camera", "fake", "-e", "camera", "fake"))
    check("Simulated camera left-open cleanup", {
        "CameraLeftOpenTest": ("a_leavesACameraAndACallbackOpen b_findsEveryCameraFree c_openedAgainInOnOpenedIsOpen "
                               "d_leavesALegacyPreviewRunning e_reopensTheLegacyCameraAfterReset"),
    }, flags=("--camera", "fake", "-e", "camera", "fake", "-e", "apksimShareClass", "true"))
    check("Sensor registration and device controls", {
        "SensorsTest": (
            "aPhoneListsTheEmulatorsSensors theFeaturesFollowTheSensors "
            "aSecondRegistrationOfTheSameListenerAndSensorIsRefusedAndKeepsTheFirst "
            "onChangeSensorsDeliverTheirValueAtRegistration accuracyIsToldBeforeTheFirstEvent "
            "anAccelerometerListenerGetsAnEventAtOnceOnItsHandler gravityAndTheGyroscopeAreAtRest "
            "lightAndProximityFollowTheShellCommand lightSensorListenerAcrossRemovalAndRestoration "
            "aSensorTakenAwayIsGoneAndItsFeatureWith aSensorTakenAwayStopsItsEventsAndComesBackWithItsListener "
            "permissionGatedSensorsAreHiddenWithoutThePermission stepsCountAndTheHeartRateWatchNeedsAPermission "
            "theStepDetectorFiresOncePerStepWithRisingTimestamps tiltAccelAndShakeMoveTheAccelerometer "
            "flushAndBadRates"),
    })
    check("Thermal state and audio routing", {
        "ThermalTest": (
            "a_aListenerIsCalledAtOnceWithNone b_changesReachListenersInOrderAndTheGetterAgrees "
            "c_eachTestStartsFromNoneWithNoListeners d_aRemovedListenerHearsNothingMoreAndADuplicateIsOnce "
            "e_nullArgumentsAreRejectedAndLeaveNothingBehind "
            "f_listenersThrowingTheSameExceptionDoNotWedgeNotifications"),
        "ServiceAnswersTest": "theHeadroomFollowsTheThermalStatus anAppListensForSyncsAndAsksForOne",
        "AudioDevicesTest": (
            "choosingTheSpeakerIsSpeakerphone speakerphoneMovesTheCall speakerphoneOffKeepsAnotherDevice "
            "theFirstDeviceCallbackIsPosted devicesKeepTheirIdentity anAlarmKeepsItsMinimum"),
    })
    check("Library calls that failed", {
        "DateFormatTest": "theDayOfTheWeekStandsAlone aSubclassPassesItOn",
        "IntentSenderParcelTest": "byItself inABundle none",
        "MediaRoutesLastTest": "inOneTest andInTheNext theProcessRunsInOneTest theProcessRunsInTheNext",
    })
    check("Bluetooth scans and permissions", {
        "BleTest": (
            "a_aScanFindsThePeripheralWithItsAdvertisementOnTheMainThread "
            "a_bFiltersAndRepeatsFollowTheAdvertisingIntervalOnTheClock "
            "a_cFirstMatchAndMatchLost "
            "a_dBatchedResultsAndAPendingIntentScan "
            "e_aScanningWithoutBluetoothScanThrows "
            "e_bWithoutLocationAScanRunsAndFindsNothing "
            "e_bbRevokingLocationMidScanStopsTheResults "
            "e_cConnectingWithoutBluetoothConnectThrows "
            "e_dASixthScanWithinThirtySecondsHearsNothing "
            "f_aTheAdapterGoingOffDropsConnectionsAndTheScanner "
            "z_eachTestStartsWithTheLaunchPeripheralsOnly"),
        "BleFilterTest": "scriptedAdvertisementsMatchMaskedServiceAndManufacturerData",
    })
    check("Bluetooth headphones and serial sockets", {
        "ClassicBluetoothTest": (
            "headphonesConnectAndDisconnectWithADevicesBroadcasts mediaPlaysOnTheHeadphonesWhileTheyAreConnected "
            "aSerialSocketCarriesBytesBothWays aManifestReceiverHearsOfAConnection "
            "theServicesOfTheProfilesFollowTheAdapter aDeviceSaysNothingWithoutBluetoothConnect "
            "aPairedDeviceIsNotPairedAgain nothingIsPairedAtATestsStart"),
    })
    check("Bluetooth GATT and pairing", {
        "BleTest": (
            "b_aConnectDiscoverReadWriteOnABinderThread "
            "b_dAScanStartedFromAGattCallbackWithoutAHandler "
            "b_bNotificationsNeedTheCccDescriptorAndFollowTheTimeline "
            "b_cTheDeprecatedCallbacksAndAHandler "
            "b_eASecondClientSharesTheLinkItsMtuPhyAndGetsItsOwnNotificationPayload "
            "d_aBonding "
            "d_bATimelineIsReadInPhaseWithoutASubscriptionAndAnExplicitValueHoldsUntilTheNextStep "
            "d_cPairingInterruptedEndsUnbonded "
            "d_dPairingAcrossAnAdapterPowerCycleEndsUnbonded"),
    })
    check("Bluetooth reconnection", {
        "BleTest": (
            "c_aThePeripheralGoingAwayOrHangingUp "
            "c_aaAnswerDelayedByLatencyIsDroppedWhenTheLinkEndsFirst "
            "c_abAnswerDelayedByLatencyArrivesWhenTheLinkStaysUp "
            "c_acDisconnectDuringPendingReadThenReconnectReadsNewValue"),
    })
    check("Bluetooth connection timeouts", {
        "BleTest": (
            "c_bADirectConnectionToNothingFailsAfterThirtySeconds "
            "c_cAnAutoConnectWaitsForThePeripheral"),
    })
    check("Health Connect", {
        "HealthConnectTest": (
            "a_grantedPermissionsAreTheAppsOwn b_insertAndReadBackInOrderAndByPage "
            "c_aReadFiltersIntervalsByTheirStart d_anUpsertByClientIdReplacesTheRecord "
            "e_heartRateAggregates e_stepsTotalsSplitIntervalsByOverlap "
            "f_changesTokenSeesAnInsertThenADeletion g_aReadWithoutItsPermissionThrowsSecurityException "
            "g_writesAggregatesTokensAndDeletesNeedTheirPermission i_aWriteOnlyAppReadsItsOwnRecords "
            "j_descendingPagesAndReadByIdAndUpdate k_anEmptyClientIdIsNone "
            "l_weightAggregates m_localTimeFiltersAndGroupsByPeriod "
            "n_tooManyGroupsAreRefused o_changesComeInPagesAndABadTokenIsExpired "
            "p_sessionDurationsLeaveOutAwakeAndPauses h_theSeededWeek "
            "r_seedOwnershipAndShellEdits q_preexistingUnrelatedRecordsSurviveSetupSkipAndTeardown"),
    }, flags=("--health", "week", "-e", "healthSeed", "week"))
    check("Simulated microphone and audio capture", {
        "MicrophoneTest": (
            "aFileIsHeardOnceThenSilence channelsAreMixedAndCopied aFileIsResampledToTheRecordersRate "
            "floatsBytesAndDirectBuffersHoldTheSameSound readsKeepTheMicrophonesPace "
            "stopEndsABlockedReadAndStartBeginsAgain startRightAfterStopDoesNotKeepABlockedRead "
            "aBufferThatIsNotDirectGetsNothing offIsSilenceAndABadFileChangesNothing "
            "eachSwitchIsHeardFromWhenItWasMade"),
        "AudioRecordProbeTest": (
            "syntheticPatternAssertionRejectsSilenceAndWrongPatterns "
            "syntheticMicrophoneEndToEndAcceptance"),
        "VisualizerTest": "captureSizeRangeIsNeverNull maxCaptureRateIsPositive captureSizeIsValidatedAndReadBack",
    }, flags=("--mic", "synthetic", "-e", "mic", "synthetic"))
    check("Media playback, files, and capture", {
        "MediaPlayerParamsTest": (
            "anAppReadsAndSetsTheSpeedInOnPrepared theSpeedMovesThePositionAndTheEnd "
            "aNewSpeedGoesOnFromThePositionReached seekAndReprepareKeepTheRate "
            "startingAgainWhilePlayingChangesNothing speedZeroPausesAndStartResumesAtTheSpeedBefore "
            "aSpeedResumesAPausedPlayer "
            "fieldsNotSetKeepTheirValue statesWithoutAPlayerThrowAndResetForgets "
            "unsupportedValuesThrowAndChangeNothing anAudioTrackKeepsItsParams "
            "aMediaSyncHasParams aShortLoopKeepsPlaying syncParamsAreKeptUntilPlaybackStarts"),
        "MediaFilesTest": (
            "anExtractorGivesAnMp4sTracksAndSamples anExtractorGivesAFlacFileAsPcm anExtractorGivesAnyWavAsPcmOf16Bits anExtractorGivesAnMp3sAndAnAdtsFilesFrames aDecoderForPcmHasRoomForWhatTheFormatSays aSourceThatIsNotThereThrows "
            "countsAndLengthsAFileCannotHoldAreNotBelieved whatAMuxerWritesComesBackAsItWentIn"),
        "MediaCaptureTest": (
            "microphoneWritesTimedAacToAnMp4 syncReturnsAudioAndAnchorsTimeAtItsPresentationTimestamp"),
    })
    check("Media HTTP sources", {
        "MediaCaptureTest": (
            "httpHeadersAndMovieBytesReachAllThreeReaders prepareAsyncWaitsForTheServerOffTheCallingThread "
            "failedHttpDownloadReportsAnErrorDuringPreparation"),
    }, network=True)
    check("Writable MediaStore", {
        "MediaStoreTest": (
            "aPendingDownloadIsHiddenUntilItIsPublished aNameThatIsTakenGetsANumberAndAMissingExtensionItsTypes "
            "renamingAndMovingTakeTheFileAlong selectionsSortOrdersAndLimits eachCollectionTakesItsOwnTypesAndFolders "
            "aRewrittenItemIsOfALaterGeneration aSavedPictureHasItsSizeAndAThumbnail "
            "observersHearOfAnItemFromInsertToDelete aFileWrittenWithoutMediaStoreIsListedOnceScanned "
            "anItemWhoseFileWasRewrittenByPathIsReadAgain anItemWhoseFileWasRenamedInCaseByPathHasTheNewName "
            "anItemWhoseFileWasDeletedByPathIsGone aFileAddedByPathIsListedAlsoAfterAnotherItemWasOpened "
            "aTrashedItemIsHiddenButNotGone namesThatDifferOnlyInCaseAreTheSameName "
            "filesThatDifferOnlyInCaseAreListedOnce aBrokenVideoIsListedAndHoldsUpNothing "
            "theSharedStorageIsMounted"),
        "MediaStoreTargetTest": (
            "invalidItemQuery invalidItemUpdate invalidItemUpdateWithBundle invalidItemDelete "
            "invalidItemDeleteWithBundle downloadsWithSlash imagesWithSlash validItemsAndCollectionsKeepTheirScope "
            "internalRead internalWrite internalThumbnail internalMutationsIgnoreOwnershipOfAnExternalPicture"),
    })
    if platform.system() == "Darwin" and platform.machine().lower() in ("arm64", "aarch64"):
        check("Media codecs", {
            "MediaCodecsTest": (
                "anAacEncodersPacketsAreTheSoundThatWentIn anAacDecoderSaysWhatAQueuedConfigurationGives "
                "anAacEncoderTakesFloats anAacEncoderKeepsToItsBitRate "
                "anAacEncoderWorksWithCallbacksAndItsPacketsMakeAFile "
                "aFlacFileIsTheSoundThatWentIn anOpusFileIsHeard anOpusFileInWebMIsHeard anOpusDecoderGoesOnFromASeek "
                "aWebMsPicturesAreDecoded anH264EncodersPicturesAreTheOnesThatWentIn "
                "anH264EncoderMakesKeyFramesWhenItShould anH264EncoderKeepsToItsBitRate "
                "theListSaysWhatTheEncodersDo everySoundSettingListedOpensAndTheOthersDoNot "
                "everyPictureSettingListedOpensAndTheOthersDoNot anEncoderCanBeStoppedAndUsedAgain "
                "whatACanvasDrawsInAnEncodersSurfaceIsEncoded aDrawingThreadWaitsForAnEncoderNobodyEmpties "
                "anInputSurfaceIsForAnEncoderConfiguredForOne aDecodersPicturesGoIntoAnEncodersSurface "
                "aViewShowsAPictureWithoutARotationAsItIs "
                "whatOpenGlDrawsInAnEncodersSurfaceIsEncodedAtItsTimes "
                "aPersistentSurfaceGoesFromOneEncoderToTheNext "
                "aWindowMadeBeforeAnEncoderHasItsSurfaceDrawsWholePictures "
                "whatOpenGlDrawsForAMediaRecorderIsInItsMovie"),
            "MediaCaptureTest": "surfaceFramesMakeADecodableMovie",
            "SurfaceProducerTest": "aCodecDrawsOnWhenTheAppReleasesItsSurface aMediaSyncDrawsOnWhenTheAppReleasesItsSurface "
                                   "aReleasedCodecKeepsNoConsumer",
            "MediaFilesTest": (
                "indexedPicturesAreInPresentationOrder indexedPicturesAcrossAKeyFrameMatchSeparateReads "
                "aRetrieverReadsAMoviesFactsAndAPicture"),
            "MediaStoreTest": "aVideoSavedToDownloadsHasItsFactsAndPlaysFromItsUri theOldCallsGiveTheSavedPicture",
        })
        check("Simulated camera encoder and recorder", {
            "CameraTest": "aCameraSessionWritesToAnEncodersSurface aCameraSessionWritesToTheRecorderSurface",
        }, flags=("--camera", "fake", "-e", "camera", "fake"))
    if args.native_arm64:
        names = [(cls, method) for cls, methods in LOADER.items() for method in methods.split()]
        for at in range(0, len(names), 40):  # each test has a new VM, and a launch has 120 s
            part = {}
            for cls, method in names[at:at + 40]:
                part[cls] = part.get(cls, "") + " " + method
            check(f"ELF loader and C library, natively ({at // 40 + 1})", part, **NATIVE)
    ways = [(" (interpreted ARM64)", INTERPRETED)] + ([(" (native ARM64)", NATIVE)] if args.native_arm64 else [])
    if args.descriptors:
        offline_child_libraries(check)
        for way, how in ways:
            check("Guest descriptor ownership" + way, {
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
                    "appendedDescriptorOutlivesBothParcels discardedParcelDataReleasesUnreadWriters "
                    "theOffsetGoesWithTheDescriptor twoTransfersOfOneDescriptorAreIndependent"),
                "ProcFilesTest": "mapsAndSmapsDescribeTheLoadedLibrary",
            }, **how)
        check("OS files, memory, crypto and file watching", {
            "CipherTest": "aesGcmCanBeSetUpAgainWithTheSameKeyAndIv passwordBasedEncryptionTakesASaltOfAnyLength",
            "OsFilesTest": (
                "statOfNothingFails statTellsOfTheFileItself lstatTellsOfTheLink fstatTellsOfTheOpenFile "
                "statvfsTellsOfTheFileSystem openFollowsItsFlags openOfAMissingFileMakesNoneByItself "
                "aFolderIsOpenedAndSynced aDescriptorIsUsedAsItWasOpened aFileIsReplacedThroughATemporaryOne "
                "renameMovesOrFails removeRemoves mkdirMakesOneFolder theFoldersOfAContextAreMade "
                "theExternalFoldersOfAnAppAreInItsOwn mkfifoMakesAPipe accessTellsWhatMayBeDone sendfileCopies "
                "aFileIsCopiedWhole anInterruptedThreadKeepsItsFiles aFullPipeStopsSendfile aPipeIsCopied "
                "aPipeCarriesBytes readvAndWritevUseEveryBuffer spaceIsAllocated "
                "allocatingLeavesWhatAnotherThreadWritesPastIt externalStorageIsTheSameFiles "
                "theProcessesFilesAreJavas anErrorSaysWhatItIs"),
            "OsLinuxFdTest": (
                "lseekMovesFileDescriptorForSetCurEnd lseekRejectsNegativeOffsetAndInvalidWhence "
                "ftruncateShrinksAndExtendsWithoutMovingPosition preadPwriteAndSyncWorkOnOffsets"),
            "OsMemoryTest": (
                "aSharedMappingIsTheFile aPrivateMappingKeepsItsChanges aLaterPageIsMapped "
                "anonymousMemoryIsEmptyAndTheApps wrongArgumentsAreRefused aReadOnlySharedMemoryIsNotMappedToWrite"),
            "FileObserverTest": "missingParentDoesNotPreventAnotherWatch",
        })
        for way, how in ways:
            check("Native descriptors, environment, logcat, bitmaps and inotify" + way, {
                "OsDescriptorsTest": (
                    "aClosedDescriptorIsClosed aNativeDescriptorIsClosed openAndCloseLeaveNothingOpen "
                    "aStreamsDescriptorIsClosedOnce aClosedStreamsDescriptorIsNotClosedAgain "
                    "aParcelFileDescriptorsOwnIsClosed whatIoUtilsClosedStaysOneClose standardOutputStaysOpen "
                    "aDuplicateSharesTheOpenFileAndOutlivesIt dup2TakesTheNumberAsked fcntlAsksAndSets "
                    "aPipeEndsWhenItsWriterIsClosed aWriteToAPipeNobodyReadsIsEpipe aNonBlockingPipeSaysTryAgain "
                    "aParcelHasADescriptorOfItsOwn aReadersDescriptorOutlivesTheParcel aRecycledParcelLetsGo "
                    "anAdoptedParcelFileDescriptorGoesThroughAParcel aParcelFileDescriptorSentAndClosedIsRead "
                    "aSentSharedMemoryOutlivesItsMaker aSharedMemorysProtectionGoesWithItsCopies aFileIsNoSharedMemory "
                    "aDroppedSharedMemoryClosesOnlyItsOwn anImagesExifIsReadByDescriptor "
                    "closesOfManyThreadsHitTheirOwnFiles"),
                "OsEnvTest": (
                    "androidDefaultsArePresentAndAligned pathIsTheDevices systemGetenvReadsTheSameEnvironment "
                    "setGetAndOverwriteEnvironmentVariables "
                    "environReflectsSetAndUnset unsetenvOfMissingVariableSucceeds invalidNamesAndNullsAreRejected "
                    "nativeAndJavaShareAppScopedEnvironment concurrentReadAndWriteStayConsistent"),
                "InotifyTest": (
                    "aFoldersFilesAreToldOf watchesAreOneForEachFileAndEnd theDescriptorReadsAsLinuxs "
                    "manyFilesAtOnce aFileCutShorterIsModified quickRenamesAreToldAsTheyWere "
                    "aFullQueueSaysThatEventsAreLost"),
                "NativeLogTest": (
                    "nativeLinesStandInLogcatInTheOrderTheyWereWritten nativeLinesHaveTheThreadJavasHave "
                    "nativeLinesHaveTheTimeAndTheProcess"),
                "NativeBitmapTest": (
                    "infoDescribesEachConfig lockedPixelsAreRgbaAndPremultiplied writesReachJavaAfterTheUnlock "
                    "otherConfigsKeepTheirLayout rgba1010102IsOnePackedWordPerPixel copiesOneLockedBitmapIntoAnother "
                    "nestedLocksShareThePixels threadsLockingOneBitmapKeepEveryWrite dataSpacesFollowTheColorSpace "
                    "compressEncodesTheLockedPixels"),
            }, **how)
        check("Native --skip-library", {
            "NativeLoaderTest": "aSkippedLibraryIsALinkErrorNamingItsEntry",
        }, flags=("--allow-native", "--translate-arm64", "--skip-library", "pagefixtureskipped", "-e", "skipLibrary", "true"))
    if args.graphics:
        for way, how in ways:
            check("Java and ARM graphics" + way, {
                "SurfaceProducerTest": "aCanvasDrawsIntoAReader aReaderNothingDrewIntoHasNoImage aClosedReaderHasNoImage "
                                       "aHardwareCanvasDrawsIntoAReader aCanvasDrawsIntoASurfaceTexture "
                                       "anOpaqueReadersImagesAreHardwareBuffers aHardwareBufferIsWhatItWasCreatedAs",
                "NativeEglTest": "aNativeContextDrawsIntoAPbuffer aMultisampledFramebufferKeepsWhatIsDrawn "
                                 "aWindowSurfacesFramesReachTheTextureView aWindowAskedForFourSamplesIsDrawn "
                                 "aFixedOddSizeKeepsItsRows aLockedWindowsPixelsReachTheTextureView "
                                 "anRgbxBufferIsOpaque anOpaqueTextureViewIgnoresAlpha aTextureViewsWindowIsRgba "
                                 "aSurfaceAskedForTwiceIsOneWindow aWindowKeepsItsSizeForTheSurfaceThatIsLeft "
                                 "aCanvasDrawsIntoTheTextureView aTerminateLeavesTheOthersDrawing "
                                 "aWindowIsSharedByThreads aRenderThreadDrawsUntilItIsStopped "
                                 "multisampledFramebuffersOnSeveralThreads aPendingExceptionIsTheCallers "
                                 "aSurfaceDestroyedDuringASwapLeavesNoError javasGlesSamplesAnExternalTexture "
                                 "aProgramSamplesTheTextureItDeclares aSurfaceTexturesFrameIsAnExternalTexture "
                                 "aHardwareBufferIsAnExternalTexture",
                "GlesTest": "aConfigWithoutASurfaceTypeIsFound aMultisampledFramebufferKeepsWhatIsDrawn "
                            "drawsATriangleIntoAPbuffer egl10RendersIntoAWindowSurfaceOfASurfaceTexture "
                            "javaEglDrawsIntoAStandaloneSurfaceTexture javaEglDrawsIntoAnImageReader "
                            "nativeCodeAsksTheContextJavaMadeCurrent nativeCodeDrawsInTheContextJavaMadeCurrent "
                            "theDisplayGoesWithItsLastUser threadsThatComeAndGoEachGetAPbuffer",
            }, **how)
    if args.webview:
        check("Offline WebView", {
            "WebViewPageTest": "aDownloadIsNoFailedPage aJavascriptInterfaceAnswersTheScriptThatWaits "
                               "aLoadRightAfterAnotherTakesItsPlace aLoadThatIsStoppedOrReplacedSettles "
                               "anUnknownSchemeIsAnErrorUnlessTheAppTakesIt theAddressAndTitleAreTheLastPages "
                               "aPageMovesInItself aPageStoppedAsItEndsFinishesOnce aPageThatChangesEverySecondIsDrawn "
                               "aScriptIsNotATouch aScriptNamesAPageNothingWasLoadedInto "
                               "aTextLeavesNoCookies aTextLeavesNoCookiesEither aTextSharesItsCookiesWithTheApp "
                               "aVeryLongPageIsDrawnFromItsTop aViewAsHighAsItsPage aViewAsHighAsItsPageStopsGrowing "
                               "aViewInNoWindowIsDrawn aboutBlankIsAPage callbacksComeInOrder evaluateJavascriptAnswersJson "
                               "loadDataTakesTextAsItIs reloadAndStop thePageFillsTheViewAndIsDrawn withoutJavaScriptNoneRuns",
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
                                   "againAfterTheDeviceWasReset serviceWorkerSettingsStartAfresh darkeningIsKeptForEachView "
                                   "profilesAreChosenOnceAndOwnTheirManagers",
        }, flags=("--webview", "offline"))
        check("WebView accessibility tree", {
            "WebViewTreeTest": "aPageIsToldAsOnADevice aPasswordStaysMaskedWhateverItsRole whatIsHiddenIsNotTold "
                               "framesAndShadowRootsAreInIt aFormsFieldsMayHaveTheNamesOfItsProperties "
                               "aLargePageHasABoundedTree theTreeFollowsThePage whatIsScrolledAwayHasNoArea "
                               "anAccessibilityClickActivatesThePage actionsReachThePage uiAutomatorFindsAndTaps "
                               "aNodeOfThePageBeforeIsNoneOfThisOne",
        }, flags=("--webview", "offline", "-e", "webview", "true"))
        webview_files(check)
        check("WebView request interception", {
            "WebViewInterceptTest": "aPageAndItsPartsAreTheApps anAnswerWithNothingInItIsAnError "
                                    "whatIsLeftAloneFailsOnce oneSlowAnswerHoldsUpNoOther anAnswerCanBeAStream "
                                    "eachViewAsksItsOwnClient anotherSitesAnswerNeedsItsWord whatIsPostedCanBeAnswered "
                                    "aVideoIsTheAppsToo aPartOfAnAnswer aPartTheAppSaysItself theOlderMethodIsAskedToo "
                                    "aClientThatComesLaterIsAsked thePageThereIsAskedAboutToo aTextsLinkIsAskedAbout "
                                    "filesAreAskedAbout aMethodWhoseClassComesLaterIsThereThen "
                                    "aClientMayNameAClassTheAppLacks anObjectMayNameAClassTheAppLacks "
                                    "aSiteIsAskedForItsIcon anIconTheAppAnswersIsAskedForAgain",
        }, flags=("--webview", "on", "-e", "webview", "true"))
        # --no-network closes loopback too on ART.
        check("WebView icon of a page on this device's server", {
            "WebViewInterceptTest": "aPageOfThisDevicesServerHasItsIcon",
        }, flags=("--webview", "on", "-e", "webview", "true"), network=True)
        webview_messages(check)
        check("WebView dialogs", {
            "WebViewDialogsTest": "theAppsChromeClientAnswers withoutAChromeClientEachIsCancelled aPageThatAsksAsItLoads "
                                  "aDestroyedViewsDialogIsOver aMoveWithinThePageKeepsItsDialogs "
                                  "aLoadLeavesAnOpenDialogBehind aLoadLeavesTheNextDialogBehindToo "
                                  "aPlaceOverATextLeavesTheDialogBehind aReloadLeavesTheDialogBehind "
                                  "thePageBehindAnErrorPageAsksNobody theFrameworksDialogsAreShown",
        }, flags=("--webview", "on", "-e", "webview", "true"))
        check("WebView input (touch and frames)", {
            "WebViewInputTest": "aTapIsATouchAndAClick onlyATouchIsAUserActivation aPageThatTakesTheTouchHasNoClick "
                                "aTapThatLeadsToAnotherPage aFieldWithoutItsPickerSaysSo aLinkAsksTheApp aTapInAFrame "
                                "fieldsInAFrame fieldsInAFrameOfAnotherOrigin fieldsInAFrameOfAnotherOriginsFrame "
                                "theKeyboardOfAFrameOfAnotherOrigin theFingerThatLiftsLast "
                                "aLongPressIsTheAppsOrThePages twoFingers aDragScrollsThePage",
        }, flags=("--webview", "offline", "--soft-keyboard", "-e", "webview", "true"))
        check("WebView input (scroll and gestures)", {
            "WebViewInputTest": "aFlingGoesOnAndATouchStopsIt aPageStillDrawsDuringFastScrolling "
                                "anElementOfThePageScrolls touchActionAndPreventDefaultKeepTheFinger "
                                "theAppAndThePageScroll theWheel aViewWithThePagesHeightStopsAtTheEnd "
                                "aViewWithThePagesHeightTakesTaps aPageThatLocksItsScrolling "
                                "aPageWithPlacesOfItsOwnToStop aFingerTakenAwayScrollsNoMore "
                                "aFingerHoldsWhatTheOneBeforeWouldFling aSwipeIsNoUserActivation "
                                "aParentMayTakeTheFinger aPageWithoutScripts",
        }, flags=("--webview", "offline", "--soft-keyboard", "-e", "webview", "true"))
        check("WebView input (keys and fields)", {
            "WebViewInputTest": "keysTypeInTheField aPageThatTakesAKeyHasNoText whatThePageHasNoUseForComesBack "
                                "tabLeavesThePageAtItsEnd theFieldSaysWhatItTakes aFieldOrItsFormSaysWhatIsCapital "
                                "aFieldIsWhatItsTypeSays aPasswordThatIsShownIsOneStill nextIsTheFieldTheTabKeyGoesTo "
                                "thePageHasTheLastWord theViewsFocusIsThePages",
        }, flags=("--webview", "offline", "--soft-keyboard", "-e", "webview", "true"))
        check("WebView input (keyboard, clipboard and dialogs)", {
            "WebViewInputTest": "theKeyboardComesWithTheFocusNotWithAChange anInputMethodEditsTheField "
                                "anInputMethodDeletesAroundTheCursor theKeyboardComesAndGoesWithTheField "
                                "theKeyboardOfAnotherViewStays theClipboardIsTheDevices aSelectIsADialog "
                                "aTapIsDrawnOnceItIsSettled aTapIsDrawnInThePageAfterOneThatEnded aPageThatNeverAnswersHoldsNobodyUp",
        }, flags=("--webview", "offline", "--soft-keyboard", "-e", "webview", "true"))
        webview_navigation(check)
    if getattr(args, "online_webview", False):
        check("WebView localhost", {
            "WebViewLocalhostTest": "aPageAndItsPartsAreTheApps backAndForward whatIsPostedCanBeAnswered "
                                    "aVideoSeeks whatIsNotThereFails aServerIsAskedForTheRest filesAreSentWhole "
                                    "aPageGoesElsewhereAndIsLedBack whatNobodyWaitsForEnds anAppsStreamIsClosedOnce "
                                    "aFileIsForTheDownloadListener aLoadWithoutAPageLeavesTheOneThereIs "
                                    "aPageGoesToTheAppsByItself aClientSetAfterTheLoadIsAsked "
                                    "twoLoadsInOneTurnEndWithTheSecond aClientAfterARefusedLoad "
                                    "whatIsTooMuchOrGivenUpIsSaid eachViewHasItsOwn",
        }, flags=("--webview", "on", "-e", "webview", "true"), network=True)
        check("WebView network (requests and redirects)", {
            "WebViewNetworkTest": "aPageArrives aPageFromAssetsUsesTheWeb theWebIsNotLedToTheAppsFiles "
                                  "theAppIsAskedOnEveryHop anHttpErrorIsAPageToo anHttpStatusThatIsNoneIsHeard "
                                  "reloadTwiceStaysOnThePage aLoadFromWithinTheEndOfAnotherCanBeStopped "
                                  "nothingAndAFileLeaveThePageThere aPageThatGoesToAFileWhileItLoadsEnds "
                                  "reloadWithoutAPageLoadsAgain aFailureHasAndroidsNameForIt aPageThatBreaksOffStays "
                                  "aServerThatNeverAnswersHoldsNobodyUp whatAPageAsksFor aFormIsPostedOnce",
        }, flags=("--webview", "on"), network=True, fixture=True)
        check("WebView network (forms, moves, and cookies)", {
            "WebViewNetworkTest": "aFormThatFailsWasAPost aFormForANewWindowIsPosted anAddressIsSentAsABrowserSendsIt "
                                  "aTextMayNameTheWeb aTextMayNameWhatIsBesideIt aScriptMayNameWhatIsBesideIt "
                                  "aPageMovesWhileALinkLoads aPageChangesItsAddress aNewWindowIsThisView "
                                  "reloadIsOfThePageThatIsThere theUserAgentIsAnAndroidWebViews "
                                  "profilesIsolateCookiesAndStorage clearingCookiesWaitsForAnotherViewsRules "
                                  "defaultHasCookiesAfterANamedPage defaultCanRefuseCookiesAfterANamedPage",
        }, flags=("--webview", "on"), network=True, fixture=True)
        check("WebView network (cookies and history)", {
            "WebViewNetworkTest": "aProfileWithoutAnInterceptorDoesNotBorrowOne theAppsCookiesAreThePages "
                                  "aTextHasTheCookiesOfItsAddress aPagesCookiesAreTheApps removedCookiesAreGoneFromPages "
                                  "pagesHaveNoCookiesInAnAppThatAcceptsNone noneIsSentFromTheStartToo "
                                  "aScriptsCookieIsThereForTheCallAfterIt theAppGoesBackAndForward "
                                  "aPageGoneBackToIsWhereItWas textsAndFailuresHaveTheirPlace "
                                  "thePagesOwnHistoryIsTheApps aFormIsNotSentAgainByGoingBack "
                                  "aFormsAnswerCanMoveInItself aFailureInTheFormsPlaceIsNoForm aTitleStaysWithItsEntry",
        }, flags=("--webview", "on"), network=True, fixture=True)
        check("WebView network (headers, downloads, and intercept)", {
            "WebViewNetworkTest": "aStoppedMoveLeavesTheListAlone backOverATextToAPlaceInOnePage "
                                  "theListIsClearedSavedAndRestored theAppPosts theAppsHeadersGoWithItsPage "
                                  "theAppsHeadersStayOnItsSite aTextMayHaveAFileToFetch aFileIsTheAppsToFetch "
                                  "whatTheAppLeavesIsTheServers aRedirectIsAskedAboutOnce "
                                  "aSecondViewIsAskedAboutAServerTheFirstHas whatFailsSaysWhyOnce "
                                  "aServerOfThisMachineIsNotAskedAbout aPageThatIsAskedAboutIsTheSamePage "
                                  "aTestLeavesNothingForTheNext norTheNextForThisOne",
        }, flags=("--webview", "on"), network=True, fixture=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--offline-child-only", action="store_true",
                        help="run just the child DEX loader JNI checks with translated ARM64 and no network")
    parser.add_argument("--descriptors", action="store_true", help="exercise guest Java and translated ARM64 file ownership")
    parser.add_argument("--graphics", action="store_true", help="translate the trusted sample's ARM64 GLES library")
    parser.add_argument("--native-arm64", action="store_true",
                        help="Apple Silicon: the trusted sample's ARM64 libraries run natively, and so again with --descriptors and --graphics")
    parser.add_argument("--webview", action="store_true", help="exercise local pages using the offline macOS adapter")
    parser.add_argument("--webview-callbacks-only", action="store_true",
                        help="run just the file and navigation callback groups on macOS")
    parser.add_argument("--online-webview", action="store_true", help="exercise online localhost WebView pages on macOS")
    parser.add_argument("--art-install", type=Path, metavar="DIR", help="run the installed macOS release in a fresh home")
    args = parser.parse_args()
    if args.art_install:
        if platform.system() != "Darwin":
            parser.error("--art-install requires macOS")
        ready = runpy.run_path(str(ROOT / "scripts/art-ready.py"))
        with tempfile.TemporaryDirectory(prefix="installed guest ") as directory:
            home = Path(directory)
            try:
                engine = ready["Engine"].installed(args.art_install, home)
            except ready["SetupError"] as error:
                parser.error(str(error))
            suite(args, partial(run_group, engine.command, home, engine.env()))
    else:
        suite(args, partial(run_group, [ROOT / "apksim", "--engine", "art", "--no-defaults"], ROOT, None))
