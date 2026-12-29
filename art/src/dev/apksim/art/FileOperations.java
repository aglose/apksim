package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.nio.file.Path;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;

/** The app can queue a copy out of its data folder, but there is no Private Compute uid to receive it. */
final class FileOperations {
  static final String MANAGER = "Landroid/os/storage/FileManager;";
  private static final String OP = "Landroid/os/storage/operations/", ENQUEUED = OP + "FileOperationEnqueueResult;";
  private final Map<String, Obj> results = new ConcurrentHashMap<>();

  static Object call(Vm vm, String method, Object[] a) {
    FileOperations service = vm.state(FileOperations.class, ignored -> new FileOperations());
    switch (method) {
      case "enqueueOperation(" + OP + "FileOperationRequest;)" + ENQUEUED -> {
        Obj request = (Obj) a[0];
        if (request == null) throw new Vm.Thrown(new NullPointerException("request"));
        Obj source = (Obj) Beans.value(request, "source", "Ljava/lang/Object;");
        Obj target = (Obj) Beans.value(request, "target", "Ljava/lang/Object;");
        Object file = source == null ? null : Beans.value(source, "file", "Ljava/io/File;");
        if (file == null || !Path.of((String) vm.call(file, "getPath", "()Ljava/lang/String;")).normalize()
            .startsWith("/data/user/0/" + vm.framework.context.pkg)) return Beans.make(vm, ENQUEUED, "errorCode", 3);
        if (target == null) return Beans.make(vm, ENQUEUED, "errorCode", 4);
        String id = UUID.randomUUID().toString();
        service.results.put(id, Beans.make(vm, OP + "FileOperationResult;", "requestId", id, "source", source, "target", target,
            "status", 4, "errorCode", 2, "errorMessage", "No private compute uid for this package"));
        if ((int) Beans.value(request, "registerCompletionListener", "Z") != 0) service.notify(vm, id);
        return Beans.make(vm, ENQUEUED, "requestId", id, "successful", 1, "errorCode", -1);
      }
      case "fetchResult(Ljava/lang/String;)" + OP + "FileOperationResult;" -> { return service.results.get(a[0]); }
      case "registerCompletionListener(Ljava/lang/String;)V" -> { service.notify(vm, (String) a[0]); return null; }
      case "unregisterCompletionListener(Ljava/lang/String;)V" -> { return null; } // already complete
      default -> { return Platform.MISSING; }
    }
  }

  private void notify(Vm vm, String id) {
    Obj result = results.get(id);
    if (result == null) return;
    Broadcasts.of(vm).registered("android.os.storage.action.FILE_OPERATION_COMPLETED",
        Map.of("android.os.storage.extra.REQUEST_ID", id, "android.os.storage.extra.RESULT", result));
  }
}
