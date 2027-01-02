package dev.apksim.art;

import dev.apksim.ArtManifest;
import dev.apksim.art.Vm.Obj;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.*;
import java.util.zip.CRC32C;
import java.util.zip.CheckedInputStream;
import java.util.zip.CheckedOutputStream;
import java.util.zip.ZipEntry;
import java.util.zip.ZipException;
import java.util.zip.ZipFile;

/**
 * Versioned ART saved-state checkpoint format ({@code checkpoint/art-state.bin} inside a {@code .apkrec} bundle).
 *
 * <p>Captures the activity stack (intents and {@code onSaveInstanceState} Bundles), device configuration, app files,
 * SharedPreferences, SQLite databases and persistent Settings without taking a heap snapshot. Restores into a fresh
 * isolated ART VM so process-only state is dropped and branches remain independent.
 */
final class ArtCheckpoint {
  static final String ENTRY = "checkpoint/art-state.bin";
  static final int MAGIC = 0x41525443; // "ARTC"
  static final int VERSION = 1;
  static final int MAX_BYTES = 64 << 20;
  private static final int MAX_ACTIVITIES = 64;
  private static final String ZERO_SHA256 = "0".repeat(64);

  record SavedActivity(String className, String manifestName, boolean noHistory, byte[] intentBytes, byte[] stateBytes) {}

  record DeviceState(
      String profileName,
      String deviceKind,
      int width,
      int height,
      int dpi,
      int rotation,
      int nightMode,
      String locale,
      float fontScale,
      float animScale,
      boolean softKeyboard,
      String timezone,
      long clockOffset,
      String foldState) {}

  record Snapshot(
      int id,
      String pkg,
      String apkSha256,
      long wallMs,
      long uptimeMs,
      DeviceState device,
      List<SavedActivity> activities,
      byte[] storageBytes,
      Map<String, String> settings) {}

  private ArtCheckpoint() {}

  /**
   * Captures a versioned ART saved-state checkpoint of the live VM. Runs stop/saveInstanceState/restart/resume
   * callbacks on visible activities and snapshots app storage + persistent Settings. Fails explicitly on unsupported
   * cases (empty stack, behind home/locked, active touch, multi-process, instrumentation, NativeActivity, unmarshallable
   * Intent/Bundle values, or busy SQLite transactions).
   */
  static byte[] capture(Vm vm, Framework app, String apkSha256, int id, long wallMs, long uptimeMs) throws IOException {
    if (app.stack.isEmpty()) throw new IOException("no activity to checkpoint");
    if (app.behind.away || app.behind.locked)
      throw new IOException("the app is behind the home screen; resume brings it back");
    if (app.commands.hasActiveTouch() || app.windows.hasActiveTouch())
      throw new IOException("a touch is down; try again after it");
    if (vm.processes != null)
      throw new IOException("checkpoint does not support multi-process apps");
    if (vm.instrumentation != null)
      throw new IOException("checkpoint does not support instrumentation runs");

    List<Screen> topFirst = new ArrayList<>(app.stack);
    for (Screen s : topFirst) {
      if (s.remote != null) throw new IOException("checkpoint does not support multi-process apps");
      if (s.nativeActivity != null || s.parent != null)
        throw new IOException("checkpoint does not support NativeActivity or embedded activities");
      if (Launches.ofTest(app, s.name()))
        throw new IOException("checkpoint does not support instrumentation test activities");
    }

    boolean[] wasStarted = new boolean[topFirst.size()];
    boolean[] wasResumed = new boolean[topFirst.size()];
    View[] focusedBefore = new View[topFirst.size()];
    int[] selStartBefore = new int[topFirst.size()];
    int[] selEndBefore = new int[topFirst.size()];
    for (int i = 0; i < topFirst.size(); i++) {
      Screen s = topFirst.get(i);
      wasStarted[i] = s.started;
      wasResumed[i] = s.resumed;
      View focused = s.window.getCurrentFocus();
      focusedBefore[i] = focused;
      selStartBefore[i] = selEndBefore[i] = -1;
      if (focused instanceof Text t) {
        GuestText gt = t.chars();
        if (gt != null) {
          selStartBefore[i] = gt.selectionStart();
          selEndBefore[i] = gt.selectionEnd();
        }
      }
    }

    List<SavedActivity> savedActivities = new ArrayList<>();
    try {
      // Down (top-first): pause and stop visible activities so onSaveInstanceState runs in Android order.
      for (Screen s : topFirst) {
        if (s.finishing) continue;
        if (s.resumed) app.pause(s);
        if (s.started) app.stop(s);
        else if (!s.finishing && s.saved == null) app.save(s);
      }

      List<Screen> bottomFirst = new ArrayList<>(app.stack);
      Collections.reverse(bottomFirst);
      for (Screen s : bottomFirst) {
        if (s.finishing) continue;
        if (s.remote != null) throw new IOException("checkpoint does not support multi-process apps");
        if (s.nativeActivity != null || s.parent != null)
          throw new IOException("checkpoint does not support NativeActivity or embedded activities");
        if (s.saved == null) app.save(s);
        if (s.finishing) continue;
        byte[] intentBytes = marshallIntent(vm, s);
        byte[] stateBytes = marshallState(vm, s);
        String manifestName = s.info == null ? "" : s.info.name();
        savedActivities.add(new SavedActivity(s.name(), manifestName, s.noHistory, intentBytes, stateBytes));
      }
      if (savedActivities.isEmpty()) throw new IOException("no activity to checkpoint");
      if (savedActivities.size() > MAX_ACTIVITIES)
        throw new IOException("too many activities to checkpoint (" + savedActivities.size() + ")");
    } finally {
      // Back up (bottom-first): restore every visible activity to its prior lifecycle state.
      for (int i = topFirst.size() - 1; i >= 0; i--) {
        Screen s = topFirst.get(i);
        if (!app.stack.contains(s) || s.finishing) continue;
        if (wasStarted[i]) app.restart(s);
        if (wasResumed[i]) app.resume(s);
        // Stopping hid the root view (Win.show(false)), which clears view focus; restore focus and cursor selection.
        if (s.window.getCurrentFocus() == null && focusedBefore[i] instanceof Widget w && w.attached && w.visibility == 0) {
          w.requestFocus();
          if (w instanceof Text t && selStartBefore[i] >= 0 && selEndBefore[i] >= 0) {
            GuestText gt = t.chars();
            if (gt != null && selStartBefore[i] <= gt.length() && selEndBefore[i] <= gt.length()) {
              gt.select(selStartBefore[i], selEndBefore[i]);
            }
          }
        }
      }
      app.dirty = true;
      app.invalidate();
    }

    // Flush any in-memory SharedPreferences into GuestFiles before snapshotting storage.
    app.context.savePreferences();

    ByteArrayOutputStream storageOut = new ByteArrayOutputStream(4096);
    try (DataOutputStream sdos = new DataOutputStream(storageOut)) {
      vm.storage.saveLive(sdos, app.database);
    }
    byte[] storageBytes = storageOut.toByteArray();
    Map<String, String> settings = DeviceSettings.persistent(vm);
    if (settings.size() > DataSlot.MAX_SETTINGS) throw new IOException("too many ART slot settings");

    DeviceState device = new DeviceState(
        app.profile == null ? "phone" : app.profile.name(),
        app.profile == null ? "phone" : app.profile.kind(),
        app.width,
        app.height,
        app.dpi,
        app.rotation,
        app.context.nightMode,
        Configs.of(vm).locale().toLanguageTag(),
        app.fontScale,
        app.animScale,
        app.soft,
        TimeZone.getDefault().getID(),
        vm.clockOffset,
        ArtFold.of(vm).state().name());

    ByteArrayOutputStream raw = new ByteArrayOutputStream(Math.min(MAX_BYTES, storageBytes.length + 4096));
    CRC32C checksum = new CRC32C();
    try (DataOutputStream out = new DataOutputStream(new CheckedOutputStream(raw, checksum))) {
      out.writeInt(MAGIC);
      out.writeInt(VERSION);
      out.writeUTF(app.context.pkg);
      out.writeUTF(apkSha256 == null ? ZERO_SHA256 : apkSha256);
      out.writeInt(id);
      out.writeLong(wallMs);
      out.writeLong(uptimeMs);

      out.writeUTF(device.profileName);
      out.writeUTF(device.deviceKind);
      out.writeInt(device.width);
      out.writeInt(device.height);
      out.writeInt(device.dpi);
      out.writeInt(device.rotation);
      out.writeInt(device.nightMode);
      out.writeUTF(device.locale);
      out.writeInt(Float.floatToIntBits(device.fontScale));
      out.writeInt(Float.floatToIntBits(device.animScale));
      out.writeBoolean(device.softKeyboard);
      out.writeUTF(device.timezone);
      out.writeLong(device.clockOffset);
      out.writeUTF(device.foldState);

      out.writeInt(savedActivities.size());
      for (SavedActivity a : savedActivities) {
        out.writeUTF(a.className);
        out.writeUTF(a.manifestName);
        out.writeBoolean(a.noHistory);
        out.writeInt(a.intentBytes.length);
        out.write(a.intentBytes);
        out.writeInt(a.stateBytes.length);
        out.write(a.stateBytes);
      }

      out.writeInt(storageBytes.length);
      out.write(storageBytes);

      out.writeInt(settings.size());
      int remaining = DataSlot.MAX_SETTING_BYTES;
      for (var entry : settings.entrySet()) {
        byte[] valueBytes = entry.getValue().getBytes(StandardCharsets.UTF_8);
        remaining -= entry.getKey().length();
        if (valueBytes.length > remaining) throw new IOException("ART checkpoint settings too large");
        remaining -= valueBytes.length;
        out.writeUTF(entry.getKey());
        out.writeInt(valueBytes.length);
        out.write(valueBytes);
      }
      out.writeLong(checksum.getValue());
    }
    byte[] result = raw.toByteArray();
    if (result.length > MAX_BYTES) throw new IOException("ART checkpoint exceeds 64 MiB");
    return result;
  }

  private static byte[] marshallIntent(Vm vm, Screen s) throws IOException {
    Obj intent = s.launched != null ? s.launched : Intents.explicit(vm.framework.context.pkg, s.name());
    try {
      return Parcels.marshallIntent(vm, intent);
    } catch (RuntimeException e) {
      throw new IOException("cannot save activity intent for " + s.name() + ": " + errorMessage(vm, e), e);
    }
  }

  private static byte[] marshallState(Vm vm, Screen s) throws IOException {
    Obj state = s.saved != null ? s.saved : vm.construct(Extras.BUNDLE);
    try {
      return Parcels.marshallBundle(vm, state);
    } catch (RuntimeException e) {
      throw new IOException("cannot save instance state for " + s.name() + ": " + errorMessage(vm, e), e);
    }
  }

  private static String errorMessage(Vm vm, Throwable t) {
    if (t instanceof Vm.Thrown thrown) {
      if (thrown.value instanceof Throwable jt && jt.getMessage() != null) return jt.getMessage();
      if (thrown.getMessage() != null) return thrown.getMessage();
      return vm.type(thrown.value);
    }
    return t.getMessage() == null ? t.getClass().getSimpleName() : t.getMessage();
  }

  /** Reads and validates a versioned ART checkpoint from a {@code .apkrec} archive against {@code apk} and {@code expectedPkg}. */
  static Snapshot read(Path bundleFile, Path apk, String expectedPkg) throws IOException {
    if (bundleFile == null || !Files.isRegularFile(bundleFile))
      throw new IOException("no checkpoint at " + bundleFile);
    if (apk == null || !Files.isRegularFile(apk))
      throw new IOException("checkpoint restore requires a local APK");
    byte[] data;
    try (ZipFile zip = new ZipFile(bundleFile.toFile())) {
      ZipEntry entry = zip.getEntry(ENTRY);
      if (entry == null) {
        throw new IOException("checkpoint has no ART saved state (" + ENTRY + " missing)");
      }
      long declared = entry.getSize();
      if (declared > MAX_BYTES) throw new IOException("ART checkpoint exceeds 64 MiB");
      try (InputStream in = zip.getInputStream(entry)) {
        data = readBounded(in, MAX_BYTES);
      }
    } catch (ZipException e) {
      throw new IOException("invalid checkpoint archive: " + e.getMessage(), e);
    }
    String actualSha256 = ArtRecorder.sha256Hex(apk);
    return parse(data, actualSha256, expectedPkg, true);
  }

  private static byte[] readBounded(InputStream in, int limit) throws IOException {
    ByteArrayOutputStream out = new ByteArrayOutputStream(4096);
    byte[] buf = new byte[65536];
    int total = 0;
    for (int n; (n = in.read(buf)) >= 0;) {
      total += n;
      if (total > limit) throw new IOException("ART checkpoint exceeds 64 MiB");
      out.write(buf, 0, n);
    }
    return out.toByteArray();
  }

  static Snapshot parse(byte[] data, String expectedSha256, String expectedPkg, boolean requireApkMatch) throws IOException {
    if (data == null || data.length < 16) throw new IOException("corrupt ART checkpoint (too short)");
    if (data.length > MAX_BYTES) throw new IOException("ART checkpoint exceeds 64 MiB");
    CRC32C checksum = new CRC32C();
    try (DataInputStream in = new DataInputStream(new CheckedInputStream(new ByteArrayInputStream(data), checksum))) {
      int magic = in.readInt();
      if (magic != MAGIC) throw new IOException("invalid ART checkpoint format");
      int version = in.readInt();
      if (version != VERSION) throw new IOException("unsupported ART checkpoint version: " + version);
      String pkg = in.readUTF();
      String sha = in.readUTF();
      int id = in.readInt();
      long wallMs = in.readLong();
      long uptimeMs = in.readLong();

      String profileName = in.readUTF();
      String deviceKind = in.readUTF();
      int width = in.readInt();
      int height = in.readInt();
      int dpi = in.readInt();
      int rotation = in.readInt();
      int nightMode = in.readInt();
      String locale = in.readUTF();
      float fontScale = Float.intBitsToFloat(in.readInt());
      float animScale = Float.intBitsToFloat(in.readInt());
      boolean softKeyboard = in.readBoolean();
      String timezone = in.readUTF();
      long clockOffset = in.readLong();
      String foldState = in.readUTF();

      int count = in.readInt();
      if (count < 1 || count > MAX_ACTIVITIES) throw new IOException("invalid ART checkpoint activity count: " + count);
      List<SavedActivity> activities = new ArrayList<>(count);
      for (int i = 0; i < count; i++) {
        String className = in.readUTF();
        String manifestName = in.readUTF();
        boolean noHistory = in.readBoolean();
        int intentLen = in.readInt();
        if (intentLen < 0 || intentLen > in.available()) throw new IOException("invalid ART checkpoint intent length");
        byte[] intentBytes = new byte[intentLen];
        in.readFully(intentBytes);
        int stateLen = in.readInt();
        if (stateLen < 0 || stateLen > in.available()) throw new IOException("invalid ART checkpoint state length");
        byte[] stateBytes = new byte[stateLen];
        in.readFully(stateBytes);
        activities.add(new SavedActivity(className, manifestName, noHistory, intentBytes, stateBytes));
      }

      int storageLen = in.readInt();
      if (storageLen < 0 || storageLen > in.available()) throw new IOException("invalid ART checkpoint storage length");
      byte[] storageBytes = new byte[storageLen];
      in.readFully(storageBytes);

      int settingsCount = in.readInt();
      if (settingsCount < 0 || settingsCount > DataSlot.MAX_SETTINGS)
        throw new IOException("invalid ART checkpoint settings count");
      Map<String, String> settings = new LinkedHashMap<>();
      int remaining = DataSlot.MAX_SETTING_BYTES;
      for (int i = 0; i < settingsCount; i++) {
        String key = in.readUTF();
        int len = in.readInt();
        remaining -= key.length();
        if (len < 0 || len > remaining || len > in.available()) throw new IOException("invalid ART checkpoint setting");
        remaining -= len;
        byte[] valueBytes = new byte[len];
        in.readFully(valueBytes);
        if (settings.put(key, new String(valueBytes, StandardCharsets.UTF_8)) != null)
          throw new IOException("duplicate ART checkpoint setting");
      }

      long expectedChecksum = checksum.getValue();
      long actualChecksum = in.readLong();
      if (actualChecksum != expectedChecksum || in.read() != -1) {
        throw new IOException("corrupt ART checkpoint (checksum mismatch)");
      }

      if (expectedPkg != null && !expectedPkg.equals(pkg)) {
        throw new IOException("checkpoint is for package " + pkg + ", not " + expectedPkg);
      }
      if (requireApkMatch) {
        if (!sha.matches("[0-9a-f]{64}") || sha.equals(ZERO_SHA256) || !sha.equals(expectedSha256)) {
          throw new IOException("checkpoint requires the original, unchanged APK");
        }
      }
      if (width < 1 || height < 1 || (long) width * height > 16_777_216L || Math.max(width, height) > 8192)
        throw new IOException("invalid ART checkpoint display size: " + width + "x" + height);
      if (dpi < 1 || dpi > 4096) throw new IOException("invalid ART checkpoint dpi: " + dpi);
      if (rotation < 0 || rotation > 3) throw new IOException("invalid ART checkpoint rotation: " + rotation);
      if (nightMode < 0 || nightMode > 3) throw new IOException("invalid ART checkpoint night mode: " + nightMode);
      if (!Float.isFinite(fontScale) || fontScale <= 0 || fontScale > 10)
        throw new IOException("invalid ART checkpoint font scale: " + fontScale);
      if (!Float.isFinite(animScale) || animScale < 0)
        throw new IOException("invalid ART checkpoint anim scale: " + animScale);
      try { ArtFold.State.valueOf(foldState); }
      catch (IllegalArgumentException e) { throw new IOException("invalid ART checkpoint fold state: " + foldState); }

      DeviceState device = new DeviceState(profileName, deviceKind, width, height, dpi, rotation, nightMode,
          locale, fontScale, animScale, softKeyboard, timezone, clockOffset, foldState);
      return new Snapshot(id, pkg, sha, wallMs, uptimeMs, device, List.copyOf(activities), storageBytes, settings);
    } catch (EOFException e) {
      throw new IOException("corrupt ART checkpoint (truncated)", e);
    }
  }

  /** Applies saved device configuration before {@code Application.onCreate}. */
  static void restoreEnvironment(Vm vm, Framework app, Snapshot cp) {
    DeviceState d = cp.device;
    ArtFold.of(vm).initial(ArtFold.State.valueOf(d.foldState));
    String kind = d.deviceKind == null || d.deviceKind.isEmpty() ? null : d.deviceKind;
    String spec = d.profileName != null && !d.profileName.isEmpty() ? d.profileName : (d.width + "x" + d.height + "@" + (d.dpi / 160f));
    try {
      DisplayControls.device(app, spec, kind);
    } catch (IllegalArgumentException e) {
      DisplayControls.device(app, d.width + "x" + d.height + "@" + (d.dpi / 160f), kind);
    }
    app.width = d.width;
    app.height = d.height;
    app.dpi = d.dpi;
    app.rotation = d.rotation;
    app.context.nightMode = d.nightMode;
    app.fontScale = d.fontScale;
    app.animScale = d.animScale;
    app.soft = d.softKeyboard;
    app.windows.touchMode = !app.tv;
    ArtSkin.of(vm).displayChanged(app);
    if (d.locale != null && !d.locale.isEmpty()) {
      Configs.of(vm).language(d.locale);
      Locale.setDefault(vm.resources.locale());
    }
    if (d.timezone != null && !d.timezone.isEmpty()) {
      TimeZone.setDefault(TimeZone.getTimeZone(d.timezone));
    }
    vm.clockOffset = d.clockOffset;
    Configs.of(vm).refresh();
  }

  /** Restores app files, SharedPreferences and persistent Settings into an isolated VM before {@code Application.onCreate}. */
  static void restoreData(Vm vm, Snapshot cp) throws IOException {
    try (DataInputStream in = new DataInputStream(new ByteArrayInputStream(cp.storageBytes))) {
      vm.storage.restore(in);
      if (in.read() != -1) throw new IOException("corrupt ART checkpoint storage stream");
    }
    DeviceSettings.restore(vm, cp.settings);
    vm.framework.context.preferenceFiles = true;
  }

  /** Rebuilds the saved activity stack bottom-first after {@code Application.onCreate}. */
  static void restoreStack(Vm vm, Framework app, Snapshot cp) throws IOException {
    Object loader = vm.loaders.app();
    List<Obj> intents = new ArrayList<>(cp.activities.size());
    List<ArtManifest.Info> infos = new ArrayList<>(cp.activities.size());
    List<Obj> states = new ArrayList<>(cp.activities.size());

    // Pre-validate every activity class and unparcel every Intent/Bundle before starting any activity.
    for (SavedActivity a : cp.activities) {
      String target = "L" + a.className.replace('.', '/') + ";";
      if (!Vm.platform(target) && vm.definition(target) == null) {
        throw new IOException("this build has no activity " + a.className);
      }
      if (!vm.assignable(target, Framework.ACTIVITY)) {
        throw new IOException(a.className + " is not an Activity in this build");
      }
      Obj intent;
      try {
        intent = Parcels.unmarshallIntent(vm, a.intentBytes);
      } catch (RuntimeException e) {
        throw new IOException("cannot restore intent for " + a.className + ": " + errorMessage(vm, e), e);
      }
      Intents parsedIntent = Intents.of(intent);
      String compName = a.manifestName.isEmpty() ? a.className : a.manifestName;
      if (parsedIntent.extras != null) parsedIntent.extras.loader = loader;

      Obj state;
      try {
        state = Parcels.unmarshallBundle(vm, a.stateBytes, loader);
      } catch (RuntimeException e) {
        throw new IOException("cannot restore saved state for " + a.className + ": " + errorMessage(vm, e), e);
      }
      ArtManifest.Info info = app.manifest == null ? null : app.manifest.component(false, compName);
      intents.add(intent);
      infos.add(info);
      states.add(state);
    }

    for (int i = 0; i < cp.activities.size(); i++) {
      SavedActivity a = cp.activities.get(i);
      app.restoreActivity(a.className, intents.get(i), infos.get(i), states.get(i), a.noHistory);
    }
    app.finalizeRestoredStack();
  }

  /** Verifies a captured {@code art-state.bin} by parsing it and unparcelling every activity's intent and saved state. */
  static String verify(Vm vm, byte[] artStateBin) throws IOException {
    Snapshot cp = parse(artStateBin, null, vm.framework.context.pkg, false);
    Object loader = vm.loaders.app();
    List<String> parts = new ArrayList<>();
    for (SavedActivity a : cp.activities) {
      try {
        Parcels.unmarshallIntent(vm, a.intentBytes);
      } catch (RuntimeException e) {
        throw new IOException("invalid intent for " + a.className + ": " + errorMessage(vm, e), e);
      }
      Obj bundle;
      try {
        bundle = Parcels.unmarshallBundle(vm, a.stateBytes, loader);
      } catch (RuntimeException e) {
        throw new IOException("invalid saved state for " + a.className + ": " + errorMessage(vm, e), e);
      }
      int keys = bundle == null ? 0 : Extras.values(bundle).size();
      String shortName = a.className.substring(a.className.lastIndexOf('.') + 1);
      parts.add(shortName + " (state " + keys + " keys, " + a.stateBytes.length + " bytes)");
    }
    return String.join("; ", parts);
  }
}
