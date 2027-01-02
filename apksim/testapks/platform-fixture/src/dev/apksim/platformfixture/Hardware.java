package dev.apksim.platformfixture;

import static dev.apksim.platformfixture.Facts.*;

import android.content.Context;
import android.media.*;
import android.location.*;
import android.print.PrintAttributes;
import android.provider.DocumentsContract;
import android.provider.Settings;
import android.net.Uri;
import android.os.*;
import android.system.*;
import java.io.*;
import java.nio.ByteBuffer;
import java.util.*;

/** Files by system call, shared memory, media formats and players, places, paper sizes, documents and settings. */
final class Hardware {
  private Hardware() {}

  static void check(Context context) {
    fact("files.all", () -> { files(context); return "ok"; });
    fact("media.all", () -> { media(context); return "ok"; });
    fact("places.all", () -> { places(); return "ok"; });
    fact("settings.all", () -> { settings(context); return "ok"; });
  }

  private static void files(Context context) throws Exception {
    File file = new File(context.getFilesDir(), "os.bin");
    FileDescriptor fd = Os.open(file.getPath(), OsConstants.O_RDWR | OsConstants.O_CREAT | OsConstants.O_TRUNC, 0600);
    fact("os.write", () -> Os.write(fd, new byte[]{1, 2, 3, 4, 5}, 1, 3) + " " + Os.lseek(fd, 0, OsConstants.SEEK_CUR));
    byte[] read = new byte[8];
    fact("os.pread", () -> Os.pread(fd, read, 0, 8, 1) + " " + Arrays.toString(read));
    Os.ftruncate(fd, 2);
    StructStat stat = Os.fstat(fd);
    fact("os.stat", () -> stat.st_size + " " + OsConstants.S_ISREG(stat.st_mode) + " " + OsConstants.S_ISDIR(stat.st_mode));
    FileDescriptor twin = Os.dup(fd);
    Os.lseek(twin, 1, OsConstants.SEEK_SET);
    fact("os.dup", () -> Os.lseek(fd, 0, OsConstants.SEEK_CUR));
    Os.close(twin);
    Os.close(fd);
    fact("os.closed", () -> fd.valid());
    try {
      Os.open(new File(context.getFilesDir(), "none/none").getPath(), OsConstants.O_RDONLY, 0);
    } catch (ErrnoException e) {
      fact("os.missing", () -> e.errno + " " + OsConstants.errnoName(e.errno) + " " + e.getMessage());
    }
    File moved = new File(context.getFilesDir(), "moved.bin");
    Os.rename(file.getPath(), moved.getPath());
    fact("os.rename", () -> file.exists() + " " + moved.length());
    Os.remove(moved.getPath());
    fact("os.remove", () -> moved.exists());
    fact("os.ids", () -> (Os.getpid() == android.os.Process.myPid()) + " " + (Os.getuid() == android.os.Process.myUid()));

    try (SharedMemory shared = SharedMemory.create("facts", 32)) {
      ByteBuffer map = shared.mapReadWrite();
      map.putInt(4, 77);
      ByteBuffer again = shared.mapReadOnly();
      fact("shared", () -> shared.getSize() + " " + again.getInt(4) + " " + again.isReadOnly() + " " + map.capacity());
      SharedMemory.unmap(map);
      SharedMemory.unmap(again);
    }
    ConditionVariable gate = new ConditionVariable();
    gate.open();
    fact("gate.open", () -> gate.block(0) || gate.block(-1));
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    fact("copy", () -> FileUtils.copy(new ByteArrayInputStream(new byte[]{1, 2, 3}), out) + " " + out.size());
  }

  private static void media(Context context) {
    MediaFormat format = MediaFormat.createVideoFormat("video/avc", 640, 480);
    format.setInteger(MediaFormat.KEY_FRAME_RATE, 30);
    format.setFloat("speed", 1.5f);
    format.setString("name", "a");
    fact("format", () -> format.getInteger(MediaFormat.KEY_WIDTH) + " " + format.getInteger("none", 5) + " " + format.getNumber(MediaFormat.KEY_FRAME_RATE)
        + " " + format.getFloat("speed") + " " + format.getString("name") + " " + format.containsKey("none"));
    fact("format.keys", () -> new TreeSet<>(format.getKeys()));
    try {
      format.getInteger("none");
    } catch (NullPointerException e) {
      fact("format.missing", () -> "NullPointerException");
    }
    AudioFormat audio = new AudioFormat.Builder().setSampleRate(44100).setEncoding(AudioFormat.ENCODING_PCM_16BIT)
        .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).build();
    fact("audio", () -> audio.getSampleRate() + " " + audio.getChannelCount() + " " + audio.getFrameSizeInBytes() + " " + audio.getEncoding()
        + " " + audio.getChannelMask() + " " + audio.equals(new AudioFormat.Builder(audio).build()));
    PlaybackParams params = new PlaybackParams().setSpeed(2f).setPitch(1.5f);
    fact("speed", () -> params.getSpeed() + " " + params.getPitch());
    try {
      new PlaybackParams().getSpeed();
    } catch (IllegalStateException e) {
      fact("speed.unset", () -> e.getMessage());
    }
    MediaPlayer player = new MediaPlayer();
    fact("player", () -> player.isPlaying() + " " + player.isLooping());
    player.setLooping(true);
    fact("player.looping", () -> player.isLooping());
    player.release();
    fact("rating", () -> Rating.newStarRating(Rating.RATING_5_STARS, 4f).getStarRating() + " " + Rating.newHeartRating(true).hasHeart()
        + " " + Rating.newUnratedRating(Rating.RATING_HEART).isRated() + " " + Rating.newPercentageRating(40f).getPercentRating());
  }

  private static void places() {
    Location here = new Location("gps"), there = new Location("gps");
    here.setLatitude(52.52);
    here.setLongitude(13.405);
    there.setLatitude(48.8566);
    there.setLongitude(2.3522);
    fact("distance", () -> Math.round(here.distanceTo(there)) + " " + Math.round(here.bearingTo(there)));
    fact("place", () -> here.hasAccuracy() + " " + here.getProvider() + " " + here.hasSpeed());
    here.setAccuracy(3f);
    fact("accuracy", () -> here.hasAccuracy() + " " + here.getAccuracy());
    fact("degrees", () -> Location.convert(13.405, Location.FORMAT_SECONDS) + " " + Location.convert("13:24:18") + " " + Location.convert(-1.5, Location.FORMAT_MINUTES));
    Address address = new Address(Locale.US);
    address.setAddressLine(0, "1 Main St");
    address.setLocality("Springfield");
    fact("address", () -> address.getMaxAddressLineIndex() + " " + address.getAddressLine(0) + " " + address.getLocality() + " " + address.hasLatitude());
    PrintAttributes.MediaSize a4 = PrintAttributes.MediaSize.ISO_A4;
    fact("paper", () -> a4.getId() + " " + a4.getWidthMils() + "x" + a4.getHeightMils() + " " + a4.isPortrait() + " " + a4.asLandscape().getWidthMils());
    PrintAttributes print = new PrintAttributes.Builder().setMediaSize(a4).setColorMode(PrintAttributes.COLOR_MODE_COLOR)
        .setMinMargins(PrintAttributes.Margins.NO_MARGINS).build();
    fact("print", () -> print.getColorMode() + " " + print.getMediaSize().equals(a4) + " " + print.getMinMargins().getLeftMils() + " " + print.getDuplexMode());
  }

  private static void settings(Context context) throws Exception {
    Uri tree = DocumentsContract.buildTreeDocumentUri("a.b", "root:x y");
    fact("tree", () -> tree + " " + DocumentsContract.getTreeDocumentId(tree) + " " + DocumentsContract.isTreeUri(tree));
    Uri child = DocumentsContract.buildDocumentUriUsingTree(tree, "root:x y/z");
    fact("document", () -> child + " " + DocumentsContract.getDocumentId(child) + " " + DocumentsContract.isDocumentUri(context, child));
    fact("children", () -> DocumentsContract.buildChildDocumentsUriUsingTree(tree, "q"));
    fact("setting", () -> Settings.System.getInt(context.getContentResolver(), "facts_none", 7) + " " + Settings.Global.getString(context.getContentResolver(), "facts_none"));
    try {
      Settings.System.getInt(context.getContentResolver(), "facts_none");
    } catch (Settings.SettingNotFoundException e) {
      fact("setting.missing", () -> e.getMessage());
    }
    fact("setting.uri", () -> Settings.System.getUriFor("a_b"));
    fact("setting.airplane", () -> Settings.Global.getInt(context.getContentResolver(), Settings.Global.AIRPLANE_MODE_ON, 0));
    fact("setting.id", () -> Settings.Secure.getString(context.getContentResolver(), Settings.Secure.ANDROID_ID).length());
  }
}
