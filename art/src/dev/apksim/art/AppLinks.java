package dev.apksim.art;

import dev.apksim.ArtManifest.Kind;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** Domain verification state for this installation. Only the shell can verify a domain. */
final class AppLinks {
  static final String MANAGER = "Landroid/content/pm/verify/domain/DomainVerificationManager;";
  private static final String STATE = "Landroid/content/pm/verify/domain/DomainVerificationUserState;";
  private final Map<String, Integer> hosts = new HashMap<>();

  private AppLinks(Vm vm) {
    if (vm.framework.manifest == null) return;
    for (var activity : vm.framework.manifest.components(Kind.ACTIVITY)) for (var filter : activity.filters()) {
      if (!filter.actions.contains("android.intent.action.VIEW")
          || !filter.categories.containsAll(List.of("android.intent.category.DEFAULT", "android.intent.category.BROWSABLE"))
          || !(filter.schemes.contains("https") || filter.schemes.contains("http"))) continue;
      for (var authority : filter.authorities) {
        String host = authority.host();
        if (host.matches("(\\*\\.)?([a-zA-Z0-9-]+\\.)+[a-zA-Z]{2,}")) hosts.put(host, 0);
      }
    }
  }

  static Object call(Vm vm, String method, Object[] a) {
    if (!method.equals("getDomainVerificationUserState(Ljava/lang/String;)" + STATE)) return Platform.MISSING;
    if (!vm.framework.context.pkg.equals(a[0]))
      throw Platform.error(vm, "Landroid/content/pm/PackageManager$NameNotFoundException;", (String) a[0]);
    AppLinks links = vm.state(AppLinks.class, AppLinks::new);
    synchronized (links) {
      return Beans.make(vm, STATE, "packageName", a[0], "linkHandlingAllowed", 1, "user", vm.framework.context.instance(Processes.USER),
          "hostToStateMap", new HashMap<>(links.hosts));
    }
  }

  static boolean set(Vm vm, List<String> args) {
    if (args.size() < 6 || !args.get(2).equals("--package") || !args.get(3).equals(vm.framework.context.pkg)
        || !args.get(4).matches("[0-3]")) return false;
    int value = args.get(4).matches("[12]") ? 2 : 0;
    AppLinks links = vm.state(AppLinks.class, AppLinks::new);
    synchronized (links) {
      for (String host : args.subList(5, args.size())) {
        if (host.equals("all")) links.hosts.replaceAll((key, old) -> value);
        else links.hosts.replace(host, value);
      }
    }
    return true;
  }
}
