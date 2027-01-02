package dev.apksim.art;

import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Where {@link Platform} looks for a method called on one platform type: the type, then what its interfaces and its
 * superclass declare, each with the subjects that answer for that type at all. Only the type decides both, so they are
 * worked out once. A call passes ten types with fifteen subjects each otherwise, most of them in code that the JVM has not
 * compiled when a screen first opens. A subject may still answer MISSING for a method or an object.
 */
final class Route {
  static final int TELEPHONY = 1, FACTS = 2, FIXED = 4, CONSTANTS = 8, ERRORS = 16, DELEGATE = 32, IME = 64, INPUT = 128, AUTOFILL = 256,
      BLUETOOTH = 512, LOCALES = 1024, NODES = 2048, GRAPHICS = 4096, COORDS = 8192, BEANS = 16384;
  private static final Map<String, Route> ALL = new ConcurrentHashMap<>();

  /** One type on the way. */
  static final class Stop {
    final String type;
    final Hierarchy.Type known;
    final int subjects;
    /** Cleared when Platform's switch over subject files, or NetPlatform's own, turned out to have no case for this type. */
    boolean listed = true, net = true;

    Stop(Vm vm, String type) {
      this.type = type;
      known = Hierarchy.type(type);
      subjects = (type.equals(Telephony.PHONE) || type.equals(Telephony.TELECOM) ? TELEPHONY : 0) | (Answers.handles(type) ? FIXED : 0)
          | (DeviceFacts.handles(type) ? FACTS : 0) | (known.constants().length != 0 ? CONSTANTS : 0) | (Errors.handles(vm, type) ? ERRORS : 0)
          | (type.equals(AccessViews.DELEGATE) ? DELEGATE : 0) | (type.equals(Ime.MANAGER) ? IME : 0) | (InputConnections.handles(type) ? INPUT : 0)
          | (type.equals(Autofills.VALUE) ? AUTOFILL : 0) | (type.startsWith("Landroid/bluetooth/") ? BLUETOOTH : 0) | (type.equals(Locales.TYPE) ? LOCALES : 0)
          | (AccessNodes.handles(type) ? NODES : 0) | (Gfx.handles(type) ? GRAPHICS : 0) | (type.equals(Motion.COORDS) ? COORDS : 0)
          | (Beans.handles(type) ? BEANS : 0);
    }
    boolean has(int subject) { return (subjects & subject) != 0; }
  }

  /** In the order they are asked. The first is the type itself. */
  final Stop[] stops;
  final boolean parcelable;

  private Route(Vm vm, String type) {
    Set<String> order = new LinkedHashSet<>();
    walk(type, order);
    List<Stop> all = new ArrayList<>();
    for (String t : order) all.add(new Stop(vm, t));
    stops = all.toArray(Stop[]::new);
    parcelable = vm.assignable(type, Parcels.PARCELABLE);
  }

  // A type met again would only be asked the same again.
  private static void walk(String type, Set<String> order) {
    Hierarchy.Type known = Hierarchy.type(type);
    if (known == null || !order.add(type)) return;
    for (String face : known.interfaces()) walk(face, order);
    if (known.parent() != null) walk(known.parent(), order);
  }

  /** Null for a type the platform does not have. */
  static Route of(Vm vm, String type) {
    Route route = ALL.get(type);
    if (route == null && Hierarchy.known(type)) ALL.put(type, route = new Route(vm, type)); // racing threads make equal ones
    return route;
  }
}
