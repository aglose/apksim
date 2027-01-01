package android.opengl;

import javax.microedition.khronos.opengles.GL10;

/** Names of OpenGL errors, and the usual projection arithmetic. */
public class GLU {
  public static String gluErrorString(int error) {
    switch (error) {
      case GL10.GL_NO_ERROR: return "no error";
      case GL10.GL_INVALID_ENUM: return "invalid enum";
      case GL10.GL_INVALID_VALUE: return "invalid value";
      case GL10.GL_INVALID_OPERATION: return "invalid operation";
      case GL10.GL_STACK_OVERFLOW: return "stack overflow";
      case GL10.GL_STACK_UNDERFLOW: return "stack underflow";
      case GL10.GL_OUT_OF_MEMORY: return "out of memory";
      default: return null;
    }
  }

  public static void gluLookAt(GL10 gl, float eyeX, float eyeY, float eyeZ, float centerX, float centerY, float centerZ, float upX, float upY, float upZ) {
    float[] view = new float[16];
    Matrix.setLookAtM(view, 0, eyeX, eyeY, eyeZ, centerX, centerY, centerZ, upX, upY, upZ);
    gl.glMultMatrixf(view, 0);
  }

  public static void gluOrtho2D(GL10 gl, float left, float right, float bottom, float top) { gl.glOrthof(left, right, bottom, top, -1, 1); }

  public static void gluPerspective(GL10 gl, float fovy, float aspect, float near, float far) {
    float top = near * (float) Math.tan(fovy * (Math.PI / 360)), bottom = -top;
    gl.glFrustumf(bottom * aspect, top * aspect, bottom, top, near, far);
  }

  public static int gluProject(float x, float y, float z, float[] model, int modelAt, float[] project, int projectAt, int[] view, int viewAt, float[] win, int winAt) {
    float[] m = new float[16], out = new float[4];
    Matrix.multiplyMM(m, 0, project, projectAt, model, modelAt);
    Matrix.multiplyMV(out, 0, m, 0, new float[]{x, y, z, 1}, 0);
    if (out[3] == 0) return GL10.GL_FALSE;
    float scale = 1 / out[3];
    win[winAt] = view[viewAt] + view[viewAt + 2] * (out[0] * scale + 1) * 0.5f;
    win[winAt + 1] = view[viewAt + 1] + view[viewAt + 3] * (out[1] * scale + 1) * 0.5f;
    win[winAt + 2] = (out[2] * scale + 1) * 0.5f;
    return GL10.GL_TRUE;
  }

  public static int gluUnProject(float x, float y, float z, float[] model, int modelAt, float[] project, int projectAt, int[] view, int viewAt, float[] obj, int objAt) {
    float[] m = new float[16], back = new float[16];
    Matrix.multiplyMM(m, 0, project, projectAt, model, modelAt);
    if (!Matrix.invertM(back, 0, m, 0)) return GL10.GL_FALSE;
    Matrix.multiplyMV(obj, objAt, back, 0, new float[]{2 * (x - view[viewAt]) / view[viewAt + 2] - 1,
        2 * (y - view[viewAt + 1]) / view[viewAt + 3] - 1, 2 * z - 1, 1}, 0);
    return GL10.GL_TRUE;
  }
}
