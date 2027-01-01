package android.appwidget;

import android.content.ComponentName;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Rect;
import android.os.Bundle;
import android.os.Parcelable;
import android.util.SizeF;
import android.util.SparseArray;
import android.util.SparseIntArray;
import android.view.LayoutInflater;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.RemoteViews;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Executor;

/** Hosts a single AppWidget's inflated RemoteViews inside a launcher or test activity. */
public class AppWidgetHostView extends FrameLayout {
  private static final int ADAPTER_REFRESH_KEY = 0x7f7a5002;
  private int appWidgetId = AppWidgetManager.INVALID_APPWIDGET_ID;
  private AppWidgetProviderInfo info;
  private View currentView;
  private int layoutId = -1;
  private Executor executor;

  public AppWidgetHostView(Context context) {
    this(context, 0, 0);
  }

  public AppWidgetHostView(Context context, int animationIn, int animationOut) {
    super(context);
  }

  public void setAppWidget(int appWidgetId, AppWidgetProviderInfo info) {
    this.appWidgetId = appWidgetId;
    this.info = info;
    if (info != null) {
      String label = info.loadLabel(getContext().getPackageManager());
      if (label != null && !label.isEmpty()) setContentDescription(label);
    }
  }

  public static Rect getDefaultPaddingForWidget(Context context, ComponentName component, Rect padding) {
    Rect out = padding == null ? new Rect() : padding;
    out.set(0, 0, 0, 0);
    return out;
  }

  public int getAppWidgetId() {
    return appWidgetId;
  }

  public AppWidgetProviderInfo getAppWidgetInfo() {
    return info;
  }

  public void setExecutor(Executor executor) {
    this.executor = executor;
  }

  public void setOnLightBackground(boolean onLightBackground) {}
  public void setColorResources(SparseIntArray colorMapping) {}
  public void resetColorResources() {}
  public void startVisibilityTracking() {}
  public void stopVisibilityTracking() {}

  public void updateAppWidgetSize(Bundle newOptions, int minWidth, int minHeight, int maxWidth, int maxHeight) {
    Bundle options = newOptions == null ? new Bundle() : new Bundle(newOptions);
    options.putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, minWidth);
    options.putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, minHeight);
    options.putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, maxWidth);
    options.putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, maxHeight);
    updateAppWidgetOptions(options);
  }

  public void updateAppWidgetSize(Bundle newOptions, List<SizeF> sizes) {
    Bundle options = newOptions == null ? new Bundle() : new Bundle(newOptions);
    if (sizes != null) {
      ArrayList<Parcelable> list = new ArrayList<>();
      for (Object s : sizes) if (s instanceof Parcelable) list.add((Parcelable) s);
      options.putParcelableArrayList(AppWidgetManager.OPTION_APPWIDGET_SIZES, list);
    }
    updateAppWidgetOptions(options);
  }

  public void updateAppWidgetOptions(Bundle options) {
    AppWidgetManager.getInstance(getContext()).updateAppWidgetOptions(appWidgetId, options);
  }

  public void updateAppWidget(RemoteViews remoteViews) {
    View content = null;
    boolean recycled = false;
    try {
      if (remoteViews == null) {
        if (layoutId == -1) return;
        content = getDefaultView();
        layoutId = -1;
      } else {
        int nextLayout = remoteViews.getLayoutId();
        if (currentView != null && layoutId == nextLayout) {
          remoteViews.reapply(getContext(), currentView);
          content = currentView;
          recycled = true;
        } else {
          content = remoteViews.apply(getContext(), this);
          layoutId = nextLayout;
        }
      }
    } catch (RuntimeException e) {
      content = getErrorView();
      layoutId = -1;
    }
    if (content == null) {
      content = getErrorView();
      layoutId = -1;
    }
    if (!recycled) {
      prepareView(content);
      removeAllViews();
      addView(content);
      currentView = content;
    }
  }

  void viewDataChanged(int viewId) {
    View target = findViewById(viewId);
    if (target != null) {
      Object refresh = target.getTag(ADAPTER_REFRESH_KEY);
      if (refresh instanceof Runnable) ((Runnable) refresh).run();
    }
  }

  protected void prepareView(View view) {
    LayoutParams requested = (LayoutParams) view.getLayoutParams();
    if (requested == null) requested = new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT);
    view.setLayoutParams(requested);
  }

  protected View getDefaultView() {
    if (info != null && info.initialLayout != 0) {
      try {
        return LayoutInflater.from(getContext()).inflate(info.initialLayout, this, false);
      } catch (RuntimeException ignored) {}
    }
    return getErrorView();
  }

  protected View getErrorView() {
    TextView tv = new TextView(getContext());
    tv.setText("Problem loading widget");
    return tv;
  }

  @Override protected void dispatchSaveInstanceState(SparseArray<Parcelable> container) {}
  @Override protected void dispatchRestoreInstanceState(SparseArray<Parcelable> container) {}
  @Override protected void dispatchDraw(Canvas canvas) { super.dispatchDraw(canvas); }
  @Override protected void onLayout(boolean changed, int left, int top, int right, int bottom) { super.onLayout(changed, left, top, right, bottom); }
  @Override public void onVisibilityAggregated(boolean isVisible) { super.onVisibilityAggregated(isVisible); }
  @Override public void onWindowFocusChanged(boolean hasWindowFocus) { super.onWindowFocusChanged(hasWindowFocus); }
}
