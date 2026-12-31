package dev.apksim.art;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.concurrent.TimeUnit;
import java.util.function.LongSupplier;
import java.util.regex.Pattern;

/** The same units as Host's stats. Count the entire process, including the interpreter and renderer. */
final class Stats {
  private Stats() {}

  static long cpuMillis() { return ProcessHandle.current().info().totalCpuDuration().map(Duration::toMillis).orElse(0L); }

  static String read(int frames, int classes, long instructions) {
    ProcessHandle self = ProcessHandle.current();
    Runtime rt = Runtime.getRuntime();
    long used = (rt.totalMemory() - rt.freeMemory()) >> 20;
    long cpu = self.info().totalCpuDuration().map(Duration::toMillis).orElse(-1L);
    return "frames=" + frames + " heapUsedMb=" + used + " footprintMb=" + footprintMb(self.pid())
        + " cpuMs=" + cpu + " pid=" + self.pid() + " engine=art classes=" + classes + " instructions=" + instructions;
  }

  // Query the OS only on an explicit stats request.
  private static long footprintMb(long pid) {
    String os = System.getProperty("os.name");
    try {
      if (os.equals("Linux")) {
        try (var reader = Files.newBufferedReader(Path.of("/proc/self/status"))) {
          for (String line; (line = reader.readLine()) != null; ) {
            if (line.startsWith("VmRSS:")) return Long.parseLong(line.split("\\s+")[1]) >> 10;
          }
        }
      } else if (os.startsWith("Windows")) {
        long workingSet = Windows.WORKING_SET_MB.getAsLong();
        if (workingSet > 0) return workingSet;
        Path system = Path.of(System.getenv("SystemRoot"), "System32");
        try {
          long size = tasklistMb(query(system.resolve("tasklist.exe").toString(),
              "/FI", "PID eq " + pid, "/FO", "CSV", "/NH"), pid);
          if (size > 0) return size;
        } catch (IOException | SecurityException ignored) {
          // tasklist may be unavailable.
        }
        // Starting PowerShell is slower, but WorkingSet64 needs no localized number or unit.
        Path shell = system.resolve("WindowsPowerShell/v1.0/powershell.exe");
        String bytes = query(shell.toString(), "-NoProfile", "-NonInteractive", "-Command",
            "[System.Diagnostics.Process]::GetProcessById(" + pid + ").WorkingSet64");
        long size = Long.parseLong(bytes.trim()) >> 20;
        if (size > 0) return size;
      } else if (os.equals("Mac OS X")) {
        String output = query("/usr/bin/footprint", Long.toString(pid));
        var m = Pattern.compile("Footprint: ([\\d.]+) (KB|MB|GB)").matcher(output);
        if (m.find()) {
          double size = Double.parseDouble(m.group(1));
          return Math.round(switch (m.group(2)) {
            case "KB" -> size / 1024;
            case "GB" -> size * 1024;
            default -> size;
          });
        }
      }
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    } catch (IOException | RuntimeException ignored) {
      // Keep stats available when the host denies or cannot report memory use.
    }
    return -1;
  }

  // Even cpuMillis() at startup must not load the foreign API. Cache the binding, never the reading.
  static final class Windows {
    static final LongSupplier WORKING_SET_MB = load();

    private static LongSupplier load() {
      try {
        return (LongSupplier) Class.forName("dev.apksim.art.WindowsStats").getDeclaredConstructor().newInstance();
      } catch (ReflectiveOperationException | LinkageError | RuntimeException ignored) {
        return () -> -1; // Built or running on JDK 17-21, or native access is unavailable.
      }
    }
  }

  // tasklist's last CSV field is the working set in KiB, with localized separators and unit.
  static long tasklistMb(String output, long pid) {
    for (String row : output.lines().toList()) {
      String[] fields = row.split("\",\"", -1);
      if (fields.length != 5 || !row.startsWith("\"") || !fields[1].equals(Long.toString(pid))) continue;
      // A non-breaking space in the console code page can decode as U+FFFD in UTF-8.
      // Only discard separators between groups of digits in a recognized KiB field.
      var memory = Pattern.compile("([0-9]+(?:[,.'\\p{Zs}\ufffd][0-9]{3})*)[\\p{Zs}\ufffd]+(?i:K[Bo]?)\"")
          .matcher(fields[4]);
      if (!memory.matches()) continue;
      String digits = memory.group(1).replaceAll("[^0-9]", "");
      try {
        long size = Long.parseLong(digits) >> 10;
        if (size > 0) return size;
      } catch (NumberFormatException ignored) {
        // No reading for this process.
      }
    }
    return -1;
  }

  private static String query(String... command) throws IOException, InterruptedException {
    Process p = new ProcessBuilder(command).redirectError(ProcessBuilder.Redirect.DISCARD).start();
    // Drain while it runs (footprint can write more than a pipe holds). Bound a stuck helper.
    p.onExit().orTimeout(3, TimeUnit.SECONDS).exceptionally(e -> p.destroyForcibly());
    try (var stream = p.getInputStream()) {
      p.getOutputStream().close(); // No console input for the helper.
      String out = new String(stream.readAllBytes(), StandardCharsets.UTF_8);
      return p.waitFor() == 0 ? out : "";
    } finally {
      if (p.isAlive()) p.destroyForcibly();
    }
  }
}
