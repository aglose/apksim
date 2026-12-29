package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;

/** The simulated phone has no subscription. Check permissions on every query, including
 * on a previously acquired manager. No getter may grant another thread temporary access. */
final class Telephony {
  static final String PHONE = "Landroid/telephony/TelephonyManager;", TELECOM = "Landroid/telecom/TelecomManager;";
  static final String ACCOUNT = "Landroid/telecom/PhoneAccount;", ACCOUNT_BUILDER = "Landroid/telecom/PhoneAccount$Builder;";
  static final String CARRIER = "Landroid/telephony/CarrierConfigManager;", SUBSCRIPTIONS = "Landroid/telephony/SubscriptionManager;";
  static final String EUICC = "Landroid/telephony/euicc/EuiccManager;";
  static final String NUMBER = "Landroid/telephony/PhoneNumberManager;", PARSED = "Landroid/telephony/ParsedPhoneNumber;";
  private static final String IMS_PACKAGE = "Landroid/telephony/ims/", S = "Ljava/lang/String;";
  static final String IMS = IMS_PACKAGE + "ImsManager;", RCS = IMS_PACKAGE + "ImsRcsManager;",
      MMTEL = IMS_PACKAGE + "ImsMmTelManager;", PROVISION = IMS_PACKAGE + "ProvisioningManager;";
  private static final String RADIO = "android.hardware.telephony";
  private static final Set<String> MODEM = Set.of(RADIO, RADIO + ".gsm", RADIO + ".calling", RADIO + ".data",
      RADIO + ".messaging", RADIO + ".radio.access", RADIO + ".subscription", RADIO + ".ims");
  private static final String APPLIED = "carrier_config_applied_bool", VERSION = "carrier_config_version_string";
  private static final Map<String, Object> DEFAULTS = Map.of(
      APPLIED, false, VERSION, "", "carrier_name_string", "", "carrier_name_override_bool", false,
      "carrier_volte_available_bool", false, "carrier_vt_available_bool", false,
      "carrier_wfc_ims_available_bool", false, "carrier_default_data_roaming_enabled_bool", false);
  private static final String STATE = "READ_PHONE_STATE";
  private static final int DEFAULT_SUBSCRIPTION_ID = Integer.MAX_VALUE;

  static Set<String> features(Vm vm) { return hasModem(vm) ? MODEM : Set.of(); }

  // A missing SIM does not remove the modem. Read the current profile even on a cached manager.
  static boolean hasModem(Vm vm) {
    return switch (vm.framework.profile.kind()) {
      case "phone", "foldable" -> true;
      default -> false;
    };
  }

  private static boolean holds(Vm vm, String permission) {
    return vm.framework.context.permission("android.permission." + permission) == 0;
  }

  private static void need(Vm vm, String permission) {
    if (!holds(vm, permission)) throw new Vm.Thrown(new SecurityException("requires android.permission." + permission));
  }

  // Without a SIM every subscription ID, including the default, gets the same unbranded defaults.
  // An app can mutate its copy. Only immutable values may be shared between snapshots.
  private static Object config(Vm vm, Object[] keys) {
    Object bundle = vm.construct(Extras.PERSISTABLE);
    Map<String, Object> values = Extras.of(bundle).values;
    if (keys == null) {
      need(vm, STATE);
      values.putAll(DEFAULTS);
    } else {
      for (Object key : keys)
        if (key == null) throw new Vm.Thrown(new NullPointerException("Config key should be non-null"));
      // The newer keyed API returns an empty snapshot on access failure. A successful
      // subset always includes the identification keys, even for an empty request.
      if (!holds(vm, STATE)) return bundle;
      values.put(APPLIED, DEFAULTS.get(APPLIED));
      values.put(VERSION, DEFAULTS.get(VERSION));
      for (Object key : keys) if (DEFAULTS.containsKey(key)) values.put((String) key, DEFAULTS.get(key));
    }
    return bundle;
  }

  static Object service(Vm vm, String owner, String key, Object[] args) {
    if (owner.equals(SUBSCRIPTIONS)) {
      switch (key) {
        case "getActiveSubscriptionInfoCountMax()I" -> { return hasModem(vm) ? 1 : 0; }
        case "getSubscriptionId(I)I" -> { return -1; } // no active subscription in any slot
        case "getSubscriptionIds(I)[I" -> { return hasModem(vm) && (int) args[0] == 0 ? new int[]{-1} : null; }
        case "isValidSubscriptionId(I)Z" -> { return (int) args[0] >= 0 ? 1 : 0; }
        case "getActiveSubscriptionInfoCount()I", "getAllSubscriptionInfoList()Ljava/util/List;",
             "getActiveSubscriptionInfo(I)Landroid/telephony/SubscriptionInfo;",
             "getActiveSubscriptionInfoForSimSlotIndex(I)Landroid/telephony/SubscriptionInfo;",
             "isActiveSubscriptionId(I)Z" -> need(vm, STATE);
      }
      return Platform.MISSING; // answers.txt has the no-SIM results
    }
    return switch (key) {
      case "getConfig()Landroid/os/PersistableBundle;", "getConfigForSubId(I)Landroid/os/PersistableBundle;" -> config(vm, null);
      case "getConfig([Ljava/lang/String;)Landroid/os/PersistableBundle;",
           "getConfigForSubId(I[Ljava/lang/String;)Landroid/os/PersistableBundle;" -> {
        Object keys = Vm.ref(args[args.length - 1]);
        if (keys == null) throw new Vm.Thrown(new NullPointerException("Config keys should be non-null"));
        yield config(vm, (Object[]) keys);
      }
      case "isConfigForIdentifiedCarrier(Landroid/os/PersistableBundle;)Z" ->
          Vm.ref(args[0]) != null && Boolean.TRUE.equals(Extras.of(args[0]).values.get(APPLIED)) ? 1 : 0;
      default -> Platform.MISSING;
    };
  }

  /** Even on a profile with the eUICC feature there is no controller or downloaded subscription. */
  static Object euicc(Vm vm, String key, Object[] args) {
    return switch (key) {
      case "<init>(Landroid/content/Context;)V", "getEid()" + S, "getEuiccInfo()Landroid/telephony/euicc/EuiccInfo;" -> null;
      case "createForCardId(I)" + EUICC -> vm.allocate(EUICC);
      case "isEnabled()Z", "isSimPortAvailable(I)Z" -> 0;
      case "getAvailableMemoryInBytes()J" -> -1L;
      case "getOtaStatus()I" -> 5; // EUICC_OTA_STATUS_UNAVAILABLE
      case "deleteSubscription(I" + PendingIntents.TYPE + ")V", "switchToSubscription(I" + PendingIntents.TYPE + ")V",
           "switchToSubscription(II" + PendingIntents.TYPE + ")V",
           "downloadSubscription(Landroid/telephony/euicc/DownloadableSubscription;Z" + PendingIntents.TYPE + ")V",
           "updateSubscriptionNickname(I" + S + PendingIntents.TYPE + ")V" -> {
        Object pending = Vm.ref(args[args.length - 1]);
        if (pending == null) throw new Vm.Thrown(new NullPointerException("callbackIntent"));
        try {
          vm.call(pending, "send", "(I)V", 2); // EMBEDDED_SUBSCRIPTION_RESULT_ERROR
        } catch (Vm.Thrown t) {
          if (!vm.isInstance(t.value, "Landroid/app/PendingIntent$CanceledException;")) throw t;
        }
        yield null;
      }
      default -> Platform.MISSING;
    };
  }

  static Object ims(Vm vm, String owner, String key, Object[] args) {
    if (owner.equals(IMS)) {
      String type = switch (key) {
        case "getImsRcsManager(I)" + RCS -> RCS;
        case "getImsMmTelManager(I)" + MMTEL -> MMTEL;
        case "getProvisioningManager(I)" + PROVISION -> PROVISION;
        default -> null;
      };
      if (type == null) return Platform.MISSING;
      if ((int) args[0] < 0) throw new Vm.Thrown(new IllegalArgumentException("Invalid subscription ID: " + args[0]));
      return vm.allocate(type);
    }
    // The service exists on IMS-capable phones even though the SIM is absent. A regular phone
    // grant is insufficient for precise registration state or carrier provisioning.
    switch (key) {
      case "getRegistrationState(Ljava/util/concurrent/Executor;Ljava/util/function/Consumer;)V",
           "getRegistrationTransportType(Ljava/util/concurrent/Executor;Ljava/util/function/Consumer;)V" -> {
        if (Vm.ref(args[0]) == null || Vm.ref(args[1]) == null)
          throw new Vm.Thrown(new IllegalArgumentException("An executor and callback are required"));
        boolean state = key.startsWith("getRegistrationState(");
        if (!holds(vm, "READ_PRIVILEGED_PHONE_STATE")) {
          need(vm, state && owner.equals(MMTEL) ? "READ_PRIVILEGED_PHONE_STATE" : "READ_PRECISE_PHONE_STATE");
        }
        // NOT_REGISTERED and TRANSPORT_TYPE_INVALID. The executor may dispatch synchronously.
        Tasks.execute(vm, args[0], () -> vm.call(args[1], "accept", "(Ljava/lang/Object;)V", Interpreter.boxed(state ? 0 : -1)));
        return null;
      }
      case "getProvisioningStatusForCapability(II)Z", "getRcsProvisioningStatusForCapability(II)Z",
           "isProvisioningRequiredForCapability(II)Z", "isRcsProvisioningRequiredForCapability(II)Z",
           "isAdvancedCallingSettingEnabled()Z", "isVoWiFiSettingEnabled()Z", "isVoWiFiRoamingSettingEnabled()Z",
           "isVtSettingEnabled()Z", "isCrossSimCallingEnabled()Z", "isTtyOverVolteEnabled()Z", "getVoWiFiModeSetting()I" -> {
        if (!holds(vm, "READ_PRIVILEGED_PHONE_STATE")) need(vm, "READ_PRECISE_PHONE_STATE");
        return 0;
      }
      default -> { return Platform.MISSING; }
    }
  }

  private record Parsed(String value, int error) implements Vm.Data {
    @Override public String toString() { return "ParsedPhoneNumber{error=" + error + "}"; }
  }

  /** As in PhoneNumberManagerService, try opaque URI users in order and retain the first error.
   * Number validation uses the same North American plan as the guest PhoneNumberUtils. */
  private static Parsed parse(Vm vm, Object uris, String country) {
    var candidates = Beans.list(vm, uris);
    if (candidates.isEmpty() || country == null || country.isEmpty())
      throw new Vm.Thrown(new IllegalArgumentException("Expected associated URIs and a country ISO code"));
    int error = 0;
    for (Object value : candidates) {
      GuestUri uri = GuestUri.of(value);
      if (uri == null || !uri.opaque()) continue;
      String part = GuestUri.decode(uri.encodedPart());
      int at = part.indexOf('@');
      if (at >= 0) part = part.substring(0, at);
      int params = part.indexOf(';');
      if (params >= 0) part = part.substring(0, params);
      if (part.isBlank() || !part.matches("[+]?[0-9 .()-]+")) {
        if (error == 0) error = 2; // ERROR_TYPE_NUMBER_PARSE_EXCEPTION
        continue;
      }
      String parsed;
      try {
        parsed = (String) vm.callStatic("Landroid/telephony/PhoneNumberUtils;", "formatNumberToE164",
            "(" + S + S + ")" + S, part, part.startsWith("+1") ? "US" : country);
      } catch (Vm.Thrown t) {
        if (!vm.isInstance(t.value, "Ljava/lang/UnsupportedOperationException;")) throw t;
        parsed = null;
      }
      if (parsed != null) return new Parsed(parsed, 0);
      if (error == 0) error = 1; // could not validate
    }
    return new Parsed("", error);
  }

  static Object number(Vm vm, String owner, String key, Vm.Obj self, Object[] args) {
    if (owner.equals(NUMBER)) {
      if (!key.equals("parsePhoneNumber(Ljava/util/List;" + S + ")" + PARSED)) return Platform.MISSING;
      Vm.Obj result = vm.allocate(PARSED);
      result.data = parse(vm, Vm.ref(args[0]), (String) Vm.ref(args[1]));
      return result;
    }
    if (self == null || !(self.data instanceof Parsed parsed)) return Platform.MISSING;
    return switch (key) {
      case "getErrorCode()I" -> parsed.error;
      case "isValidPhoneNumber()Z" -> parsed.value.isEmpty() ? 0 : 1;
      case "getParsedPhoneNumber()" + S -> {
        if (parsed.value.isEmpty()) throw new Vm.Thrown(new IllegalStateException("Cannot retrieve phone number if not valid"));
        yield parsed.value;
      }
      default -> Platform.MISSING;
    };
  }

  private static final int CAPABILITY_SELF_MANAGED = 0x800;

  private static final class Accounts {
    final Map<String, Obj> byHandle = new LinkedHashMap<>();
  }

  private static Accounts accounts(Vm vm) { return vm.state(Accounts.class, ignored -> new Accounts()); }

  private static String handleKey(Vm vm, Object handle) {
    if (handle == null) return null;
    Object component = vm.call(handle, "getComponentName", "()Landroid/content/ComponentName;");
    if (component == null) return null;
    Component c = Component.of(component);
    String id = (String) vm.call(handle, "getId", "()Ljava/lang/String;");
    return c.pkg() + "/" + c.name() + "#" + id;
  }

  static Object account(Vm vm, String key, Obj self, Object[] args) {
    return switch (key) {
      case "builder(Landroid/telecom/PhoneAccountHandle;Ljava/lang/CharSequence;)" + ACCOUNT_BUILDER ->
          vm.construct(ACCOUNT_BUILDER, "(Landroid/telecom/PhoneAccountHandle;Ljava/lang/CharSequence;)V", args[0], args[1]);
      case "hasCapabilities(I)Z" -> {
        int mask = (int) args[0];
        yield (((int) Beans.value(self, "capabilities", "I")) & mask) == mask ? 1 : 0;
      }
      default -> Platform.MISSING;
    };
  }

  private static boolean isOwnSelfManagedCall(Vm vm, Object extras) {
    if (extras == null) return false;
    Object handle = Extras.of(extras).values.get("android.telecom.extra.PHONE_ACCOUNT_HANDLE");
    if (handle == null) return false;
    Object component = vm.call(handle, "getComponentName", "()Landroid/content/ComponentName;");
    if (component == null || !vm.framework.context.pkg.equals(Component.of(component).pkg())) return false;
    Accounts store = accounts(vm);
    Obj account;
    synchronized (store) { account = store.byHandle.get(handleKey(vm, handle)); }
    return account != null && (((int) Beans.value(account, "capabilities", "I")) & CAPABILITY_SELF_MANAGED) != 0;
  }

  private static Object selfManagedHandles(Vm vm, boolean ownOnly) {
    Accounts store = accounts(vm);
    var out = new ArrayList<Object>();
    synchronized (store) {
      for (Obj account : store.byHandle.values()) {
        if ((((int) Beans.value(account, "capabilities", "I")) & CAPABILITY_SELF_MANAGED) == 0) continue;
        Object handle = Beans.value(account, "accountHandle", "Landroid/telecom/PhoneAccountHandle;");
        if (handle == null) continue;
        if (ownOnly) {
          Object component = vm.call(handle, "getComponentName", "()Landroid/content/ComponentName;");
          if (component == null || !vm.framework.context.pkg.equals(Component.of(component).pkg())) continue;
        }
        out.add(handle);
      }
    }
    return out;
  }

  static Object call(Vm vm, String owner, String key, Object[] args) {
    int target = vm.framework.targetSdk();
    if (owner.equals(TELECOM)) {
      switch (key) {
        case "registerPhoneAccount(" + ACCOUNT + ")V" -> {
          Obj account = (Obj) args[0];
          if (account == null) throw new Vm.Thrown(new NullPointerException("account"));
          Object handle = Beans.value(account, "accountHandle", "Landroid/telecom/PhoneAccountHandle;");
          if (handle != null) {
            Object component = vm.call(handle, "getComponentName", "()Landroid/content/ComponentName;");
            if (component != null && !vm.framework.context.pkg.equals(Component.of(component).pkg()))
              throw new Vm.Thrown(new SecurityException("PhoneAccountHandle package does not match caller"));
          }
          if (((int) vm.call(account, "getCapabilities", "()I") & 0x800) != 0) need(vm, "MANAGE_OWN_CALLS");
          String id = handleKey(vm, handle);
          if (id != null) {
            Accounts store = accounts(vm);
            synchronized (store) { store.byHandle.put(id, account); }
          }
          return null;
        }
        case "unregisterPhoneAccount(Landroid/telecom/PhoneAccountHandle;)V" -> {
          String id = handleKey(vm, args[0]);
          if (id != null) {
            Accounts store = accounts(vm);
            synchronized (store) { store.byHandle.remove(id); }
          }
          return null;
        }
        case "getPhoneAccount(Landroid/telecom/PhoneAccountHandle;)" + ACCOUNT -> {
          if (target >= 31) need(vm, "READ_PHONE_NUMBERS");
          String id = handleKey(vm, args[0]);
          if (id == null) return null;
          Accounts store = accounts(vm);
          synchronized (store) { return store.byHandle.get(id); }
        }
        case "placeCall(Landroid/net/Uri;Landroid/os/Bundle;)V" -> {
          if (isOwnSelfManagedCall(vm, args[1])) {
            if (!holds(vm, "CALL_PHONE")) need(vm, "MANAGE_OWN_CALLS");
          } else {
            need(vm, "CALL_PHONE");
          }
          return null;
        }
        case "getOwnSelfManagedPhoneAccounts()Ljava/util/List;" -> {
          need(vm, "MANAGE_OWN_CALLS");
          return selfManagedHandles(vm, true);
        }
        case "getSelfManagedPhoneAccounts()Ljava/util/List;" -> {
          need(vm, STATE);
          return selfManagedHandles(vm, false);
        }
        case "isInCall()Z", "isInManagedCall()Z", "isInExternalCall()Z", "isTtySupported()Z",
             "getCallCapablePhoneAccounts()Ljava/util/List;" -> need(vm, STATE);
      }
      return Platform.MISSING;
    }
    switch (key) {
      case "getSimState(I)I", "getSimStateForSlotIndex(I)I" -> {
        return hasModem(vm) && (int) args[0] == 0 ? 1 : 0; // absent in the only slot, unknown for invalid slots
      }
      case "getSimCardState()I" -> { return 1; } // SIM_STATE_ABSENT
      case "getSimApplicationState()I", "hasIccCard(I)Z" -> { return 0; }
      case "getPhoneCount()I", "getActiveModemCount()I", "getSupportedModemCount()I" -> {
        return hasModem(vm) ? 1 : 0;
      }
      case "getDataState()I" -> { return Connectivity.radios(vm).mobileConnected() ? 2 : 0; }
      case "getPhoneType()I" -> { return hasModem(vm) ? 1 : 0; } // PHONE_TYPE_GSM or PHONE_TYPE_NONE
      case "isDataCapable()Z", "isSmsCapable()Z", "isDeviceSmsCapable()Z",
           "isVoiceCapable()Z", "isDeviceVoiceCapable()Z" -> { return hasModem(vm) ? 1 : 0; }
      // A user grant of READ_PHONE_STATE does not grant access to hardware identifiers.
      case "getDeviceId(I)Ljava/lang/String;", "getImei(I)Ljava/lang/String;" -> {
        need(vm, "READ_PRIVILEGED_PHONE_STATE");
        return null;
      }
      case "getDeviceSoftwareVersion()Ljava/lang/String;", "getGroupIdLevel1()Ljava/lang/String;",
           "getVisualVoicemailPackageName()Ljava/lang/String;", "getVoiceMailNumber()Ljava/lang/String;",
           "getVoiceMailAlphaTag()Ljava/lang/String;", "getForbiddenPlmns()[Ljava/lang/String;" -> {
        need(vm, STATE);
        return null;
      }
      case "getCellLocation()Landroid/telephony/CellLocation;" -> {
        need(vm, "ACCESS_FINE_LOCATION");
        return null;
      }
      case "getCarrierConfig()Landroid/os/PersistableBundle;" -> {
        return config(vm, null);
      }
      case "getEmergencyNumberList()Ljava/util/Map;", "getEmergencyNumberList(I)Ljava/util/Map;" -> {
        need(vm, STATE);
        return new java.util.HashMap<>();
      }
      case "getUiccCardsInfo()Ljava/util/List;", "getEquivalentHomePlmns()Ljava/util/List;" -> {
        need(vm, STATE);
        return new java.util.ArrayList<>();
      }
      case "isMultiSimSupported()I" -> {
        need(vm, STATE);
        return 1; // MULTISIM_NOT_SUPPORTED_BY_HARDWARE
      }
      case "getPreferredOpportunisticDataSubscription()I" -> {
        need(vm, STATE);
        return DEFAULT_SUBSCRIPTION_ID; // follow the default, distinct from the absent active subscription
      }
      case "getServiceState()Landroid/telephony/ServiceState;", "getServiceState(I)Landroid/telephony/ServiceState;" -> {
        need(vm, STATE);
        return vm.construct("Landroid/telephony/ServiceState;");
      }
      case "getSignalStrength()Landroid/telephony/SignalStrength;" -> {
        return vm.construct("Landroid/telephony/SignalStrength;");
      }
      case "getNetworkType()I", "getDataNetworkType()I", "getVoiceNetworkType()I" -> {
        if ((!key.equals("getNetworkType()I") || target >= 30) && !holds(vm, "READ_BASIC_PHONE_STATE")) need(vm, STATE);
        return 0; // NETWORK_TYPE_UNKNOWN
      }
      case "getCallState()I", "getCallStateForSubscription()I" -> {
        if (target >= 31) need(vm, STATE);
        return 0; // CALL_STATE_IDLE
      }
      case "getLine1Number()Ljava/lang/String;" -> {
        if (!holds(vm, "READ_SMS") && !(target < 30 && holds(vm, STATE))) need(vm, "READ_PHONE_NUMBERS");
        return null;
      }
      case "getAllCellInfo()Ljava/util/List;" -> {
        need(vm, "ACCESS_FINE_LOCATION");
        return new java.util.ArrayList<>();
      }
      case "getMeid()Ljava/lang/String;", "getMeid(I)Ljava/lang/String;" -> { return null; }
      default -> { return Platform.MISSING; }
    }
  }
}
