package android.graphics.drawable;

import android.content.ContentResolver;
import android.content.Context;
import android.content.pm.PackageManager;
import android.content.res.ColorStateList;
import android.content.res.Resources;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.BlendMode;
import android.graphics.PorterDuff;
import android.net.Uri;
import android.os.Handler;
import android.os.Message;
import android.os.Parcel;
import android.os.Parcelable;
import android.text.TextUtils;
import android.util.Log;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.InputStream;
import java.util.Objects;

/** A picture by its pixels, its bytes, its resource or its address. */
public final class Icon implements Parcelable {
  public static final int TYPE_BITMAP = 1, TYPE_RESOURCE = 2, TYPE_DATA = 3, TYPE_URI = 4, TYPE_ADAPTIVE_BITMAP = 5, TYPE_URI_ADAPTIVE_BITMAP = 6;
  private static final String[] NAMES = {"", "BITMAP", "RESOURCE", "DATA", "URI", "BITMAP_MASKABLE", "URI_MASKABLE"};
  private final int type, id, offset, length;
  private final Bitmap bitmap;
  private final byte[] data;
  private final String text; // the package of a resource, or a URI
  private ColorStateList tint;
  private BlendMode mode = BlendMode.SRC_IN;

  private Icon(int type, Bitmap bitmap, String text, int id, byte[] data, int offset, int length) {
    this.type = type;
    this.bitmap = bitmap;
    this.text = text;
    this.id = id;
    this.data = data;
    this.offset = offset;
    this.length = length;
  }

  public static Icon createWithResource(Context context, int id) {
    if (context == null) throw new IllegalArgumentException("Context must not be null.");
    return createWithResource(context.getPackageName(), id);
  }
  public static Icon createWithResource(String pkg, int id) {
    if (pkg == null) throw new IllegalArgumentException("Resource package name must not be null.");
    return new Icon(TYPE_RESOURCE, null, pkg, id, null, 0, 0);
  }
  private static Icon of(int type, Bitmap b) {
    if (b == null) throw new IllegalArgumentException("Bitmap must not be null.");
    return new Icon(type, b, null, 0, null, 0, 0);
  }
  public static Icon createWithBitmap(Bitmap b) { return of(TYPE_BITMAP, b); }
  public static Icon createWithAdaptiveBitmap(Bitmap b) { return of(TYPE_ADAPTIVE_BITMAP, b); }
  public static Icon createWithData(byte[] data, int offset, int length) {
    if (data == null) throw new IllegalArgumentException("Data must not be null.");
    return new Icon(TYPE_DATA, null, null, 0, data, offset, length);
  }
  private static Icon at(int type, String uri) {
    if (uri == null) throw new IllegalArgumentException("Uri must not be null.");
    return new Icon(type, null, uri, 0, null, 0, 0);
  }
  public static Icon createWithContentUri(String uri) { return at(TYPE_URI, uri); }
  public static Icon createWithContentUri(Uri uri) { return at(TYPE_URI, uri == null ? null : uri.toString()); }
  public static Icon createWithAdaptiveBitmapContentUri(String uri) { return at(TYPE_URI_ADAPTIVE_BITMAP, uri); }
  public static Icon createWithAdaptiveBitmapContentUri(Uri uri) { return at(TYPE_URI_ADAPTIVE_BITMAP, uri == null ? null : uri.toString()); }
  public static Icon createWithFilePath(String path) {
    if (path == null) throw new IllegalArgumentException("Path must not be null.");
    return at(TYPE_URI, path);
  }

  private IllegalStateException not(String what) { return new IllegalStateException("called " + what + " on " + this); }
  public int getType() { return type; }
  public int getResId() { if (type != TYPE_RESOURCE) throw not("getResId()"); return id; }
  public String getResPackage() { if (type != TYPE_RESOURCE) throw not("getResPackage()"); return text; }
  public Uri getUri() { if (type != TYPE_URI && type != TYPE_URI_ADAPTIVE_BITMAP) throw not("getUriString()"); return Uri.parse(text); }

  public Icon setTint(int color) { return setTintList(ColorStateList.valueOf(color)); }
  public Icon setTintList(ColorStateList tint) { this.tint = tint; return this; }
  public Icon setTintMode(PorterDuff.Mode mode) {
    BlendMode[] all = {BlendMode.CLEAR, BlendMode.SRC, BlendMode.DST, BlendMode.SRC_OVER, BlendMode.DST_OVER, BlendMode.SRC_IN, BlendMode.DST_IN, BlendMode.SRC_OUT,
        BlendMode.DST_OUT, BlendMode.SRC_ATOP, BlendMode.DST_ATOP, BlendMode.XOR, BlendMode.DARKEN, BlendMode.LIGHTEN, BlendMode.MODULATE, BlendMode.SCREEN, BlendMode.PLUS, BlendMode.OVERLAY};
    this.mode = all[mode.ordinal()];
    return this;
  }
  public Icon setTintBlendMode(BlendMode mode) { this.mode = mode; return this; }

  public Drawable loadDrawable(Context context) {
    Drawable d = load(context);
    if (d != null && (tint != null || mode != BlendMode.SRC_IN)) {
      d.mutate();
      d.setTintList(tint);
      d.setTintBlendMode(mode);
    }
    return d;
  }
  private Drawable load(Context context) {
    switch (type) {
      case TYPE_BITMAP: return new BitmapDrawable(context.getResources(), bitmap);
      case TYPE_ADAPTIVE_BITMAP: return new AdaptiveIconDrawable(null, new BitmapDrawable(context.getResources(), bitmap));
      case TYPE_DATA: return new BitmapDrawable(context.getResources(), BitmapFactory.decodeByteArray(data, offset, length));
      case TYPE_RESOURCE:
        try {
          Resources from = TextUtils.isEmpty(text) || text.equals(context.getPackageName()) ? context.getResources()
              : text.equals("android") ? Resources.getSystem() : context.getPackageManager().getResourcesForApplication(text);
          return from.getDrawable(id, context.getTheme());
        } catch (PackageManager.NameNotFoundException | RuntimeException e) {
          Log.e("Icon", String.format("Unable to load resource 0x%08x from pkg=%s", id, text), e);
          return null;
        }
      default:
        try (InputStream in = stream(context)) {
          if (in == null) return null;
          Drawable d = new BitmapDrawable(context.getResources(), BitmapFactory.decodeStream(in));
          return type == TYPE_URI ? d : new AdaptiveIconDrawable(null, d);
        } catch (java.io.IOException e) { return null; }
    }
  }
  private InputStream stream(Context context) {
    Uri uri = Uri.parse(text);
    try {
      if (ContentResolver.SCHEME_CONTENT.equals(uri.getScheme()) || ContentResolver.SCHEME_FILE.equals(uri.getScheme())) return context.getContentResolver().openInputStream(uri);
      return new FileInputStream(new File(text));
    } catch (FileNotFoundException | SecurityException e) {
      Log.w("Icon", "Unable to load image from " + (uri.getScheme() == null ? "path: " : "URI: ") + text, e);
      return null;
    }
  }

  public interface OnDrawableLoadedListener { void onDrawableLoaded(Drawable d); }
  public void loadDrawableAsync(Context context, OnDrawableLoadedListener listener, Handler handler) {
    Objects.requireNonNull(handler);
    new Thread(() -> { Drawable d = loadDrawable(context); handler.post(() -> listener.onDrawableLoaded(d)); }, "Icon").start();
  }
  public void loadDrawableAsync(Context context, Message to) {
    if (to.getTarget() == null) throw new IllegalArgumentException("callback message must have a target handler");
    new Thread(() -> { to.obj = loadDrawable(context); to.sendToTarget(); }, "Icon").start();
  }

  @Override public int describeContents() { return type == TYPE_BITMAP || type == TYPE_ADAPTIVE_BITMAP || type == TYPE_DATA ? 1 : 0; }
  @Override public void writeToParcel(Parcel p, int f) {
    p.writeInt(type);
    p.writeTypedObject(bitmap, f);
    p.writeString(text);
    p.writeInt(id);
    p.writeByteArray(data, offset, length);
    p.writeTypedObject(tint, f);
    p.writeInt(mode.ordinal());
  }
  public static final Creator<Icon> CREATOR = new Creator<Icon>() {
    @Override public Icon createFromParcel(Parcel p) {
      int type = p.readInt();
      Bitmap b = p.readTypedObject(Bitmap.CREATOR);
      String text = p.readString();
      int id = p.readInt();
      byte[] data = p.createByteArray();
      Icon icon = new Icon(type, b, text, id, data, 0, data == null ? 0 : data.length);
      icon.tint = p.readTypedObject(ColorStateList.CREATOR);
      icon.mode = BlendMode.values()[p.readInt()];
      return icon;
    }
    @Override public Icon[] newArray(int size) { return new Icon[size]; }
  };

  @Override public String toString() {
    StringBuilder out = new StringBuilder("Icon(typ=").append(NAMES[type]);
    switch (type) {
      case TYPE_BITMAP: case TYPE_ADAPTIVE_BITMAP: out.append(" size=").append(bitmap.getWidth()).append('x').append(bitmap.getHeight()); break;
      case TYPE_RESOURCE: out.append(" pkg=").append(text).append(" id=").append(String.format("0x%08x", id)); break;
      case TYPE_DATA: out.append(" len=").append(length).append(offset == 0 ? "" : " off=" + offset); break;
      default: out.append(" uri=").append(text);
    }
    if (tint != null) out.append(" tint=").append(String.format("0x%08x", tint.getDefaultColor()));
    if (mode != BlendMode.SRC_IN) out.append(" mode=").append(mode);
    return out.append(')').toString();
  }
}
