package android.opengl;

import java.io.IOException;
import java.io.Writer;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Proxy;
import javax.microedition.khronos.egl.EGL;
import javax.microedition.khronos.opengles.GL;
import javax.microedition.khronos.opengles.GL10;
import javax.microedition.khronos.opengles.GL10Ext;
import javax.microedition.khronos.opengles.GL11;
import javax.microedition.khronos.opengles.GL11Ext;
import javax.microedition.khronos.opengles.GL11ExtensionPack;

/** A GL interface that writes down its calls, checks for errors after each, or both. */
public class GLDebugHelper {
  public static final int CONFIG_CHECK_GL_ERROR = 1, CONFIG_CHECK_THREAD = 2, CONFIG_LOG_ARGUMENT_NAMES = 4;
  public static final int ERROR_WRONG_THREAD = 0x7000;

  public GLDebugHelper() {}

  public static GL wrap(GL gl, int flags, Writer log) {
    if (flags == 0 && log == null) return gl;
    Thread[] owner = new Thread[1];
    return (GL) Proxy.newProxyInstance(GLDebugHelper.class.getClassLoader(),
        new Class<?>[]{GL10.class, GL10Ext.class, GL11.class, GL11Ext.class, GL11ExtensionPack.class}, (self, method, args) -> {
      if (method.getDeclaringClass() == Object.class) {
        switch (method.getName()) {
          case "equals": return self == args[0];
          case "hashCode": return System.identityHashCode(self);
          default: return "GLDebugHelper(" + gl + ")";
        }
      }
      if ((flags & CONFIG_CHECK_THREAD) != 0) {
        if (owner[0] == null) owner[0] = Thread.currentThread();
        else if (owner[0] != Thread.currentThread()) throw new GLException(ERROR_WRONG_THREAD, "OpenGL method called from wrong thread.");
      }
      Object out;
      try { out = method.invoke(gl, args); }
      catch (InvocationTargetException e) { throw e.getCause(); }
      if (log != null) write(log, method.getName(), args, method.getReturnType() == void.class ? "" : " returns " + out);
      if ((flags & CONFIG_CHECK_GL_ERROR) != 0 && !method.getName().equals("glGetError")) {
        int error = ((GL10) gl).glGetError();
        if (error != 0) throw new GLException(error);
      }
      return out;
    });
  }

  public static EGL wrap(EGL egl, int flags, Writer log) {
    if (log == null) return egl; // nothing is checked for EGL
    throw new UnsupportedOperationException("GLDebugHelper.wrap of an EGL with a log");
  }

  private static void write(Writer log, String name, Object[] args, String result) {
    StringBuilder line = new StringBuilder(name).append('(');
    for (int i = 0; args != null && i < args.length; i++) line.append(i == 0 ? "" : ", ").append(args[i]);
    try {
      log.write(line.append(')').append(result).append(";\n").toString());
      log.flush();
    } catch (IOException e) { throw new IllegalStateException(e); }
  }
}
