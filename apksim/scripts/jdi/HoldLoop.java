import com.sun.jdi.*;
import com.sun.jdi.connect.*;
import com.sun.jdi.event.*;
import com.sun.jdi.request.*;
import java.util.*;

/**
 * Holds Host's loop for MS milliseconds each time an idle sleep's poll has ended and it is about to decide whether to
 * sleep on (ShadowLooperTimers.shortened), in an instance started with {@code --debug PORT}:
 * {@code java scripts/jdi/HoldLoop.java PORT MS}, until the instance or this ends. What other threads do in those few
 * instructions is otherwise a matter of microseconds: a HandlerThread that posts to the main thread and then waits
 * itself does both here every time (timer-check.py --hold-loop).
 */
public class HoldLoop {
  public static void main(String[] a) throws Exception {
    AttachingConnector c = Bootstrap.virtualMachineManager().attachingConnectors().stream()
        .filter(x -> x.name().equals("com.sun.jdi.SocketAttach")).findFirst().get();
    Map<String, Connector.Argument> args = c.defaultArguments();
    args.get("port").setValue(a[0]);
    VirtualMachine vm = c.attach(args);
    ReferenceType timers = vm.classesByName("dev.apksim.ShadowLooperTimers").getFirst();
    BreakpointRequest r = vm.eventRequestManager().createBreakpointRequest(timers.methodsByName("shortened").getFirst().location());
    r.setSuspendPolicy(EventRequest.SUSPEND_EVENT_THREAD);
    r.enable();
    System.out.println("holding");
    try {
      while (true) {
        EventSet set = vm.eventQueue().remove();
        for (Event e : set) if (e instanceof BreakpointEvent) Thread.sleep(Long.parseLong(a[1]));
        set.resume();
      }
    } catch (VMDisconnectedException e) {
      // the instance ended
    }
  }
}
