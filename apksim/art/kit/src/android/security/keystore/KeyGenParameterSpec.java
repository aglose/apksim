package android.security.keystore;

import java.math.BigInteger;
import java.security.spec.AlgorithmParameterSpec;
import java.util.Arrays;
import java.util.Collections;
import java.util.Date;
import java.util.LinkedHashSet;
import java.util.Set;
import javax.security.auth.x500.X500Principal;

/** What a key made in the Android key store may be used for. */
public final class KeyGenParameterSpec implements AlgorithmParameterSpec {
  private final String alias;
  private final int purposes, authenticationTimeout, authenticationType;
  private final int keySize;
  private final AlgorithmParameterSpec algorithmParameterSpec;
  private final X500Principal certificateSubject;
  private final BigInteger certificateSerialNumber;
  private final Date certificateNotBefore;
  private final Date certificateNotAfter;
  private final byte[] attestationChallenge;
  private final boolean devicePropertiesAttestationIncluded;
  private final boolean strongBoxBacked;
  private final String attestKeyAlias;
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

  private KeyGenParameterSpec(Builder b) {
    alias = b.alias;
    purposes = b.purposes;
    authenticationTimeout = b.authenticationTimeout;
    authenticationType = b.authenticationType;
    keySize = b.keySize;
    algorithmParameterSpec = b.algorithmParameterSpec;
    certificateSubject = b.certificateSubject;
    certificateSerialNumber = b.certificateSerialNumber;
    certificateNotBefore = b.certificateNotBefore;
    certificateNotAfter = b.certificateNotAfter;
    attestationChallenge = b.attestationChallenge;
    devicePropertiesAttestationIncluded = b.devicePropertiesAttestationIncluded;
    strongBoxBacked = b.strongBoxBacked;
    attestKeyAlias = b.attestKeyAlias;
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

  public String getKeystoreAlias() { return alias; }
  public int getPurposes() { return purposes; }
  public int getUserAuthenticationValidityDurationSeconds() { return authenticationTimeout; }
  public int getUserAuthenticationType() { return authenticationType; }
  public boolean isDigestsSpecified() { return digests != null; }
  public int getKeySize() { return keySize; }
  public AlgorithmParameterSpec getAlgorithmParameterSpec() { return algorithmParameterSpec; }
  public X500Principal getCertificateSubject() { return certificateSubject; }
  public BigInteger getCertificateSerialNumber() { return certificateSerialNumber; }
  public Date getCertificateNotBefore() { return certificateNotBefore == null ? null : new Date(certificateNotBefore.getTime()); }
  public Date getCertificateNotAfter() { return certificateNotAfter == null ? null : new Date(certificateNotAfter.getTime()); }
  public byte[] getAttestationChallenge() { return attestationChallenge == null ? null : attestationChallenge.clone(); }
  public boolean isDevicePropertiesAttestationIncluded() { return devicePropertiesAttestationIncluded; }
  public boolean isStrongBoxBacked() { return strongBoxBacked; }
  public String getAttestKeyAlias() { return attestKeyAlias; }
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
    private final String alias;
    private final int purposes;
    private int authenticationTimeout, authenticationType = KeyProperties.AUTH_BIOMETRIC_STRONG;
    private int keySize = -1;
    private AlgorithmParameterSpec algorithmParameterSpec = null;
    private X500Principal certificateSubject = new X500Principal("CN=fake");
    private BigInteger certificateSerialNumber = BigInteger.ONE;
    private Date certificateNotBefore = new Date(0);
    private Date certificateNotAfter = new Date(2461449600000L);
    private byte[] attestationChallenge = null;
    private boolean devicePropertiesAttestationIncluded = false;
    private boolean strongBoxBacked = false;
    private String attestKeyAlias = null;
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

    public Builder(String keystoreAlias, int purposes) {
      if (keystoreAlias == null) throw new NullPointerException("keystoreAlias == null");
      if (keystoreAlias.isEmpty()) throw new IllegalArgumentException("keystoreAlias must not be empty");
      alias = keystoreAlias;
      this.purposes = purposes;
    }
    public Builder setKeySize(int keySize) {
      if (keySize < 0) throw new IllegalArgumentException("keySize < 0");
      this.keySize = keySize;
      return this;
    }
    public Builder setAlgorithmParameterSpec(AlgorithmParameterSpec value) {
      if (value == null) throw new NullPointerException("algorithmParameterSpec == null");
      algorithmParameterSpec = value;
      return this;
    }
    public Builder setCertificateSubject(X500Principal value) {
      if (value == null) throw new NullPointerException("certificateSubject == null");
      certificateSubject = value;
      return this;
    }
    public Builder setCertificateSerialNumber(BigInteger value) {
      if (value == null) throw new NullPointerException("certificateSerialNumber == null");
      certificateSerialNumber = value;
      return this;
    }
    public Builder setCertificateNotBefore(Date value) {
      if (value == null) throw new NullPointerException("certificateNotBefore == null");
      certificateNotBefore = new Date(value.getTime());
      return this;
    }
    public Builder setCertificateNotAfter(Date value) {
      if (value == null) throw new NullPointerException("certificateNotAfter == null");
      certificateNotAfter = new Date(value.getTime());
      return this;
    }
    public Builder setAttestationChallenge(byte[] value) { attestationChallenge = value == null ? null : value.clone(); return this; }
    public Builder setDevicePropertiesAttestationIncluded(boolean value) { devicePropertiesAttestationIncluded = value; return this; }
    public Builder setIsStrongBoxBacked(boolean value) { strongBoxBacked = value; return this; }
    public Builder setAttestKeyAlias(String value) { attestKeyAlias = value; return this; }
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
    public KeyGenParameterSpec build() { return new KeyGenParameterSpec(this); }
  }
}
