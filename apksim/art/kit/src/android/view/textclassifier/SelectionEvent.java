package android.view.textclassifier;

/** One step of a selection, for a classifier that learns from them. */
public final class SelectionEvent implements android.os.Parcelable {
  public static final int ACTION_OVERTYPE = 100, ACTION_COPY = 101, ACTION_PASTE = 102, ACTION_CUT = 103, ACTION_SHARE = 104, ACTION_SMART_SHARE = 105, ACTION_DRAG = 106, ACTION_ABANDON = 107, ACTION_OTHER = 108, ACTION_SELECT_ALL = 200, ACTION_RESET = 201;
  public static final int EVENT_SELECTION_STARTED = 1, EVENT_SELECTION_MODIFIED = 2, EVENT_SMART_SELECTION_SINGLE = 3, EVENT_SMART_SELECTION_MULTI = 4, EVENT_AUTO_SELECTION = 5;
  public static final int INVOCATION_UNKNOWN = 0, INVOCATION_MANUAL = 1, INVOCATION_LINK = 2;
  private final int start, end, type;
  private final String kind, result;
  private final long time = System.currentTimeMillis();
  private SelectionEvent(int start, int end, int type, String kind, String result) {
    if (end < start) throw new IllegalArgumentException("end cannot be less than start");
    this.start = start;
    this.end = end;
    this.type = type;
    this.kind = kind;
    this.result = result;
  }
  private static String kind(int count, java.util.function.IntFunction<String> of) { return count > 0 ? of.apply(0) : TextClassifier.TYPE_UNKNOWN; }
  public static SelectionEvent createSelectionStartedEvent(int invocation, int start) { return new SelectionEvent(start, start + 1, EVENT_SELECTION_STARTED, TextClassifier.TYPE_UNKNOWN, ""); }
  public static SelectionEvent createSelectionModifiedEvent(int start, int end) { return new SelectionEvent(start, end, EVENT_SELECTION_MODIFIED, TextClassifier.TYPE_UNKNOWN, ""); }
  public static SelectionEvent createSelectionModifiedEvent(int start, int end, TextClassification c) { return new SelectionEvent(start, end, EVENT_SELECTION_MODIFIED, kind(c.getEntityCount(), c::getEntity), c.getId()); }
  public static SelectionEvent createSelectionModifiedEvent(int start, int end, TextSelection s) { return new SelectionEvent(start, end, EVENT_AUTO_SELECTION, kind(s.getEntityCount(), s::getEntity), s.getId()); }
  private static int action(int v) { if (v < ACTION_OVERTYPE || v > ACTION_OTHER && v != ACTION_SELECT_ALL && v != ACTION_RESET) throw new IllegalArgumentException(v + " is not an eventType"); return v; }
  public static SelectionEvent createSelectionActionEvent(int start, int end, int action) { return new SelectionEvent(start, end, action(action), TextClassifier.TYPE_UNKNOWN, ""); }
  public static SelectionEvent createSelectionActionEvent(int start, int end, int action, TextClassification c) { return new SelectionEvent(start, end, action(action), kind(c.getEntityCount(), c::getEntity), c.getId()); }
  public int getStart() { return start; }
  public int getEnd() { return end; }
  public int getEventType() { return type; }
  public String getEntityType() { return kind; }
  public String getResultId() { return result; }
  public long getEventTime() { return time; }
  // Known once a session has taken the event.
  public String getPackageName() { return ""; }
  public String getWidgetType() { return TextClassifier.WIDGET_TYPE_UNKNOWN; }
  public String getWidgetVersion() { return null; }
  public int getInvocationMethod() { return INVOCATION_UNKNOWN; }
  public long getDurationSinceSessionStart() { return 0; }
  public long getDurationSincePreviousEvent() { return 0; }
  public int getEventIndex() { return 0; }
  public TextClassificationSessionId getSessionId() { return null; }
  public int getSmartStart() { return 0; }
  public int getSmartEnd() { return 0; }
  public static boolean isTerminal(int type) { return type >= ACTION_OVERTYPE && type <= ACTION_OTHER; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(android.os.Parcel out, int flags) { throw new UnsupportedOperationException("SelectionEvent.writeToParcel"); }
  @Override public String toString() { return "SelectionEvent {absoluteStart=" + start + ", absoluteEnd=" + end + ", eventType=" + type + ", entityType=" + kind + "}"; }
}
