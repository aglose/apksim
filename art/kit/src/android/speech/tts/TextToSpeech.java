package android.speech.tts;

import android.content.Context;
import android.media.AudioAttributes;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.ParcelFileDescriptor;
import java.io.File;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Objects;
import java.util.Set;

/** Speech on a device without a speech engine: the listener hears ERROR, and every call after it fails as it does there. */
public class TextToSpeech {
  public static final int SUCCESS = 0, ERROR = -1, STOPPED = -2, ERROR_SYNTHESIS = -3, ERROR_SERVICE = -4, ERROR_OUTPUT = -5, ERROR_NETWORK = -6,
      ERROR_NETWORK_TIMEOUT = -7, ERROR_INVALID_REQUEST = -8, ERROR_NOT_INSTALLED_YET = -9;
  public static final int QUEUE_FLUSH = 0, QUEUE_ADD = 1;
  public static final int LANG_COUNTRY_VAR_AVAILABLE = 2, LANG_COUNTRY_AVAILABLE = 1, LANG_AVAILABLE = 0, LANG_MISSING_DATA = -1, LANG_NOT_SUPPORTED = -2;
  public static final String ACTION_TTS_QUEUE_PROCESSING_COMPLETED = "android.speech.tts.TTS_QUEUE_PROCESSING_COMPLETED";

  public interface OnInitListener { void onInit(int status); }
  @Deprecated public interface OnUtteranceCompletedListener { void onUtteranceCompleted(String utteranceId); }

  /** Its strings are constants, which the compiler puts into the app. */
  public class Engine {}

  public static class EngineInfo {
    public String name, label;
    public int icon;
    public EngineInfo() {}
    @Override public String toString() { return "EngineInfo{name=" + name + "}"; }
  }

  public TextToSpeech(Context context, OnInitListener listener) { this(context, listener, null); }
  public TextToSpeech(Context context, OnInitListener listener, String engine) {
    Objects.requireNonNull(context);
    // The app has not got this object yet while it is being made.
    if (listener != null) new Handler(Looper.getMainLooper()).post(() -> listener.onInit(ERROR));
  }

  public void shutdown() {}
  public int addSpeech(String text, String packagename, int resourceId) { return SUCCESS; }
  public int addSpeech(CharSequence text, String packagename, int resourceId) { return SUCCESS; }
  public int addSpeech(String text, String filename) { return SUCCESS; }
  public int addSpeech(CharSequence text, File file) { return SUCCESS; }
  public int addSpeech(CharSequence text, Uri uri) { return SUCCESS; }
  public int addEarcon(String earcon, String packagename, int resourceId) { return SUCCESS; }
  @Deprecated public int addEarcon(String earcon, String filename) { return SUCCESS; }
  public int addEarcon(String earcon, File file) { return SUCCESS; }
  public int addEarcon(String earcon, Uri uri) { return SUCCESS; }
  public int speak(CharSequence text, int queueMode, Bundle params, String utteranceId) { return ERROR; }
  @Deprecated public int speak(String text, int queueMode, HashMap<String, String> params) { return ERROR; }
  public int playEarcon(String earcon, int queueMode, Bundle params, String utteranceId) { return ERROR; }
  @Deprecated public int playEarcon(String earcon, int queueMode, HashMap<String, String> params) { return ERROR; }
  public int playSilentUtterance(long durationInMs, int queueMode, String utteranceId) { return ERROR; }
  @Deprecated public int playSilence(long durationInMs, int queueMode, HashMap<String, String> params) { return ERROR; }
  @Deprecated public Set<String> getFeatures(Locale locale) { return null; }
  public boolean isSpeaking() { return false; }
  public int stop() { return ERROR; }
  public int setSpeechRate(float speechRate) { return speechRate > 0 ? SUCCESS : ERROR; }
  public int setPitch(float pitch) { return pitch > 0 ? SUCCESS : ERROR; }
  public int setAudioAttributes(AudioAttributes audioAttributes) { return audioAttributes != null ? SUCCESS : ERROR; }
  @Deprecated public Locale getDefaultLanguage() { return null; }
  public int setLanguage(Locale loc) { return LANG_NOT_SUPPORTED; }
  @Deprecated public Locale getLanguage() { return null; }
  public Set<Locale> getAvailableLanguages() { return null; }
  public Set<Voice> getVoices() { return null; }
  public int setVoice(Voice voice) { return ERROR; }
  public Voice getVoice() { return null; }
  public Voice getDefaultVoice() { return null; }
  public int isLanguageAvailable(Locale loc) { return LANG_NOT_SUPPORTED; }
  public int synthesizeToFile(CharSequence text, Bundle params, ParcelFileDescriptor file, String utteranceId) { return ERROR; }
  public int synthesizeToFile(CharSequence text, Bundle params, File file, String utteranceId) { return ERROR; }
  @Deprecated public int synthesizeToFile(String text, HashMap<String, String> params, String filename) { return ERROR; }
  @Deprecated public int setOnUtteranceCompletedListener(OnUtteranceCompletedListener listener) { return SUCCESS; }
  public int setOnUtteranceProgressListener(UtteranceProgressListener listener) { return SUCCESS; }
  @Deprecated public int setEngineByPackageName(String enginePackageName) { return ERROR; }
  public String getDefaultEngine() { return ""; }
  @Deprecated public boolean areDefaultsEnforced() { return false; }
  public List<EngineInfo> getEngines() { return new ArrayList<>(Collections.<EngineInfo>emptyList()); }
  public static int getMaxSpeechInputLength() { return 4000; }
}
