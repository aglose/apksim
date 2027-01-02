package android.security.keystore;

import java.security.spec.KeySpec;
import java.util.Date;

/** What is known about a key in the Android key store. Its keys are software keys here, and it says so. */
public class KeyInfo implements KeySpec {
  private final KeyGenParameterSpec spec;
  private final int size, origin;

  /** Made by the engine from what the key was made or imported with. */
  KeyInfo(KeyGenParameterSpec spec, int size, int origin) { this.spec = spec; this.size = size; this.origin = origin; }

  public String getKeystoreAlias() { return spec.getKeystoreAlias(); }
  public int getKeySize() { return size; }
  public int getOrigin() { return origin; }
  public int getPurposes() { return spec.getPurposes(); }
  public String[] getBlockModes() { return spec.getBlockModes(); }
  public String[] getDigests() { return spec.isDigestsSpecified() ? spec.getDigests() : new String[0]; }
  public String[] getEncryptionPaddings() { return spec.getEncryptionPaddings(); }
  public String[] getSignaturePaddings() { return spec.getSignaturePaddings(); }
  public Date getKeyValidityStart() { return spec.getKeyValidityStart(); }
  public Date getKeyValidityForOriginationEnd() { return spec.getKeyValidityForOriginationEnd(); }
  public Date getKeyValidityForConsumptionEnd() { return spec.getKeyValidityForConsumptionEnd(); }
  public int getRemainingUsageCount() { return spec.getMaxUsageCount(); }
  public int getSecurityLevel() { return KeyProperties.SECURITY_LEVEL_SOFTWARE; }
  @Deprecated public boolean isInsideSecureHardware() { return false; }
  public int getUserAuthenticationType() { return spec.getUserAuthenticationType(); }
  public int getUserAuthenticationValidityDurationSeconds() { return spec.getUserAuthenticationValidityDurationSeconds(); }
  public boolean isUserAuthenticationRequired() { return spec.isUserAuthenticationRequired(); }
  public boolean isUserAuthenticationRequirementEnforcedBySecureHardware() { return false; }
  public boolean isUserAuthenticationValidWhileOnBody() { return spec.isUserAuthenticationValidWhileOnBody(); }
  public boolean isInvalidatedByBiometricEnrollment() { return spec.isInvalidatedByBiometricEnrollment(); }
  public boolean isTrustedUserPresenceRequired() { return spec.isUserPresenceRequired(); }
  public boolean isUserConfirmationRequired() { return spec.isUserConfirmationRequired(); }
  public boolean isUnlockedDeviceRequired() { return spec.isUnlockedDeviceRequired(); }
}
