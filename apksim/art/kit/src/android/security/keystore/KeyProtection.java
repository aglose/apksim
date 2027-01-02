package android.security.keystore;

import java.security.KeyStore;
import java.util.Arrays;
import java.util.Collections;
import java.util.Date;
import java.util.LinkedHashSet;
import java.util.Set;

/** What a key put into the Android key store may be used for. */
public final class KeyProtection implements KeyStore.ProtectionParameter {
  private final int purposes, authenticationTimeout, authenticationType;
  private final Date keyValidityStart;
  private final Date keyValidityForOriginationEnd;
  private final Date keyValidityForConsumptionEnd;
  private final String[] digests;
  private final Set<String> mgf1Digests;
  private final String[] encryptionPaddings;
  private final String[] signaturePaddings;
  private final String[] blockModes;
  private final boolean randomizedEncryptionRequired;
  private final boolean userAuthenticationRequired;
  private final int maxUsageCount;
  private final boolean userAuthenticationValidWhileOnBody;
  private final boolean invalidatedByBiometricEnrollment;
  private final boolean userPresenceRequired;
  private final boolean userConfirmationRequired;
  private final boolean unlockedDeviceRequired;

  private KeyProtection(Builder b) {
    purposes = b.purposes;
    authenticationTimeout = b.authenticationTimeout;
    authenticationType = b.authenticationType;
    keyValidityStart = b.keyValidityStart;
    keyValidityForOriginationEnd = b.keyValidityForOriginationEnd;
    keyValidityForConsumptionEnd = b.keyValidityForConsumptionEnd;
    digests = b.digests;
    mgf1Digests = b.mgf1Digests;
    encryptionPaddings = b.encryptionPaddings;
    signaturePaddings = b.signaturePaddings;
    blockModes = b.blockModes;
    randomizedEncryptionRequired = b.randomizedEncryptionRequired;
    userAuthenticationRequired = b.userAuthenticationRequired;
    maxUsageCount = b.maxUsageCount;
    userAuthenticationValidWhileOnBody = b.userAuthenticationValidWhileOnBody;
    invalidatedByBiometricEnrollment = b.invalidatedByBiometricEnrollment;
    userPresenceRequired = b.userPresenceRequired;
    userConfirmationRequired = b.userConfirmationRequired;
    unlockedDeviceRequired = b.unlockedDeviceRequired;
  }

  public int getPurposes() { return purposes; }
  public int getUserAuthenticationValidityDurationSeconds() { return authenticationTimeout; }
  public int getUserAuthenticationType() { return authenticationType; }
  public boolean isDigestsSpecified() { return digests != null; }
  public Date getKeyValidityStart() { return keyValidityStart == null ? null : new Date(keyValidityStart.getTime()); }
  public Date getKeyValidityForOriginationEnd() { return keyValidityForOriginationEnd == null ? null : new Date(keyValidityForOriginationEnd.getTime()); }
  public Date getKeyValidityForConsumptionEnd() { return keyValidityForConsumptionEnd == null ? null : new Date(keyValidityForConsumptionEnd.getTime()); }
  public boolean isMgf1DigestsSpecified() { return !mgf1Digests.isEmpty(); }
  public Set<String> getMgf1Digests() {
    if (mgf1Digests.isEmpty()) throw new IllegalStateException("Mask generation function (MGF) not specified");
    return mgf1Digests;
  }
  public String[] getDigests() {
    if (digests == null) throw new IllegalStateException("Digests not specified");
    return digests.clone();
  }
  public String[] getEncryptionPaddings() { return encryptionPaddings == null ? null : encryptionPaddings.clone(); }
  public String[] getSignaturePaddings() { return signaturePaddings == null ? null : signaturePaddings.clone(); }
  public String[] getBlockModes() { return blockModes == null ? null : blockModes.clone(); }
  public boolean isRandomizedEncryptionRequired() { return randomizedEncryptionRequired; }
  public boolean isUserAuthenticationRequired() { return userAuthenticationRequired; }
  public int getMaxUsageCount() { return maxUsageCount; }
  public boolean isUserAuthenticationValidWhileOnBody() { return userAuthenticationValidWhileOnBody; }
  public boolean isInvalidatedByBiometricEnrollment() { return invalidatedByBiometricEnrollment; }
  public boolean isUserPresenceRequired() { return userPresenceRequired; }
  public boolean isUserConfirmationRequired() { return userConfirmationRequired; }
  public boolean isUnlockedDeviceRequired() { return unlockedDeviceRequired; }

  public static final class Builder {
    private final int purposes;
    private int authenticationTimeout, authenticationType = KeyProperties.AUTH_BIOMETRIC_STRONG;
    private Date keyValidityStart = null;
    private Date keyValidityForOriginationEnd = null;
    private Date keyValidityForConsumptionEnd = null;
    private String[] digests = null;
    private Set<String> mgf1Digests = Collections.emptySet();
    private String[] encryptionPaddings = new String[0];
    private String[] signaturePaddings = new String[0];
    private String[] blockModes = new String[0];
    private boolean randomizedEncryptionRequired = true;
    private boolean userAuthenticationRequired = false;
    private int maxUsageCount = KeyProperties.UNRESTRICTED_USAGE_COUNT;
    private boolean userAuthenticationValidWhileOnBody = false;
    private boolean invalidatedByBiometricEnrollment = true;
    private boolean userPresenceRequired = false;
    private boolean userConfirmationRequired = false;
    private boolean unlockedDeviceRequired = false;

    public Builder(int purposes) { this.purposes = purposes; }
    public Builder setKeyValidityStart(Date value) { keyValidityStart = value == null ? null : new Date(value.getTime()); return this; }
    public Builder setKeyValidityForOriginationEnd(Date value) { keyValidityForOriginationEnd = value == null ? null : new Date(value.getTime()); return this; }
    public Builder setKeyValidityForConsumptionEnd(Date value) { keyValidityForConsumptionEnd = value == null ? null : new Date(value.getTime()); return this; }
    public Builder setDigests(String... values) { digests = values == null ? new String[0] : values.clone(); return this; }
    public Builder setEncryptionPaddings(String... values) { encryptionPaddings = values == null ? new String[0] : values.clone(); return this; }
    public Builder setSignaturePaddings(String... values) { signaturePaddings = values == null ? new String[0] : values.clone(); return this; }
    public Builder setBlockModes(String... values) { blockModes = values == null ? new String[0] : values.clone(); return this; }
    public Builder setRandomizedEncryptionRequired(boolean value) { randomizedEncryptionRequired = value; return this; }
    public Builder setUserAuthenticationRequired(boolean value) { userAuthenticationRequired = value; return this; }
    public Builder setMaxUsageCount(int value) { maxUsageCount = value; return this; }
    public Builder setUserAuthenticationValidWhileOnBody(boolean value) { userAuthenticationValidWhileOnBody = value; return this; }
    public Builder setInvalidatedByBiometricEnrollment(boolean value) { invalidatedByBiometricEnrollment = value; return this; }
    public Builder setUserPresenceRequired(boolean value) { userPresenceRequired = value; return this; }
    public Builder setUserConfirmationRequired(boolean value) { userConfirmationRequired = value; return this; }
    public Builder setUnlockedDeviceRequired(boolean value) { unlockedDeviceRequired = value; return this; }
    public Builder setMgf1Digests(String... values) { mgf1Digests = Collections.unmodifiableSet(new LinkedHashSet<>(Arrays.asList(values))); return this; }
    public Builder setKeyValidityEnd(Date end) { setKeyValidityForOriginationEnd(end); return setKeyValidityForConsumptionEnd(end); }
    @Deprecated public Builder setUserAuthenticationValidityDurationSeconds(int seconds) {
      if (seconds < -1) throw new IllegalArgumentException("seconds must be -1 or larger");
      return seconds == -1 ? setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
          : setUserAuthenticationParameters(seconds, KeyProperties.AUTH_DEVICE_CREDENTIAL | KeyProperties.AUTH_BIOMETRIC_STRONG);
    }
    public Builder setUserAuthenticationParameters(int timeout, int type) {
      if (timeout < 0) throw new IllegalArgumentException("timeout must be 0 or larger");
      authenticationTimeout = timeout;
      authenticationType = type;
      return this;
    }
    public KeyProtection build() { return new KeyProtection(this); }
  }
}
