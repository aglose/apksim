package dev.apksim.art;

import java.util.ArrayList;
import java.util.ConcurrentModificationException;
import java.util.Iterator;
import java.util.List;
import java.util.ListIterator;
import java.util.Objects;
import java.util.Stack;
import java.util.Vector;
import java.util.function.Consumer;

/** Android's ArrayList and Vector iterators test the original limit in hasNext, even after an external edit.
 * Keep the JDK iterator for the cursor, its own edits and fail-fast checks, without opening java.util. */
final class GuestListIterators {
  private GuestListIterators() {}

  static Core.Op op(String owner, String name, String desc) {
    Class<?> type = HostApi.type(owner);
    if (type == null || !(type.isAssignableFrom(ArrayList.class) || type.isAssignableFrom(Stack.class))) return null;
    boolean forward = name.equals("iterator");
    if (forward ? !Iterable.class.isAssignableFrom(type) || !desc.equals("()Ljava/util/Iterator;")
        : !List.class.isAssignableFrom(type) || !(desc.equals("()Ljava/util/ListIterator;") || desc.equals("(I)Ljava/util/ListIterator;"))) return null;
    Core.Op ordinary = Core.library(type, owner, name, desc);
    return (vm, self, args) -> {
      Object value = self instanceof Vm.Obj o ? Bridge.data(o) : self;
      if (value instanceof ArrayList<?> list && (list.getClass() == ArrayList.class || list instanceof HostPeer))
        return make(vm, self, args, list, forward, false);
      if (value instanceof Vector<?> list && (list.getClass() == Vector.class || list.getClass() == Stack.class || list instanceof HostPeer)) {
        synchronized (list) { return make(vm, self, args, list, forward, true); }
      }
      return ordinary.call(vm, self, args);
    };
  }

  private static Object make(Vm vm, Object self, Object[] args, List<?> list, boolean forward, boolean vector) throws Throwable {
    int limit;
    ListIterator<?> it;
    if (list instanceof HostPeer) {
      // A guest override already ran or called super. Take the library's actual size and cursor, even when
      // the guest also overrides size() or listIterator(int).
      limit = (int) Parent.SIZE.call(vm, self, Parent.NONE);
      it = (ListIterator<?>) (args.length == 0 ? Parent.START : Parent.AT).call(vm, self, args);
    } else {
      limit = list.size();
      it = args.length == 0 ? list.listIterator() : list.listIterator((int) args[0]);
    }
    return forward ? new Forward<>(it, limit, vector) : new Both<>(it, limit, vector);
  }

  private static final class Parent {
    static final Object[] NONE = {};
    static final Core.Op SIZE = Core.library(List.class, "Ljava/util/List;", "size", "()I");
    static final Core.Op START = Core.library(List.class, "Ljava/util/List;", "listIterator", "()Ljava/util/ListIterator;");
    static final Core.Op AT = Core.library(List.class, "Ljava/util/List;", "listIterator", "(I)Ljava/util/ListIterator;");
  }

  private static class Forward<E> implements Iterator<E> {
    final ListIterator<E> it;
    int limit;
    final boolean vector;
    Forward(ListIterator<E> it, int limit, boolean vector) {
      this.it = it;
      this.limit = limit;
      this.vector = vector;
    }

    @Override public boolean hasNext() { return it.nextIndex() < limit; }
    @Override public E next() { return it.next(); }
    @Override public void remove() { it.remove(); limit--; }

    @Override public void forEachRemaining(Consumer<? super E> action) {
      Objects.requireNonNull(action);
      // Android's ArrayList uses the current size here like the JDK. Vector uses the captured limit, so an
      // externally shortened vector whose cursor is now at or past its end must still fail fast.
      if (vector && !hasNext()) return;
      it.forEachRemaining(action);
      if (vector && hasNext()) throw new ConcurrentModificationException();
    }
  }

  private static final class Both<E> extends Forward<E> implements ListIterator<E> {
    Both(ListIterator<E> it, int limit, boolean vector) { super(it, limit, vector); }
    @Override public boolean hasPrevious() { return it.hasPrevious(); }
    @Override public E previous() { return it.previous(); }
    @Override public int nextIndex() { return it.nextIndex(); }
    @Override public int previousIndex() { return it.previousIndex(); }
    @Override public void set(E element) { it.set(element); }
    @Override public void add(E element) { it.add(element); limit++; }
  }
}
