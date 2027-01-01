package dev.apksim.art;

/** A function a guest library imports from Android. Arguments and floating-point results are in the registers. */
interface ArmImport { long call(ArmCpu cpu, ArmRuntime.State state); }
