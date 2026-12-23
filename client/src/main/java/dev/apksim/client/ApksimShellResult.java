package dev.apksim.client;

/**
 * How a device shell command ended.
 *
 * @param status its exit status: 0 when it worked
 * @param output what it printed, errors included; the first 256 KB of it
 */
public record ApksimShellResult(int status, String output) {}
