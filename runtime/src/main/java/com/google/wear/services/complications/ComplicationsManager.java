package com.google.wear.services.complications;

import android.content.ComponentName;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * Stand-in for {@code com.google.wear.services.complications.ComplicationsManager} (Wear SDK API 34+).
 * Tracks active complication slots and data source bindings for watch faces and tests.
 */
public class ComplicationsManager {
  public record SlotConfig(int slotId, ComponentName provider, int type) {}

  private static final ComplicationsManager INSTANCE = new ComplicationsManager();
  private final Map<Integer, SlotConfig> slots = new LinkedHashMap<>();

  private ComplicationsManager() {}

  public static ComplicationsManager getInstance() {
    return INSTANCE;
  }

  public synchronized void setComplicationDataSource(int slotId, ComponentName provider, int type) {
    if (provider == null) slots.remove(slotId);
    else slots.put(slotId, new SlotConfig(slotId, provider, type));
  }

  public synchronized SlotConfig getSlot(int slotId) {
    return slots.get(slotId);
  }

  public synchronized Map<Integer, SlotConfig> getSlots() {
    return Collections.unmodifiableMap(new LinkedHashMap<>(slots));
  }

  public synchronized void clear() {
    slots.clear();
  }

  public static void reset() {
    INSTANCE.clear();
  }
}
