package dev.apksim.art;

import java.io.*;
import java.net.*;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicBoolean;
import static java.nio.charset.StandardCharsets.UTF_8;

/**
 * Verifies ART shared control handoffs: input owner labels, window Take Control / Return to Shared Control,
 * interrupting long edits and multi-finger gestures, dropping queued taps and deferred commands on handoff,
 * preserving read access, and releasing human holds on disconnect.
 */
public final class InputHandoffTest {
  private static void check(boolean ok, Object detail) {
    if (!ok) throw new AssertionError(String.valueOf(detail));
  }

  private static String send(PrintWriter out, BufferedReader in, String line) throws IOException {
    out.println(line);
    String reply = in.readLine();
    check(reply != null, "EOF during " + line);
    return reply;
  }

  private static void menuLabels() {
    check(Display.ownerLabel(0).equals("Control: Shared"), Display.ownerLabel(0));
    check(Display.ownerLabel(1).equals("Control: Automation"), Display.ownerLabel(1));
    check(Display.ownerLabel(2).equals("Control: Remote User"), Display.ownerLabel(2));
    String local = Display.ownerLabel(3);
    check(local.equals("Control: This Mac") || local.equals("Control: This Window"), local);
    check(Display.actionLabel(0).equals("Take Control"), Display.actionLabel(0));
    check(Display.actionLabel(1).equals("Take Control"), Display.actionLabel(1));
    check(Display.actionLabel(2).equals("Take Control"), Display.actionLabel(2));
    check(Display.actionLabel(3).equals("Return to Shared Control"), Display.actionLabel(3));
  }

  private static void scriptAndWindowHandoffs() throws Exception {
    Path apkPath = Path.of("testapks/keyboard-fixture/keyboard-fixture.apk");
    Apk apk = Apk.read(apkPath);
    var manifest = apk.manifest();
    Vm vm = new Vm(apk.files(), manifest.packageName());
    vm.resources.configure(apkPath, "en-US");
    Framework fw = vm.framework;
    fw.manifest = manifest;
    fw.device("phone");
    fw.application(manifest.application());
    fw.launch(manifest.activity(null));
    fw.tick();
    check(fw.nodes().contains("ime: not checked"), fw.nodes());

    ScriptInput script = new ScriptInput();
    fw.commands.script = script;

    try (Control control = new Control(0, null)) {
      control.listen(apkPath, "phone");
      check(control.hasServer(), "control server active");
      check(control.menuState() == 0, "initially shared");

      int port = controlPort(control);
      try (Socket sa = new Socket("127.0.0.1", port);
           var inA = new BufferedReader(new InputStreamReader(sa.getInputStream(), UTF_8));
           var outA = new PrintWriter(sa.getOutputStream(), true, UTF_8);
           Socket sb = new Socket("127.0.0.1", port);
           var inB = new BufferedReader(new InputStreamReader(sb.getInputStream(), UTF_8));
           var outB = new PrintWriter(sb.getOutputStream(), true, UTF_8)) {
        sa.setSoTimeout(5000);
        sb.setSoTimeout(5000);

        // 1) Automation lease + long edit + queued tap + deferred clear-text + window takeover.
        String leaseReply = send(outA, inA, "claim");
        check(leaseReply.startsWith("ok "), leaseReply);
        String oldLease = leaseReply.split(" ")[1];
        check(control.menuState() == 1, "menu shows automation");
        check(send(outB, inB, "claim source").equals("busy"), "reader sees busy");

        // Start a 200-char edit and queue a tap + deferred clear-text behind it.
        String typeRes = script.tryHandle(new Control.Request("type " + "x".repeat(200)), false, "type " + "x".repeat(200), fw);
        check("ok".equals(typeRes), typeRes);
        check(script.busy(), "long edit is queued");
        String tapRes = script.tryHandle(new Control.Request("tap-text Check keyboard"), false, "tap-text Check keyboard", fw);
        check(tapRes != null && tapRes.startsWith("tapped "), tapRes);
        Control.Request clearReq = new Control.Request("clear-text");
        String clearRes = script.tryHandle(clearReq, true, "clear-text", fw);
        check(clearRes == ScriptInput.DEFERRED, "clear-text defers behind long edit");

        // Settle must stay busy while scripted input is active.
        Control.Request settleReq = new Control.Request("settle 50 1 0");
        Settle settle = new Settle(settleReq, false, settleReq.line(), fw.frames());
        check(!settle.done(fw), "settle waits while scripted input is queued");

        // Advance a few characters without finishing all 200.
        for (int i = 0; i < 5; i++) {
          Thread.sleep(10);
          script.step(fw, (v, line) -> v.framework.command(line));
          fw.tick();
        }
        String midNodes = fw.nodes();
        check(midNodes.contains("xxxx") && !midNodes.contains("x".repeat(200)), midNodes);
        check(midNodes.contains("ime: not checked"), "queued tap has not fired yet");

        // Queue a stale adb write, an adb read, a held write, and a stale settle before window takeover.
        Control.Request adbWrite = control.adbRequest("tap 411 177");
        Control.Request adbRead = control.adbRequest("ping");
        Control.Request heldWrite = control.adbRequest("checked tap-text Check keyboard");
        Control.Request staleSettleReq = control.adbRequest("checked settle 5000");
        var settling = new ArrayList<Settle>();
        settling.add(new Settle(staleSettleReq, true, "settle 5000", fw.frames()));

        // Window clicks Take Control (bypasses normal queue).
        control.requestWindowControl(true);
        check(control.hasHandoff(), "window request visible");
        check(control.processHandoffs(fw, script), "window handoff processed");
        check(Main.failStaleWaits(control, heldWrite, settling) == null, "stale held dropped");
        check("failed error: dropped by an input handoff".equals(heldWrite.answer().getNow(null)),
            heldWrite.answer().getNow(null));
        check(settling.isEmpty() && "failed error: dropped by an input handoff".equals(staleSettleReq.answer().getNow(null)),
            staleSettleReq.answer().getNow(null));
        check(control.menuState() == 3, "menu shows window owner");
        check(!script.busy(), "handoff cleared scripted input");
        check("failed error: dropped by an input handoff".equals(clearReq.answer().getNow(null)),
            clearReq.answer().getNow(null));

        // Queued adb write before handoff is dropped; adb read and post-handoff adb write survive.
        check(control.handled(adbWrite, fw), "stale adb write rejected");
        check("error: dropped by an input handoff".equals(adbWrite.answer().getNow(null)),
            adbWrite.answer().getNow(null));
        check(!control.handled(adbRead, fw), "adb read preserved");
        check(!control.handled(control.adbRequest("tap 411 177"), fw), "post-handoff adb write allowed");

        // After handoff, stepping script delivers nothing else and the queued tap never lands.
        script.step(fw, (v, line) -> v.framework.command(line));
        fw.tick();
        String afterNodes = fw.nodes();
        check(afterNodes.contains("xxxx") && !afterNodes.contains("x".repeat(200)), afterNodes);
        check(afterNodes.contains("ime: not checked"), "queued tap never landed: " + afterNodes);

        // Window hold refuses both automation --force and remote claim human, while preserving reads.
        check(send(outB, inB, "claim source").equals("mac"), "source is mac");
        check(send(outA, inA, "claim status").equals("busy"), "status is busy");
        check(send(outA, inA, "claim --force").startsWith("error: write lease"), "force refused under window hold");
        check(send(outB, inB, "claim human").startsWith("error: write lease"), "human refused under window hold");
        check(send(outA, inA, "checked tap 10 10").startsWith("failed error: write lease"), "write refused under window hold");
        check(send(outA, inA, "a11y show").startsWith("error: write lease"), "a11y show refused under window hold");
        check(send(outA, inA, "frames").startsWith("error: write lease"), "frames refused under window hold");

        // Reads pass admission even while window holds control (verify via socket queue).
        for (String readCmd : List.of("ping", "nodes", "package", "sysbars", "renderer", "a11y", "keyboard status")) {
          outB.println(readCmd);
          Control.Request req = null;
          long readEnd = System.nanoTime() + TimeUnit.SECONDS.toNanos(2);
          while (req == null && System.nanoTime() < readEnd) req = control.poll(TimeUnit.MILLISECONDS.toNanos(50));
          check(req != null && req.line().equals(readCmd), "read admitted: " + readCmd);
          check(!control.handled(req, fw), "read not stale: " + readCmd);
          req.answer().complete("ok-read");
          check("ok-read".equals(inB.readLine()), "read reply: " + readCmd);
        }

        // Window returns to shared control: displaced automation client must reclaim.
        control.requestWindowControl(false);
        check(control.processHandoffs(fw, script), "window return processed");
        check(control.menuState() == 0, "menu shows shared");
        check(send(outB, inB, "claim source").equals("free"), "source is free");
        check(send(outA, inA, "claim use " + oldLease).startsWith("error:"), "old lease invalid");
        check(send(outA, inA, "tap 10 10").startsWith("error: lease lost"), "displaced writer must reclaim");
        check(send(outA, inA, "claim").startsWith("ok "), "displaced writer can reacquire");
        check(control.menuState() == 1, "menu shows automation again");

        // 2) Active pinch + queued tap cancelled on remote human takeover.
        Path recDir = Files.createTempDirectory("art-handoff-rec");
        ArtRecorder.Config cfg = new ArtRecorder.Config();
        ArtRecorder.parseChannels("input", cfg.channels);
        ArtRecorder rec = new ArtRecorder(vm, null, cfg);
        vm.recorder = rec;
        rec.command(fw, "clear");
        String pinchRes = script.tryHandle(new Control.Request("pinch 400 700 100 300 5000"), false, "pinch 400 700 100 300 5000", fw);
        check("ok".equals(pinchRes), pinchRes);
        check(script.busy(), "pinch active");
        check(fw.windows.pointer != null, "pinch put fingers down on window");
        String queuedTap = script.tryHandle(new Control.Request("tap 411 177"), false, "tap 411 177", fw);
        check("ok".equals(queuedTap), queuedTap);

        // Remote client B takes human control over the socket; main loop processes handoff.
        outB.println("claim human");
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(2);
        while (!control.hasHandoff() && System.nanoTime() < deadline) Thread.sleep(1);
        check(control.processHandoffs(fw, script), "human handoff processed");
        check("ok".equals(inB.readLine()), "claim human acknowledged");
        check(control.menuState() == 2, "menu shows remote user");
        check(!script.busy(), "pinch and queued tap cancelled");
        check(fw.windows.pointer == null, "active touch cancelled on window");
        fw.tick();
        check(fw.nodes().contains("ime: not checked"), "queued tap after pinch never landed");
        Path bundle = recDir.resolve("pinch-cancel.apkrec");
        rec.command(fw, "save 60 " + bundle);
        rec.awaitSaves();
        try (var zip = new java.util.zip.ZipFile(bundle.toFile())) {
          String input = new String(zip.getInputStream(zip.getEntry("input.jsonl")).readAllBytes(), UTF_8);
          check(input.contains("\"ev\":\"down\"") && input.contains("\"ev\":\"pointer-down\"") && input.contains("\"ev\":\"cancel\""),
              "expected down, pointer-down, cancel: " + input);
          check(!input.contains("\"ev\":\"up\""), "pinch must not lift with UP after handoff: " + input);
          int firstDown = input.indexOf("\"ev\":\"down\"");
          check(input.indexOf("\"ev\":\"down\"", firstDown + 1) < 0, "queued tap must not emit a second DOWN: " + input);
        } finally {
          ArtRecorder.resetStaticFlags();
          vm.recorder = null;
          Files.deleteIfExists(bundle);
          Files.deleteIfExists(recDir);
        }

        // Release human control explicitly.
        outB.println("claim release");
        deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(2);
        while (!control.hasHandoff() && System.nanoTime() < deadline) Thread.sleep(1);
        check(control.processHandoffs(fw, script), "human release processed");
        check("ok".equals(inB.readLine()), "claim release acknowledged");
        check(control.menuState() == 0, "back to shared");

        // 3) Disconnected client racing with claim human never leaks a hold.
        AtomicBoolean gone = new AtomicBoolean(true);
        Control.Request race = new Control.Request("claim human", new dev.apksim.WriteLease.Client(), gone);
        check(control.handled(race, fw), "disconnected claim human handled");
        check("error: client disconnected".equals(race.answer().getNow(null)), race.answer().getNow(null));
        check(control.menuState() == 0, "disconnected client did not acquire hold");
      }
    } finally {
      fw.commands.script = null;
    }
  }

  private static int controlPort(Control control) throws Exception {
    var field = Control.class.getDeclaredField("server");
    field.setAccessible(true);
    return ((ServerSocket) field.get(control)).getLocalPort();
  }

  public static void main(String[] args) throws Exception {
    menuLabels();
    scriptAndWindowHandoffs();
    System.out.println("InputHandoffTest passed");
  }
}
