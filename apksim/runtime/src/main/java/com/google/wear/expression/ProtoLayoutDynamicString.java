package com.google.wear.expression;

/** A dynamic string as ProtoLayout serializes it. Nothing evaluates it. */
public final class ProtoLayoutDynamicString {
  private final byte[] bytes;

  private ProtoLayoutDynamicString(byte[] bytes) {
    this.bytes = bytes.clone();
  }

  public static ProtoLayoutDynamicString fromBytes(byte[] bytes) {
    return new ProtoLayoutDynamicString(bytes);
  }

  public byte[] toBytes() {
    return bytes.clone();
  }
}
