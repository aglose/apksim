package android.telephony;

import android.app.PendingIntent;
import android.content.Context;
import android.net.Uri;
import android.os.Bundle;
import android.text.TextUtils;
import java.util.ArrayList;
import java.util.List;

/** Short messages on a device without a radio: each fails for want of service, as the app is told through its PendingIntent. */
public final class SmsManager {
  public static final String EXTRA_MMS_DATA = "android.telephony.extra.MMS_DATA",
      EXTRA_MMS_HTTP_STATUS = "android.telephony.extra.MMS_HTTP_STATUS", MMS_CONFIG_ALIAS_ENABLED = "aliasEnabled",
      MMS_CONFIG_ALIAS_MAX_CHARS = "aliasMaxChars", MMS_CONFIG_ALIAS_MIN_CHARS = "aliasMinChars",
      MMS_CONFIG_ALLOW_ATTACH_AUDIO = "allowAttachAudio", MMS_CONFIG_APPEND_TRANSACTION_ID = "enabledTransID",
      MMS_CONFIG_EMAIL_GATEWAY_NUMBER = "emailGatewayNumber", MMS_CONFIG_GROUP_MMS_ENABLED = "enableGroupMms",
      MMS_CONFIG_HTTP_PARAMS = "httpParams", MMS_CONFIG_HTTP_SOCKET_TIMEOUT = "httpSocketTimeout",
      MMS_CONFIG_MAX_IMAGE_HEIGHT = "maxImageHeight", MMS_CONFIG_MAX_IMAGE_WIDTH = "maxImageWidth",
      MMS_CONFIG_MAX_MESSAGE_SIZE = "maxMessageSize", MMS_CONFIG_MESSAGE_TEXT_MAX_SIZE = "maxMessageTextSize",
      MMS_CONFIG_MMS_DELIVERY_REPORT_ENABLED = "enableMMSDeliveryReports", MMS_CONFIG_MMS_ENABLED = "enabledMMS",
      MMS_CONFIG_MMS_READ_REPORT_ENABLED = "enableMMSReadReports",
      MMS_CONFIG_MULTIPART_SMS_ENABLED = "enableMultipartSMS", MMS_CONFIG_NAI_SUFFIX = "naiSuffix",
      MMS_CONFIG_NOTIFY_WAP_MMSC_ENABLED = "enabledNotifyWapMMSC", MMS_CONFIG_RECIPIENT_LIMIT = "recipientLimit",
      MMS_CONFIG_SEND_MULTIPART_SMS_AS_SEPARATE_MESSAGES = "sendMultipartSmsAsSeparateMessages",
      MMS_CONFIG_SHOW_CELL_BROADCAST_APP_LINKS = "config_cellBroadcastAppLinks",
      MMS_CONFIG_SMS_DELIVERY_REPORT_ENABLED = "enableSMSDeliveryReports",
      MMS_CONFIG_SMS_TO_MMS_TEXT_LENGTH_THRESHOLD = "smsToMmsTextLengthThreshold",
      MMS_CONFIG_SMS_TO_MMS_TEXT_THRESHOLD = "smsToMmsTextThreshold",
      MMS_CONFIG_SUBJECT_MAX_LENGTH = "maxSubjectLength",
      MMS_CONFIG_SUPPORT_HTTP_CHARSET_HEADER = "supportHttpCharsetHeader",
      MMS_CONFIG_SUPPORT_MMS_CONTENT_DISPOSITION = "supportMmsContentDisposition",
      MMS_CONFIG_UA_PROF_TAG_NAME = "uaProfTagName", MMS_CONFIG_UA_PROF_URL = "uaProfUrl",
      MMS_CONFIG_USER_AGENT = "userAgent";
  public static final int MMS_ERROR_CONFIGURATION_ERROR = 7, MMS_ERROR_DATA_DISABLED = 11, MMS_ERROR_HTTP_FAILURE = 4,
      MMS_ERROR_INACTIVE_SUBSCRIPTION = 10, MMS_ERROR_INVALID_APN = 2, MMS_ERROR_INVALID_SUBSCRIPTION_ID = 9,
      MMS_ERROR_IO_ERROR = 5, MMS_ERROR_MMS_DISABLED_BY_CARRIER = 12, MMS_ERROR_NO_DATA_NETWORK = 8,
      MMS_ERROR_RETRY = 6, MMS_ERROR_UNABLE_CONNECT_MMS = 3, MMS_ERROR_UNSPECIFIED = 1,
      RESULT_BLUETOOTH_DISCONNECTED = 27, RESULT_CANCELLED = 23, RESULT_ENCODING_ERROR = 18,
      RESULT_ERROR_FDN_CHECK_FAILURE = 6, RESULT_ERROR_GENERIC_FAILURE = 1, RESULT_ERROR_LIMIT_EXCEEDED = 5,
      RESULT_ERROR_NONE = 0, RESULT_ERROR_NO_SERVICE = 4, RESULT_ERROR_NULL_PDU = 3, RESULT_ERROR_RADIO_OFF = 2,
      RESULT_ERROR_SHORT_CODE_NEVER_ALLOWED = 8, RESULT_ERROR_SHORT_CODE_NOT_ALLOWED = 7, RESULT_INTERNAL_ERROR = 21,
      RESULT_INVALID_ARGUMENTS = 11, RESULT_INVALID_BLUETOOTH_ADDRESS = 26, RESULT_INVALID_SMSC_ADDRESS = 19,
      RESULT_INVALID_SMS_FORMAT = 14, RESULT_INVALID_STATE = 12, RESULT_MODEM_ERROR = 16, RESULT_NETWORK_ERROR = 17,
      RESULT_NETWORK_REJECT = 10, RESULT_NO_BLUETOOTH_SERVICE = 25, RESULT_NO_DEFAULT_SMS_APP = 32,
      RESULT_NO_MEMORY = 13, RESULT_NO_RESOURCES = 22, RESULT_OPERATION_NOT_ALLOWED = 20,
      RESULT_RADIO_NOT_AVAILABLE = 9, RESULT_RECEIVE_DISPATCH_FAILURE = 500, RESULT_RECEIVE_INJECTED_NULL_PDU = 501,
      RESULT_RECEIVE_NULL_MESSAGE_FROM_RIL = 503, RESULT_RECEIVE_RUNTIME_EXCEPTION = 502,
      RESULT_RECEIVE_SQL_EXCEPTION = 505, RESULT_RECEIVE_URI_EXCEPTION = 506, RESULT_RECEIVE_WHILE_ENCRYPTED = 504,
      RESULT_REMOTE_EXCEPTION = 31, RESULT_REQUEST_NOT_SUPPORTED = 24, RESULT_RIL_ABORTED = 137,
      RESULT_RIL_ACCESS_BARRED = 122, RESULT_RIL_BLOCKED_DUE_TO_CALL = 123, RESULT_RIL_CANCELLED = 119,
      RESULT_RIL_DEVICE_IN_USE = 136, RESULT_RIL_ENCODING_ERR = 109, RESULT_RIL_GENERIC_ERROR = 124,
      RESULT_RIL_INTERNAL_ERR = 113, RESULT_RIL_INVALID_ARGUMENTS = 104, RESULT_RIL_INVALID_MODEM_STATE = 115,
      RESULT_RIL_INVALID_RESPONSE = 125, RESULT_RIL_INVALID_SIM_STATE = 130, RESULT_RIL_INVALID_SMSC_ADDRESS = 110,
      RESULT_RIL_INVALID_SMS_FORMAT = 107, RESULT_RIL_INVALID_STATE = 103, RESULT_RIL_MODEM_ERR = 111,
      RESULT_RIL_NETWORK_ERR = 112, RESULT_RIL_NETWORK_NOT_READY = 116, RESULT_RIL_NETWORK_REJECT = 102,
      RESULT_RIL_NO_MEMORY = 105, RESULT_RIL_NO_NETWORK_FOUND = 135, RESULT_RIL_NO_RESOURCES = 118,
      RESULT_RIL_NO_SMS_TO_ACK = 131, RESULT_RIL_NO_SUBSCRIPTION = 134, RESULT_RIL_OPERATION_NOT_ALLOWED = 117,
      RESULT_RIL_RADIO_NOT_AVAILABLE = 100, RESULT_RIL_REQUEST_NOT_SUPPORTED = 114,
      RESULT_RIL_REQUEST_RATE_LIMITED = 106, RESULT_RIL_SIMULTANEOUS_SMS_AND_CALL_NOT_ALLOWED = 121,
      RESULT_RIL_SIM_ABSENT = 120, RESULT_RIL_SIM_BUSY = 132, RESULT_RIL_SIM_ERROR = 129, RESULT_RIL_SIM_FULL = 133,
      RESULT_RIL_SIM_PIN2 = 126, RESULT_RIL_SIM_PUK2 = 127, RESULT_RIL_SMS_SEND_FAIL_RETRY = 101,
      RESULT_RIL_SUBSCRIPTION_NOT_AVAILABLE = 128, RESULT_RIL_SYSTEM_ERR = 108,
      RESULT_SMS_BLOCKED_DURING_EMERGENCY = 29, RESULT_SMS_SEND_FAILED_AFTER_MAX_RETRY = 138,
      RESULT_SMS_SEND_RETRY_FAILED = 30, RESULT_SYSTEM_ERROR = 15, RESULT_UNEXPECTED_EVENT_STOP_SENDING = 28,
      RESULT_USER_NOT_ALLOWED = 33, SMS_RP_CAUSE_CALL_BARRING = 10, SMS_RP_CAUSE_CONGESTION = 42,
      SMS_RP_CAUSE_DESTINATION_OUT_OF_ORDER = 27, SMS_RP_CAUSE_FACILITY_NOT_IMPLEMENTED = 69,
      SMS_RP_CAUSE_FACILITY_NOT_SUBSCRIBED = 50, SMS_RP_CAUSE_FACILITY_REJECTED = 29,
      SMS_RP_CAUSE_INFORMATION_ELEMENT_NON_EXISTENT = 99, SMS_RP_CAUSE_INTERWORKING_UNSPECIFIED = 127,
      SMS_RP_CAUSE_INVALID_MANDATORY_INFORMATION = 96, SMS_RP_CAUSE_INVALID_MESSAGE_REFERENCE_VALUE = 81,
      SMS_RP_CAUSE_MESSAGE_INCOMPATIBLE_WITH_PROTOCOL_STATE = 98, SMS_RP_CAUSE_MESSAGE_TYPE_NON_EXISTENT = 97,
      SMS_RP_CAUSE_NETWORK_OUT_OF_ORDER = 38, SMS_RP_CAUSE_OPERATOR_DETERMINED_BARRING = 8,
      SMS_RP_CAUSE_PROTOCOL_ERROR = 111, SMS_RP_CAUSE_RESERVED = 11, SMS_RP_CAUSE_RESOURCES_UNAVAILABLE = 47,
      SMS_RP_CAUSE_SEMANTICALLY_INCORRECT_MESSAGE = 95, SMS_RP_CAUSE_SHORT_MESSAGE_TRANSFER_REJECTED = 21,
      SMS_RP_CAUSE_TEMPORARY_FAILURE = 41, SMS_RP_CAUSE_UNALLOCATED_NUMBER = 1,
      SMS_RP_CAUSE_UNIDENTIFIED_SUBSCRIBER = 28, SMS_RP_CAUSE_UNKNOWN_SUBSCRIBER = 30, STATUS_ON_ICC_FREE = 0,
      STATUS_ON_ICC_READ = 1, STATUS_ON_ICC_SENT = 5, STATUS_ON_ICC_UNREAD = 3, STATUS_ON_ICC_UNSENT = 7;
  public interface FinancialSmsCallback { void onFinancialSmsMessages(android.database.CursorWindow messages); }

  private static final SmsManager ONE = new SmsManager(Integer.MAX_VALUE);
  private final int subscription;
  public SmsManager() { this(Integer.MAX_VALUE); }
  private SmsManager(int subscription) { this.subscription = subscription; }
  public static SmsManager getDefault() { return ONE; }
  public static SmsManager getSmsManagerForSubscriptionId(int id) { return new SmsManager(id); }
  public SmsManager createForSubscriptionId(int id) { return new SmsManager(id); }
  public static int getDefaultSmsSubscriptionId() { return -1; }
  public int getSubscriptionId() { return subscription == Integer.MAX_VALUE ? -1 : subscription; }

  public ArrayList<String> divideMessage(String text) {
    if (text == null) throw new IllegalArgumentException("text is null");
    return Gsm.divide(text, false);
  }

  private static native void permitted();
  private static void address(String to) { if (TextUtils.isEmpty(to)) throw new IllegalArgumentException("Invalid destinationAddress"); }
  private static void refuse(PendingIntent sent) {
    permitted();
    if (sent == null) return;
    try { sent.send(RESULT_ERROR_NO_SERVICE); } catch (PendingIntent.CanceledException gone) { /* nobody waits for it any more */ }
  }
  public void sendTextMessage(String to, String center, String text, PendingIntent sent, PendingIntent delivered) {
    address(to);
    if (TextUtils.isEmpty(text)) throw new IllegalArgumentException("Invalid message body");
    refuse(sent);
  }
  public void sendTextMessage(String to, String center, String text, PendingIntent sent, PendingIntent delivered, long id) { sendTextMessage(to, center, text, sent, delivered); }
  public void sendTextMessageWithoutPersisting(String to, String center, String text, PendingIntent sent, PendingIntent delivered) { sendTextMessage(to, center, text, sent, delivered); }
  private void parts(String to, List<String> parts, List<PendingIntent> sent) {
    address(to);
    if (parts == null || parts.isEmpty()) throw new IllegalArgumentException("Invalid message body");
    permitted();
    for (int i = 0; sent != null && i < sent.size() && i < parts.size(); i++) refuse(sent.get(i));
  }
  public void sendMultipartTextMessage(String to, String center, ArrayList<String> parts, ArrayList<PendingIntent> sent, ArrayList<PendingIntent> delivered) { parts(to, parts, sent); }
  public void sendMultipartTextMessage(String to, String center, List<String> parts, List<PendingIntent> sent, List<PendingIntent> delivered, long id) { parts(to, parts, sent); }
  public void sendMultipartTextMessage(String to, String center, List<String> parts, List<PendingIntent> sent, List<PendingIntent> delivered, String pkg, String tag) { parts(to, parts, sent); }
  public void sendDataMessage(String to, String center, short port, byte[] data, PendingIntent sent, PendingIntent delivered) {
    address(to);
    if (data == null || data.length == 0) throw new IllegalArgumentException("Invalid message data");
    refuse(sent);
  }
  public void sendMultimediaMessage(Context context, Uri content, String location, Bundle config, PendingIntent sent) {
    if (content == null) throw new IllegalArgumentException("Uri contentUri null");
    permitted();
    if (sent == null) return;
    try { sent.send(MMS_ERROR_NO_DATA_NETWORK); } catch (PendingIntent.CanceledException gone) { /* nobody waits for it any more */ }
  }
  public Bundle getCarrierConfigValues() { return new Bundle(); } // no carrier MMS settings
  public int getSmsCapacityOnIcc() { return 0; }
  public String getSmscAddress() { return null; }
}
