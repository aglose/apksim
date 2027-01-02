package dev.apksim.skin;

import java.awt.Color;
import java.awt.Graphics2D;
import java.awt.image.BufferedImage;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.Arrays;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;
import java.util.stream.Stream;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;
import javax.imageio.ImageIO;

/**
 * Checks custom skin replacement safety (047-EX1) and staged image / cover radius validation (B047-09) in a disposable
 * temporary skin store (scripts/check-skins.sh, CI). Exits 1 if any check fails.
 */
public final class SkinsCheck {
  private static final int FW = 260, FH = 520;
  private static final int SX = 20, SY = 20, SW = 220, SH = 480;
  private static int failures;

  private SkinsCheck() {}

  public static void main(String[] args) throws Exception {
    System.setProperty("java.awt.headless", "true");
    Path root = Files.createTempDirectory("apksim-skins-check-");
    Path store = root.resolve("store");
    System.setProperty("apksim.skinsDir", store.toString());
    System.setProperty("apksim.skinsShared", "");
    try {
      Path v1Src = root.resolve("src-v1");
      writeSkinDir(v1Src, "alpha", "Alpha v1", new Color(30, 30, 40), null);
      byte[] v1Frame = Files.readAllBytes(v1Src.resolve("frame.png"));

      Path v2Src = root.resolve("src-v2");
      writeSkinDir(v2Src, "alpha", "Alpha v2", new Color(40, 80, 120),
          "  \"source\": { \"license\": \"CC0\", \"author\": \"tester\" },\n");
      Files.writeString(v2Src.resolve("notes.txt"), "extra metadata file\n");
      byte[] v2Frame = Files.readAllBytes(v2Src.resolve("frame.png"));

      Path v3Src = root.resolve("src-v3");
      writeSkinDir(v3Src, "alpha", "Alpha v3", new Color(120, 40, 40), null);

      // Initial install
      Skins.add(List.of(), Map.of("from", v1Src.toString()), SkinsCheck::atomicMove);
      Path dest = store.resolve("alpha");
      checkSkin(dest, "Alpha v1", v1Frame, "initial add installs v1");
      checkNoHidden(store, "initial add leaves no temp dirs");

      // 1. Fault-injected tmp -> dest move failure during --force restores the prior skin
      AtomicInteger moves = new AtomicInteger();
      try {
        Skins.add(List.of(), Map.of("from", v2Src.toString(), "force", "true"), (from, to) -> {
          moves.incrementAndGet();
          if (from.getFileName().toString().startsWith(".add-") && to.equals(dest)) {
            throw new IOException("simulated move failure");
          }
          atomicMove(from, to);
        });
        check(false, "fault-injected tmp->dest move failure throws IOException");
      } catch (IOException e) {
        check(e.getMessage().contains("simulated move failure"), "fault-injected tmp->dest failure propagates error", e.getMessage());
      }
      check(moves.get() == 3, "dest->backup, failed tmp->dest, and backup->dest restore all ran", "moves=" + moves.get());
      checkSkin(dest, "Alpha v1", v1Frame, "existing skin survives tmp->dest failure during --force");
      checkNoHidden(store, "tmp and backup dirs cleaned up after restore");

      // 1b. Fault-injected dest -> backup move failure during --force leaves existing skin untouched
      try {
        Skins.add(List.of(), Map.of("from", v2Src.toString(), "force", "true"), (from, to) -> {
          if (from.equals(dest)) throw new IOException("simulated backup move failure");
          atomicMove(from, to);
        });
        check(false, "fault-injected dest->backup failure throws IOException");
      } catch (IOException e) {
        check(e.getMessage().contains("simulated backup move failure"), "dest->backup failure propagates error", e.getMessage());
      }
      checkSkin(dest, "Alpha v1", v1Frame, "existing skin survives dest->backup failure");
      checkNoHidden(store, "empty backup dir and tmp cleaned up after dest->backup failure");

      // 1c. Fault-injected restore failure preserves backup dir instead of deleting it
      Path storeRestoreFail = root.resolve("store-restore-fail");
      System.setProperty("apksim.skinsDir", storeRestoreFail.toString());
      Skins.add(List.of(), Map.of("from", v1Src.toString()), SkinsCheck::atomicMove);
      Path rfDest = storeRestoreFail.resolve("alpha");
      AtomicReference<Path> backupPath = new AtomicReference<>();
      try {
        Skins.add(List.of(), Map.of("from", v2Src.toString(), "force", "true"), (from, to) -> {
          if (from.equals(rfDest)) {
            backupPath.set(to);
            atomicMove(from, to);
          } else if (to.equals(rfDest) && from.getFileName().toString().startsWith(".add-")) {
            throw new IOException("simulated install failure");
          } else if (to.equals(rfDest)) {
            throw new IOException("simulated restore failure");
          } else {
            atomicMove(from, to);
          }
        });
        check(false, "double move failure throws IOException");
      } catch (IOException e) {
        check(e.getMessage().contains("simulated install failure")
            && e.getMessage().contains("simulated restore failure")
            && backupPath.get() != null && e.getMessage().contains(backupPath.get().toString()),
            "double failure names both errors and backup path", e.getMessage());
        check(e.getSuppressed().length == 1 && e.getSuppressed()[0].getMessage().contains("simulated restore failure"),
            "double failure attaches restore error as suppressed");
      }
      check(backupPath.get() != null && Files.isDirectory(backupPath.get()), "backup is preserved when restore fails");
      if (backupPath.get() != null) {
        checkSkin(backupPath.get(), "Alpha v1", v1Frame, "preserved backup holds intact v1 skin");
      }
      try (Stream<Path> st = Files.list(storeRestoreFail)) {
        List<String> adds = st.map(p -> p.getFileName().toString()).filter(n -> n.startsWith(".add-")).toList();
        check(adds.isEmpty(), "staged .add- dir is still cleaned up on double failure", adds.toString());
      }
      System.setProperty("apksim.skinsDir", store.toString());

      // 2. Successful --force replacement replaces old skin, keeps extra metadata, and cleans up temp/backup dirs
      Skins.add(List.of(), Map.of("from", v2Src.toString(), "force", "true"), SkinsCheck::atomicMove);
      checkSkin(dest, "Alpha v2", v2Frame, "--force replaces existing skin with v2");
      Skin replaced = Skin.read(dest);
      check(replaced.source != null && "CC0".equals(replaced.source.get("license")), "--force keeps source metadata");
      check("extra metadata file\n".equals(Files.readString(dest.resolve("notes.txt"))), "--force keeps extra files in --from dir");
      checkNoHidden(store, "successful --force cleans up backup and temp dirs");

      // 3. Without --force, replacing an existing skin is refused and leaves prior skin intact
      expectFail(() -> Skins.add(List.of(), Map.of("from", v3Src.toString()), SkinsCheck::atomicMove),
          "exists", "--from without --force refused");
      Map<String, String> directOpts = new LinkedHashMap<>();
      directOpts.put("frame", v3Src.resolve("frame.png").toString());
      directOpts.put("screen", SX + "," + SY + "," + SW + "," + SH);
      directOpts.put("device", "phone");
      expectFail(() -> Skins.add(List.of("alpha"), directOpts, SkinsCheck::atomicMove),
          "exists", "direct add without --force refused");
      checkSkin(dest, "Alpha v2", v2Frame, "refused add without --force leaves existing skin intact");
      checkNoHidden(store, "refused add leaves no temp dirs");

      // 4a. --from DIR with a GIF masquerading as frame.png is rejected before touching existing skin
      Path badGifDir = root.resolve("bad-gif-dir");
      writeSkinDir(badGifDir, "alpha", "Bad GIF", new Color(200, 50, 50), null);
      writeGif(badGifDir.resolve("frame.png"), FW, FH, new Color(200, 50, 50));
      expectFail(() -> Skins.add(List.of(), Map.of("from", badGifDir.toString(), "force", "true"), SkinsCheck::atomicMove),
          "not a PNG", "--from DIR with GIF frame.png rejected even with --force");
      checkSkin(dest, "Alpha v2", v2Frame, "GIF frame dir does not touch existing skin");
      checkNoHidden(store, "rejected GIF dir leaves no temp/backup dirs");

      // 4b. --from ZIP with a GIF frame.png is rejected before touching existing skin
      Path badGifZip = root.resolve("bad-gif.zip");
      zipDir(badGifDir, badGifZip);
      expectFail(() -> Skins.add(List.of(), Map.of("from", badGifZip.toString(), "force", "true"), SkinsCheck::atomicMove),
          "not a PNG", "--from ZIP with GIF frame.png rejected even with --force");
      checkSkin(dest, "Alpha v2", v2Frame, "GIF frame zip does not touch existing skin");

      // 4c. Non-PNG secondary images (frame-land, mask, cover, fold.back) rejected before replacement
      Path badLand = root.resolve("bad-land");
      writeSkinDir(badLand, "alpha", "Bad Land", new Color(40, 40, 40), "  \"frame-land\": \"frame-land.png\",\n");
      writeGif(badLand.resolve("frame-land.png"), FH, FW, new Color(40, 40, 40));
      expectFail(() -> Skins.add(List.of(), Map.of("from", badLand.toString(), "force", "true"), SkinsCheck::atomicMove),
          "not a PNG", "--from DIR with GIF frame-land.png rejected");

      Path badMask = root.resolve("bad-mask");
      writeSkinDir(badMask, "alpha", "Bad Mask", new Color(40, 40, 40), "  \"mask\": \"mask.png\",\n");
      writeGif(badMask.resolve("mask.png"), SW, SH, new Color(255, 255, 255));
      expectFail(() -> Skins.add(List.of(), Map.of("from", badMask.toString(), "force", "true"), SkinsCheck::atomicMove),
          "not a PNG", "--from DIR with GIF mask.png rejected");

      Path badCoverImg = root.resolve("bad-cover-img");
      writeSkinDir(badCoverImg, "alpha", "Bad Cover Img", new Color(40, 40, 40),
          "  \"cover\": { \"frame\": \"cover.png\", \"screen\": { \"x\": 10, \"y\": 10, \"width\": 100, \"height\": 200, \"cornerRadius\": 8 } },\n");
      writeGif(badCoverImg.resolve("cover.png"), 120, 220, new Color(40, 40, 40));
      expectFail(() -> Skins.add(List.of(), Map.of("from", badCoverImg.toString(), "force", "true"), SkinsCheck::atomicMove),
          "not a PNG", "--from DIR with GIF cover.png rejected");

      Path badFoldBack = root.resolve("bad-fold-back");
      writeSkinDir(badFoldBack, "alpha", "Bad Fold Back", new Color(40, 40, 40),
          "  \"fold\": { \"back\": \"back.png\" },\n");
      writeGif(badFoldBack.resolve("back.png"), FW, FH, new Color(40, 40, 40));
      expectFail(() -> Skins.add(List.of(), Map.of("from", badFoldBack.toString(), "force", "true"), SkinsCheck::atomicMove),
          "not a PNG", "--from DIR with GIF fold.back rejected");

      // 4d. Negative cover cornerRadius is rejected before touching existing skin
      Path badCoverRadius = root.resolve("bad-cover-radius");
      writeSkinDir(badCoverRadius, "alpha", "Bad Cover Radius", new Color(40, 40, 40),
          "  \"cover\": { \"frame\": \"cover.png\", \"screen\": { \"x\": 10, \"y\": 10, \"width\": 100, \"height\": 200, \"cornerRadius\": -4 } },\n");
      writePng(badCoverRadius.resolve("cover.png"), 120, 220, new Color(40, 40, 40));
      expectFail(() -> Skins.add(List.of(), Map.of("from", badCoverRadius.toString(), "force", "true"), SkinsCheck::atomicMove),
          "cover.screen.cornerRadius is negative", "--from DIR with negative cover cornerRadius rejected even with --force");
      checkSkin(dest, "Alpha v2", v2Frame, "invalid staged skins never touch existing skin");
      checkNoHidden(store, "rejected validations leave no temp/backup dirs");

      // 4e. Valid cover with cornerRadius 0 + PNG cover.png is accepted on --force
      Path goodCover = root.resolve("good-cover");
      writeSkinDir(goodCover, "alpha", "Alpha Cover", new Color(60, 90, 60),
          "  \"cover\": { \"frame\": \"cover.png\", \"screen\": { \"x\": 10, \"y\": 10, \"width\": 100, \"height\": 200, \"cornerRadius\": 0 } },\n"
              + "  \"source\": { \"license\": \"Apache-2.0\" },\n");
      writePng(goodCover.resolve("cover.png"), 120, 220, new Color(60, 90, 60));
      byte[] coverFrame = Files.readAllBytes(goodCover.resolve("frame.png"));
      Skins.add(List.of(), Map.of("from", goodCover.toString(), "force", "true"), SkinsCheck::atomicMove);
      checkSkin(dest, "Alpha Cover", coverFrame, "valid PNG + zero cover radius replaces existing skin");
      Skin withCover = Skin.read(dest);
      check(withCover.cover != null && withCover.cover.cornerRadius == 0, "cover metadata preserved");
      checkNoHidden(store, "valid cover replacement leaves no temp/backup dirs");

      // 4f. Direct add still converts a GIF frame to a stored PNG
      Path directGif = root.resolve("direct.gif");
      writeGif(directGif, FW, FH, new Color(20, 60, 90));
      Map<String, String> gifOpts = new LinkedHashMap<>();
      gifOpts.put("frame", directGif.toString());
      gifOpts.put("screen", SX + "," + SY + "," + SW + "," + SH);
      gifOpts.put("device", "phone");
      gifOpts.put("title", "Direct GIF");
      Skins.add(List.of("direct-gif"), gifOpts, SkinsCheck::atomicMove);
      Path directDest = store.resolve("direct-gif");
      byte[] storedFrame = Files.readAllBytes(directDest.resolve("frame.png"));
      check(storedFrame.length >= 24 && storedFrame[0] == (byte) 0x89 && storedFrame[1] == 'P'
          && storedFrame[2] == 'N' && storedFrame[3] == 'G', "direct add converts GIF frame to PNG");
      check(Skin.read(directDest).check().isEmpty(), "direct-add converted PNG passes Skin.check()");

      // 4g. Skin.pngSize checks leading 0x89 byte (matching Skinning.pngSize)
      Path fakePng = root.resolve("fake.png");
      byte[] badHead = new byte[24];
      badHead[0] = 0; badHead[1] = 'P'; badHead[2] = 'N'; badHead[3] = 'G';
      Files.write(fakePng, badHead);
      try {
        Skin.pngSize(fakePng);
        check(false, "Skin.pngSize rejects header missing 0x89");
      } catch (IOException e) {
        check(e.getMessage().contains("not a PNG"), "Skin.pngSize rejects header missing 0x89", e.getMessage());
      }

      // 4h. Every built-in skin still passes Skin.check()
      Path builtin = Skins.builtinDir();
      check(builtin != null && Files.isDirectory(builtin), "built-in skins directory available", String.valueOf(builtin));
      if (builtin != null && Files.isDirectory(builtin)) {
        List<Path> builtins;
        try (Stream<Path> st = Files.list(builtin)) {
          builtins = st.filter(p -> Files.isRegularFile(p.resolve("skin.json"))).sorted().toList();
        }
        check(!builtins.isEmpty(), "built-in skins found (" + builtins.size() + ")");
        for (Path b : builtins) {
          Skin s = Skin.read(b);
          List<String> probs = s.check();
          check(probs.isEmpty(), "built-in skin " + s.name + " passes check()", probs.toString());
        }
      }
    } finally {
      deleteTree(root);
    }
    System.out.println(failures == 0 ? "skins: all passed" : "skins: " + failures + " failed");
    System.exit(failures == 0 ? 0 : 1);
  }

  @FunctionalInterface
  private interface Action {
    void run() throws Skins.Fail, IOException;
  }

  private static void expectFail(Action a, String needle, String what) throws IOException {
    try {
      a.run();
      check(false, what + " (succeeded unexpectedly)");
    } catch (Skins.Fail f) {
      check(f.getMessage().contains(needle), what, f.getMessage());
    }
  }

  private static void atomicMove(Path from, Path to) throws IOException {
    Files.move(from, to, StandardCopyOption.ATOMIC_MOVE);
  }

  private static void checkSkin(Path dir, String title, byte[] expectedFrame, String what) throws IOException {
    if (!Files.isDirectory(dir) || !Files.isRegularFile(dir.resolve("skin.json")) || !Files.isRegularFile(dir.resolve("frame.png"))) {
      check(false, what, "missing files in " + dir);
      return;
    }
    Skin s = Skin.read(dir);
    byte[] got = Files.readAllBytes(dir.resolve("frame.png"));
    List<String> probs = s.check();
    check(title.equals(s.title) && Arrays.equals(expectedFrame, got) && probs.isEmpty(),
        what, "title=" + s.title + ", frameMatch=" + Arrays.equals(expectedFrame, got) + ", problems=" + probs);
  }

  private static void checkNoHidden(Path store, String what) throws IOException {
    try (Stream<Path> st = Files.list(store)) {
      List<String> hidden = st.map(p -> p.getFileName().toString()).filter(n -> n.startsWith(".")).toList();
      check(hidden.isEmpty(), what, hidden.toString());
    }
  }

  private static void writeSkinDir(Path dir, String name, String title, Color frameColor, String extraJson) throws IOException {
    Files.createDirectories(dir);
    writePng(dir.resolve("frame.png"), FW, FH, frameColor);
    String json = "{\n"
        + "  \"name\": \"" + name + "\",\n"
        + "  \"title\": \"" + title + "\",\n"
        + "  \"frame\": \"frame.png\",\n"
        + (extraJson == null ? "" : extraJson)
        + "  \"screen\": { \"x\": " + SX + ", \"y\": " + SY + ", \"width\": " + SW + ", \"height\": " + SH + ", \"cornerRadius\": 12 },\n"
        + "  \"device\": \"phone\"\n"
        + "}\n";
    Files.writeString(dir.resolve("skin.json"), json, StandardCharsets.UTF_8);
  }

  private static BufferedImage frameImage(int w, int h, Color c) {
    BufferedImage img = new BufferedImage(w, h, BufferedImage.TYPE_INT_ARGB);
    Graphics2D g = img.createGraphics();
    g.setColor(c);
    g.fillRect(0, 0, w, h);
    g.dispose();
    return img;
  }

  private static void writePng(Path out, int w, int h, Color c) throws IOException {
    ImageIO.write(frameImage(w, h, c), "png", out.toFile());
  }

  private static void writeGif(Path out, int w, int h, Color c) throws IOException {
    BufferedImage img = new BufferedImage(w, h, BufferedImage.TYPE_INT_RGB);
    Graphics2D g = img.createGraphics();
    g.setColor(c);
    g.fillRect(0, 0, w, h);
    g.dispose();
    ImageIO.write(img, "gif", out.toFile());
  }

  private static void zipDir(Path dir, Path zip) throws IOException {
    try (OutputStream os = Files.newOutputStream(zip); ZipOutputStream zo = new ZipOutputStream(os); Stream<Path> st = Files.list(dir)) {
      for (Path f : st.filter(Files::isRegularFile).sorted().toList()) {
        zo.putNextEntry(new ZipEntry(f.getFileName().toString()));
        Files.copy(f, zo);
        zo.closeEntry();
      }
    }
  }

  private static void deleteTree(Path p) throws IOException {
    if (!Files.exists(p)) return;
    try (Stream<Path> st = Files.walk(p)) {
      for (Path f : st.sorted(Comparator.reverseOrder()).toList()) Files.deleteIfExists(f);
    }
  }

  private static void check(boolean ok, String what) {
    check(ok, what, "");
  }

  private static void check(boolean ok, String what, String detail) {
    System.out.println((ok ? "ok   " : "FAIL ") + what + (ok || detail.isEmpty() ? "" : ": " + detail));
    if (!ok) failures++;
  }
}
