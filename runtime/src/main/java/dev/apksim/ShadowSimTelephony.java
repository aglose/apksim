package dev.apksim;

import android.Manifest;
import android.net.Uri;
import android.os.Bundle;
import android.telecom.PhoneAccount;
import android.telecom.PhoneAccountHandle;
import android.telecom.TelecomManager;
import android.telephony.CarrierConfigManager;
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
import org.robolectric.shadows.ShadowCarrierConfigManager;
import org.robolectric.shadows.ShadowSubscriptionManager;
import org.robolectric.shadows.ShadowTelecomManager;
import org.robolectric.shadows.ShadowTelephonyManager;
import org.robolectric.util.ReflectionHelpers;

/**
 * Keeps apksim consistent as a phone with no SIM: TelephonyManager returns "" for getSimOperatorName(), an
 * out-of-service ServiceState, and an empty SignalStrength (unless a test explicitly set values on
 * ShadowTelephonyManager); TelecomManager.getOwnSelfManagedPhoneAccounts() returns an empty list instead of throwing.
 */
public final class ShadowSimTelephony {
  private ShadowSimTelephony() {}

  @Implements(TelephonyManager.class)
  public static class ShadowSimTelephonyManager extends ShadowTelephonyManager {
    static {
      PermissionGuards.telephonyShadowsReady();
    }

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
     * looks at its READ_PHONE_STATE flag (issue 955). Read the stored number here: flipping that flag would let a
     * concurrent permission-checked call through.
     */
    @Implementation
    @Override
    protected String getLine1Number() {
      PermissionGuards.needLine1Number();
      return ReflectionHelpers.getField(this, "line1Number");
    }

    /** Robolectric checks READ_PHONE_STATE here; the API 37 emulator does not (device-difference probe). */
    @Implementation
    @Override
    protected String getMeid() {
      return ReflectionHelpers.getField(this, "meid");
    }

    @Implementation
    @Override
    protected String getMeid(int slotIndex) {
      Map<Integer, String> bySlot = ReflectionHelpers.getStaticField(ShadowTelephonyManager.class, "slotIndexToMeid");
      return bySlot.get(slotIndex);
    }

    @Implementation
    @Override
    protected boolean isDataEnabled() {
      return ReflectionHelpers.getField(this, "dataEnabled");
    }

    @Implementation
    @Override
    protected boolean isDataConnectionAllowed() {
      return ReflectionHelpers.getField(this, "isDataConnectionAllowed");
    }

    @Implementation
    @Override
    protected boolean isDataRoamingEnabled() {
      return ReflectionHelpers.getStaticField(ShadowTelephonyManager.class, "isDataRoamingEnabled");
    }

    @Implementation
    @Override
    protected boolean isTtyModeSupported() {
      return ReflectionHelpers.getStaticField(ShadowTelephonyManager.class, "isTtyModeSupported");
    }

    /** READ_PHONE_STATE or the normal READ_BASIC_PHONE_STATE. Read the field: Robolectric checks only the former. */
    @Implementation
    @Override
    protected int getDataNetworkType() {
      PermissionGuards.needDataNetworkType();
      return ReflectionHelpers.getField(this, "dataNetworkType");
    }

    /** No permission below target 31. Read the field so this never depends on the shared READ_PHONE_STATE flag. */
    @Implementation
    @Override
    protected int getCallState() {
      PermissionGuards.needCallState();
      return ReflectionHelpers.getField(this, "callState");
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
    static {
      PermissionGuards.telephonyShadowsReady();
    }

    /** The API 37 emulator answers these without READ_PHONE_STATE; Robolectric's shadow throws. */
    @Implementation
    @Override
    protected List<SubscriptionInfo> getActiveSubscriptionInfoList() {
      RuntimeException thrown = ReflectionHelpers.getField(this, "throwException");
      if (thrown != null) throw thrown;
      return ReflectionHelpers.getStaticField(ShadowSubscriptionManager.class, "subscriptionList");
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
    static {
      PermissionGuards.telephonyShadowsReady();
    }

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

    /** CALL_PHONE or MANAGE_OWN_CALLS. Robolectric's shadow checks only CALL_PHONE. */
    @Implementation
    @Override
    protected void placeCall(Uri address, Bundle extras) {
      PermissionGuards.needAny(Manifest.permission.CALL_PHONE, Manifest.permission.MANAGE_OWN_CALLS);
      PermissionGuards.syncTelephony();
      super.placeCall(address, extras);
    }

    /** READ_PHONE_NUMBERS from target 31, else READ_PHONE_STATE. Robolectric checks only READ_PHONE_STATE. */
    @Implementation
    @Override
    protected PhoneAccount getPhoneAccount(PhoneAccountHandle handle) {
      PermissionGuards.needPhoneAccount();
      Map<?, ?> accounts = ReflectionHelpers.getStaticField(ShadowTelecomManager.class, "accounts");
      return (PhoneAccount) accounts.get(handle);
    }
  }

  @Implements(CarrierConfigManager.class)
  public static class ShadowSimCarrierConfigManager extends ShadowCarrierConfigManager {
    static {
      PermissionGuards.telephonyShadowsReady();
    }
  }
}
