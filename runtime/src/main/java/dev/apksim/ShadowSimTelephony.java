package dev.apksim;

import android.Manifest;
import android.telecom.PhoneAccountHandle;
import android.telecom.TelecomManager;
import android.telephony.CellInfo;
import android.telephony.CellLocation;
import android.telephony.ServiceState;
import android.telephony.SignalStrength;
import android.telephony.SubscriptionInfo;
import android.telephony.SubscriptionManager;
import android.telephony.TelephonyManager;
import android.telephony.UiccCardInfo;
import android.telephony.emergency.EmergencyNumber;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowSubscriptionManager;
import org.robolectric.shadows.ShadowTelecomManager;
import org.robolectric.shadows.ShadowTelephonyManager;

/**
 * Keeps apksim consistent as a phone with no SIM: TelephonyManager returns "" for getSimOperatorName(), an
 * out-of-service ServiceState, and an empty SignalStrength (unless a test explicitly set values on
 * ShadowTelephonyManager); TelecomManager.getOwnSelfManagedPhoneAccounts() returns an empty list instead of throwing.
 */
public final class ShadowSimTelephony {
  private ShadowSimTelephony() {}

  @Implements(TelephonyManager.class)
  public static class ShadowSimTelephonyManager extends ShadowTelephonyManager {
    @Implementation
    @Override
    protected String getSimOperatorName() {
      String name = super.getSimOperatorName();
      return name != null ? name : "";
    }

    @Implementation
    @Override
    protected ServiceState getServiceState() {
      ServiceState state = super.getServiceState();
      if (state != null) return state;
      ServiceState out = new ServiceState();
      out.setStateOutOfService();
      return out;
    }

    @Implementation
    @Override
    protected ServiceState getServiceState(int includeLocationData) {
      ServiceState state = super.getServiceState(includeLocationData);
      if (state != null) return state;
      ServiceState out = new ServiceState();
      out.setStateOutOfService();
      return out;
    }

    @Implementation
    @Override
    protected SignalStrength getSignalStrength() {
      SignalStrength strength = super.getSignalStrength();
      return strength != null ? strength : new SignalStrength();
    }

    /**
     * A device wants READ_PHONE_NUMBERS (READ_SMS, or READ_PHONE_STATE below target 30). Robolectric's shadow only
     * looks at its READ_PHONE_STATE flag (issue 955).
     */
    @Implementation
    @Override
    protected String getLine1Number() {
      PermissionGuards.needLine1Number();
      boolean phoneState = PermissionGuards.granted(Manifest.permission.READ_PHONE_STATE);
      setReadPhoneStatePermission(true);
      try {
        return super.getLine1Number();
      } finally {
        setReadPhoneStatePermission(phoneState);
      }
    }

    /** Robolectric checks READ_PHONE_STATE here; the API 37 emulator does not (device-difference probe). */
    private void withoutPhoneStateCheck(Runnable body) {
      setReadPhoneStatePermission(true);
      try {
        body.run();
      } finally {
        PermissionGuards.syncTelephony();
      }
    }

    @Implementation
    @Override
    protected String getMeid() {
      final String[] out = new String[1];
      withoutPhoneStateCheck(() -> out[0] = super.getMeid());
      return out[0];
    }

    @Implementation
    @Override
    protected String getMeid(int slotIndex) {
      final String[] out = new String[1];
      withoutPhoneStateCheck(() -> out[0] = super.getMeid(slotIndex));
      return out[0];
    }

    @Implementation
    @Override
    protected boolean isDataEnabled() {
      final boolean[] out = new boolean[1];
      withoutPhoneStateCheck(() -> out[0] = super.isDataEnabled());
      return out[0];
    }

    @Implementation
    @Override
    protected boolean isDataConnectionAllowed() {
      final boolean[] out = new boolean[1];
      withoutPhoneStateCheck(() -> out[0] = super.isDataConnectionAllowed());
      return out[0];
    }

    @Implementation
    @Override
    protected boolean isDataRoamingEnabled() {
      final boolean[] out = new boolean[1];
      withoutPhoneStateCheck(() -> out[0] = super.isDataRoamingEnabled());
      return out[0];
    }

    @Implementation
    @Override
    protected boolean isTtyModeSupported() {
      final boolean[] out = new boolean[1];
      withoutPhoneStateCheck(() -> out[0] = super.isTtyModeSupported());
      return out[0];
    }

    /** Device checks Robolectric's shadow skips (issue 955). */
    @Implementation
    @Override
    protected List<CellInfo> getAllCellInfo() {
      PermissionGuards.need(Manifest.permission.READ_PHONE_STATE);
      return super.getAllCellInfo();
    }

    @Implementation
    @Override
    protected CellLocation getCellLocation() {
      PermissionGuards.need(Manifest.permission.READ_PHONE_STATE);
      return super.getCellLocation();
    }

    @Implementation
    @Override
    protected Map<Integer, List<EmergencyNumber>> getEmergencyNumberList() {
      PermissionGuards.need(Manifest.permission.READ_PHONE_STATE);
      return super.getEmergencyNumberList();
    }

    @Implementation
    @Override
    @SuppressWarnings("unchecked")
    protected List<UiccCardInfo> getUiccCardsInfo() {
      PermissionGuards.need(Manifest.permission.READ_PHONE_STATE);
      return (List<UiccCardInfo>) (List<?>) super.getUiccCardsInfo();
    }

    @Implementation
    @Override
    protected int getPreferredOpportunisticDataSubscription() {
      PermissionGuards.need(Manifest.permission.READ_PHONE_STATE);
      return super.getPreferredOpportunisticDataSubscription();
    }

    @Implementation
    protected String[] getForbiddenPlmns() {
      PermissionGuards.need(Manifest.permission.READ_PHONE_STATE);
      return null;
    }

    @Implementation
    protected int getCurrentTtyMode() {
      PermissionGuards.need(Manifest.permission.READ_PHONE_STATE);
      return 0;
    }

    @Implementation
    protected int isMultiSimSupported() {
      PermissionGuards.need(Manifest.permission.READ_PHONE_STATE);
      return TelephonyManager.MULTISIM_NOT_SUPPORTED_BY_HARDWARE;
    }

    @Implementation
    protected String getManualNetworkSelectionPlmn() {
      PermissionGuards.need(Manifest.permission.READ_PHONE_STATE);
      return "";
    }

    @Implementation
    protected int getNetworkSelectionMode() {
      PermissionGuards.need(Manifest.permission.READ_PHONE_STATE);
      return 0;
    }

    @Implementation
    protected PhoneAccountHandle getPhoneAccountHandle() {
      PermissionGuards.need(Manifest.permission.READ_PHONE_STATE);
      return null;
    }

    @Implementation
    protected long getSupportedRadioAccessFamily() {
      PermissionGuards.need(Manifest.permission.READ_PHONE_STATE);
      return 0;
    }

    @Implementation
    protected boolean isManualNetworkSelectionAllowed() {
      PermissionGuards.need(Manifest.permission.READ_PHONE_STATE);
      return true;
    }
  }

  @Implements(SubscriptionManager.class)
  public static class ShadowSimSubscriptionManager extends ShadowSubscriptionManager {
    /** The API 37 emulator answers these without READ_PHONE_STATE; Robolectric's shadow throws. */
    @Implementation
    @Override
    protected List<SubscriptionInfo> getActiveSubscriptionInfoList() {
      setReadPhoneStatePermission(true);
      try {
        return super.getActiveSubscriptionInfoList();
      } finally {
        PermissionGuards.syncTelephony();
      }
    }

    @Implementation
    @Override
    protected int getActiveSubscriptionInfoCountMax() {
      // The API 37 emulator answers this without READ_PHONE_STATE. Robolectric's default is 0 (no SIM).
      return 0;
    }
  }

  @Implements(TelecomManager.class)
  public static class ShadowSimTelecomManager extends ShadowTelecomManager {
    private List<PhoneAccountHandle> selfManaged() {
      List<PhoneAccountHandle> accounts = super.getSelfManagedPhoneAccounts();
      return accounts != null ? accounts : Collections.emptyList();
    }

    @Implementation
    protected List<PhoneAccountHandle> getOwnSelfManagedPhoneAccounts() {
      PermissionGuards.need(Manifest.permission.MANAGE_OWN_CALLS);
      return selfManaged();
    }

    /** Robolectric's shadow answers these without the READ_PHONE_STATE check a device makes (issue 955). */
    @Implementation
    @Override
    public List<PhoneAccountHandle> getSelfManagedPhoneAccounts() {
      PermissionGuards.need(Manifest.permission.READ_PHONE_STATE);
      return selfManaged();
    }

    @Implementation
    @Override
    protected boolean isInCall() {
      PermissionGuards.need(Manifest.permission.READ_PHONE_STATE);
      return super.isInCall();
    }

    @Implementation
    protected boolean isInManagedCall() {
      PermissionGuards.need(Manifest.permission.READ_PHONE_STATE);
      return super.isInCall();
    }

    @Implementation
    protected boolean isInExternalCall() {
      PermissionGuards.need(Manifest.permission.READ_PHONE_STATE);
      return false;
    }

    @Implementation
    @Override
    public PhoneAccountHandle getUserSelectedOutgoingPhoneAccount() {
      PermissionGuards.need(Manifest.permission.READ_PHONE_STATE);
      return super.getUserSelectedOutgoingPhoneAccount();
    }
  }
}
