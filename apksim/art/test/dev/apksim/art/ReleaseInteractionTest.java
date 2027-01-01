package dev.apksim.art;

import java.nio.file.Path;
import java.util.concurrent.TimeUnit;

/** Interact through the same text targets as the headless controller on the hash-checked release. */
public final class ReleaseInteractionTest {
  private static void await(Vm vm, String target) throws Exception {
    Framework app = vm.framework;
    long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10);
    while (!app.finished()) {
      app.tick();
      vm.threads.checkFailure();
      if (app.nodes().contains(target)) {
        app.render().flush();
        return;
      }
      if (System.nanoTime() >= deadline) break;
      Thread.sleep(25);
    }
    throw new AssertionError("Missing " + target);
  }

  private static void tap(Vm vm, String text) throws Exception {
    await(vm, "text=\"" + text + "\"");
    String answer = vm.framework.command("tap-text " + text);
    if (!answer.startsWith("tapped ")) throw new AssertionError(answer);
  }

  public static void main(String[] args) throws Exception {
    Path path = Path.of(args[0]);
    Apk apk = Apk.read(path);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    Framework app = vm.framework;
    app.manifest = apk.manifest();
    vm.resources.configure(path, "en-US");
    app.device("phone");
    try (var db = app.database; var threads = vm.threads) {
      vm.natives.enable(path, GuestNatives.Mode.INTERPRET);
      app.application(app.manifest.application());
      app.launch(app.manifest.activity(null));
      if (apk.manifest().packageName().equals("org.fossify.clock")) {
        await(vm, "role=\"TextClock\"");
        tap(vm, "Alarm");
        await(vm, "desc=\"Sort by\"");
        tap(vm, "Clock");
        for (int i = 0; i < 20; i++) {
          Thread.sleep(50);
          app.tick();
          threads.checkFailure();
        }
        if (app.nodes().contains("desc=\"Sort by\"")) throw new AssertionError("Alarm action still present");
        await(vm, "role=\"TextClock\"");
        System.out.println("Clock tab navigation passed " +
            Stats.read(app.frames(), vm.loaded(), vm.instructions()) + vm.natives.stats());
        return;
      }
      await(vm, "Allow access to media?");
      tap(vm, "ALLOW");
      tap(vm, "Media only");
      await(vm, "Allow media management?");
      tap(vm, "ALLOW");
      await(vm, "Search folders");
      if (!app.command("activity").equals("org.fossify.gallery.activities.MainActivity"))
        throw new AssertionError("Gallery did not resume");
      for (int i = 0; i < 20; i++) {
        Thread.sleep(50);
        app.tick();
        threads.checkFailure();
      }
      await(vm, "Search folders");
      System.out.println("Gallery media permission flow passed " +
          Stats.read(app.frames(), vm.loaded(), vm.instructions()) + vm.natives.stats());
    }
  }
}
