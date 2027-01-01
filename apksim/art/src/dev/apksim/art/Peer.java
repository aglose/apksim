package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;

/**
 * An instance of a platform class. Types that compare by value (a Rect, a LocaleList) answer equals and hashCode
 * in their subject file, for guest code and for host collections that hold them. All others compare by identity.
 */
final class Peer extends Obj {
  private static final String EQUALS = "equals(Ljava/lang/Object;)Z", HASH = "hashCode()I";
  private static final Set<String> IDENTITY = ConcurrentHashMap.newKeySet();
  private static final Set<String> UNNAMED = ConcurrentHashMap.newKeySet();
  private final Vm vm;

  Peer(Vm vm, String type) {
    super(type);
    this.vm = vm;
  }

  static int same(Vm vm, Obj self, Object other) {
    if (self == other) return 1;
    if (self.data instanceof Vm.Data value) return other instanceof Obj o && o.type.equals(self.type) && value.equals(o.data) ? 1 : 0;
    return other instanceof Obj && value(vm, self, EQUALS, other) instanceof Integer same ? same : 0;
  }

  static int hash(Vm vm, Obj self) {
    if (self.data instanceof Vm.Data value) return value.hashCode();
    return value(vm, self, HASH) instanceof Integer hash ? hash : Header.hash(self);
  }

  private static Object value(Vm vm, Obj self, String method, Object... args) {
    if (IDENTITY.contains(self.type) || !Hierarchy.known(self.type)) return null;
    Object result;
    try { result = Platform.invoke(vm, self.type, method, self, args); }
    catch (UnsupportedOperationException e) {
      // A subject that names what it lacks: the type declares neither method, so Object's answer is right.
      if (!vm.bridge.engine(e) || e.getMessage() == null || !e.getMessage().endsWith("." + method)) throw e;
      result = Platform.MISSING;
    }
    if (result == Platform.MISSING) IDENTITY.add(self.type);
    return result;
  }

  /** The platform's text for an object, or MISSING, or UNMADE for one whose constructor never ran, as a mock's. */
  static Object text(Vm vm, String owner, Obj self) {
    try { return Platform.invoke(vm, owner, "toString()Ljava/lang/String;", self, new Object[0]); }
    catch (NullPointerException e) {
      if (self.data != null) throw e;
      return UNMADE;
    }
  }
  static final Object UNMADE = new Object();

  /** A host collection or string builder asks a mock too. NOT_MOCKED where the platform has to answer. */
  private Object mocked(MethodKey k, Object[] words) { return vm.mocks.ask(type, k, this, words); }
  private boolean asks(MethodKey k) { return vm.mocks.asks(k); }

  @Override public boolean equals(Object other) {
    return (asks(vm.equalsKey) && mocked(vm.equalsKey, new Object[]{this, other}) instanceof Integer same ? same : same(vm, this, other)) != 0;
  }
  @Override public int hashCode() { return asks(vm.hashKey) && mocked(vm.hashKey, new Object[]{this}) instanceof Integer hash ? hash : hash(vm, this); }
  @Override public String toString() {
    Object mock = asks(vm.toStringKey) ? mocked(vm.toStringKey, new Object[]{this}) : GuestMocks.NOT_MOCKED;
    if (mock != GuestMocks.NOT_MOCKED) return String.valueOf(Vm.ref(mock));
    if (data == null || !UNNAMED.contains(type)) {
      if (Hierarchy.known(type) && text(vm, type, this) instanceof String text) return text;
      if (data != null) UNNAMED.add(type);
    }
    return super.toString();
  }
}
