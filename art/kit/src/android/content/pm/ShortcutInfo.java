package android.content.pm;

import android.app.Person;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.LocusId;
import android.graphics.drawable.Icon;
import android.os.Parcel;
import android.os.Parcelable;
import android.os.PersistableBundle;
import android.os.Process;
import android.os.UserHandle;
import android.text.TextUtils;
import android.util.ArraySet;
import java.util.List;
import java.util.Objects;
import java.util.Set;

/** One launcher shortcut. */
public final class ShortcutInfo implements Parcelable {
  public static final int DISABLED_REASON_APP_CHANGED = 2, DISABLED_REASON_BACKUP_NOT_SUPPORTED = 101,
      DISABLED_REASON_BY_APP = 1, DISABLED_REASON_NOT_DISABLED = 0, DISABLED_REASON_OTHER_RESTORE_ISSUE = 103,
      DISABLED_REASON_SIGNATURE_MISMATCH = 102, DISABLED_REASON_UNKNOWN = 3, DISABLED_REASON_VERSION_LOWER = 100,
      SURFACE_LAUNCHER = 1;
  public static final String SHORTCUT_CATEGORY_CONVERSATION = "android.shortcut.conversation";
  static final int DYNAMIC = 1, PINNED = 2, MANIFEST = 4, LONG_LIVED = 8, CACHED = 16;

  final String id, pkg;
  ComponentName activity;
  CharSequence label, longLabel, disabled;
  Icon icon;
  Intent[] intents;
  int rank, flags, surfaces, theme, reason;
  boolean ranked, enabled = true;
  long changed;
  Set<String> categories;
  PersistableBundle extras;
  LocusId locus;
  Person[] persons;

  ShortcutInfo(String id, String pkg) { this.id = id; this.pkg = pkg; }

  private ShortcutInfo(Builder b) {
    this(b.id, b.context.getPackageName());
    activity = b.activity;
    label = b.label;
    longLabel = b.longLabel;
    disabled = b.disabled;
    icon = b.icon;
    intents = b.intents;
    rank = b.rank;
    ranked = b.ranked;
    surfaces = b.surfaces;
    theme = b.theme;
    categories = b.categories == null ? null : new ArraySet<>(b.categories);
    extras = b.extras;
    locus = b.locus;
    persons = b.persons;
    if (b.longLived) flags = LONG_LIVED;
    changed = System.currentTimeMillis();
  }

  /** What the app gets back: everything but the icon. */
  ShortcutInfo copy() {
    ShortcutInfo c = new ShortcutInfo(id, pkg);
    c.join(this);
    c.icon = null;
    c.flags = flags;
    c.enabled = enabled;
    c.reason = reason;
    c.changed = changed;
    return c;
  }

  /** Takes over what an update names. */
  void join(ShortcutInfo from) {
    if (from.activity != null) activity = from.activity;
    if (from.label != null) label = from.label;
    if (from.longLabel != null) longLabel = from.longLabel;
    if (from.disabled != null) disabled = from.disabled;
    if (from.icon != null) icon = from.icon;
    if (from.intents != null) intents = from.getIntents();
    if (from.ranked) { rank = from.rank; ranked = true; }
    if (from.surfaces != 0) surfaces = from.surfaces;
    if (from.theme != 0) theme = from.theme;
    if (from.categories != null) categories = new ArraySet<>(from.categories);
    if (from.extras != null) extras = from.extras.deepCopy();
    if (from.locus != null) locus = from.locus;
    if (from.persons != null) persons = from.persons;
    flags |= from.flags & LONG_LIVED;
    changed = System.currentTimeMillis();
  }

  void complete(ComponentName main) {
    if (activity == null) activity = main;
    if (TextUtils.isEmpty(label)) throw new IllegalArgumentException("Short label must be provided");
    if (intents == null) throw new NullPointerException("Shortcut Intent must be provided");
  }

  public String getId() { return id; }
  public String getPackage() { return pkg; }
  public ComponentName getActivity() { return activity; }
  public CharSequence getShortLabel() { return label; }
  public CharSequence getLongLabel() { return longLabel; }
  public CharSequence getDisabledMessage() { return disabled; }
  public int getDisabledReason() { return reason; }
  public Set<String> getCategories() { return categories; }
  public Intent getIntent() { return intents == null || intents.length == 0 ? null : new Intent(intents[intents.length - 1]); }
  public Intent[] getIntents() {
    if (intents == null) return null;
    Intent[] all = new Intent[intents.length];
    for (int i = 0; i < all.length; i++) all[i] = new Intent(intents[i]);
    return all;
  }
  public int getRank() { return rank; }
  public PersistableBundle getExtras() { return extras; }
  public LocusId getLocusId() { return locus; }
  public UserHandle getUserHandle() { return Process.myUserHandle(); }
  public long getLastChangedTimestamp() { return changed; }
  public boolean isDynamic() { return (flags & DYNAMIC) != 0; }
  public boolean isPinned() { return (flags & PINNED) != 0; }
  public boolean isDeclaredInManifest() { return (flags & MANIFEST) != 0; }
  public boolean isImmutable() { return isDeclaredInManifest(); }
  public boolean isCached() { return (flags & CACHED) != 0; }
  public boolean isLongLived() { return (flags & LONG_LIVED) != 0; }
  public boolean isEnabled() { return enabled; }
  public boolean hasKeyFieldsOnly() { return false; }
  public int getExcludedFromSurfaces() { return surfaces; }
  public boolean isExcludedFromSurfaces(int surface) { return (surfaces & surface) != 0; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int how) {
    out.writeString(id);
    out.writeString(pkg);
    out.writeParcelable(activity, how);
    TextUtils.writeToParcel(label, out, how);
    TextUtils.writeToParcel(longLabel, out, how);
    TextUtils.writeToParcel(disabled, out, how);
    out.writeParcelable(icon, how);
    out.writeTypedArray(intents, how);
    out.writeInt(rank);
    out.writeInt(flags);
    out.writeInt(enabled ? 1 : 0);
    out.writeInt(reason);
    out.writeLong(changed);
    out.writeParcelable(extras, how);
    out.writeParcelable(locus, how);
  }
  public static final Parcelable.Creator<ShortcutInfo> CREATOR = new Parcelable.Creator<ShortcutInfo>() {
    @Override public ShortcutInfo createFromParcel(Parcel in) {
      ShortcutInfo s = new ShortcutInfo(in.readString(), in.readString());
      ClassLoader loader = ShortcutInfo.class.getClassLoader();
      s.activity = in.readParcelable(loader);
      s.label = TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(in);
      s.longLabel = TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(in);
      s.disabled = TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(in);
      s.icon = in.readParcelable(loader);
      s.intents = in.createTypedArray(Intent.CREATOR);
      s.rank = in.readInt();
      s.flags = in.readInt();
      s.enabled = in.readInt() != 0;
      s.reason = in.readInt();
      s.changed = in.readLong();
      s.extras = in.readParcelable(loader);
      s.locus = in.readParcelable(loader);
      return s;
    }
    @Override public ShortcutInfo[] newArray(int size) { return new ShortcutInfo[size]; }
  };
  @Override public String toString() { return "ShortcutInfo {id=" + id + ", packageName=" + pkg + ", activity=" + activity + ", shortLabel=***, rank=" + rank + "}"; }

  public static class Builder {
    private final Context context;
    private final String id;
    private ComponentName activity;
    private CharSequence label, longLabel, disabled;
    private Icon icon;
    private Intent[] intents;
    private int rank, surfaces, theme;
    private boolean ranked, longLived;
    private Set<String> categories;
    private PersistableBundle extras;
    private LocusId locus;
    private Person[] persons;
    public Builder(Context context, String id) {
      this.context = context;
      if (id == null || id.isEmpty()) throw new IllegalArgumentException("id cannot be empty");
      this.id = id;
    }
    private static CharSequence text(CharSequence value, String name) {
      if (value == null || value.length() == 0) throw new IllegalArgumentException(name + " cannot be empty");
      return value;
    }
    public Builder setLocusId(LocusId value) { locus = Objects.requireNonNull(value, "locusId cannot be null"); return this; }
    public Builder setActivity(ComponentName value) { activity = Objects.requireNonNull(value, "activity cannot be null"); return this; }
    public Builder setIcon(Icon value) {
      if (value != null && value.getType() != Icon.TYPE_BITMAP && value.getType() != Icon.TYPE_ADAPTIVE_BITMAP && value.getType() != Icon.TYPE_RESOURCE
          && value.getType() != Icon.TYPE_URI && value.getType() != Icon.TYPE_URI_ADAPTIVE_BITMAP) throw new IllegalArgumentException("Unsupported icon type " + value.getType());
      icon = value;
      return this;
    }
    public Builder setStartingTheme(int value) { theme = value; return this; }
    public Builder setShortLabel(CharSequence value) { label = text(value, "shortLabel"); return this; }
    public Builder setLongLabel(CharSequence value) { longLabel = text(value, "longLabel"); return this; }
    public Builder setDisabledMessage(CharSequence value) { disabled = text(value, "disabledMessage"); return this; }
    public Builder setCategories(Set<String> value) { categories = value; return this; }
    public Builder setIntent(Intent value) { return setIntents(new Intent[]{value}); }
    public Builder setIntents(Intent[] value) {
      if (value.length == 0) throw new IllegalArgumentException("intents cannot be empty");
      Intent[] all = new Intent[value.length];
      for (int i = 0; i < all.length; i++) {
        Objects.requireNonNull(value[i], "intents cannot contain null");
        Objects.requireNonNull(value[i].getAction(), "intent's action must be set");
        all[i] = new Intent(value[i]);
      }
      intents = all;
      return this;
    }
    public Builder setPerson(Person value) { return setPersons(new Person[]{value}); }
    public Builder setPersons(Person[] value) { persons = value; return this; }
    public Builder setLongLived(boolean value) { longLived = value; return this; }
    public Builder setRank(int value) {
      if (value < 0) throw new IllegalArgumentException("Rank cannot be negative or bigger than MAX_RANK");
      rank = value;
      ranked = true;
      return this;
    }
    public Builder setExtras(PersistableBundle value) { extras = value; return this; }
    public Builder setExcludedFromSurfaces(int value) { surfaces = value; return this; }
    public ShortcutInfo build() { return new ShortcutInfo(this); }
  }
}
