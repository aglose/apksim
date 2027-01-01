package android.app;

import android.os.Bundle;

/** How a broadcast is queued and what its receivers learn of the sender. */
public class BroadcastOptions {
  public static final int DEFERRAL_POLICY_DEFAULT = 0, DEFERRAL_POLICY_NONE = 1, DEFERRAL_POLICY_UNTIL_ACTIVE = 2,
      DELIVERY_GROUP_POLICY_ALL = 0, DELIVERY_GROUP_POLICY_MOST_RECENT = 1;
  private boolean share;
  private int group, deferral;
  private String key;

  BroadcastOptions() {}
  public static BroadcastOptions makeBasic() { return new BroadcastOptions(); }
  public static BroadcastOptions fromBundle(Bundle from) {
    BroadcastOptions out = new BroadcastOptions();
    out.share = from.getBoolean("android:broadcast.shareIdentity");
    out.group = from.getInt("android:broadcast.deliveryGroupPolicy");
    out.key = from.getString("android:broadcast.deliveryGroupKey");
    out.deferral = from.getInt("android:broadcast.deferralPolicy");
    return out;
  }
  public Bundle toBundle() {
    Bundle out = new Bundle();
    if (share) out.putBoolean("android:broadcast.shareIdentity", true);
    if (group != 0) out.putInt("android:broadcast.deliveryGroupPolicy", group);
    if (key != null) out.putString("android:broadcast.deliveryGroupKey", key);
    if (deferral != 0) out.putInt("android:broadcast.deferralPolicy", deferral);
    return out.isEmpty() ? null : out;
  }

  public BroadcastOptions setShareIdentityEnabled(boolean to) { share = to; return this; }
  public boolean isShareIdentityEnabled() { return share; }
  public BroadcastOptions setDeferralPolicy(int to) { deferral = to; return this; }
  public int getDeferralPolicy() { return deferral; }
  public void clearDeferralPolicy() { deferral = DEFERRAL_POLICY_DEFAULT; }
  public BroadcastOptions setDeliveryGroupPolicy(int to) { group = to; return this; }
  public int getDeliveryGroupPolicy() { return group; }
  public void clearDeliveryGroupPolicy() { group = DELIVERY_GROUP_POLICY_ALL; }
  public BroadcastOptions setDeliveryGroupMatchingKey(String space, String key) {
    if (space.contains(":") || key.contains(":")) throw new IllegalArgumentException("namespace and key must not contain ':'");
    this.key = space + ":" + key;
    return this;
  }
  public String getDeliveryGroupMatchingKey() { return key; }
  public void clearDeliveryGroupMatchingKey() { key = null; }
}
