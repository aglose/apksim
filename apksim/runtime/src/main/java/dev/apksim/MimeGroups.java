package dev.apksim;

import android.content.ComponentName;
import android.content.IntentFilter;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.function.Function;
import java.util.zip.ZipFile;

/**
 * The app's MIME groups (API 30): an intent filter's {@code <data android:mimeGroup>} names one, and the app says at run time
 * which types are in it. They are empty until then. The parser Robolectric runs leaves the names out of the filters, so they
 * are put there when the app first asks.
 */
public final class MimeGroups {
  /** The types of each group of the manifest, and the filters with a group. */
  private final Map<String, Set<String>> types = new LinkedHashMap<>();
  private final List<IntentFilter> filters = new ArrayList<>();

  /** {@code filtersOf}: a component's filters, in the manifest's order. */
  public MimeGroups(Path apk, String pkg, Function<ComponentName, List<IntentFilter>> filtersOf) {
    declared(apk, pkg).forEach((component, each) -> {
      List<IntentFilter> parsed = filtersOf.apply(component);
      for (int i = 0; i < Math.min(each.size(), parsed.size()); i++) {
        for (String group : each.get(i)) {
          types.putIfAbsent(group, Set.of());
          parsed.get(i).addMimeGroup(group);
        }
        if (!each.get(i).isEmpty()) filters.add(parsed.get(i));
      }
    });
  }

  /** Null for a group that the manifest does not name. */
  public synchronized Set<String> get(String group) { return types.get(group); }

  public synchronized void set(String group, Set<String> to) {
    types.put(group, new LinkedHashSet<>(to));
    for (IntentFilter filter : filters) {
      if (!filter.hasMimeGroup(group)) continue;
      filter.clearDynamicDataTypes();
      for (int i = 0; i < filter.countMimeGroups(); i++) {
        for (String type : types.get(filter.getMimeGroup(i))) {
          try {
            filter.addDynamicDataType(type);
          } catch (IntentFilter.MalformedMimeTypeException e) {
            // The system leaves it out of the filter too.
          }
        }
      }
    }
  }

  /** The groups of each filter of each component that has one. */
  private static Map<ComponentName, List<Set<String>>> declared(Path apk, String pkg) {
    Map<ComponentName, List<Set<String>>> found = new LinkedHashMap<>();
    try (ZipFile zip = new ZipFile(apk.toFile()); InputStream in = zip.getInputStream(zip.getEntry("AndroidManifest.xml"))) {
      Axml.parse(in.readAllBytes(), Integer.MAX_VALUE, false, new Axml.Visitor() {
        private List<Set<String>> component = new ArrayList<>();
        private boolean action;

        @Override
        public void startTag(String tag, Map<String, String> attrs) {
          switch (tag) {
            case "activity", "activity-alias", "service", "receiver", "provider" -> {
              String name = attrs.get("android:name");
              component = new ArrayList<>();
              if (name == null) return; // a <provider> of <queries>
              if (name.startsWith(".")) name = pkg + name;
              else if (name.indexOf('.') < 0) name = pkg + "." + name;
              found.put(new ComponentName(pkg, name), component);
            }
            case "intent-filter" -> {
              component.add(new LinkedHashSet<>());
              action = false;
            }
            case "action" -> action = true;
            case "data" -> {
              String group = attrs.get("android:mimeGroup");
              if (group != null && !component.isEmpty()) component.getLast().add(group);
            }
            default -> { }
          }
        }

        @Override
        public void endTag(String tag) {
          if (tag.equals("intent-filter") && !action) component.removeLast(); // the parser drops it too
        }
      });
    } catch (IOException e) {
      System.err.println("[apksim] the manifest's MIME groups: " + e);
    }
    found.values().removeIf(filters -> filters.stream().allMatch(Set::isEmpty));
    return found;
  }
}
