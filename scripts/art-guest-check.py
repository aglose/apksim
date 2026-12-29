#!/usr/bin/env python3
"""Additional ART AndroidX checks. Build the debug Compose app and its test APK first."""
import argparse
from functools import partial
import platform
import runpy
import tempfile
from pathlib import Path
import subprocess

import instrument

ROOT = Path(__file__).resolve().parents[1]
APKS = ROOT / "testapks/composeapp/app/build/outputs/apk"
PACKAGE = "dev.apksim.composeapp."


def run_group(command, cwd, env, name, methods, declared=False, flags=()):
    expected = {(PACKAGE + cls, method) for cls, tests in methods.items() for method in tests.split()}
    selector = ",".join(sorted(cls + "#" + method for cls, method in expected))
    cmd = [*command, "--headless", "--no-network", "--timeout", "120",
           "--instrument", APKS / "androidTest/debug/app-debug-androidTest.apk", "-e", "class", selector]
    if declared:
        cmd.extend(["--processes", "declared"])
    run = subprocess.run([*cmd, *flags, APKS / "debug/app-debug.apk"], cwd=cwd, env=env, capture_output=True, text=True, timeout=135)
    if env is not None and "[apksim] experimental art engine" not in run.stderr:
        raise AssertionError(f"{name}: installed ART did not start\n{run.stderr[-1000:]}")
    results, _, unfinished = instrument.parse_all(run.stdout)
    passed = {(cls, method) for cls, method, outcome, _ in results if outcome == "passed"}
    if run.returncode or unfinished or len(results) != len(expected) or passed != expected:
        raise AssertionError(f"{name}: missing or failed {sorted(expected - passed)}, unfinished {unfinished}\n"
                             f"{run.stdout}\n{run.stderr[-1000:]}")
    if declared and f"process {PACKAGE[:-1]}:other started, pid " not in run.stderr:
        raise AssertionError("the other provider process did not start")
    print(f"{name}: {len(passed)} passed", flush=True)


def suite(args, check):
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
    check("UI Automation and windows", {
        "conformance.UiAutomatorConformanceTest": "setTextFillsAField aScrollEventsSourceIsTheScrolledView pressBackClosesADialog",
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
    check("Activity stack", {
        "StackWindowsTest": "aTaskSentToTheBackShowsNoWindow aTaskBroughtBackShowsItsWindow "
                            "aStoppedActivityRotatedAndResumedShowsItsWindow onlyTheTopActivitysWindowIsShown "
                            "aTopThatHidItselfStillUncoversTheOneBelow aStoppedActivitysDialogIsHiddenWithIt "
                            "secondaryWindowFollowsActivityOnItsOwnLooper aFloatingActivityLeavesTheOneBelowVisible "
                            "aRotationKeepsTheStackOrder aStoppedActivityFollowsARotation",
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
        "SystemServiceManagersTest": "aBlobIsWrittenFromAnOffset aCommittedBlobIsReadAndLeased "
                                     "aBlobWithAnotherDigestIsRefused theSdkSandboxLoadsNothingAndKeepsTheAppsInterfaces",
        "PermissionGuardsTest": "contactKeysNeedReadContacts telecomAndSubscriptionsFollowReadPhoneState",
        "NoSimTelephonyTest": "noSimAnswersAreConsistentAndNonNull",
        "BleAdvertisingTest": "extendedAdvertisingLoopsBackToExtendedScans",
    })
    check("Simulated location", {
        "LocationUpdatesTest": "movingFixHasSpeedAndBearing requestUpdatesAndFlushOnExecutor",
    })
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
        "ServiceAnswersTest": "theHeadroomFollowsTheThermalStatus",
        "AudioDevicesTest": (
            "choosingTheSpeakerIsSpeakerphone speakerphoneMovesTheCall speakerphoneOffKeepsAnotherDevice "
            "theFirstDeviceCallbackIsPosted devicesKeepTheirIdentity anAlarmKeepsItsMinimum"),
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
                "appendedDescriptorOutlivesBothParcels discardedParcelDataReleasesUnreadWriters "
                "theOffsetGoesWithTheDescriptor twoTransfersOfOneDescriptorAreIndependent"),
        }, flags=("--allow-native", "--translate-arm64"))
    if args.graphics:
        check("Java and ARM graphics", {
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
        }, flags=("--allow-native", "--translate-arm64"))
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


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--descriptors", action="store_true", help="exercise guest Java and translated ARM64 file ownership")
    parser.add_argument("--graphics", action="store_true", help="translate the trusted sample's ARM64 GLES library")
    parser.add_argument("--webview", action="store_true", help="exercise local pages using the offline macOS adapter")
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
