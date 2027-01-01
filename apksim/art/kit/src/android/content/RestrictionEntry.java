package android.content;

import android.os.Parcel;
import android.os.Parcelable;
import java.util.Arrays;
import java.util.Objects;

/** A setting of an app that a company's administrator may fix. */
public class RestrictionEntry implements Parcelable {
  public static final int TYPE_NULL = 0, TYPE_BOOLEAN = 1, TYPE_CHOICE = 2, TYPE_CHOICE_LEVEL = 3, TYPE_MULTI_SELECT = 4, TYPE_INTEGER = 5, TYPE_STRING = 6,
      TYPE_BUNDLE = 7, TYPE_BUNDLE_ARRAY = 8;
  private int type;
  private final String key;
  private String title, description, value;
  private String[] choices, names, selected;
  private RestrictionEntry[] parts;

  public RestrictionEntry(int type, String key) { this.type = type; this.key = key; }
  public RestrictionEntry(String key, String selected) { this(TYPE_CHOICE, key); value = selected; }
  public RestrictionEntry(String key, boolean selected) { this(TYPE_BOOLEAN, key); setSelectedState(selected); }
  public RestrictionEntry(String key, String[] selected) { this(TYPE_MULTI_SELECT, key); this.selected = selected; }
  public RestrictionEntry(String key, int number) { this(TYPE_INTEGER, key); setIntValue(number); }
  private RestrictionEntry(String key, RestrictionEntry[] parts, boolean array) {
    this(array ? TYPE_BUNDLE_ARRAY : TYPE_BUNDLE, key);
    setRestrictions(parts);
  }
  public RestrictionEntry(Parcel in) {
    type = in.readInt();
    key = in.readString();
    title = in.readString();
    description = in.readString();
    names = in.createStringArray();
    choices = in.createStringArray();
    value = in.readString();
    selected = in.createStringArray();
    parts = in.createTypedArray(CREATOR);
  }
  public static RestrictionEntry createBundleEntry(String key, RestrictionEntry[] parts) { return new RestrictionEntry(key, parts, false); }
  public static RestrictionEntry createBundleArrayEntry(String key, RestrictionEntry[] parts) { return new RestrictionEntry(key, parts, true); }

  public void setType(int type) { this.type = type; }
  public int getType() { return type; }
  public String getKey() { return key; }
  public String getSelectedString() { return value; }
  public void setSelectedString(String value) { this.value = value; }
  public String[] getAllSelectedStrings() { return selected; }
  public void setAllSelectedStrings(String[] all) { selected = all; }
  public String[] getChoiceValues() { return choices; }
  public void setChoiceValues(String[] all) { choices = all; }
  public void setChoiceValues(Context context, int id) { choices = context.getResources().getStringArray(id); }
  public String[] getChoiceEntries() { return names; }
  public void setChoiceEntries(String[] all) { names = all; }
  public void setChoiceEntries(Context context, int id) { names = context.getResources().getStringArray(id); }
  public RestrictionEntry[] getRestrictions() { return parts; }
  public void setRestrictions(RestrictionEntry[] all) {
    if (type == TYPE_BUNDLE_ARRAY) for (RestrictionEntry e : all)
      if (e.type != TYPE_BUNDLE) throw new IllegalArgumentException("bundle_array restriction can only have nested restriction entries of type bundle");
    parts = all;
  }
  public String getDescription() { return description; }
  public void setDescription(String text) { description = text; }
  public String getTitle() { return title; }
  public void setTitle(String text) { title = text; }
  public boolean getSelectedState() { return Boolean.parseBoolean(value); }
  public void setSelectedState(boolean state) { value = Boolean.toString(state); }
  public int getIntValue() { return Integer.parseInt(value); }
  public void setIntValue(int number) { value = Integer.toString(number); }

  @Override public boolean equals(Object o) {
    if (!(o instanceof RestrictionEntry)) return false;
    RestrictionEntry e = (RestrictionEntry) o;
    return type == e.type && key.equals(e.key) && (type == TYPE_MULTI_SELECT ? Arrays.equals(selected, e.selected)
        : type == TYPE_BUNDLE || type == TYPE_BUNDLE_ARRAY ? Arrays.equals(parts, e.parts) : Objects.equals(value, e.value));
  }
  @Override public int hashCode() { return 31 * (31 * 17 + key.hashCode()) + (selected != null ? Arrays.hashCode(selected) : Objects.hashCode(value)); }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) {
    out.writeInt(type);
    out.writeString(key);
    out.writeString(title);
    out.writeString(description);
    out.writeStringArray(names);
    out.writeStringArray(choices);
    out.writeString(value);
    out.writeStringArray(selected);
    out.writeTypedArray(parts, 0);
  }
  public static final Parcelable.Creator<RestrictionEntry> CREATOR = new Parcelable.Creator<RestrictionEntry>() {
    @Override public RestrictionEntry createFromParcel(Parcel in) { return new RestrictionEntry(in); }
    @Override public RestrictionEntry[] newArray(int size) { return new RestrictionEntry[size]; }
  };
  @Override public String toString() {
    return "RestrictionEntry{mType=" + type + ", mKey='" + key + "', mTitle='" + title + "', mDescription='" + description + "', mChoiceEntries=" + Arrays.toString(names)
        + ", mChoiceValues=" + Arrays.toString(choices) + ", mCurrentValue='" + value + "', mCurrentValues=" + Arrays.toString(selected) + ", mRestrictions=" + Arrays.toString(parts) + "}";
  }
}
