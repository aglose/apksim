package dev.apksim.art;

import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/** A phone without a SIM still has a modem. Grants follow the caller, including on a cached manager. */
public final class TelephonyTest {
  private static final String STATE = "android.permission.READ_PHONE_STATE";
  private static final String STRING = "Ljava/lang/String;";

  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static void denied(Vm vm, Object phone, String method, String signature, Object... args) {
    try {
      vm.call(phone, method, signature, args);
      throw new AssertionError(method + " unexpectedly allowed");
    } catch (Vm.Thrown t) {
      if (!vm.isInstance(t.value, "Ljava/lang/SecurityException;")) throw t;
    }
  }

  private static void hardware(Vm vm, Object app, Object phone, int modems) {
    for (String method : List.of("getPhoneCount", "getActiveModemCount", "getSupportedModemCount"))
      expect(modems, vm.call(phone, method, "()I"));
    expect(modems == 0 ? 0 : 1, vm.call(phone, "getPhoneType", "()I")); // NONE or GSM
    for (String method : List.of("isDataCapable", "isVoiceCapable", "isDeviceVoiceCapable", "isSmsCapable", "isDeviceSmsCapable"))
      expect(modems == 0 ? 0 : 1, vm.call(phone, method, "()Z"));
    expect(modems == 1, Packages.features(vm).contains("android.hardware.telephony"));
    // A modem does not imply an eUICC. API 37 knows the service name even when there is no manager.
    Vm.Type euicc = new Vm.Type("Landroid/telephony/euicc/EuiccManager;");
    expect("euicc", vm.call(app, "getSystemServiceName", "(Ljava/lang/Class;)" + STRING, euicc));
    expect(null, vm.call(app, "getSystemService", "(Ljava/lang/Class;)Ljava/lang/Object;", euicc));
    expect(null, vm.call(app, "getSystemService", "(" + STRING + ")Ljava/lang/Object;", "euicc"));
    Object packages = vm.call(app, "getPackageManager", "()" + Packages.PM);
    for (String feature : List.of("android.hardware.telephony.euicc", "android.hardware.telephony.euicc.mep"))
      expect(0, vm.call(packages, "hasSystemFeature", "(" + STRING + ")Z", feature));
    expect(-1, vm.call(phone, "getCardIdForDefaultEuicc", "()I")); // UNSUPPORTED_CARD_ID
    expect(0, vm.call(phone, "hasIccCard", "()Z"));
    expect(-1, vm.call(phone, "getSubscriptionId", "()I"));
    expect(0, vm.call(phone, "isDataConnectionAllowed", "()Z"));
  }

  /** Check the same call before grant, after grant and after revocation. */
  private static void guarded(Vm vm, Object phone, Object want, String method, String signature, Object... args) {
    Permissions permissions = vm.framework.context.permissions;
    denied(vm, phone, method, signature, args);
    permissions.automate(STATE, true);
    Object got = vm.call(phone, method, signature, args);
    if (!Objects.equals(want, got)) throw new AssertionError(method + ": expected " + want + ", got " + got);
    permissions.automate(STATE, false);
    denied(vm, phone, method, signature, args);
  }

  private static void phoneState(Vm vm, Object phone) {
    for (String method : List.of("getDeviceSoftwareVersion", "getGroupIdLevel1", "getVoiceMailNumber", "getVoiceMailAlphaTag",
        "getVisualVoicemailPackageName"))
      guarded(vm, phone, null, method, "()" + STRING);
    vm.framework.context.permissions.automate(STATE, true);
    for (String method : List.of("getDeviceId", "getImei", "getPrimaryImei", "getSimSerialNumber", "getSubscriberId",
        "getNai", "getManualNetworkSelectionPlmn")) denied(vm, phone, method, "()" + STRING);
    for (String method : List.of("getDeviceId", "getImei")) denied(vm, phone, method, "(I)" + STRING, 0);
    for (String method : List.of("getNetworkSelectionMode", "getCurrentTtyMode", "getCallComposerStatus"))
      denied(vm, phone, method, "()I");
    denied(vm, phone, "getCellLocation", "()Landroid/telephony/CellLocation;");
    denied(vm, phone, "getPhoneAccountHandle", "()Landroid/telecom/PhoneAccountHandle;");
    denied(vm, phone, "getSupportedRadioAccessFamily", "()J");
    denied(vm, phone, "isManualNetworkSelectionAllowed", "()Z");
    vm.framework.context.permissions.automate(STATE, false);
    guarded(vm, phone, null, "getForbiddenPlmns", "()[" + STRING);
    guarded(vm, phone, 1, "isMultiSimSupported", "()I"); // MULTISIM_NOT_SUPPORTED_BY_HARDWARE
    guarded(vm, phone, Integer.MAX_VALUE, "getPreferredOpportunisticDataSubscription", "()I");
    guarded(vm, phone, Map.of(), "getEmergencyNumberList", "()Ljava/util/Map;");
    guarded(vm, phone, Map.of(), "getEmergencyNumberList", "(I)Ljava/util/Map;", 1);
    guarded(vm, phone, List.of(), "getUiccCardsInfo", "()Ljava/util/List;");

    denied(vm, phone, "getCarrierConfig", "()" + Extras.PERSISTABLE);
    vm.framework.context.permissions.automate(STATE, true);
    Object config = vm.call(phone, "getCarrierConfig", "()" + Extras.PERSISTABLE);
    vm.call(config, "putInt", "(" + STRING + "I)V", "key", 42);
    Object fresh = vm.call(phone, "getCarrierConfig", "()" + Extras.PERSISTABLE);
    expect(0, vm.call(fresh, "size", "()I"));
    vm.framework.context.permissions.automate(STATE, false);
    denied(vm, phone, "getCarrierConfig", "()" + Extras.PERSISTABLE);
  }

  public static void main(String[] args) throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      vm.networkAllowed = vm.network = false;
      Path tests = Path.of("testapks/manifest-fixture/manifest-fixture-test.apk");
      vm.instrumentation = new InstrumentationApi(vm, tests, "en-US", Apk.read(tests).manifest(), Map.of());
      Object app = vm.allocate("Landroid/content/Context;");
      Object phone = vm.call(app, "getSystemService", "(" + STRING + ")Ljava/lang/Object;", "phone");
      hardware(vm, app, phone, 1);
      vm.framework.device("tv");
      hardware(vm, app, phone, 0);
      vm.framework.device("foldable");
      hardware(vm, app, phone, 1);
      expect("-1", vm.call(phone, "getNetworkSpecifier", "()" + STRING));
      expect(-1, vm.call(phone, "getCarrierIdFromSimMccMnc", "()I"));
      expect(List.of(), vm.call(phone, "getEquivalentHomePlmns", "()Ljava/util/List;"));
      phoneState(vm, phone);
    }
    System.out.println("TelephonyTest: passed");
  }
}
