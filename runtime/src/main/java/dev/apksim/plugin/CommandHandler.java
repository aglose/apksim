package dev.apksim.plugin;

/** Handles a text control command registered by a plugin (e.g. {@code cred}, {@code fcm}, {@code billing}). */
@FunctionalInterface
public interface CommandHandler {
  /** Executes the command on the Android main thread and returns a single-line response. */
  String handle(String[] args) throws Exception;
}
