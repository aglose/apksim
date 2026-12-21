package dev.apksim;

import android.telecom.PhoneAccountHandle;
import android.telecom.TelecomManager;
import android.telephony.ServiceState;
import android.telephony.SignalStrength;
import android.telephony.TelephonyManager;
import java.util.Collections;
import java.util.List;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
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
  }

  @Implements(TelecomManager.class)
  public static class ShadowSimTelecomManager extends ShadowTelecomManager {
    @Implementation
    protected List<PhoneAccountHandle> getOwnSelfManagedPhoneAccounts() {
      List<PhoneAccountHandle> accounts = getSelfManagedPhoneAccounts();
      return accounts != null ? accounts : Collections.emptyList();
    }
  }
}
