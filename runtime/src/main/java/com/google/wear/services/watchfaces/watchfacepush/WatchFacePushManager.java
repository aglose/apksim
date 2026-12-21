package com.google.wear.services.watchfaces.watchfacepush;

import android.os.OutcomeReceiver;
import android.os.ParcelFileDescriptor;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.Executor;

/**
 * Stand-in for {@code com.google.wear.services.watchfaces.watchfacepush.WatchFacePushManager}
 * (Wear OS 6+ Watch Face Push API) with deterministic slot validation and in-memory storage.
 */
public class WatchFacePushManager {
  public record WatchFaceDetails(String slotId, String packageName, long versionCode, boolean active) {}

  private static final WatchFacePushManager INSTANCE = new WatchFacePushManager();
  private final Map<String, WatchFaceDetails> slots = new LinkedHashMap<>();
  private String activeSlotId;
  private int nextSlot = 1;

  private WatchFacePushManager() {}

  public static WatchFacePushManager getInstance() {
    return INSTANCE;
  }

  public synchronized WatchFaceDetails addWatchFace(
      ParcelFileDescriptor apkFd, String validationToken, String packageName, long versionCode) {
    if (validationToken == null || validationToken.isEmpty()) {
      throw new IllegalArgumentException("WatchFacePushManager: validationToken required");
    }
    String slotId = "slot-" + (nextSlot++);
    String pkg = (packageName == null || packageName.isEmpty()) ? "watchface." + slotId : packageName;
    WatchFaceDetails details = new WatchFaceDetails(slotId, pkg, versionCode, activeSlotId == null);
    if (activeSlotId == null) activeSlotId = slotId;
    slots.put(slotId, details);
    return details;
  }

  public void addWatchFace(
      ParcelFileDescriptor apkFd,
      String validationToken,
      Executor executor,
      OutcomeReceiver<WatchFaceDetails, Exception> callback) {
    Executor exec = executor != null ? executor : Runnable::run;
    try {
      WatchFaceDetails d = addWatchFace(apkFd, validationToken, null, 1L);
      if (callback != null) exec.execute(() -> callback.onResult(d));
    } catch (Exception e) {
      if (callback != null) exec.execute(() -> callback.onError(e));
    }
  }

  public synchronized boolean setWatchFaceAsActive(String slotId) {
    if (!slots.containsKey(slotId)) return false;
    activeSlotId = slotId;
    Map<String, WatchFaceDetails> updated = new LinkedHashMap<>();
    for (var e : slots.entrySet()) {
      WatchFaceDetails d = e.getValue();
      updated.put(e.getKey(), new WatchFaceDetails(d.slotId(), d.packageName(), d.versionCode(), e.getKey().equals(slotId)));
    }
    slots.clear();
    slots.putAll(updated);
    return true;
  }

  public synchronized boolean removeWatchFace(String slotId) {
    boolean removed = slots.remove(slotId) != null;
    if (removed && slotId.equals(activeSlotId)) {
      activeSlotId = slots.isEmpty() ? null : slots.keySet().iterator().next();
    }
    return removed;
  }

  public synchronized List<WatchFaceDetails> listWatchFaces() {
    return Collections.unmodifiableList(new ArrayList<>(slots.values()));
  }

  public synchronized String activeSlotId() {
    return activeSlotId;
  }

  public synchronized void clear() {
    slots.clear();
    activeSlotId = null;
    nextSlot = 1;
  }

  public static void reset() {
    INSTANCE.clear();
  }
}
