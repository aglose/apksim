package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;

/** Activity calls about results, tasks and modes. Window and content calls are in Screen. */
final class Activities {
  static final String TYPE = "Landroid/app/Activity;";
  private static final String INTENT = Intents.TYPE, B = "Landroid/os/Bundle;", S = "Ljava/lang/String;", CONFIG = "Landroid/content/res/Configuration;";

  private Activities() {}

  /** {@code s} ends for another that asked for it. */
  static void cancel(Screen s) {
    end(s.fw, null, List.of(s));
  }

  /** SCREENS end, as CALLER asked for it: a result that another than that one has set is not sent, unless it had finished before. */
  private static void end(Framework fw, Screen caller, List<Screen> screens) {
    for (Screen s : screens) if ((caller == null || !s.is(caller)) && !s.finishing) {
      s.result = 0;
      s.resultData = null;
    }
    fw.finish(screens);
  }

  private static void finishAndRemoveTask(Framework fw, Screen screen) {
    // The task goes with its root only. (One that has finished is no root any more.)
    List<Screen> in = new ArrayList<>();
    boolean whole = true;
    for (Screen s : fw.stack) {
      if (s.task != screen.task || s.now().finishing) continue;
      if (s.border == screen.border) in.add(s);
      else whole = false;
    }
    if (!in.isEmpty() && in.get(in.size() - 1).is(screen)) {
      if (whole) screen.task.remove(fw);
      else end(fw, screen, in);
    }
    else screen.finish();  // not by an override of the app's finish()
  }

  /** Down to the first of another affinity, as the system's ActivityRecord.finishIfSameAffinity. They send no result they have set. */
  private static void finishAffinity(Framework fw, Screen screen) {
    String affinity = Packages.affinity(screen);
    List<Screen> in = new ArrayList<>();
    boolean below = false;
    for (Screen s : fw.stackOf(screen)) {
      if (!(below |= s.is(screen)) || s.task != screen.task || s.border != screen.border) continue;
      if (!java.util.Objects.equals(affinity, Packages.affinity(s))) break;
      in.add(s);
    }
    end(fw, screen, in);
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (self == null || !(self.data instanceof Screen screen)) return Platform.MISSING;
    Framework fw = vm.framework;
    String name = method.substring(0, method.indexOf('('));
    switch (method) {
      case "startActivityForResult(" + INTENT + "I)V", "startActivityForResult(" + INTENT + "I" + B + ")V" -> Launches.start(vm, self, (Obj) a[0], (int) a[1]);
      case "startActivityIfNeeded(" + INTENT + "I)Z", "startActivityIfNeeded(" + INTENT + "I" + B + ")Z" -> { if (Launches.itself(vm, screen, (Obj) a[0])) return 0; Launches.start(vm, self, (Obj) a[0], (int) a[1]); return 1; }
      case "startIntentSender(" + PendingIntents.SENDER + INTENT + "III)V" ->
          vm.call(self, "startIntentSenderForResult", "(" + PendingIntents.SENDER + "I" + INTENT + "III)V", a[0], -1, a[1], a[2], a[3], a[4]);
      case "startIntentSender(" + PendingIntents.SENDER + INTENT + "III" + B + ")V" ->
          vm.call(self, "startIntentSenderForResult", "(" + PendingIntents.SENDER + "I" + INTENT + "III" + B + ")V", a[0], -1, a[1], a[2], a[3], a[4], a[5]);
      case "startIntentSenderForResult(" + PendingIntents.SENDER + "I" + INTENT + "III)V",
           "startIntentSenderForResult(" + PendingIntents.SENDER + "I" + INTENT + "III" + B + ")V" -> {
        var token = PendingIntents.of(a[0]);
        if (token.key.kind().startsWith("getActivit")) PendingIntents.of(vm).starts(self, (Obj) a[0], (Obj) a[2], (int) a[1]);
        else PendingIntents.of(vm).send((Obj) a[0], 0, (Obj) a[2], null, null, true);
      }
      case "startNextMatchingActivity(" + INTENT + ")Z", "startNextMatchingActivity(" + INTENT + B + ")Z" -> {
        boolean after = false;
        Obj asked = Intents.copy((Obj) a[0]); // with this one's data, and no component
        Intents own = Intents.of(screen.now().intent), wanted = Intents.of(asked);
        wanted.component = null;
        wanted.data = own.data;
        wanted.mimeType = own.mimeType;
        for (var r : Packages.resolve(vm, asked, dev.apksim.ArtManifest.Kind.ACTIVITY, 0x10000)) {
          if (after) {
            Obj next = Intents.copy(asked);
            Intents.of(next).component = new Component(fw.context.pkg, r.info().name());
            if (screen.request >= 0 && screen.caller != null) Intents.of(next).flags |= Launches.FORWARD;  // whoever waits for this one hears that one
            Launches.start(vm, self, next, -1);
            return 1;
          }
          after = screen.info != null && r.info().name().equals(screen.info.name());
        }
        return 0;
      }
      case "finishActivity(I)V" -> {
        Runnable end = () -> {
          Screen caller = screen.now();
          for (Screen s : List.copyOf(fw.stack)) if (s.caller == caller && s.request == (int) a[0]) cancel(s);
        };
        if (vm.threads.isMain()) end.run();
        else fw.loopers.postMain(end);
      }
      case "finishAndRemoveTask()V" -> finishAndRemoveTask(fw, screen.ending());
      case "finishAffinity()V" -> {
        if (screen.parent != null) throw new Vm.Thrown(new IllegalStateException("Can not be called from an embedded activity"));
        if (screen.result != 0 || screen.resultData != null) throw new Vm.Thrown(new IllegalStateException("Can not be called to deliver a result"));
        finishAffinity(fw, screen.ending());
      }
      case "finishAfterTransition()V" -> vm.call(self, "finish", "()V");
      case "createPendingResult(I" + INTENT + "I)Landroid/app/PendingIntent;" -> { return PendingIntents.of(vm).result(screen, (int) a[0], (Obj) a[1], (int) a[2]); }
      case "moveTaskToBack(Z)Z" -> {
        if ((int) a[0] == 0 && fw.stack.peekLast() != screen) return 0;
        fw.loopers.postMain(() -> fw.behind.leave(false));
        return 1;
      }
      case "getCallingActivity()" + Component.TYPE -> {
        return screen.request < 0 || screen.caller == null ? null : vm.call(screen.caller.activity, "getComponentName", "()" + Component.TYPE);
      }
      case "getCallingPackage()" + S -> { return screen.request < 0 ? null : fw.context.pkg; }
      case "getReferrer()" + GuestUri.TYPE -> { return GuestUri.parse("android-app://" + (screen.caller == null ? "com.android.shell" : fw.context.pkg)); } // apksim starts apps as "am start" does
      // Only a launcher that shares its identity is named, and "am start" does not.
      case "getLaunchedFromPackage()" + S -> { return screen.caller == null ? null : fw.context.pkg; }
      case "getLaunchedFromUid()I" -> { return screen.caller == null ? -1 : vm.callStatic("Landroid/os/Process;", "myUid", "()I"); }
      case "getLocalClassName()" + S -> {
        Component c = Component.of(vm.call(self, "getComponentName", "()" + Component.TYPE));
        return c.name().startsWith(c.pkg() + ".") ? c.name().substring(c.pkg().length() + 1) : c.name();
      }
      case "isTaskRoot()Z" -> {  // one that is finishing is none any more
        for (var it = fw.stack.descendingIterator(); it.hasNext(); ) {
          Screen s = it.next();
          if (s == screen) return 1;
          if (!s.finishing) break;
        }
        return 0;
      }
      case "getTaskId()I" -> { return screen.task == null ? -1 : screen.task.id; }
      case "getParent()" + TYPE -> { return screen.parent == null ? null : screen.parent.activity; }
      case "isChild()Z" -> { return screen.parent == null ? 0 : 1; }
      case "isLocalVoiceInteractionSupported()Z" -> { return 1; }
      case "isVoiceInteraction()Z", "isVoiceInteractionRoot()Z", "isImmersive()Z",
           "isLaunchedFromBubble()Z", "isActivityTransitionRunning()Z" -> { return 0; }
      case "isInPictureInPictureMode()Z", "isInMultiWindowMode()Z" -> { return 0; }
      // No PiP feature on this device: as on a phone without it, the request is refused.
      case "enterPictureInPictureMode(Landroid/app/PictureInPictureParams;)Z", "enterPictureInPictureMode()Z" -> { return 0; }
      case "getMaxNumPictureInPictureActions()I" -> { return 3; }
      case "setPictureInPictureParams(Landroid/app/PictureInPictureParams;)V", "setTurnScreenOn(Z)V", "setRecentsScreenshotEnabled(Z)V", "setLocusContext(Landroid/content/LocusId;" + B + ")V",
           "setTranslucent(Z)Z", "convertFromTranslucent()V" -> { return name.equals("setTranslucent") ? 1 : null; } // no dark screen, recents or launcher to show it
      case "setShowWhenLocked(Z)V", "setInheritShowWhenLocked(Z)V" -> {
        if (name.startsWith("setShow")) screen.showWhenLocked = (int) a[0] != 0;
        else screen.inheritShowWhenLocked = (int) a[0] != 0;
        vm.wakeMain(); // Behind.cover
      }
      case "setRequestedOrientation(I)V" -> screen.orientation = (int) a[0];
      case "getRequestedOrientation()I" -> { return screen.orientation == null ? screen.info == null ? -1 : screen.info.number("screenOrientation", -1) : screen.orientation; }
      case "overridePendingTransition(II)V", "overridePendingTransition(III)V", "overrideActivityTransition(III)V", "overrideActivityTransition(IIII)V",
           "clearOverrideActivityTransition(I)V" -> { return null; } // switches between activities are not animated here
      case "postponeEnterTransition()V", "startPostponedEnterTransition()V", "setEnterSharedElementCallback(Landroid/app/SharedElementCallback;)V",
           "setExitSharedElementCallback(Landroid/app/SharedElementCallback;)V" -> { return null; } // nor are shared elements
      case "getChangingConfigurations()I" -> { return 0; }
      case "getPreferences(I)Landroid/content/SharedPreferences;" -> {
        return vm.call(self, "getSharedPreferences", "(" + S + "I)Landroid/content/SharedPreferences;", vm.call(self, "getLocalClassName", "()" + S), a[0]);
      }
      case "setMediaController(Landroid/media/session/MediaController;)V" -> screen.mediaController = (Obj) a[0];
      case "getMediaController()Landroid/media/session/MediaController;" -> { return screen.mediaController; }
      case "getSearchEvent()Landroid/view/SearchEvent;" -> { return null; } // no search key or button asks for one
      case "getContentScene()Landroid/transition/Scene;" -> { return null; } // content set as a view, and not by a transition
      case "setDefaultKeyMode(I)V" -> { // keys that nothing takes: ignored, or tried as shortcuts of the options menu
        if ((int) a[0] != 0 && (int) a[0] != 2) throw new UnsupportedOperationException(TYPE + "." + method + " for the dialer or search");
        screen.keyMode = (int) a[0];
      }
      case "setProgressBarVisibility(Z)V", "setProgressBarIndeterminateVisibility(Z)V", "setProgressBarIndeterminate(Z)V", "setProgress(I)V",
           "setSecondaryProgress(I)V" -> { return null; } // title bars have had no progress bar since Android 7
      case "setVolumeControlStream(I)V" -> screen.volumeStream = (int) a[0];
      case "getVolumeControlStream()I" -> { return screen.volumeStream; }
      case "shouldUpRecreateTask(" + INTENT + ")Z" -> { return 0; }
      case "navigateUpTo(" + INTENT + ")Z" -> {
        if (screen.parent != null) return vm.call(screen.parent.activity, "navigateUpToFromChild", "(Landroid/app/Activity;" + INTENT + ")Z", self, a[0]);
        return Launches.up(vm, screen, (Obj) a[0]) ? 1 : 0;
      }
      case "navigateUpToFromChild(Landroid/app/Activity;" + INTENT + ")Z" -> { return vm.call(self, "navigateUpTo", "(" + INTENT + ")Z", a[1]); }
      case "finishFromChild(Landroid/app/Activity;)V" -> vm.call(self, "finish", "()V");
      case "onNavigateUpFromChild(Landroid/app/Activity;)Z" -> { return vm.call(self, "onNavigateUp", "()Z"); }
      case "onNavigateUp()Z" -> {
        Object parent = vm.call(self, "getParentActivityIntent", "()" + INTENT);
        return parent == null ? 0 : vm.call(self, "navigateUpTo", "(" + INTENT + ")Z", parent) == null ? 0 : 1;
      }
      case "dump(" + S + "Ljava/io/FileDescriptor;Ljava/io/PrintWriter;[" + S + ")V" -> {
        String at = a[0] == null ? "" : (String) a[0], state = screen.recreate ? "changing" : screen.finishing ? "finishing" : screen.started ? "started" : "stopped";
        for (String line : new String[]{"Local Activity " + Integer.toHexString(System.identityHashCode(self)) + " State:",
            "  " + screen.name() + " " + state + (screen.resumed ? " resumed" : ""), "  Content: " + screen.window.getDecorView()})
          vm.call(a[2], "println", "(" + S + ")V", at + line);
      }
      case "getSplashScreen()Landroid/window/SplashScreen;" -> { return fw.context.instance("Landroid/window/SplashScreen;"); }
      case "getLoaderManager()Landroid/app/LoaderManager;" -> { return vm.call(screen.lifecycle.manager(), "loaders", "()Landroid/app/LoaderManager;"); }
      case "onConfigurationChanged(" + CONFIG + ")V" -> screen.lifecycle.configured(a[0]);
      case "onTrimMemory(I)V" -> screen.lifecycle.trimmed(a[0]);
      case "onLowMemory()V", "onUserInteraction()V", "onUserLeaveHint()V",
           "onPostResume()V", "onTopResumedActivityChanged(Z)V", "onPictureInPictureModeChanged(Z" + CONFIG + ")V",
           "onPictureInPictureModeChanged(Z)V", "onMultiWindowModeChanged(Z" + CONFIG + ")V", "onMultiWindowModeChanged(Z)V",
           "onActivityReenter(I" + INTENT + ")V", "onEnterAnimationComplete()V", "onAttachedToWindow()V", "onDetachedFromWindow()V",
           "onStateNotSaved()V", "onAttachFragment(Landroid/app/Fragment;)V", "onPictureInPictureUiStateChanged(Landroid/app/PictureInPictureUiState;)V",
           "onProvideAssistData(" + B + ")V", "onProvideAssistContent(Landroid/app/assist/AssistContent;)V", "onVisibleBehindCanceled()V",
           "onChildTitleChanged(" + TYPE + "Ljava/lang/CharSequence;)V" -> { return null; }
      case "onProvideReferrer()" + GuestUri.TYPE -> { return null; }
      case "onPictureInPictureRequested()Z", "onSearchRequested()Z" -> { return 0; }
      case "onActivityResult(II" + INTENT + "Landroid/app/ComponentCaller;)V" ->
          vm.call(self, "onActivityResult", "(II" + INTENT + ")V", a[0], a[1], a[2]);
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  /** android.window.SplashScreen. The guest's first frame is the app's own: there is no starting window to leave. */
  static Object splash(Vm vm, String method, Object[] a) {
    return switch (method) {
      case "setOnExitAnimationListener(Landroid/window/SplashScreen$OnExitAnimationListener;)V", "clearOnExitAnimationListener()V" -> null;
      case "setSplashScreenTheme(I)V" -> null; // kept by the system for the next cold start
      default -> Platform.MISSING;
    };
  }
}
