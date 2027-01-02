package dev.apksim.art;

/** RoleManager gives the guest no assistant role. Only the default assistant can request screen context. */
final class VoiceInteraction {
  static final String TYPE = "Landroid/app/voiceinteraction/VoiceInteractionManager;";
  private static final int UNREQUESTABLE = 2;

  private VoiceInteraction() {}

  static Object call(Vm vm, String method) {
    return switch (method) {
      case "canReadScreenContext()Z" -> 0;
      case "getReadScreenContextRequestState()I" -> UNREQUESTABLE;
      case "createRequestReadScreenContextIntent()Landroid/content/Intent;" -> {
        Intents request = new Intents();
        request.action = "android.app.voiceinteraction.action.REQUEST_READ_SCREEN_CONTEXT";
        request.packageName = "com.android.permissioncontroller";
        yield Intents.peer(request);
      }
      default -> Platform.MISSING;
    };
  }
}
