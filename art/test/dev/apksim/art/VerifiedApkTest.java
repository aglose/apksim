package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeSet;
import java.util.function.BiFunction;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;
import java.util.zip.ZipOutputStream;

/**
 * PackageManager.getVerifiedSigningInfo without an app: the APKs of VerifiedSigningInfoTest, which Google's apksigner made
 * and whose certificate digests it printed, whole and changed. The suite's test covers the calls from Kotlin.
 */
public final class VerifiedApkTest {
  private static final Path FIXTURES = Path.of("testapks/composeapp/app/src/androidTest/assets/signing");
  private static final String INFO = "Landroid/content/pm/SigningInfo;", SIGNATURES = "[Landroid/content/pm/Signature;";
  private static final String RSA = "34e4d6f593c7e52495c17712474fd461be8f2d159920160c12a0829c10f69fed",
      EC = "790d6804cf2caa5ffbcd7ea4856016f3f8648765192b7820a5dba8fdd4f67018",
      DSA = "e82429d2c4893e9d2f34b23b9934d916e9e7159879e1f3ba4cacc61fa1c41b9e";
  private static final int UNEXPECTED = -102, NONE = -103;
  private static final Vm VM = new Vm(List.of(), "fixture");
  private static final String FOLDER = VM.storage.tempDir();

  private static void expect(Object expected, Object actual, String what) {
    if (!expected.equals(actual)) throw new AssertionError(what + ": expected " + expected + ", got " + actual);
  }

  private static byte[] fixture(String name) throws IOException { return Files.readAllBytes(FIXTURES.resolve(name + ".apk")); }

  private static Obj verified(byte[] apk, int atLeast) throws IOException {
    String path = FOLDER + "/verified.apk";
    try (OutputStream out = VM.storage.create(path)) { out.write(apk); }
    return ask(path, atLeast);
  }

  private static Obj ask(String path, int atLeast) {
    return (Obj) VM.callStatic(Packages.PM, "getVerifiedSigningInfo", "(Ljava/lang/String;I)" + INFO, path, atLeast);
  }

  private static List<String> digests(Obj info, String method) throws Exception {
    return digests(VM, info, method);
  }

  private static List<String> digests(Vm vm, Obj info, String method) throws Exception {
    Object[] all = (Object[]) vm.call(info, method, "()" + SIGNATURES);
    if (all == null) return null;
    List<String> digests = new ArrayList<>();
    for (Object each : all)
      digests.add(HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest((byte[]) vm.call(each, "toByteArray", "()[B"))));
    return digests;
  }

  private static void accepted(byte[] apk, int scheme, String... signers) throws Exception {
    Obj info = verified(apk, 1);
    expect(scheme, VM.call(info, "getSchemeVersion", "()I"), "scheme");
    expect(new TreeSet<>(Set.of(signers)), new TreeSet<>(digests(info, "getApkContentsSigners")), "signers");
    expect(signers.length > 1 ? 1 : 0, VM.call(info, "hasMultipleSigners", "()Z"), "several signers");
    expect(signers.length, Beans.list(VM, VM.call(info, "getPublicKeys", "()Ljava/util/Collection;")).size(), "keys");
  }

  /** Each cause, down to the last one, as an app reads it. */
  private static void refused(Obj error, int code, String why) {
    expect(code, VM.call(error, "getCode", "()I"), "code for " + why);
    StringBuilder said = new StringBuilder();
    for (Object at = error; at != null; at = VM.call(at, "getCause", "()Ljava/lang/Throwable;")) {
      if (!VM.type(at).startsWith("Ljava/") && at != error) throw new AssertionError("an app cannot see " + VM.type(at));
      said.append(VM.call(at, "getMessage", "()Ljava/lang/String;")).append('\n');
    }
    if (!said.toString().contains(why)) throw new AssertionError("expected " + why + ", got " + said);
    if (said.toString().contains("apksim-art-")) throw new AssertionError("a host path: " + said);
  }

  private static void refused(byte[] apk, int atLeast, int code, String why) throws IOException {
    Obj info;
    try { info = verified(apk, atLeast); }
    catch (Vm.Thrown e) { refused((Obj) e.value, code, why); return; }
    throw new AssertionError("accepted as " + VM.call(info, "getSchemeVersion", "()I") + ": " + why);
  }

  private static byte[] changed(byte[] from, int at) {
    byte[] to = from.clone();
    to[at < 0 ? to.length + at : at]++;
    return to;
  }

  private static byte[] joined(byte[] a, byte[] b) {
    byte[] all = Arrays.copyOf(a, a.length + b.length);
    System.arraycopy(b, 0, all, a.length, b.length);
    return all;
  }

  private static String text(byte[] bytes) { return new String(bytes, StandardCharsets.ISO_8859_1); }

  private static byte[] rewritten(byte[] apk, Map<String, byte[]> more, BiFunction<String, byte[], byte[]> edit) throws IOException {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    try (ZipOutputStream zip = new ZipOutputStream(out); ZipInputStream in = new ZipInputStream(new ByteArrayInputStream(apk))) {
      for (ZipEntry e; (e = in.getNextEntry()) != null; ) {
        byte[] data = edit.apply(e.getName(), in.readAllBytes());
        if (data == null) continue;
        zip.putNextEntry(new ZipEntry(e.getName()));
        zip.write(data);
      }
      for (var e : more.entrySet()) {
        zip.putNextEntry(new ZipEntry(e.getKey()));
        zip.write(e.getValue());
      }
    }
    return out.toByteArray();
  }

  private static byte[] edited(byte[] apk, String entry, int at) throws IOException {
    return rewritten(apk, Map.of(), (name, data) -> name.equals(entry) ? changed(data, at) : data);
  }

  private static void schemes() throws Exception {
    accepted(fixture("v1-rsa"), 1, RSA);
    accepted(fixture("v1-three"), 1, EC, RSA, DSA);
    accepted(fixture("v1-v2-rsa"), 2, RSA);
    accepted(fixture("v2-ec"), 2, EC);
    accepted(fixture("v2-dsa-rsa"), 2, DSA, RSA);
    accepted(fixture("v2-verity"), 2, RSA);
    accepted(fixture("v3-rotated"), 3, EC);
    String[] signed = {"v1-rsa", "v2-ec", "v3-rotated"};
    for (int i = 0; i < signed.length; i++)
      for (int atLeast = 1; atLeast <= 5; atLeast++) {
        if (atLeast <= i + 1) expect(i + 1, VM.call(verified(fixture(signed[i]), atLeast), "getSchemeVersion", "()I"), signed[i]);
        else refused(fixture(signed[i]), atLeast, NONE, atLeast == 5 ? "No signature found" : "No APK Signature Scheme v" + atLeast);
      }
  }

  private static void history() throws Exception {
    Obj rotated = verified(fixture("v3-rotated"), 1), single = verified(fixture("v2-ec"), 1), two = verified(fixture("v2-dsa-rsa"), 1);
    expect(1, VM.call(rotated, "hasPastSigningCertificates", "()Z"), "rotated");
    expect(List.of(RSA, EC), digests(rotated, "getSigningCertificateHistory"), "history");
    expect(0, VM.call(single, "hasPastSigningCertificates", "()Z"), "never rotated");
    expect(List.of(EC), digests(single, "getSigningCertificateHistory"), "its own history");
    if (digests(two, "getSigningCertificateHistory") != null) throw new AssertionError("several signers have no history");
    String match = "signersMatchExactly", with = "(" + INFO + ")Z";
    expect(1, VM.call(rotated, match, with, single), "the same signer now");
    expect(0, VM.call(two, match, with, single), "other signers");
    try (Parcels parcel = new Parcels()) {
      parcel.writeParcelable(VM, rotated, 0);
      parcel.setPosition(0);
      Obj copy = (Obj) parcel.readParcelable(VM, null, INFO);
      expect(3, VM.call(copy, "getSchemeVersion", "()I"), "parcelled scheme");
      expect(List.of(RSA, EC), digests(copy, "getSigningCertificateHistory"), "parcelled history");
      expect(1, VM.call(copy, match, with, rotated), "parcelled signers");
    }
  }

  private static void parcels() throws Exception {
    Obj original = verified(fixture("v3-rotated"), 1);
    Vm receiver = new Vm(List.of(), "receiver");
    try (var threads = receiver.threads; ArtBinders from = new ArtBinders(VM); ArtBinders to = new ArtBinders(receiver);
         Parcels out = new Parcels(); Parcels in = new Parcels()) {
      out.writeParcelable(VM, original, 0);
      out.writeParcelable(VM, verified(fixture("v2-dsa-rsa"), 1), 0);
      out.writeInt(1234);
      to.decode(from.encode(out), in);
      Obj rotated = (Obj) in.readParcelable(receiver, null, INFO);
      expect(3, receiver.call(rotated, "getSchemeVersion", "()I"), "remote scheme");
      expect(List.of(EC), digests(receiver, rotated, "getApkContentsSigners"), "remote signer");
      expect(List.of(RSA, EC), digests(receiver, rotated, "getSigningCertificateHistory"), "remote history");
      Obj two = (Obj) in.readParcelable(receiver, null, INFO);
      expect(Set.of(DSA, RSA), Set.copyOf(digests(receiver, two, "getApkContentsSigners")), "remote signers");
      if (digests(receiver, two, "getSigningCertificateHistory") != null) throw new AssertionError("unexpected history");
      expect(1234, in.readInt(), "field following SigningInfo");
    }

    for (int[] words : new int[][] {
        {0, 0}, {5, 0, -1}, {2, -1, -1}, {2, 0, -1}, {2, Integer.MAX_VALUE}, {2, 1, -1, -1},
        {2, 1, 0, -1}, {2, 1, Integer.MAX_VALUE, -1}, {2, 1, 1, 0, -1}}) {
      try (Parcels p = new Parcels()) {
        for (int word : words) p.writeInt(word);
        invalidSigningInfo(p);
      }
    }
    Signing.Details valid = Packages.details(VM, original);
    for (int[] history : new int[][] {{}, {-2}, {0}, {Integer.MAX_VALUE}, {2, -1, -1, -1, -1}}) {
      try (Parcels p = new Parcels()) {
        p.writeInt(3);
        p.writeInt(1);
        p.writeRawBytes(valid.signers().get(0));
        for (int word : history) p.writeInt(word);
        invalidSigningInfo(p);
      }
    }
    try (Parcels p = new Parcels()) {
      p.writeInt(3);
      p.writeInt(1);
      p.writeRawBytes(valid.signers().get(0));
      p.writeInt(2);
      p.writeRawBytes(valid.past().get(1));
      p.writeRawBytes(valid.past().get(0)); // history must end with the current signer
      invalidSigningInfo(p);
    }
  }

  private static void invalidSigningInfo(Parcels p) {
    p.setPosition(0);
    try { p.readPlatform(VM, INFO); }
    catch (Vm.Thrown e) {
      if (e.value instanceof RuntimeException x && x.getMessage() != null && x.getMessage().contains("SigningInfo")) return;
      throw e;
    }
    throw new AssertionError("accepted malformed SigningInfo");
  }

  private static void changedFiles() throws Exception {
    for (String name : List.of("v2-ec", "v2-dsa-rsa", "v2-verity", "v3-rotated")) {
      byte[] apk = fixture(name);
      String why = "APK Signature Scheme v" + name.charAt(1);
      for (int at : new int[]{text(apk).indexOf("a stored entry"), text(apk).lastIndexOf("assets/stored.txt"), -12})
        refused(changed(apk, at), 1, NONE, why);
      refused(joined(apk, new byte[1]), 1, NONE, "Invalid file");
      for (int cut : new int[]{1, 64, apk.length / 2}) refused(Arrays.copyOf(apk, apk.length - cut), 1, NONE, "Invalid file");
    }
  }

  private static void changedV1() throws Exception {
    byte[] apk = fixture("v1-rsa");
    BiFunction<String, byte[], byte[]> same = (name, data) -> data;
    accepted(rewritten(apk, Map.of(), same), 1, RSA);
    accepted(rewritten(apk, Map.of("META-INF/more", new byte[1]), same), 1, RSA);
    refused(edited(apk, "assets/stored.txt", 0), 1, UNEXPECTED, "META-INF/MANIFEST.MF has invalid digest for assets/stored.txt");
    refused(edited(apk, "AndroidManifest.xml", -1), 1, UNEXPECTED, "META-INF/MANIFEST.MF has invalid digest for AndroidManifest.xml");
    refused(edited(apk, "META-INF/MANIFEST.MF", -8), 1, NONE, "META-INF/RSA.SF has invalid digest for ");
    refused(edited(apk, "META-INF/RSA.SF", -8), 1, NONE, "failed verification of META-INF/RSA.SF");
    refused(edited(apk, "META-INF/RSA.RSA", -1), 1, NONE, "failed verification of META-INF/RSA.SF");
    refused(rewritten(apk, Map.of(), (name, data) -> name.equals("assets/empty") ? null : data), 1, NONE, "File assets/empty in manifest does not exist");
    refused(rewritten(apk, Map.of("assets/more", new byte[1]), same), 1, NONE, "has no certificates at entry assets/more");
    byte[] twins = rewritten(apk, Map.of("assets/stored.tx2", new byte[1]), same);
    refused(text(twins).replace("assets/stored.tx2", "assets/stored.txt").getBytes(StandardCharsets.ISO_8859_1), 1, NONE, "Duplicate entry");
    refused(joined(apk, new byte[1]), 1, NONE, "Invalid file");
    refused(changed(apk, text(apk).indexOf("assets/stored.txt")), 1, NONE, "File assets/stored.txt in manifest does not exist");
    refused(fixture("v2-stripped"), 1, NONE, "Signature stripped?");
    // Android inflates whatever is not stored, and scheme v1 does not sign the method.
    byte[] method = apk.clone();
    method[text(apk).lastIndexOf("assets/deflated.txt") - 46 + 10] = 99;
    accepted(method, 1, RSA);
    // Code before the first entry, with the offsets that make the archive good again: only the entries are signed.
    refused(prefixed(apk, "dex\n035\0".getBytes(StandardCharsets.ISO_8859_1)), 1, NONE, "Invalid file");
  }

  private static byte[] prefixed(byte[] apk, byte[] code) {
    byte[] all = joined(code, apk);
    var b = java.nio.ByteBuffer.wrap(all).order(java.nio.ByteOrder.LITTLE_ENDIAN);
    int end = all.length - 22, directory = b.getInt(end + 16) + code.length;
    b.putInt(end + 16, directory);
    for (int i = 0, at = directory; i < b.getShort(end + 10); i++) {
      b.putInt(at + 42, b.getInt(at + 42) + code.length);
      at += 46 + b.getShort(at + 28) + b.getShort(at + 30) + b.getShort(at + 32);
    }
    return all;
  }

  private static void unsigned() throws Exception {
    refused(fixture("unsigned"), 1, NONE, "has no certificates at entry AndroidManifest.xml");
    refused("not an archive".getBytes(StandardCharsets.UTF_8), 1, NONE, "Invalid file");
    refused(new byte[0], 1, NONE, "Invalid file");
    for (String path : List.of(FOLDER + "/missing.apk", FOLDER)) {
      try { ask(path, 1); }
      catch (Vm.Thrown e) { refused((Obj) e.value, NONE, "Failed to collect certificates from " + path); continue; }
      throw new AssertionError("accepted " + path);
    }
  }

  /** Another app's signers, which both engines keep: read once, and again when its APK is replaced. */
  private static void peers() throws Exception {
    int[] reads = {0};
    var kept = new dev.apksim.PerApk<List<byte[]>>(apk -> { reads[0]++; return Signing.certificates(apk); });
    Path apk = Files.createTempFile("peer", ".apk");
    try {
      for (String[] each : new String[][]{{"v2-ec", EC}, {"v1-v2-rsa", RSA}}) {
        int before = reads[0];
        Files.write(apk, fixture(each[0]));
        for (int i = 0; i < 2; i++)
          expect(each[1], HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(kept.of(apk).get(0))), each[0]);
        expect(1, reads[0] - before, "reads of " + each[0]);
        if (Signing.PEERS.of(apk) != Signing.PEERS.of(apk)) throw new AssertionError("read again");
      }
    } finally {
      Files.delete(apk);
    }
  }

  public static void main(String[] args) throws Exception {
    if (!VerifiedApk.available()) throw new AssertionError("no apksig.jar in art.jar");
    schemes();
    history();
    parcels();
    changedFiles();
    changedV1();
    unsigned();
    peers();
    System.out.println("Verified APK tests passed");
  }
}
