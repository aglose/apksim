package android.app;

import android.content.ClipData;
import android.content.ClipDescription;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import android.text.TextUtils;
import android.util.ArraySet;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.Map;
import java.util.Set;

/** Text an app asks for in a notification. Answers travel in an intent's clip data. */
public final class RemoteInput implements Parcelable {
  public static final int EDIT_CHOICES_BEFORE_SENDING_AUTO = 0, EDIT_CHOICES_BEFORE_SENDING_DISABLED = 1,
      EDIT_CHOICES_BEFORE_SENDING_ENABLED = 2, SOURCE_CHOICE = 1, SOURCE_FREE_FORM_INPUT = 0;
  public static final String EXTRA_RESULTS_DATA = "android.remoteinput.resultsData",
      RESULTS_CLIP_LABEL = "android.remoteinput.results";
  private static final String EXTRA_DATA = "android.remoteinput.dataTypeResultsData", EXTRA_SOURCE = "android.remoteinput.resultsSource";

  private final String key;
  private final CharSequence label;
  private final CharSequence[] choices;
  private final int flags, edit;
  private final Bundle extras;
  private final ArraySet<String> types;

  private RemoteInput(Builder b) {
    key = b.key;
    label = b.label;
    choices = b.choices;
    flags = b.flags;
    edit = b.edit;
    extras = b.extras;
    types = b.types;
    if (edit == EDIT_CHOICES_BEFORE_SENDING_ENABLED && !getAllowFreeFormInput())
      throw new IllegalArgumentException("setEditChoicesBeforeSending requires setAllowFreeFormInput");
  }
  private RemoteInput(Parcel p) {
    key = p.readString();
    label = TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(p);
    choices = (CharSequence[]) p.readValue(null);
    flags = p.readInt();
    edit = p.readInt();
    extras = p.readBundle();
    types = new ArraySet<>(p.createStringArrayList());
  }
  @Override public void writeToParcel(Parcel p, int f) {
    p.writeString(key);
    TextUtils.writeToParcel(label, p, f);
    p.writeValue(choices);
    p.writeInt(flags);
    p.writeInt(edit);
    p.writeBundle(extras);
    p.writeStringList(new ArrayList<>(types));
  }
  public static final Creator<RemoteInput> CREATOR = new Creator<RemoteInput>() {
    @Override public RemoteInput createFromParcel(Parcel p) { return new RemoteInput(p); }
    @Override public RemoteInput[] newArray(int size) { return new RemoteInput[size]; }
  };
  @Override public int describeContents() { return 0; }

  public String getResultKey() { return key; }
  public CharSequence getLabel() { return label; }
  public CharSequence[] getChoices() { return choices; }
  public Set<String> getAllowedDataTypes() { return types; }
  public boolean isDataOnly() { return !getAllowFreeFormInput() && (choices == null || choices.length == 0) && !types.isEmpty(); }
  public boolean getAllowFreeFormInput() { return (flags & 1) != 0; }
  public int getEditChoicesBeforeSending() { return edit; }
  public Bundle getExtras() { return extras; }

  public static final class Builder {
    private final String key;
    private final ArraySet<String> types = new ArraySet<>();
    private final Bundle extras = new Bundle();
    private CharSequence label;
    private CharSequence[] choices;
    private int flags = 1, edit = EDIT_CHOICES_BEFORE_SENDING_AUTO;
    public Builder(String key) {
      if (key == null) throw new IllegalArgumentException("Result key can't be null");
      this.key = key;
    }
    public Builder setLabel(CharSequence label) { this.label = Notification.safe(label); return this; }
    public Builder setChoices(CharSequence[] choices) {
      if (choices == null) { this.choices = null; return this; }
      this.choices = new CharSequence[choices.length];
      for (int i = 0; i < choices.length; i++) this.choices[i] = Notification.safe(choices[i]);
      return this;
    }
    public Builder setAllowDataType(String type, boolean on) { if (on) types.add(type); else types.remove(type); return this; }
    public Builder setAllowFreeFormInput(boolean on) { flags = on ? flags | 1 : flags & ~1; return this; }
    public Builder setEditChoicesBeforeSending(int edit) { this.edit = edit; return this; }
    public Builder addExtras(Bundle more) { if (more != null) extras.putAll(more); return this; }
    public Bundle getExtras() { return extras; }
    public RemoteInput build() { return new RemoteInput(this); }
  }

  private static Intent clip(Intent intent) {
    ClipData data = intent.getClipData();
    if (data == null) return null;
    ClipDescription what = data.getDescription();
    if (!what.hasMimeType(ClipDescription.MIMETYPE_TEXT_INTENT) || !RESULTS_CLIP_LABEL.contentEquals(what.getLabel())) return null;
    return data.getItemAt(0).getIntent();
  }
  private static Intent open(Intent intent) { Intent own = clip(intent); return own == null ? new Intent() : own; }

  public static Map<String, Uri> getDataResultsFromIntent(Intent intent, String key) {
    Intent own = clip(intent);
    if (own == null) return null;
    Map<String, Uri> out = new HashMap<>();
    for (String name : own.getExtras().keySet()) if (name.startsWith(EXTRA_DATA)) {
      String type = name.substring(EXTRA_DATA.length());
      String uri = own.getBundleExtra(name).getString(key);
      if (!type.isEmpty() && uri != null && !uri.isEmpty()) out.put(type, Uri.parse(uri));
    }
    return out.isEmpty() ? null : out;
  }
  public static Bundle getResultsFromIntent(Intent intent) {
    Intent own = clip(intent);
    return own == null ? null : (Bundle) own.getExtras().getParcelable(EXTRA_RESULTS_DATA);
  }
  public static void addResultsToIntent(RemoteInput[] inputs, Intent intent, Bundle results) {
    Intent own = open(intent);
    Bundle all = own.getBundleExtra(EXTRA_RESULTS_DATA);
    if (all == null) all = new Bundle();
    for (RemoteInput input : inputs) {
      Object value = results.get(input.key);
      if (value instanceof CharSequence) all.putCharSequence(input.key, (CharSequence) value);
    }
    own.putExtra(EXTRA_RESULTS_DATA, all);
    intent.setClipData(ClipData.newIntent(RESULTS_CLIP_LABEL, own));
  }
  public static void addDataResultToIntent(RemoteInput input, Intent intent, Map<String, Uri> results) {
    Intent own = open(intent);
    for (Map.Entry<String, Uri> e : results.entrySet()) {
      if (e.getKey() == null) continue;
      Bundle b = own.getBundleExtra(EXTRA_DATA + e.getKey());
      if (b == null) b = new Bundle();
      b.putString(input.key, e.getValue().toString());
      own.putExtra(EXTRA_DATA + e.getKey(), b);
    }
    intent.setClipData(ClipData.newIntent(RESULTS_CLIP_LABEL, own));
  }
  public static void setResultsSource(Intent intent, int source) {
    Intent own = open(intent);
    own.putExtra(EXTRA_SOURCE, source);
    intent.setClipData(ClipData.newIntent(RESULTS_CLIP_LABEL, own));
  }
  public static int getResultsSource(Intent intent) {
    Intent own = clip(intent);
    return own == null ? SOURCE_FREE_FORM_INPUT : own.getExtras().getInt(EXTRA_SOURCE, SOURCE_FREE_FORM_INPUT);
  }
}
