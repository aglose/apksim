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
    expect(1, vm.call(phone, "getSimState", "()I")); // all SIMs absent
    Object subscriptions = service(vm, app, "telephony_subscription_service");
    expect(modems, vm.call(subscriptions, "getActiveSubscriptionInfoCountMax", "()I"));
    for (int slot : new int[]{-1, 0, 1}) {
      expect(0, vm.call(phone, "hasIccCard", "(I)Z", slot));
      boolean present = modems == 1 && slot == 0;
      expect(present ? 1 : 0, vm.call(phone, "getSimState", "(I)I", slot));
      int[] ids = (int[]) vm.call(subscriptions, "getSubscriptionIds", "(I)[I", slot);
      if (present) {
        expect(1, ids.length);
        expect(-1, ids[0]);
      } else expect(null, ids);
      expect(-1, vm.callStatic(Telephony.SUBSCRIPTIONS, "getSubscriptionId", "(I)I", slot));
    }
    expect(modems == 1, service(vm, app, "telephony_ims") != null);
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
  }

  private static Object service(Vm vm, Object app, String name) {
    return vm.call(app, "getSystemService", "(" + STRING + ")Ljava/lang/Object;", name);
  }

  private static void services(Vm vm, Object app) {
    Object telecom = service(vm, app, "telecom");
    for (String method : List.of("isInCall", "isInManagedCall", "isInExternalCall", "isTtySupported"))
      guarded(vm, telecom, 0, method, "()Z");
    for (String method : List.of("getCallCapablePhoneAccounts", "getSelfManagedPhoneAccounts"))
      guarded(vm, telecom, List.of(), method, "()Ljava/util/List;");
    Object subscriptions = service(vm, app, "telephony_subscription_service");
    guarded(vm, subscriptions, 0, "getActiveSubscriptionInfoCount", "()I");
    guarded(vm, subscriptions, List.of(), "getAllSubscriptionInfoList", "()Ljava/util/List;");
    for (String method : List.of("getActiveSubscriptionInfo", "getActiveSubscriptionInfoForSimSlotIndex"))
      guarded(vm, subscriptions, null, method, "(I)Landroid/telephony/SubscriptionInfo;", 0);
    guarded(vm, subscriptions, 0, "isActiveSubscriptionId", "(I)Z", 1);
    expect(List.of(), vm.call(subscriptions, "getActiveSubscriptionInfoList", "()Ljava/util/List;"));
    Object sms = service(vm, app, "sms");
    Object first = vm.call(sms, "getCarrierConfigValues", "()" + Extras.BUNDLE);
    vm.call(first, "putInt", "(" + STRING + "I)V", "maxMessageSize", 42);
    expect(0, vm.call(vm.call(sms, "getCarrierConfigValues", "()" + Extras.BUNDLE), "size", "()I"));
  }

  private static void euicc(Vm vm, Object app) {
    Packages.overrideFeature(vm, "android.hardware.telephony.euicc");
    Object manager = service(vm, app, "euicc");
    expect(manager, vm.call(app, "getSystemService", "(Ljava/lang/Class;)Ljava/lang/Object;", new Vm.Type(Telephony.EUICC)));
    Object card = vm.call(manager, "createForCardId", "(I)" + Telephony.EUICC, 0);
    if (card == manager) throw new AssertionError("card manager reused the default manager");
    for (Object device : List.of(manager, card)) {
      expect(0, vm.call(device, "isEnabled", "()Z"));
      expect(0, vm.call(device, "isSimPortAvailable", "(I)Z", 0));
      expect(null, vm.call(device, "getEid", "()" + STRING));
      expect(null, vm.call(device, "getEuiccInfo", "()Landroid/telephony/euicc/EuiccInfo;"));
      expect(-1L, vm.call(device, "getAvailableMemoryInBytes", "()J"));
    }

    // Use a guest receiver so the Android PendingResult carries the unavailable error.
    Object receiver = vm.construct("Ldev/apksim/manifestfixture/OtherReceiver;");
    Object filter = vm.construct(IntentFilters.TYPE, "(" + STRING + ")V", "sim.callback");
    vm.call(app, "registerReceiver", "(" + Broadcasts.TYPE + IntentFilters.TYPE + "I)" + Intents.TYPE, receiver, filter, 4);
    Object intent = vm.construct(Intents.TYPE, "(" + STRING + ")V", "sim.callback");
    Object callback = vm.callStatic(PendingIntents.TYPE, "getBroadcast",
        "(Landroid/content/Context;I" + Intents.TYPE + "I)" + PendingIntents.TYPE, app, 1, intent, 0x44000000);
    vm.call(card, "switchToSubscription", "(II" + PendingIntents.TYPE + ")V", 1, 0, callback);
    expect(0, vm.call(receiver, "getResultCode", "()I"));
    while (vm.framework.loopers.dispatchNanos(vm.framework.nowNanos(), false)) { /* deliver the callback */ }
    expect(2, vm.call(receiver, "getResultCode", "()I"));
    vm.call(card, "deleteSubscription", "(I" + PendingIntents.TYPE + ")V", 1, callback); // canceled one-shot
    vm.call(app, "unregisterReceiver", "(" + Broadcasts.TYPE + ")V", receiver);
    Packages.overrideFeature(vm, "android.hardware.telephony.euicc=false");
    expect(null, service(vm, app, "euicc"));
  }

  private static void ims(Vm vm, Object app) {
    Object service = service(vm, app, "telephony_ims");
    for (String type : List.of(Telephony.RCS, Telephony.MMTEL, Telephony.PROVISION)) {
      String getter = "get" + type.substring(type.lastIndexOf('/') + 1, type.length() - 1);
      try {
        vm.call(service, getter, "(I)" + type, -1);
        throw new AssertionError("accepted invalid subscription");
      } catch (Vm.Thrown t) {
        if (!vm.isInstance(t.value, "Ljava/lang/IllegalArgumentException;")) throw t;
      }
      Object account = vm.call(service, getter, "(I)" + type, 1);
      if (type.equals(Telephony.PROVISION)) denied(vm, account, "getProvisioningStatusForCapability", "(II)Z", 1, 0);
      else if (type.equals(Telephony.MMTEL)) denied(vm, account, "isVoWiFiSettingEnabled", "()Z");
      else denied(vm, account, "getRegistrationTransportType", "(Ljava/util/concurrent/Executor;Ljava/util/function/Consumer;)V",
          vm.call(app, "getMainExecutor", "()Ljava/util/concurrent/Executor;"), (java.util.function.Consumer<Integer>) value -> {});
    }
    Packages.overrideFeature(vm, "android.hardware.telephony.ims=false");
    expect(null, service(vm, app, "telephony_ims"));
  }

  private static void numbers(Vm vm, Object app) {
    Object service = service(vm, app, "telephony_phone_number");
    String signature = "(Ljava/util/List;" + STRING + ")" + Telephony.PARSED;
    for (Object uris : new Object[]{null, List.of()}) {
      try {
        vm.call(service, "parsePhoneNumber", signature, uris, "US");
        throw new AssertionError("accepted missing URIs");
      } catch (Vm.Thrown t) {
        if (!vm.isInstance(t.value, "Ljava/lang/IllegalArgumentException;")) throw t;
      }
    }
    Object ignored = vm.call(service, "parsePhoneNumber", signature, List.of(GuestUri.parse("content://contacts/12")), "US");
    expect(0, vm.call(ignored, "isValidPhoneNumber", "()Z"));
    expect(0, vm.call(ignored, "getErrorCode", "()I"));
    Object invalid = vm.call(service, "parsePhoneNumber", signature, List.of(GuestUri.parse("tel:12"), GuestUri.parse("tel:abc")), "US");
    expect(0, vm.call(invalid, "isValidPhoneNumber", "()Z"));
    expect(1, vm.call(invalid, "getErrorCode", "()I"));
    try {
      vm.call(invalid, "getParsedPhoneNumber", "()" + STRING);
      throw new AssertionError("invalid URI provided a number");
    } catch (Vm.Thrown t) {
      if (!vm.isInstance(t.value, "Ljava/lang/IllegalStateException;")) throw t;
    }
    Object valid = vm.call(service, "parsePhoneNumber", signature,
        List.of(GuestUri.parse("tel:+2"), GuestUri.parse("tel:12"), GuestUri.parse("tel:202-555-0100"), GuestUri.parse("tel:202-555-0101")), "US");
    expect(1, vm.call(valid, "isValidPhoneNumber", "()Z"));
    expect(0, vm.call(valid, "getErrorCode", "()I"));
    expect("+12025550100", vm.call(valid, "getParsedPhoneNumber", "()" + STRING));
    Object sip = vm.call(service, "parsePhoneNumber", signature, List.of(GuestUri.parse("sip:%2B12025550101@example.invalid")), "us");
    expect("+12025550101", vm.call(sip, "getParsedPhoneNumber", "()" + STRING));
  }

  private static void carrier(Vm vm, Object app, Object phone) {
    Object manager = service(vm, app, "carrier_config");
    String full = "()" + Extras.PERSISTABLE, sub = "(I)" + Extras.PERSISTABLE;
    String filtered = "([" + STRING + ")" + Extras.PERSISTABLE;
    String identified = "(" + Extras.PERSISTABLE + ")Z";
    String name = "carrier_name_string", applied = "carrier_config_applied_bool", version = "carrier_config_version_string";
    String[] keys = {name, "unknown", name};
    denied(vm, phone, "getCarrierConfig", full);
    denied(vm, manager, "getConfig", full);
    denied(vm, manager, "getConfigForSubId", sub, Integer.MAX_VALUE);
    expect(0, vm.call(vm.call(manager, "getConfig", filtered, (Object) keys), "size", "()I"));

    vm.framework.context.permissions.automate(STATE, true);
    Object config = vm.call(phone, "getCarrierConfig", full);
    expect(0, vm.callStatic(Telephony.CARRIER, "isConfigForIdentifiedCarrier", identified, (Object) null));
    expect(0, vm.callStatic(Telephony.CARRIER, "isConfigForIdentifiedCarrier", identified, config));
    vm.call(config, "putBoolean", "(" + STRING + "Z)V", applied, 1);
    expect(1, vm.callStatic(Telephony.CARRIER, "isConfigForIdentifiedCarrier", identified, config));
    for (Object fresh : List.of(vm.call(manager, "getConfig", full), vm.call(manager, "getConfigForSubId", sub, -1),
        vm.call(phone, "getCarrierConfig", full))) {
      expect(0, vm.call(fresh, "getBoolean", "(" + STRING + "Z)Z", applied, 1));
      expect("", vm.call(fresh, "getString", "(" + STRING + ")" + STRING, name));
    }
    expect(Map.of(name, "", applied, false, version, ""), Extras.of(vm.call(manager, "getConfig", filtered, (Object) keys)).values);
    expect(Map.of(applied, false, version, ""), Extras.of(vm.call(manager, "getConfigForSubId",
        "(I[" + STRING + ")" + Extras.PERSISTABLE, 3, new String[0])).values);
    for (String[] invalid : new String[][]{null, {null}}) {
      try {
        vm.call(manager, "getConfig", filtered, (Object) invalid);
        throw new AssertionError("accepted null config key or array");
      } catch (Vm.Thrown t) {
        if (!vm.isInstance(t.value, "Ljava/lang/NullPointerException;")) throw t;
      }
    }
    vm.framework.context.permissions.automate(STATE, false);
    denied(vm, phone, "getCarrierConfig", full);
    denied(vm, manager, "getConfig", full);
    denied(vm, manager, "getConfigForSubId", sub, -1);
    expect(0, vm.call(vm.call(manager, "getConfig", filtered, (Object) keys), "size", "()I"));
  }

  public static void main(String[] args) throws Exception {
    Vm vm = new Vm(Apk.read(Path.of("testapks/manifest-fixture/manifest-fixture.apk")).files(), "fixture");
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
      services(vm, app);
      carrier(vm, app, phone);
      euicc(vm, app);
      ims(vm, app);
      numbers(vm, app);
    }
    System.out.println("TelephonyTest: passed");
  }
}
