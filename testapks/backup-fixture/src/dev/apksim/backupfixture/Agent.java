package dev.apksim.backupfixture;

import android.app.backup.BackupAgentHelper;
import android.app.backup.FullBackupDataOutput;
import android.database.sqlite.SQLiteDatabase;
import android.os.SystemClock;
import android.provider.Settings;
import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;

/** The app's own agent (scripts/saved-data-check.py): it adds files to the backup, and hears when a restore is done. */
public final class Agent extends BackupAgentHelper {
  private static SQLiteDatabase fresh;

  private File write(String name, String text) throws IOException {
    File file = new File(getFilesDir(), name);
    Files.write(file.toPath(), text.getBytes(StandardCharsets.UTF_8));
    return file;
  }

  static void make(File file, int n) {
    SQLiteDatabase.deleteDatabase(file);
    try (SQLiteDatabase db = SQLiteDatabase.openOrCreateDatabase(file, null)) {
      db.execSQL("CREATE TABLE t (n)");
      db.execSQL("INSERT INTO t VALUES (" + n + ")");
    }
  }

  @Override
  public void onCreate() {
    if (new File(getFilesDir(), "hang-create").exists()) SystemClock.sleep(20_000);
  }

  @Override
  public void onFullBackup(FullBackupDataOutput data) throws IOException {
    if (new File(getFilesDir(), "hang").exists()) SystemClock.sleep(20_000);
    File own = write("from-the-agent.txt", "quota " + data.getQuota() + ", flags " + data.getTransportFlags());
    // In the backup though it is deleted at once, and taken again by super though it is in it.
    File export = write("export.txt", "exported");
    fullBackupFile(export, data);
    export.delete();
    fullBackupFile(own, data);
    // Its last close checkpoints and deletes the log: the rows in it must be in the backup all the same.
    if (getDatabasePath("agent.db").exists()) {
      try (SQLiteDatabase db = openOrCreateDatabase("agent.db", MODE_PRIVATE, null)) {
        db.getVersion();
      }
    }
    // Made for this backup and still open, with its row only in the log: taken whole, and it keeps its lock.
    if (fresh == null) {
      fresh = SQLiteDatabase.openOrCreateDatabase(new File(getFilesDir(), "export.db"), null);
      fresh.enableWriteAheadLogging();
      fresh.execSQL("CREATE TABLE t (n)");
      fresh.execSQL("INSERT INTO t VALUES (9)");
    } else {
      fresh.execSQL("INSERT INTO t VALUES (10)");  // at the next backup it was there before, and only its log changes
    }
    // One that was there, made again for this backup.
    File rebuilt = new File(getFilesDir(), "rebuilt.db");
    make(rebuilt, 2);
    super.onFullBackup(data);
  }

  @Override
  public void onRestoreFinished() {
    String id = Settings.Secure.getString(getContentResolver(), Settings.Secure.ANDROID_ID);
    try {
      write("restored.txt", "id=" + id + " " + getApplicationContext().getClass().getName() + " started=" + BackupApp.started);
      File unlocked = new File(createDeviceProtectedStorageContext().getFilesDir(), "unlocked.txt");
      Files.write(unlocked.toPath(), "kept".getBytes(StandardCharsets.UTF_8));
    } catch (IOException e) {
      throw new IllegalStateException(e);
    }
  }
}
