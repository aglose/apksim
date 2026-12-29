package android.hardware.camera2.params;

import android.hardware.camera2.CameraCaptureSession.StateCallback;
import android.hardware.camera2.CaptureRequest;
import java.util.List;
import java.util.concurrent.Executor;

public final class SessionConfiguration {
  private final int type;
  private final List<OutputConfiguration> outputs;
  private final Executor executor;
  private final StateCallback state;
  private CaptureRequest parameters;
  private InputConfiguration input;

  public SessionConfiguration(int type, List<OutputConfiguration> outputs, Executor executor, StateCallback callback) {
    this.type = type;
    this.outputs = List.copyOf(outputs);
    this.executor = executor;
    state = callback;
  }
  public int getSessionType() { return type; }
  public List<OutputConfiguration> getOutputConfigurations() { return outputs; }
  public Executor getExecutor() { return executor; }
  public StateCallback getStateCallback() { return state; }
  public CaptureRequest getSessionParameters() { return parameters; }
  public void setSessionParameters(CaptureRequest request) { parameters = request; }
  public InputConfiguration getInputConfiguration() { return input; }
  public void setInputConfiguration(InputConfiguration config) { input = config; }
}
