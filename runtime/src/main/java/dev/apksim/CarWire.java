package dev.apksim;

import android.content.res.ColorStateList;
import android.graphics.Bitmap;
import android.graphics.PorterDuff;
import android.graphics.drawable.Icon;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Parcel;
import android.os.Parcelable;
import android.os.RemoteException;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;

/**
 * What the Car App Library (androidx.car.app) and a car's host say to each other, read and written without the library:
 * its `Bundleable` is a Bundle of a class name and its fields, by name, and its AIDL interfaces are numbered. Both are
 * kept from one version of the library to the next, and by R8, since a real host is another app with a copy of its own.
 */
final class CarWire {
  private static final String CLASS_TYPE = "tag_class_type", CLASS_NAME = "tag_class_name", VALUE = "tag_value";
  private static final int PRIMITIVE = 0, INTERFACE = 1, MAP = 2, SET = 3, LIST = 4, OBJECT = 5, IMAGE = 6, ENUM = 7, CLASS = 8, BINDER = 9;
  private static final String LIBRARY = "androidx.car.app.";

  private CarWire() {}

  /** One of the library's objects, as it came: a template, a row, a text. */
  static final class Node {
    /** The class's name, without the library's package: "model.ListTemplate". */
    final String type;
    private final Map<String, Object> fields = new LinkedHashMap<>();

    private Node(String type) {
      this.type = type;
    }

    /** "ListTemplate". */
    String kind() {
      return type.substring(Math.max(type.lastIndexOf('.'), type.lastIndexOf('$')) + 1);
    }

    /** A field by its name in the library: another Node, a List, an Icon, an IBinder, a String or a boxed number; null when it is not there. */
    Object get(String field) {
      return fields.get(field);
    }

    Node node(String field) {
      return get(field) instanceof Node n ? n : null;
    }

    String string(String field) {
      return get(field) instanceof String s ? s : null;
    }

    boolean is(String field) {
      return Boolean.TRUE.equals(get(field));
    }

    int integer(String field, int otherwise) {
      return get(field) instanceof Integer i ? i : otherwise;
    }

    /** A list's Nodes. */
    List<Node> nodes(String field) {
      List<Node> out = new ArrayList<>();
      if (get(field) instanceof List<?> all) for (Object o : all) if (o instanceof Node n) out.add(n);
      return out;
    }

    /** The one binder a delegate holds (OnClickDelegateImpl.mListener, TabCallbackDelegateImpl.mStubCallback...). */
    IBinder binder() {
      for (Object o : fields.values()) if (o instanceof IBinder b) return b;
      return null;
    }

    @Override
    public String toString() {
      return kind() + fields;
    }
  }

  static Object read(Bundle b) {
    if (b == null) return null;
    b.setClassLoader(CarWire.class.getClassLoader());  // only the framework's parcelables are in one
    switch (b.getInt(CLASS_TYPE, -1)) {
      case PRIMITIVE, ENUM, CLASS -> {
        return b.get(VALUE);
      }
      case INTERFACE, BINDER -> {
        return b.getBinder(VALUE);
      }
      case SET, LIST -> {
        List<Object> out = new ArrayList<>();
        List<Bundle> all = b.getParcelableArrayList(VALUE);
        if (all != null) for (Bundle one : all) out.add(read(one));
        return out;
      }
      case MAP -> {
        Map<Object, Object> out = new LinkedHashMap<>();
        List<Bundle> all = b.getParcelableArrayList(VALUE);
        if (all != null) for (Bundle one : all) out.put(read(one.getBundle("tag_1")), read(one.getBundle("tag_2")));
        return out;
      }
      case IMAGE -> {
        return icon(b.getBundle(VALUE));
      }
      case OBJECT -> {
        String name = b.getString(CLASS_NAME, "");
        Node out = new Node(name.startsWith(LIBRARY) ? name.substring(LIBRARY.length()) : name);
        for (String key : b.keySet()) {
          // The class's name and the field's, with nothing between them: "androidx.car.app.model.RowmTitle".
          if (!(b.get(key) instanceof Bundle value)) continue;
          out.fields.putIfAbsent(fieldName(name, key), read(value));
        }
        return out;
      }
      default -> {
        return null;  // a Person, or something newer
      }
    }
  }

  /** The field's part of a key; the class is the object's own, or the one it extends (RowSection's title is Section's). */
  private static String fieldName(String type, String key) {
    if (key.startsWith(type)) return key.substring(type.length());
    String last = key.substring(Math.max(key.lastIndexOf('.'), key.lastIndexOf('$')) + 1);
    for (int i = 1; i + 1 < last.length(); i++) {
      if (last.charAt(i) == 'm' && Character.isLowerCase(last.charAt(i - 1)) && Character.isUpperCase(last.charAt(i + 1))) return last.substring(i);
    }
    return last;
  }

  /** IconCompat.toBundle: the framework's Icon for it, as IconCompat.toIcon makes one. */
  private static Icon icon(Bundle b) {
    if (b == null) return null;
    b.setClassLoader(CarWire.class.getClassLoader());
    Object of = b.get("obj");
    Icon icon = switch (b.getInt("type")) {
      case -1 /* TYPE_UNKNOWN: createFromIcon's, but for a resource or an address */ -> of instanceof Icon framework ? framework : null;
      case 1 /* TYPE_BITMAP */ -> of instanceof Bitmap bitmap ? Icon.createWithBitmap(bitmap) : null;
      case 5 /* TYPE_ADAPTIVE_BITMAP */ -> of instanceof Bitmap bitmap ? Icon.createWithAdaptiveBitmap(bitmap) : null;
      // The package: string1, or before androidx.core 1.5 (the car library's 1.0.0 has 1.3) in the resource's name, "a.b:drawable/c".
      case 2 /* TYPE_RESOURCE */ -> Icon.createWithResource(b.getString("string1") != null ? b.getString("string1") : String.valueOf(of).split(":", 2)[0], b.getInt("int1"));
      case 3 /* TYPE_DATA */ -> of instanceof byte[] data ? Icon.createWithData(data, b.getInt("int1"), b.getInt("int2")) : null;
      case 4 /* TYPE_URI */ -> of instanceof String uri ? Icon.createWithContentUri(Uri.parse(uri)) : null;
      case 6 /* TYPE_URI_ADAPTIVE_BITMAP */ -> of instanceof String uri ? Icon.createWithAdaptiveBitmapContentUri(Uri.parse(uri)) : null;
      default -> null;
    };
    if (icon == null) return null;
    if (b.get("tint_list") instanceof ColorStateList tint) icon.setTintList(tint);
    if (b.getString("tint_mode") != null) icon.setTintMode(PorterDuff.Mode.valueOf(b.getString("tint_mode")));
    return icon;
  }

  /** An object of the library's: its class and its fields, `"HandshakeInfo", "mHostPackageName", "a.b", ...`. */
  static Bundle object(String type, Object... fields) {
    Bundle b = new Bundle();
    b.putInt(CLASS_TYPE, OBJECT);
    b.putString(CLASS_NAME, LIBRARY + type);
    for (int i = 0; i < fields.length; i += 2) {
      Bundle value = new Bundle();
      value.putInt(CLASS_TYPE, PRIMITIVE);
      switch (fields[i + 1]) {
        case String s -> value.putString(VALUE, s);
        case Integer n -> value.putInt(VALUE, n);
        case Boolean n -> value.putBoolean(VALUE, n);
        case Parcelable p -> value.putParcelable(VALUE, p);
        default -> throw new IllegalArgumentException(String.valueOf(fields[i + 1]));
      }
      b.putBundle(LIBRARY + type + fields[i], value);
    }
    return b;
  }

  // Calls. Each interface's binder says its own name, and its methods are numbered in the order they were added.

  /** Calls a method: the arguments as AIDL writes them. A Bundle is one of {@link #object}'s. */
  static void call(IBinder to, int method, Object... args) throws RemoteException {
    Parcel data = Parcel.obtain(), reply = Parcel.obtain();
    try {
      data.writeInterfaceToken(to.getInterfaceDescriptor());
      for (Object arg : args) {
        switch (arg) {
          case IBinder b -> data.writeStrongBinder(b);
          case Bundle b -> {  // a Bundleable
            data.writeInt(1);
            data.writeBundle(b);
          }
          case Parcelable p -> data.writeTypedObject(p, 0);
          case String s -> data.writeString(s);
          case Integer n -> data.writeInt(n);
          case Boolean n -> data.writeInt(n ? 1 : 0);
          case Float n -> data.writeFloat(n);
          default -> throw new IllegalArgumentException(String.valueOf(arg));
        }
      }
      to.transact(method, data, reply, 0);
    } finally {
      data.recycle();
      reply.recycle();
    }
  }

  /** Reads an argument written as a Bundleable. */
  static Object readBundleable(Parcel data) {
    return data.readInt() == 0 ? null : read(data.readBundle(CarWire.class.getClassLoader()));
  }

  /** IOnDoneCallback: how each call to the app ends, on whichever thread the app ends it. */
  static final class Done extends Binder {
    private final Consumer<Object> success;
    private final Consumer<String> failure;

    Done(Consumer<Object> success, Consumer<String> failure) {
      this.success = success;
      this.failure = failure;
      attachInterface(null, LIBRARY + "IOnDoneCallback");
    }

    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (code != 2 && code != 3) return super.onTransact(code, data, reply, flags);
      data.enforceInterface(LIBRARY + "IOnDoneCallback");
      Object value = readBundleable(data);
      if (reply != null) reply.writeNoException();
      if (code == 2) success.accept(value);
      else failure.accept(value instanceof Node n && n.string("mStackTrace") != null ? n.string("mStackTrace").strip() : "no reason given");
      return true;
    }
  }
}
