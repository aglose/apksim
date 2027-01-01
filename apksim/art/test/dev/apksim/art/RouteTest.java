package dev.apksim.art;

import java.util.ArrayList;
import java.util.List;

/** Where a platform call is looked for: the type, its interfaces, then its parents, and what each one's subjects are. */
public final class RouteTest {
  private static void check(boolean ok, String what) { if (!ok) throw new AssertionError(what); }

  private static int at(Route route, String type) {
    int found = -1;
    for (int i = 0; i < route.stops.length; i++) if (route.stops[i].type.equals(type)) {
      check(found < 0, type + " is asked twice");
      found = i;
    }
    return found;
  }

  public static void main(String[] args) {
    Vm vm = new Vm(List.of(), "fixture");
    check(Route.of(vm, "Lapp/Thing;") == null, "an app's class has no route");
    String activity = "Landroid/app/Activity;", context = "Landroid/content/Context;";
    Route route = Route.of(vm, activity);
    check(route == Route.of(vm, activity) && route.stops[0].type.equals(activity), "the type itself comes first");
    check(at(route, "Landroid/content/ComponentCallbacks;") > 0 && at(route, "Landroid/content/ComponentCallbacks;") < at(route, context),
        "an interface comes before the superclass");
    check(route.stops[0].has(Route.FACTS) && !route.stops[0].has(Route.ERRORS), "subjects of Activity");
    check(!route.parcelable && Route.of(vm, "Landroid/graphics/Rect;").parcelable, "what can be written to a parcel");
    // Every type goes the way that asking its interfaces and then its parent went.
    for (String type : List.of(activity, "Landroid/widget/Button;", "Landroid/graphics/Rect;", "Landroid/os/Bundle;", "Landroid/database/sqlite/SQLiteException;")) {
      List<String> want = new ArrayList<>(), got = new ArrayList<>();
      order(type, want);
      for (Route.Stop stop : Route.of(vm, type).stops) got.add(stop.type);
      check(want.equals(got), type + ": " + got + " instead of " + want);
    }
    // A type that no subject file lists is found out at the first call, and answers alike afterwards.
    String plain = "Landroid/content/ComponentCallbacks;";
    for (int i = 0; i < 3; i++) check(Platform.invoke(vm, plain, "onLowMemory()V", null, new Object[0]) == Platform.MISSING, "nothing answers for " + plain);
    // The same type goes on asking a subject that had no answer to one method.
    Vm.Obj uri = (Vm.Obj) Platform.invoke(vm, GuestUri.TYPE, "parse(Ljava/lang/String;)Landroid/net/Uri;", null, new Object[]{"a://b/c"});
    check(Platform.invoke(vm, GuestUri.TYPE, "nothing()V", uri, new Object[0]) == Platform.MISSING, "an unknown method of Uri");
    check("b".equals(Platform.invoke(vm, GuestUri.TYPE, "getHost()Ljava/lang/String;", uri, new Object[0])), "a known one after it");
    System.out.println("route checks passed");
  }

  private static void order(String type, List<String> out) {
    Hierarchy.Type known = Hierarchy.type(type);
    if (known == null || out.contains(type)) return;
    out.add(type);
    for (String face : known.interfaces()) order(face, out);
    if (known.parent() != null) order(known.parent(), out);
  }
}
