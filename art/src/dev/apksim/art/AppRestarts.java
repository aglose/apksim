package dev.apksim.art;

import java.io.*;
import java.nio.channels.Channels;
import java.nio.channels.FileChannel;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.concurrent.TimeUnit;

import static java.nio.file.StandardOpenOption.*;

/** Main-thread exits with a pending restart of the launcher. Never carry guest objects into the next VM. */
final class AppRestarts implements AutoCloseable {
  static final class Restart extends Error {}
  private final ArrayDeque<Long> times = new ArrayDeque<>();
  private DataSlot slot;
  private FileChannel image;
  private java.util.Map<String, String> settings;
  private java.util.List<String> permissions;
  private java.util.Map<String, String> props;
  private AdbTests previousTests;
  private boolean restarted;
  private boolean nextStopped;
  private volatile Restart forceStopRestart;
  private Control.Request pendingForceStop;

  boolean restarted() { return restarted; }
  boolean consumeForceStopped() { boolean s = nextStopped; nextStopped = false; return s; }
  Control.Request pendingForceStop() { return pendingForceStop; }

  Restart requestForceStop(Control.Request request) {
    pendingForceStop = request;
    nextStopped = true;
    Restart r = new Restart();
    forceStopRestart = r;
    return r;
  }

  void finishForceStop() {
    Control.Request r = pendingForceStop;
    pendingForceStop = null;
    if (r != null) r.answer().complete("ok");
  }

  void transferTests(Vm vm) {
    if (previousTests != null) {
      previousTests.transferTo(vm);
      previousTests = null;
    }
  }

  AutoCloseable enter(Vm vm, String slots, boolean fresh, boolean enabled) throws IOException {
    restarted = slot != null || image != null;
    if (slot != null) slot.resume(vm);
    else if (slots != null) slot = DataSlot.open(vm, slots, fresh);
    else if (image != null) {
      try (var in = new DataInputStream(new BufferedInputStream(Channels.newInputStream(image)))) {
        vm.storage.restore(in);
      }
      image = null;
      DeviceSettings.restore(vm, settings);
      settings = null;
      vm.framework.context.preferenceFiles = true;
    }
    if (permissions != null) {
      vm.framework.context.permissions.setGranted(permissions);
      permissions = null;
    }
    if (props != null) {
      ArtProps.of(vm).restore(props);
      props = null;
    }
    Exit exit = enabled ? new Exit(vm) : null;
    if (enabled) vm.system.exit = exit;
    return () -> {
      if (exit != null) exit.discarded = true;
      Restart pending = forceStopRestart;
      forceStopRestart = null;
      if (pending == null && exit != null) pending = exit.pending;
      leave(vm, pending);
    };
  }

  // The signal belongs to this guest. A late callback must not exit its replacement.
  private final class Exit implements java.util.function.IntConsumer {
    private final Vm vm;
    private final java.util.function.IntConsumer original;
    private volatile boolean discarded;
    private volatile Restart pending;

    Exit(Vm vm) {
      this.vm = vm;
      original = vm.system.exit;
    }

    @Override public void accept(int status) {
      if (discarded || vm.threads.closed) return;
      if (pending != null) {
        if (vm.threads.isMain()) throw pending;
        return;
      }
      if (vm.threads.isMain() && requestsLauncher(vm, status) && permit(System.nanoTime())) {
        pending = new Restart();
        throw pending;
      }
      original.accept(status);
    }
  }

  /** FutureTask and other host callbacks may catch even Errors. Stop before dispatching more work. */
  static void check(Vm vm) {
    if (vm.system.exit instanceof Exit exit && exit.pending != null) throw exit.pending;
  }

  boolean permit(long now) {
    while (!times.isEmpty() && now - times.peek() >= TimeUnit.MINUTES.toNanos(1)) times.remove();
    if (times.size() == 3) return false;
    times.add(now);
    return true;
  }

  private static boolean requestsLauncher(Vm vm, int status) {
    var app = vm.framework;
    String name = app.manifest.launcherName();
    if (name == null) return false;
    var launcher = new Component(app.context.pkg, name);
    // Intent.makeRestartActivityTask followed by exit or kill before the main queue runs.
    var pending = app.pending.peekLast();
    if (pending != null && pending.info() != null) {
      var intent = Intents.of(pending.intent());
      if (launcher.equals(intent.component) && (intent.flags & 0x10008000) == 0x10008000) return true;
    }
    if (GuestAlarms.of(vm).restarts(launcher)) return true;
    // ProcessPhoenix kills the original PID from a helper activity, before it dispatches the
    // restart intents. Here the helper and its caller share a PID, as in the default engine.
    Screen top = app.stack.peek();
    if (status != 137 || top == null || top.resumed ||
        !top.name().equals("com.jakewharton.processphoenix.PhoenixActivity")) return false;
    Extras extras = Intents.of(top.launched).extras;
    if (extras == null || !Integer.valueOf(Processes.pid()).equals(extras.values.get("phoenix_main_process_pid"))) return false;
    return extras.values.get("phoenix_restart_intents") instanceof ArrayList<?> list && !list.isEmpty()
        && list.get(0) instanceof Vm.Obj first && first.data instanceof Intents target && launcher.equals(target.component);
  }

  // Runs after the guest threads have closed, while database files are still available.
  private void leave(Vm vm, Restart restart) throws IOException {
    if (restart == null) {
      if (slot != null) slot.close();
      return;
    }
    // A failure closing earlier resources is already attached to the restart signal.
    // The outer scope will only release the slot, never save a partially stopped VM.
    if (restart.getSuppressed().length != 0) return;
    if (vm.threads.active()) throw new IOException("a guest thread did not stop before the restart");
    permissions = vm.framework.context.permissions.granted();
    props = ArtProps.of(vm).all();
    AdbTests tests = AdbTests.of(vm);
    if (tests.packageName() != null) previousTests = tests;
    if (slot != null) {
      slot.park();
      return;
    }
    vm.framework.database.closeConnections();
    vm.framework.context.savePreferences();
    // Even a transient app may have a large database. Stream through an unlinked file.
    image = FileChannel.open(Files.createTempFile("apksim-art-restart-", ".tmp"),
        READ, WRITE, DELETE_ON_CLOSE, LinkOption.NOFOLLOW_LINKS);
    var out = new DataOutputStream(new BufferedOutputStream(Channels.newOutputStream(image)));
    settings = DeviceSettings.persistent(vm);
    vm.storage.save(out);
    out.flush();
    image.position(0);
  }

  @Override public void close() throws IOException {
    Control.Request r = pendingForceStop;
    pendingForceStop = null;
    if (r != null) r.answer().complete("error: restart failed");
    if (image != null) image.close();
    if (slot != null) slot.release();
  }
}
