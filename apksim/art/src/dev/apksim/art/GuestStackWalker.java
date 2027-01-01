package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.*;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.stream.Stream;

/** java.lang.StackWalker (API 34) over the app's frames. The host's own would show the engine's. */
final class GuestStackWalker {
  private static final String WALKER = "Ljava/lang/StackWalker;", FRAME = "Ljava/lang/StackWalker$StackFrame;",
      OPTION = "Ljava/lang/StackWalker$Option;", CLASS = "Ljava/lang/Class;";

  private GuestStackWalker() {}

  /** Without RETAIN_CLASS_REFERENCE no frame tells its class. */
  private record Options(boolean classes, boolean reflection) {}

  private static final class Shown implements StackWalker.StackFrame {
    private final GuestStack.Frame frame;
    private final boolean classes;
    Shown(GuestStack.Frame frame, boolean classes) { this.frame = frame; this.classes = classes; }
    @Override public String getClassName() { return frame.element().getClassName(); }
    @Override public String getMethodName() { return frame.element().getMethodName(); }
    @Override public Class<?> getDeclaringClass() { throw new UnsupportedOperationException(); } // hooked below
    @Override public int getByteCodeIndex() { return -1; }
    @Override public String getFileName() { return frame.element().getFileName(); }
    @Override public int getLineNumber() { return frame.element().getLineNumber(); }
    @Override public boolean isNativeMethod() { return frame.element().isNativeMethod(); }
    @Override public StackTraceElement toStackTraceElement() { return frame.element(); }
    @Override public String toString() { return frame.element().toString(); }

    Object type(Vm vm) {
      if (!classes) throw new Vm.Thrown(new UnsupportedOperationException("No access to RETAIN_CLASS_REFERENCE"));
      return frame.method() != null ? vm.classObject(frame.method().owner.type) : vm.findClass(getClassName(), false);
    }
  }

  private static Obj make(Vm vm, Collection<?> options) {
    boolean classes = false, reflection = false;
    for (Object option : options) {
      String name = String.valueOf(Objects.requireNonNull(option));
      classes |= name.equals("RETAIN_CLASS_REFERENCE");
      reflection |= name.equals("SHOW_REFLECT_FRAMES") || name.equals("SHOW_HIDDEN_FRAMES");
    }
    Obj walker = new Obj(WALKER);
    walker.data = new Options(classes, reflection);
    return walker;
  }

  private static List<StackWalker.StackFrame> frames(Vm vm, Object self) {
    Options options = (Options) ((Obj) self).data;
    List<StackWalker.StackFrame> out = new ArrayList<>();
    for (GuestStack.Frame f : vm.stack.walk()) {
      String owner = f.element().getClassName();
      if (options.reflection || !owner.equals("java.lang.reflect.Method") && !owner.equals("java.lang.reflect.Constructor"))
        out.add(new Shown(f, options.classes));
    }
    return out;
  }

  static void install(HostHooks.Table t) {
    t.on(WALKER, "getInstance()" + WALKER, (vm, self, a) -> make(vm, List.of()));
    t.on(WALKER, "getInstance(" + OPTION + ")" + WALKER, (vm, self, a) -> make(vm, Collections.singleton(a[0])));
    t.on(WALKER, "getInstance(Ljava/util/Set;)" + WALKER, (vm, self, a) -> make(vm, (Collection<?>) vm.bridge.toHost(a[0], Set.class)));
    t.on(WALKER, "getInstance(Ljava/util/Set;I)" + WALKER, (vm, self, a) -> {
      if ((int) a[1] <= 0) throw new Vm.Thrown(new IllegalArgumentException("estimateDepth must be > 0"));
      return make(vm, (Collection<?>) vm.bridge.toHost(a[0], Set.class));
    });
    t.on(WALKER, "walk(Ljava/util/function/Function;)Ljava/lang/Object;", (vm, self, a) -> {
      @SuppressWarnings("unchecked") var function = (Function<Stream<StackWalker.StackFrame>, Object>) vm.bridge.toHost(Objects.requireNonNull(a[0]), Function.class);
      try (Stream<StackWalker.StackFrame> stream = frames(vm, self).stream()) { return vm.bridge.toGuest(function.apply(stream)); }
    });
    t.on(WALKER, "forEach(Ljava/util/function/Consumer;)V", (vm, self, a) -> {
      @SuppressWarnings("unchecked") var action = (Consumer<StackWalker.StackFrame>) vm.bridge.toHost(Objects.requireNonNull(a[0]), Consumer.class);
      frames(vm, self).forEach(action);
      return null;
    });
    t.on(WALKER, "getCallerClass()" + CLASS, (vm, self, a) -> {
      if (!((Options) ((Obj) self).data).classes)
        throw new Vm.Thrown(new UnsupportedOperationException("This stack walker does not have RETAIN_CLASS_REFERENCE access"));
      List<StackWalker.StackFrame> frames = frames(vm, self);
      if (frames.size() < 2) throw new Vm.Thrown(new IllegalCallerException("no caller frame"));
      return ((Shown) frames.get(1)).type(vm);
    });
    t.on(FRAME, "getDeclaringClass()" + CLASS, (vm, self, a) -> ((Shown) self).type(vm));
  }
}
