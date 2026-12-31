package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;

/** Calls that the engine does not implement: which go on with an empty answer, and which still fail. */
public final class GapsTest {
  private static final String S = "Ljava/lang/String;", FACE = "Landroid/hardware/Camera$CameraInfo;";

  private static Vm vm;

  private static MethodKey key(String name, String signature) { return vm.keys.key(name, signature); }
  private static UnsupportedOperationException missing(String owner, String member) { return new UnsupportedOperationException(owner + "." + member); }

  private static void expect(Object expected, Object actual) {
    if (!java.util.Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static boolean covers(ArtGaps gaps, String owner, String name, String signature, Obj self) {
    MethodKey key = key(name, signature);
    return gaps.covers(missing(owner, key.text()), owner, key, self);
  }

  /** The library that reads hidden members out of ART's memory, whole and as R8 leaves it. */
  private static void hiddenMembers() throws Exception {
    byte[] dex = Files.readAllBytes(Path.of("testapks/translator-fixture/hidden-apis.dex"));
    Vm vm = new Vm(List.of(new DexFile(ByteBuffer.wrap(dex))), "fixture");
    try (var threads = vm.threads) { expect("", vm.callStatic("Lfixture/Checks;", "run", "()" + S)); }
  }

  public static void main(String[] args) throws Exception {
    vm = VmTest.vm();
    try (var threads = vm.threads) {
      ArtGaps gaps = vm.framework.gaps;
      String media = "Landroid/media/MediaRouter;";
      expect(false, covers(gaps, media, "getRouteCount", "()I", null)); // off here, as in every test of the engine
      gaps.on = true;
      expect(true, covers(gaps, media, "getRouteCount", "()I", null));
      // Android has no such method, and silence is no answer to a permission check.
      expect(false, covers(gaps, media, "getRouteCount", "(I)I", null));
      expect(false, covers(gaps, media, "thereIsNoSuchMethod", "()I", null));
      expect(false, covers(gaps, "Landroid/content/Context;", "enforcePermission", "(" + S + "II" + S + ")V", null));
      expect(false, covers(gaps, "Landroid/content/Context;", "checkSelfPermission", "(" + S + ")I", null));
      expect(false, covers(gaps, "Landroid/os/RecoverySystem;", "verifyPackage",
          "(Ljava/io/File;Landroid/os/RecoverySystem$ProgressListener;Ljava/io/File;)V", null));
      // Declared by a parent.
      expect(true, covers(gaps, "Landroid/app/Activity;", "getExternalMediaDirs", "()[Ljava/io/File;", null));
      expect(false, covers(gaps, media, "toString", "()" + S, null));
      expect(false, covers(gaps, "Landroid/media/NoSuchClass;", "getRouteCount", "()I", null));
      // A hidden class that an app's class extends is there on a device.
      expect(true, covers(gaps, "Landroid/media/IHidden$Stub;", "<init>", "()V", new Obj("Lfixture/Bench;")));
      expect(false, covers(gaps, "Landroid/media/IHidden$Stub;", "<init>", "()V", new Obj("Landroid/media/IHidden$Stub;")));
      // Another call's failure, further in, is not this call's.
      if (gaps.covers(missing(media, "other()V"), media, key("getRouteCount", "()I"), null)) throw new AssertionError("an inner failure");

      Obj builder = new Obj("Landroid/media/AudioFormat$Builder;");
      expect(0, gaps.answer(media, key("getRouteCount", "()I"), null));
      expect(0L, gaps.answer(media, key("length", "()J"), null));
      expect(null, gaps.answer(media, key("name", "()" + S), null));
      expect(List.of(), gaps.answer(media, key("all", "()Ljava/util/List;"), null));
      expect(0, ((Object[]) gaps.answer(media, key("names", "()[" + S), null)).length);
      expect(builder, gaps.answer(builder.type, key("setEncoding", "(I)" + builder.type), builder));
      // Another class's builder is not the receiver.
      expect(null, gaps.answer(media, key("toBuilder", "()" + builder.type), new Obj(media)));
      expect("Landroid/media/AudioFormat;", ((Obj) gaps.answer(builder.type, key("build", "()Landroid/media/AudioFormat;"), builder)).type);

      gaps.answer(media, key("getRouteCount", "()I"), null);
      expect("android.media.MediaRouter.getRouteCount()I: x2", gaps.command().lines().findFirst().get());

      // A field no subject knows is zero, and then what the app put there.
      var facing = new DexFile.FieldRef(FACE, "I", "facing");
      Obj info = new Obj(FACE);
      expect(0, gaps.field(facing, info));
      expect(true, gaps.covers(facing));
      expect(false, gaps.covers(new DexFile.FieldRef(FACE, "I", "nothing")));
      gaps.put(facing, info, 1);
      expect(1, gaps.field(facing, info));
    }
    hiddenMembers();
    System.out.println("gaps checks passed");
  }
}
