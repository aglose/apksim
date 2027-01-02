package dev.apksim;

import java.lang.invoke.MethodHandles;
import java.lang.invoke.VarHandle;
import java.lang.reflect.Method;
import java.util.AbstractList;
import java.util.ArrayList;
import java.util.ConcurrentModificationException;
import java.util.Iterator;
import java.util.List;
import java.util.ListIterator;
import java.util.NoSuchElementException;
import java.util.Objects;
import java.util.Stack;
import java.util.Vector;
import java.util.function.Consumer;

/**
 * {@link ArrayList} and {@link Vector} iterators from app code ({@code MethodTranslator}). Android's {@code ojluni}
 * {@code ArrayList.Itr} and {@code Vector.Itr} capture {@code int limit = size} at iterator creation and test
 * {@code cursor < limit} in {@code hasNext()} ("Android-changed" in libcore, kept for app compatibility), whereas
 * OpenJDK tests {@code cursor != size}. When an app clears or shrinks a list during the last element's loop body,
 * Android exits the loop cleanly while OpenJDK enters another {@code next()} and throws
 * {@link ConcurrentModificationException}.
 */
public final class ArtListIterators {
  private ArtListIterators() {}

  private static final int DECL_ITR = 1;
  private static final int DECL_LIST_ITR0 = 2;
  private static final int DECL_LIST_ITR1 = 4;

  /** Caches which iterator methods a subclass of ArrayList or Vector inherits without overriding. */
  private static final ClassValue<Integer> SUBCLASS_MASK = new ClassValue<>() {
    @Override
    protected Integer computeValue(Class<?> type) {
      Class<?> base = ArrayList.class.isAssignableFrom(type) ? ArrayList.class : Vector.class;
      int mask = 0;
      if (declaringClass(type, "iterator") == base) mask |= DECL_ITR;
      if (declaringClass(type, "listIterator") == base) mask |= DECL_LIST_ITR0;
      if (declaringClass(type, "listIterator", int.class) == base) mask |= DECL_LIST_ITR1;
      return mask;
    }
  };

  private static Class<?> declaringClass(Class<?> type, String name, Class<?>... params) {
    try {
      return type.getMethod(name, params).getDeclaringClass();
    } catch (NoSuchMethodException | LinkageError e) {
      return null;
    }
  }

  private static boolean inherits(Class<?> type, int flag) {
    return (SUBCLASS_MASK.get(type) & flag) != 0;
  }

  public static Iterator<?> iterator(Iterable<?> obj) {
    Class<?> c = obj.getClass();
    if (c == ArrayList.class) return new ArtArrayListItr<>((ArrayList<?>) obj);
    if (c == Vector.class || c == Stack.class) return newVectorItr((Vector<?>) obj);
    if (obj instanceof ArrayList<?> al && inherits(c, DECL_ITR)) return new ArtArrayListItr<>(al);
    if (obj instanceof Vector<?> vec && inherits(c, DECL_ITR)) return newVectorItr(vec);
    return obj.iterator();
  }

  public static ListIterator<?> listIterator(List<?> obj) {
    Class<?> c = obj.getClass();
    if (c == ArrayList.class) return new ArtArrayListListItr<>((ArrayList<?>) obj, 0);
    if (c == Vector.class || c == Stack.class) return newVectorListItr((Vector<?>) obj, 0);
    if (obj instanceof ArrayList<?> al && inherits(c, DECL_LIST_ITR0)) return new ArtArrayListListItr<>(al, 0);
    if (obj instanceof Vector<?> vec && inherits(c, DECL_LIST_ITR0)) return newVectorListItr(vec, 0);
    return obj.listIterator();
  }

  public static ListIterator<?> listIterator(List<?> obj, int index) {
    Class<?> c = obj.getClass();
    if (c == ArrayList.class) return newArrayListListItr((ArrayList<?>) obj, index);
    if (c == Vector.class || c == Stack.class) return newVectorListItr((Vector<?>) obj, index);
    if (obj instanceof ArrayList<?> al && inherits(c, DECL_LIST_ITR1)) return newArrayListListItr(al, index);
    if (obj instanceof Vector<?> vec && inherits(c, DECL_LIST_ITR1)) return newVectorListItr(vec, index);
    return obj.listIterator(index);
  }

  /** For an app-defined interface call: returns an ART iterator when applicable, else null to run the app's call. */
  public static Iterator<?> tryIterator(Object obj) {
    if (obj == null) return null;
    Class<?> c = obj.getClass();
    if (c == ArrayList.class) return new ArtArrayListItr<>((ArrayList<?>) obj);
    if (c == Vector.class || c == Stack.class) return newVectorItr((Vector<?>) obj);
    if (obj instanceof ArrayList<?> al && inherits(c, DECL_ITR)) return new ArtArrayListItr<>(al);
    if (obj instanceof Vector<?> vec && inherits(c, DECL_ITR)) return newVectorItr(vec);
    return null;
  }

  public static ListIterator<?> tryListIterator(Object obj) {
    if (obj == null) return null;
    Class<?> c = obj.getClass();
    if (c == ArrayList.class) return new ArtArrayListListItr<>((ArrayList<?>) obj, 0);
    if (c == Vector.class || c == Stack.class) return newVectorListItr((Vector<?>) obj, 0);
    if (obj instanceof ArrayList<?> al && inherits(c, DECL_LIST_ITR0)) return new ArtArrayListListItr<>(al, 0);
    if (obj instanceof Vector<?> vec && inherits(c, DECL_LIST_ITR0)) return newVectorListItr(vec, 0);
    return null;
  }

  public static ListIterator<?> tryListIterator(Object obj, int index) {
    if (obj == null) return null;
    Class<?> c = obj.getClass();
    if (c == ArrayList.class) return newArrayListListItr((ArrayList<?>) obj, index);
    if (c == Vector.class || c == Stack.class) return newVectorListItr((Vector<?>) obj, index);
    if (obj instanceof ArrayList<?> al && inherits(c, DECL_LIST_ITR1)) return newArrayListListItr(al, index);
    if (obj instanceof Vector<?> vec && inherits(c, DECL_LIST_ITR1)) return newVectorListItr(vec, index);
    return null;
  }

  /** For {@code super.iterator()} targeting {@link ArrayList}, {@link Vector}, or {@link Stack}. */
  public static Iterator<?> superIterator(AbstractList<?> list) {
    if (list instanceof ArrayList<?> al) return new ArtArrayListItr<>(al);
    if (list instanceof Vector<?> vec) return newVectorItr(vec);
    throw new IllegalStateException("unexpected superIterator receiver: " + list.getClass().getName());
  }

  public static ListIterator<?> superListIterator(AbstractList<?> list) {
    if (list instanceof ArrayList<?> al) return new ArtArrayListListItr<>(al, 0);
    if (list instanceof Vector<?> vec) return newVectorListItr(vec, 0);
    throw new IllegalStateException("unexpected superListIterator receiver: " + list.getClass().getName());
  }

  public static ListIterator<?> superListIterator(AbstractList<?> list, int index) {
    if (list instanceof ArrayList<?> al) return newArrayListListItr(al, index);
    if (list instanceof Vector<?> vec) return newVectorListItr(vec, index);
    throw new IllegalStateException("unexpected superListIterator receiver: " + list.getClass().getName());
  }

  private static <E> ListIterator<E> newArrayListListItr(ArrayList<E> al, int index) {
    int size = (int) Jdk.ARRAY_LIST_SIZE.get(al);
    if (index < 0 || index > size) throw new IndexOutOfBoundsException("Index: " + index);
    return new ArtArrayListListItr<>(al, index, size);
  }

  private static <E> Iterator<E> newVectorItr(Vector<E> vec) {
    synchronized (vec) {
      return new ArtVectorItr<>(vec);
    }
  }

  private static <E> ListIterator<E> newVectorListItr(Vector<E> vec, int index) {
    synchronized (vec) {
      int count = (int) Jdk.VECTOR_COUNT.get(vec);
      if (index < 0 || index > count) throw new IndexOutOfBoundsException("Index: " + index);
      return new ArtVectorListItr<>(vec, index, count);
    }
  }

  private static class ArtArrayListItr<E> implements Iterator<E> {
    final ArrayList<E> list;
    int limit;
    int cursor;
    int lastRet = -1;
    int expectedModCount;

    ArtArrayListItr(ArrayList<E> list) {
      this(list, (int) Jdk.ARRAY_LIST_SIZE.get(list));
    }

    ArtArrayListItr(ArrayList<E> list, int size) {
      this.list = list;
      this.limit = size;
      this.expectedModCount = (int) Jdk.MOD_COUNT.get(list);
    }

    @Override
    public boolean hasNext() {
      return cursor < limit;
    }

    @Override
    @SuppressWarnings("unchecked")
    public E next() {
      checkForComodification();
      int i = cursor;
      if (i >= limit) throw new NoSuchElementException();
      Object[] elementData = (Object[]) Jdk.ARRAY_LIST_DATA.get(list);
      if (i >= elementData.length) throw new ConcurrentModificationException();
      cursor = i + 1;
      return (E) elementData[lastRet = i];
    }

    @Override
    public void remove() {
      if (lastRet < 0) throw new IllegalStateException();
      checkForComodification();
      try {
        list.remove(lastRet);
        cursor = lastRet;
        lastRet = -1;
        expectedModCount = (int) Jdk.MOD_COUNT.get(list);
        limit--;
      } catch (IndexOutOfBoundsException ex) {
        throw new ConcurrentModificationException();
      }
    }

    @Override
    @SuppressWarnings("unchecked")
    public void forEachRemaining(Consumer<? super E> consumer) {
      Objects.requireNonNull(consumer);
      final int size = (int) Jdk.ARRAY_LIST_SIZE.get(list);
      int i = cursor;
      if (i >= size) return;
      final Object[] elementData = (Object[]) Jdk.ARRAY_LIST_DATA.get(list);
      if (i >= elementData.length) throw new ConcurrentModificationException();
      while (i != size && (int) Jdk.MOD_COUNT.get(list) == expectedModCount) {
        consumer.accept((E) elementData[i++]);
      }
      cursor = i;
      lastRet = i - 1;
      checkForComodification();
    }

    final void checkForComodification() {
      if ((int) Jdk.MOD_COUNT.get(list) != expectedModCount) {
        throw new ConcurrentModificationException();
      }
    }
  }

  private static final class ArtArrayListListItr<E> extends ArtArrayListItr<E> implements ListIterator<E> {
    ArtArrayListListItr(ArrayList<E> list, int index) {
      super(list);
      this.cursor = index;
    }

    ArtArrayListListItr(ArrayList<E> list, int index, int size) {
      super(list, size);
      this.cursor = index;
    }

    @Override
    public boolean hasPrevious() {
      return cursor != 0;
    }

    @Override
    public int nextIndex() {
      return cursor;
    }

    @Override
    public int previousIndex() {
      return cursor - 1;
    }

    @Override
    @SuppressWarnings("unchecked")
    public E previous() {
      checkForComodification();
      int i = cursor - 1;
      if (i < 0) throw new NoSuchElementException();
      Object[] elementData = (Object[]) Jdk.ARRAY_LIST_DATA.get(list);
      if (i >= elementData.length) throw new ConcurrentModificationException();
      cursor = i;
      return (E) elementData[lastRet = i];
    }

    @Override
    public void set(E e) {
      if (lastRet < 0) throw new IllegalStateException();
      checkForComodification();
      try {
        list.set(lastRet, e);
      } catch (IndexOutOfBoundsException ex) {
        throw new ConcurrentModificationException();
      }
    }

    @Override
    public void add(E e) {
      checkForComodification();
      try {
        int i = cursor;
        list.add(i, e);
        cursor = i + 1;
        lastRet = -1;
        expectedModCount = (int) Jdk.MOD_COUNT.get(list);
        limit++;
      } catch (IndexOutOfBoundsException ex) {
        throw new ConcurrentModificationException();
      }
    }
  }

  private static class ArtVectorItr<E> implements Iterator<E> {
    final Vector<E> vec;
    int limit;
    int cursor;
    int lastRet = -1;
    int expectedModCount;

    ArtVectorItr(Vector<E> vec) {
      this(vec, (int) Jdk.VECTOR_COUNT.get(vec));
    }

    ArtVectorItr(Vector<E> vec, int count) {
      this.vec = vec;
      this.limit = count;
      this.expectedModCount = (int) Jdk.MOD_COUNT.get(vec);
    }

    @Override
    public boolean hasNext() {
      return cursor < limit;
    }

    @Override
    @SuppressWarnings("unchecked")
    public E next() {
      synchronized (vec) {
        checkForComodification();
        int i = cursor;
        if (i >= limit) throw new NoSuchElementException();
        cursor = i + 1;
        Object[] elementData = (Object[]) Jdk.VECTOR_DATA.get(vec);
        if (i >= elementData.length) throw new ConcurrentModificationException();
        return (E) elementData[lastRet = i];
      }
    }

    @Override
    public void remove() {
      if (lastRet == -1) throw new IllegalStateException();
      synchronized (vec) {
        checkForComodification();
        try {
          vec.remove(lastRet);
        } catch (ArrayIndexOutOfBoundsException ex) {
          throw new ConcurrentModificationException();
        }
        expectedModCount = (int) Jdk.MOD_COUNT.get(vec);
        limit--;
      }
      cursor = lastRet;
      lastRet = -1;
    }

    @Override
    @SuppressWarnings("unchecked")
    public void forEachRemaining(Consumer<? super E> action) {
      Objects.requireNonNull(action);
      synchronized (vec) {
        final int size = this.limit;
        int i = cursor;
        if (i >= size) return;
        final Object[] elementData = (Object[]) Jdk.VECTOR_DATA.get(vec);
        if (i >= elementData.length) throw new ConcurrentModificationException();
        while (i != size && (int) Jdk.MOD_COUNT.get(vec) == expectedModCount) {
          action.accept((E) elementData[i++]);
        }
        cursor = i;
        lastRet = i - 1;
        checkForComodification();
      }
    }

    final void checkForComodification() {
      if ((int) Jdk.MOD_COUNT.get(vec) != expectedModCount) {
        throw new ConcurrentModificationException();
      }
    }
  }

  private static final class ArtVectorListItr<E> extends ArtVectorItr<E> implements ListIterator<E> {
    ArtVectorListItr(Vector<E> vec, int index, int count) {
      super(vec, count);
      this.cursor = index;
    }

    @Override
    public boolean hasPrevious() {
      return cursor != 0;
    }

    @Override
    public int nextIndex() {
      return cursor;
    }

    @Override
    public int previousIndex() {
      return cursor - 1;
    }

    @Override
    @SuppressWarnings("unchecked")
    public E previous() {
      synchronized (vec) {
        checkForComodification();
        int i = cursor - 1;
        if (i < 0) throw new NoSuchElementException();
        cursor = i;
        Object[] elementData = (Object[]) Jdk.VECTOR_DATA.get(vec);
        if (i >= elementData.length) throw new ConcurrentModificationException();
        return (E) elementData[lastRet = i];
      }
    }

    @Override
    public void set(E e) {
      if (lastRet == -1) throw new IllegalStateException();
      synchronized (vec) {
        checkForComodification();
        vec.set(lastRet, e);
      }
    }

    @Override
    public void add(E e) {
      int i = cursor;
      synchronized (vec) {
        checkForComodification();
        vec.add(i, e);
        expectedModCount = (int) Jdk.MOD_COUNT.get(vec);
        limit++;
      }
      cursor = i + 1;
      lastRet = -1;
    }
  }

  /** Private fields of AbstractList, ArrayList, and Vector, opened lazily on first iterator creation. */
  private static final class Jdk {
    static final VarHandle MOD_COUNT;
    static final VarHandle ARRAY_LIST_DATA;
    static final VarHandle ARRAY_LIST_SIZE;
    static final VarHandle VECTOR_DATA;
    static final VarHandle VECTOR_COUNT;

    static {
      try {
        Method opens = Module.class.getDeclaredMethod("implAddOpensToAllUnnamed", String.class);
        opens.setAccessible(true);
        opens.invoke(Object.class.getModule(), "java.util");
        MethodHandles.Lookup lookup = MethodHandles.lookup();
        MOD_COUNT = MethodHandles.privateLookupIn(AbstractList.class, lookup)
            .findVarHandle(AbstractList.class, "modCount", int.class);
        MethodHandles.Lookup al = MethodHandles.privateLookupIn(ArrayList.class, lookup);
        ARRAY_LIST_DATA = al.findVarHandle(ArrayList.class, "elementData", Object[].class);
        ARRAY_LIST_SIZE = al.findVarHandle(ArrayList.class, "size", int.class);
        MethodHandles.Lookup vec = MethodHandles.privateLookupIn(Vector.class, lookup);
        VECTOR_DATA = vec.findVarHandle(Vector.class, "elementData", Object[].class);
        VECTOR_COUNT = vec.findVarHandle(Vector.class, "elementCount", int.class);
      } catch (ReflectiveOperationException e) {
        throw new ExceptionInInitializerError(e);
      }
    }
  }
}
