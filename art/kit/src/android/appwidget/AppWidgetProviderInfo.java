package android.appwidget;

import android.content.ComponentName;
import android.content.Context;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.graphics.drawable.Drawable;
import android.os.Parcel;
import android.os.Parcelable;
import android.os.Process;
import android.os.UserHandle;

/** Metadata describing an installed AppWidget provider. */
public class AppWidgetProviderInfo implements Parcelable {
  public static final int RESIZE_NONE = 0;
  public static final int RESIZE_HORIZONTAL = 1;
  public static final int RESIZE_VERTICAL = 2;
  public static final int RESIZE_BOTH = 3;

  public static final int WIDGET_CATEGORY_HOME_SCREEN = 1;
  public static final int WIDGET_CATEGORY_KEYGUARD = 2;
  public static final int WIDGET_CATEGORY_SEARCHBOX = 4;
  public static final int WIDGET_CATEGORY_NOT_KEYGUARD = 8;

  public static final int WIDGET_FEATURE_RECONFIGURABLE = 1;
  public static final int WIDGET_FEATURE_HIDE_FROM_PICKER = 2;
  public static final int WIDGET_FEATURE_CONFIGURATION_OPTIONAL = 4;

  public ComponentName provider;
  public int minWidth;
  public int minHeight;
  public int minResizeWidth;
  public int minResizeHeight;
  public int maxResizeWidth;
  public int maxResizeHeight;
  public int targetCellWidth;
  public int targetCellHeight;
  public int updatePeriodMillis;
  public int initialLayout;
  public int initialKeyguardLayout;
  public ComponentName configure;
  @Deprecated public String label;
  public int icon;
  public int autoAdvanceViewId;
  public int previewImage;
  public int previewLayout;
  public int resizeMode;
  public int widgetCategory;
  public int widgetFeatures;
  public int descriptionRes;
  public int generatedPreviewCategories;
  ActivityInfo providerInfo;

  public AppWidgetProviderInfo() {}

  public AppWidgetProviderInfo(Parcel in) {
    if (in.readInt() != 0) provider = new ComponentName(in);
    minWidth = in.readInt();
    minHeight = in.readInt();
    minResizeWidth = in.readInt();
    minResizeHeight = in.readInt();
    maxResizeWidth = in.readInt();
    maxResizeHeight = in.readInt();
    targetCellWidth = in.readInt();
    targetCellHeight = in.readInt();
    updatePeriodMillis = in.readInt();
    initialLayout = in.readInt();
    initialKeyguardLayout = in.readInt();
    if (in.readInt() != 0) configure = new ComponentName(in);
    label = in.readString();
    icon = in.readInt();
    previewImage = in.readInt();
    previewLayout = in.readInt();
    autoAdvanceViewId = in.readInt();
    resizeMode = in.readInt();
    widgetCategory = in.readInt();
    widgetFeatures = in.readInt();
    descriptionRes = in.readInt();
    generatedPreviewCategories = in.readInt();
  }

  public final String loadLabel(PackageManager packageManager) {
    if (providerInfo != null) {
      CharSequence loaded = providerInfo.loadLabel(packageManager);
      if (loaded != null) return loaded.toString().trim();
    }
    return label == null ? "" : label;
  }

  public final Drawable loadIcon(Context context, int density) {
    if (icon != 0) {
      Drawable d = context.getDrawable(icon);
      if (d != null) return d;
    }
    return providerInfo != null ? providerInfo.loadIcon(context.getPackageManager()) : null;
  }

  public final Drawable loadPreviewImage(Context context, int density) {
    return previewImage == 0 ? null : context.getDrawable(previewImage);
  }

  public final CharSequence loadDescription(Context context) {
    return descriptionRes == 0 ? null : context.getString(descriptionRes);
  }

  public final UserHandle getProfile() {
    return Process.myUserHandle();
  }

  public ActivityInfo getActivityInfo() {
    return providerInfo;
  }

  @Override
  public AppWidgetProviderInfo clone() {
    AppWidgetProviderInfo that = new AppWidgetProviderInfo();
    that.provider = provider == null ? null : provider.clone();
    that.minWidth = minWidth;
    that.minHeight = minHeight;
    that.minResizeWidth = minResizeWidth;
    that.minResizeHeight = minResizeHeight;
    that.maxResizeWidth = maxResizeWidth;
    that.maxResizeHeight = maxResizeHeight;
    that.targetCellWidth = targetCellWidth;
    that.targetCellHeight = targetCellHeight;
    that.updatePeriodMillis = updatePeriodMillis;
    that.initialLayout = initialLayout;
    that.initialKeyguardLayout = initialKeyguardLayout;
    that.configure = configure == null ? null : configure.clone();
    that.label = label;
    that.icon = icon;
    that.autoAdvanceViewId = autoAdvanceViewId;
    that.previewImage = previewImage;
    that.previewLayout = previewLayout;
    that.resizeMode = resizeMode;
    that.widgetCategory = widgetCategory;
    that.widgetFeatures = widgetFeatures;
    that.descriptionRes = descriptionRes;
    that.generatedPreviewCategories = generatedPreviewCategories;
    that.providerInfo = providerInfo;
    return that;
  }

  @Override
  public int describeContents() {
    return 0;
  }

  @Override
  public void writeToParcel(Parcel out, int flags) {
    if (provider != null) {
      out.writeInt(1);
      provider.writeToParcel(out, flags);
    } else {
      out.writeInt(0);
    }
    out.writeInt(minWidth);
    out.writeInt(minHeight);
    out.writeInt(minResizeWidth);
    out.writeInt(minResizeHeight);
    out.writeInt(maxResizeWidth);
    out.writeInt(maxResizeHeight);
    out.writeInt(targetCellWidth);
    out.writeInt(targetCellHeight);
    out.writeInt(updatePeriodMillis);
    out.writeInt(initialLayout);
    out.writeInt(initialKeyguardLayout);
    if (configure != null) {
      out.writeInt(1);
      configure.writeToParcel(out, flags);
    } else {
      out.writeInt(0);
    }
    out.writeString(label);
    out.writeInt(icon);
    out.writeInt(previewImage);
    out.writeInt(previewLayout);
    out.writeInt(autoAdvanceViewId);
    out.writeInt(resizeMode);
    out.writeInt(widgetCategory);
    out.writeInt(widgetFeatures);
    out.writeInt(descriptionRes);
    out.writeInt(generatedPreviewCategories);
  }

  public static final Creator<AppWidgetProviderInfo> CREATOR = new Creator<AppWidgetProviderInfo>() {
    @Override public AppWidgetProviderInfo createFromParcel(Parcel in) { return new AppWidgetProviderInfo(in); }
    @Override public AppWidgetProviderInfo[] newArray(int size) { return new AppWidgetProviderInfo[size]; }
  };

  @Override
  public String toString() {
    return "AppWidgetProviderInfo(" + provider + ")";
  }
}
