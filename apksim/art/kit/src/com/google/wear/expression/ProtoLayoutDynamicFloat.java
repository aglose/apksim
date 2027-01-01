package com.google.wear.expression;

/** A dynamic float as ProtoLayout serializes it. Nothing evaluates it. */
public final class ProtoLayoutDynamicFloat {
  private final byte[] bytes;

  private ProtoLayoutDynamicFloat(byte[] bytes) {
    this.bytes = bytes.clone();
  }

  public static ProtoLayoutDynamicFloat fromBytes(byte[] bytes) {
    return new ProtoLayoutDynamicFloat(bytes);
  }

  public byte[] toBytes() {
    return bytes.clone();
  }
}
