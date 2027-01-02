package android.content;

import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.Map;
import java.util.Set;

/** The fields an external service needs to select an endpoint and read Intent extras. */
public class Intent {
  private ComponentName component;
  private String action, pkg, type, data;
  private Set<String> categories;
  private Map<String, Object> extras;
  private int flags;

  public Intent() {}
  public Intent(String action) { this.action = action; }
  public Intent(Intent from) {
    component = from.component;
    action = from.action;
    pkg = from.pkg;
    type = from.type;
    data = from.data;
    flags = from.flags;
    if (from.categories != null) categories = new LinkedHashSet<>(from.categories);
    if (from.extras != null) extras = new LinkedHashMap<>(from.extras);
  }
  public Intent setComponent(ComponentName value) { component = value; return this; }
  public Intent setClassName(Context context, String name) { return setClassName(context.getPackageName(), name); }
  public Intent setClassName(String pkg, String name) { return setComponent(new ComponentName(pkg, name)); }
  public Intent setAction(String value) { action = value; return this; }
  public Intent setPackage(String value) { pkg = value; return this; }
  public Intent setType(String value) { type = value; data = null; return this; }
  public Intent setFlags(int value) { flags = value; return this; }
  public Intent addFlags(int value) { flags |= value; return this; }
  public Intent addCategory(String category) {
    if (categories == null) categories = new LinkedHashSet<>();
    categories.add(category);
    return this;
  }
  public boolean hasCategory(String category) { return categories != null && categories.contains(category); }
  public Intent putExtra(String name, String value) { return putRawExtra(name, value); }
  public Intent putExtra(String name, int value) { return putRawExtra(name, value); }
  public Intent putExtra(String name, long value) { return putRawExtra(name, value); }
  public Intent putExtra(String name, boolean value) { return putRawExtra(name, value); }
  public Intent putExtra(String name, byte[] value) { return putRawExtra(name, value); }
  public Intent putRawExtra(String name, Object value) {
    if (extras == null) extras = new LinkedHashMap<>();
    extras.put(name, value);
    return this;
  }
  public boolean hasExtra(String name) { return extras != null && extras.containsKey(name); }
  public String getStringExtra(String name) { return extras != null && extras.get(name) instanceof String s ? s : null; }
  public int getIntExtra(String name, int fallback) { return extras != null && extras.get(name) instanceof Number n ? n.intValue() : fallback; }
  public long getLongExtra(String name, long fallback) { return extras != null && extras.get(name) instanceof Number n ? n.longValue() : fallback; }
  public boolean getBooleanExtra(String name, boolean fallback) { return extras != null && extras.get(name) instanceof Boolean b ? b : fallback; }
  public byte[] getByteArrayExtra(String name) { return extras != null && extras.get(name) instanceof byte[] b ? b : null; }
  public Map<String, Object> rawExtras() { return extras == null ? Map.of() : Collections.unmodifiableMap(extras); }

  public ComponentName getComponent() { return component; }
  public String getAction() { return action; }
  public String getPackage() { return pkg; }
  public String getType() { return type; }
  public String getDataString() { return data; }
  public Set<String> getCategories() { return categories; }
  public int getFlags() { return flags; }

  public static Intent fromGuest(dev.apksim.art.ServicePlugins.Request request) {
    Intent intent = new Intent(request.action()).setPackage(request.pkg()).setType(request.type()).setFlags(request.flags());
    if (request.component() != null) intent.setClassName(request.component().pkg(), request.component().name());
    if (request.categories() != null) request.categories().forEach(intent::addCategory);
    intent.data = request.data();
    if (request.extras() != null && !request.extras().isEmpty()) {
      intent.extras = new LinkedHashMap<>(request.extras());
    }
    return intent;
  }
}
