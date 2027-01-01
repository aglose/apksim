package dev.apksim.composeapp

import java.io.FileDescriptor
import java.lang.reflect.Field

/** testapks/loader-fixture/fdfieldfixture.c: JNI access to ART's java.io.FileDescriptor.descriptor field. */
object FileDescriptorFieldFixture {
  init {
    System.loadLibrary("fdfieldfixture")
  }

  class OtherDescriptorHolder(@JvmField val descriptor: Int)

  @JvmStatic external fun getDescriptor(fd: FileDescriptor): Int

  @JvmStatic external fun setDescriptor(fd: FileDescriptor, value: Int)

  @JvmStatic external fun getDescriptorWrongSig(): Boolean

  @JvmStatic external fun getOtherClassDescriptor(obj: Any): Int

  @JvmStatic external fun toReflectedDescriptorField(): Field

  @JvmStatic external fun fromReflectedFieldGetInt(field: Field, fd: FileDescriptor): Int

  @JvmStatic external fun getDescriptorOnAttachedThread(fd: FileDescriptor): Int
}
