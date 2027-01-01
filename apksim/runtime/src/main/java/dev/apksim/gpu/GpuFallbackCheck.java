package dev.apksim.gpu;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.RecordingCanvas;
import android.graphics.Rect;
import android.graphics.RenderEffect;
import android.graphics.Shader;
import android.view.View;
import dev.apksim.Answers;
import dev.apksim.gpu.GpuFallbacks.Reason;

/** selftest gpu: exercise the real decisions, including the CPU-only path in the Linux image. */
public final class GpuFallbackCheck {
  private GpuFallbackCheck() {}

  public static String run(Context context) {
    long blur = Reason.layerBlur.count(), chain = Reason.layerChain.count(), plain = Reason.layerPlainNode.count();
    RenderEffect effect = GpuEffects.createBlurEffect(2, 2, Shader.TileMode.CLAMP);
    RenderEffect pair = RenderEffect.createChainEffect(effect, effect);
    GpuRenderNode node = new GpuRenderNode("selftest");
    node.setRenderEffect(effect);
    node.setRenderEffect(pair);
    node.setRenderEffect(null);
    View view = new View(context);
    view.setRenderEffect(effect);
    view.setRenderEffect(null);
    if (Reason.layerBlur.count() != blur + 1 || Reason.layerChain.count() != chain + 1
        || Reason.layerPlainNode.count() != plain + 1) return Answers.failed("error: effect fallback counts");

    boolean metal = dev.apksim.HostOs.MAC && !Boolean.getBoolean("apksim.noGpu") && !dev.apksim.Snapshot.ON;
    Reason input = metal ? Reason.shaderInput : Reason.shaderDisabled;
    long before = input.count();
    TrackedRuntimeShader shader = new TrackedRuntimeShader("uniform shader child; half4 main(float2 p) { return child.eval(p); }");
    shader.setInputShader("child", new LinearGradient(0, 0, 16, 0, 0xffff0000, 0xff0000ff, Shader.TileMode.CLAMP));
    Paint paint = new Paint();
    paint.setShader(shader);
    long small = Reason.bitmapSmall.count();
    Bitmap target = Bitmap.createBitmap(16, 16, Bitmap.Config.ARGB_8888);
    try {
      RecordingCanvas canvas = node.beginRecording(32, 32);
      try {
        GpuCanvas.drawRect(canvas, 0, 0, 16, 16, paint);
        canvas.drawBitmap(target, null, new Rect(0, 0, 32, 32), new Paint(Paint.FILTER_BITMAP_FLAG));
      } finally {
        node.endRecording();
      }
    } finally {
      node.discardDisplayList();
      target.recycle();
    }
    if (input.count() != before + 1 || paint.getShader() != shader) return Answers.failed("error: shader fallback");
    if (GpuBitmaps.ENABLED && Reason.bitmapSmall.count() != small + 1) return Answers.failed("error: bitmap fallback");
    return "ok gpu " + input;
  }
}
