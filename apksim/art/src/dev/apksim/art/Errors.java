package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** Constructors and Throwable methods of the platform's own exception types. */
final class Errors {
  private static final String THROWABLE = "Ljava/lang/Throwable;";

  private Errors() {}

  static boolean handles(Vm vm, String owner) {
    return (owner.endsWith("Exception;") || owner.endsWith("Error;") || owner.endsWith("Exceeded;")) && vm.assignable(owner, THROWABLE);
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] args) {
    if (method.startsWith("<init>")) {
      String message = null;
      Object cause = null;
      for (Object arg : args) {
        if (arg instanceof CharSequence text && message == null) message = text.toString();
        else if (arg != null && vm.isInstance(arg, THROWABLE)) cause = arg;
      }
      if (message == null && cause != null) message = String.valueOf(cause);
      if (owner.equals("Lorg/xmlpull/v1/XmlPullParserException;") && args.length == 3) {
        if (args[1] != null) {
          Beans.set(self, "line", vm.call(args[1], "getLineNumber", "()I"));
          Beans.set(self, "column", vm.call(args[1], "getColumnNumber", "()I"));
          message = (message == null ? "" : message + " ") + "(position:" + vm.call(args[1], "getPositionDescription", "()Ljava/lang/String;") + ") ";
        }
        if (cause != null) message += "caused by: " + cause;
      }
      // Every Java parent has this constructor, which some do not have with a cause.
      Core.invoke(vm, "Ljava/lang/RuntimeException;", "<init>", "(Ljava/lang/String;)V",
          new String[]{"Ljava/lang/String;"}, self, new Object[]{message});
      if (cause != null) Core.invoke(vm, THROWABLE, "initCause", "(Ljava/lang/Throwable;)Ljava/lang/Throwable;",
          new String[]{THROWABLE}, self, new Object[]{cause});
      return null;
    }
    if (method.equals("toString()Ljava/lang/String;")) {
      Object message = vm.call(self, "getLocalizedMessage", "()Ljava/lang/String;");
      String name = self.type.substring(1, self.type.length() - 1).replace('/', '.');
      return message == null ? name : name + ": " + message;
    }
    if (self == null || !Boolean.TRUE.equals(throwable(method))) return Platform.MISSING;
    if (!(self.data instanceof HostPeer)) vm.bridge.peer(self);
    int end = method.indexOf('('), close = method.indexOf(')');
    String[] params = args.length == 0 ? new String[0] : new String[]{method.substring(end + 1, close)};
    return Core.invoke(vm, THROWABLE, method.substring(0, end), method.substring(end), params, self, args);
  }

  private static Boolean throwable(String method) {
    return switch (method) {
      case "getMessage()Ljava/lang/String;", "getLocalizedMessage()Ljava/lang/String;", "getCause()Ljava/lang/Throwable;",
           "initCause(Ljava/lang/Throwable;)Ljava/lang/Throwable;", "printStackTrace()V", "fillInStackTrace()Ljava/lang/Throwable;",
           "printStackTrace(Ljava/io/PrintWriter;)V", "printStackTrace(Ljava/io/PrintStream;)V",
           "getStackTrace()[Ljava/lang/StackTraceElement;", "setStackTrace([Ljava/lang/StackTraceElement;)V",
           "addSuppressed(Ljava/lang/Throwable;)V", "getSuppressed()[Ljava/lang/Throwable;" -> true;
      default -> false;
    };
  }
}
