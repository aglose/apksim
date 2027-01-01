package android.view.accessibility;

import android.graphics.Region;
import android.os.Parcel;
import android.os.Parcelable;
import android.view.View;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

/** The parts of a view that hand their touches to other views, as an accessibility service is told of them. */
public final class AccessibilityNodeInfo$TouchDelegateInfo implements Parcelable {
  private final List<Region> regions = new ArrayList<>();

  public AccessibilityNodeInfo$TouchDelegateInfo(Map<Region, View> map) {
    if (map.isEmpty() || map.containsKey(null) || map.containsValue(null)) throw new IllegalArgumentException("targetMap is empty or has a null");
    regions.addAll(map.keySet());
  }
  private AccessibilityNodeInfo$TouchDelegateInfo(Parcel p) {
    for (int n = p.readInt(); n > 0; n--) regions.add(Region.CREATOR.createFromParcel(p));
  }
  public int getRegionCount() { return regions.size(); }
  public Region getRegionAt(int i) { return i < 0 || i >= regions.size() ? null : regions.get(i); }
  /** Only a connected accessibility service can look a view up by its region, and there is none here. */
  public AccessibilityNodeInfo getTargetForRegion(Region r) { return null; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel p, int flags) {
    p.writeInt(regions.size());
    for (Region r : regions) r.writeToParcel(p, flags);
  }
  public static final Creator<AccessibilityNodeInfo$TouchDelegateInfo> CREATOR = new Creator<>() {
    @Override public AccessibilityNodeInfo$TouchDelegateInfo createFromParcel(Parcel p) { return new AccessibilityNodeInfo$TouchDelegateInfo(p); }
    @Override public AccessibilityNodeInfo$TouchDelegateInfo[] newArray(int n) { return new AccessibilityNodeInfo$TouchDelegateInfo[n]; }
  };
}
