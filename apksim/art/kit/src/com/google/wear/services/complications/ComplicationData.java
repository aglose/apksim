package com.google.wear.services.complications;

import android.app.PendingIntent;
import android.content.ComponentName;
import android.graphics.drawable.Icon;
import android.os.Bundle;
import android.os.Parcelable;
import android.os.PersistableBundle;
import com.google.wear.expression.ProtoLayoutDynamicFloat;
import java.util.Collection;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.function.Function;

/**
 * What an app gives {@link ComplicationsManager}, by the names the fields have in a complication's parcel. Like the texts, it
 * has the Wear SDK's ways to make one and not those to read one.
 */
public final class ComplicationData {
  public static final int IMAGE_STYLE_PHOTO = 1;
  public static final int IMAGE_STYLE_ICON = 2;

  private final int type;
  private final Map<String, Object> fields;

  private ComplicationData(int type, Map<String, Object> fields) {
    this.type = type;
    this.fields = new LinkedHashMap<>(fields);
  }

  /** The number the type has in a complication's parcel. */
  public int getType() {
    return type;
  }

  /** Not of the Wear SDK: the fields as a complication's parcel has them. TEXT makes a text of the app's own from its fields. */
  public Bundle toWire(Function<Bundle, Parcelable> text) {
    Bundle b = new Bundle();
    fields.forEach((key, value) -> {
      if (value instanceof WireText t) b.putParcelable(key, text.apply(t.toWire()));
      else if (value instanceof ComplicationData d) {
        b.putInt(key + "_TYPE", d.type);
        b.putBundle(key + "_FIELDS", d.toWire(text));
      } else if (value instanceof Collection<?> entries) {
        b.putParcelableArray(key, entries.stream().map(e -> {
          Bundle entry = ((ComplicationData) e).toWire(text);
          entry.putInt("TIMELINE_ENTRY_TYPE", ((ComplicationData) e).type);
          return entry;
        }).toArray(Bundle[]::new));
      } else if (value instanceof ProtoLayoutDynamicFloat f) b.putByteArray(key, f.toBytes());
      else if (value instanceof Parcelable p) b.putParcelable(key, p);
      else if (value instanceof Integer i) b.putInt(key, i);
      else if (value instanceof Long l) b.putLong(key, l);
      else if (value instanceof Float f) b.putFloat(key, f);
      else if (value instanceof Boolean z) b.putBoolean(key, z);
      else if (value instanceof int[] i) b.putIntArray(key, i);
      else if (value instanceof float[] f) b.putFloatArray(key, f);
      else throw new IllegalStateException(key + " is a " + value.getClass());
    });
    return b;
  }

  public static final class Builder {
    private final int type;
    private final Map<String, Object> fields = new LinkedHashMap<>();

    public Builder(int type) {
      this.type = type;
    }

    public Builder(ComplicationData data) {
      type = data.type;
      fields.putAll(data.fields);
    }

    public Builder setBurnInProtectionIcon(Icon value) { return put("ICON_BURN_IN_PROTECTION", value); }
    public Builder setBurnInProtectionSmallImage(Icon value) { return put("SMALL_IMAGE_BURN_IN_PROTECTION", value); }
    public Builder setColorRamp(int[] value) { return put("COLOR_RAMP", value); }
    public Builder setColorRampInterpolated(boolean value) { return put("COLOR_RAMP_INTERPOLATED", value); }
    public Builder setContentDescription(ComplicationText value) { return put("IMAGE_CONTENT_DESCRIPTION", value); }
    public Builder setDataSource(ComponentName value) { return put("FIELD_DATA_SOURCE", value); }
    public Builder setDisplayPolicy(int value) { return put("DISPLAY_POLICY", value); }
    public Builder setElementBackgroundColor(int value) { return put("ELEMENT_BACKGROUND_COLOR", value); }
    public Builder setElementColors(int[] value) { return put("ELEMENT_COLORS", value); }
    public Builder setElementWeights(float[] value) { return put("ELEMENT_WEIGHTS", value); }
    public Builder setEndDateTimeMillis(long value) { return put("END_TIME", value); }
    public Builder setExtras(PersistableBundle value) { return put("EXTRAS", value); }
    public Builder setIcon(Icon value) { return put("ICON", value); }
    public Builder setInvalidatedData(ComplicationData value) { return put("ORIGINAL", value); }
    public Builder setLargeImage(Icon value) { return put("LARGE_IMAGE", value); }
    public Builder setLongText(ComplicationText value) { return put("LONG_TEXT", value); }
    public Builder setLongTitle(ComplicationText value) { return put("LONG_TITLE", value); }
    public Builder setPersistencePolicy(int value) { return put("PERSISTENCE_POLICY", value); }
    public Builder setPlaceholder(ComplicationData value) { return put("PLACEHOLDER", value); }
    public Builder setRangedDynamicValue(ProtoLayoutDynamicFloat value) { return put("DYNAMIC_VALUE", value); }
    public Builder setRangedMaxValue(float value) { return put("MAX_VALUE", value); }
    public Builder setRangedMinValue(float value) { return put("MIN_VALUE", value); }
    public Builder setRangedValue(float value) { return put("VALUE", value); }
    public Builder setRangedValueType(int value) { return put("VALUE_TYPE", value); }
    public Builder setShortText(ComplicationText value) { return put("SHORT_TEXT", value); }
    public Builder setShortTitle(ComplicationText value) { return put("SHORT_TITLE", value); }
    public Builder setSmallImage(Icon value) { return put("SMALL_IMAGE", value); }
    public Builder setSmallImageStyle(int value) { return put("IMAGE_STYLE", value); }
    public Builder setStartDateTimeMillis(long value) { return put("START_TIME", value); }
    public Builder setTapAction(PendingIntent value) { return put("TAP_ACTION", value); }
    public Builder setTargetValue(float value) { return put("TARGET_VALUE", value); }
    public Builder setTimelineEndEpochSecond(long value) { return put("TIMELINE_END_TIME", value); }
    public Builder setTimelineEntries(Collection<ComplicationData> value) { return put("TIMELINE", value); }
    public Builder setTimelineStartEpochSecond(long value) { return put("TIMELINE_START_TIME", value); }

    public ComplicationData build() {
      return new ComplicationData(type, fields);
    }

    private Builder put(String key, Object value) {
      if (value == null) fields.remove(key);
      else fields.put(key, value);
      return this;
    }
  }
}
