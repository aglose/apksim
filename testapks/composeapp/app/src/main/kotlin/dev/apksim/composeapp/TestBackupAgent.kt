package dev.apksim.composeapp

import android.app.backup.BackupAgentHelper
import android.app.backup.FullBackupDataOutput
import android.provider.Settings
import java.io.File

/** The app's own agent (scripts/saved-data-check.py): it adds a file to the backup, and hears when a restore is done. */
class TestBackupAgent : BackupAgentHelper() {
    override fun onFullBackup(data: FullBackupDataOutput) {
        File(filesDir, "from-the-agent.txt").writeText("quota ${data.quota}, flags ${data.transportFlags}")
        // In the backup though it is deleted at once, and taken again by super though it is in it.
        val export = File(filesDir, "export.txt").apply { writeText("exported") }
        fullBackupFile(export, data)
        export.delete()
        fullBackupFile(File(filesDir, "from-the-agent.txt"), data)
        // Its last close checkpoints and deletes the log: the rows in it must be in the backup all the same.
        if (getDatabasePath("agent.db").exists()) openOrCreateDatabase("agent.db", MODE_PRIVATE, null).use { it.version }
        super.onFullBackup(data)
    }

    override fun onRestoreFinished() {
        val id = Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID)
        File(filesDir, "restored.txt").writeText("id=$id ${applicationContext.javaClass.name} started=${ComposeApp.started}")
        File(createDeviceProtectedStorageContext().filesDir, "unlocked.txt").writeText("kept")
    }
}
