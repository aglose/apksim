package dev.apksim.art;

/** setjmp and longjmp within one native call: the registers a callee keeps, in the guest's own jmp_buf. */
final class ArmJump {
  private ArmJump() {}

  static boolean is(String name) {
    return switch (name) {
      case "setjmp", "_setjmp", "sigsetjmp", "longjmp", "_longjmp", "siglongjmp" -> true;
      default -> false;
    };
  }

  // jmp_buf is 32 longs: x19 to x30, SP, d8 to d15, the signal mask and the nested call it belongs to.
  static ArmImport bind(String name) {
    return switch (name) {
      case "setjmp", "_setjmp", "sigsetjmp" -> (cpu, s) -> {
        long at = cpu.x[0];
        for (int i = 0; i < 13; i++) cpu.mem.write(at + 8L * i, 8, cpu.x[19 + i]);
        for (int i = 0; i < 8; i++) cpu.mem.write(at + 8L * (13 + i), 8, cpu.v[8 + i]);
        cpu.mem.write(at + 8 * 21, 8, name.equals("_setjmp") || name.equals("sigsetjmp") && cpu.x[1] == 0 ? -1 : s.signalMask);
        cpu.mem.write(at + 8 * 22, 8, s.depth);
        return 0;
      };
      case "longjmp", "_longjmp", "siglongjmp" -> (cpu, s) -> {
        long at = cpu.x[0], value = (int) cpu.x[1] == 0 ? 1 : (int) cpu.x[1];
        if (cpu.mem.read(at + 8 * 22, 8) != s.depth)
          throw new UnsupportedOperationException("ARM64 longjmp out of a call from Java");
        for (int i = 0; i < 13; i++) cpu.x[19 + i] = cpu.mem.read(at + 8L * i, 8);
        for (int i = 0; i < 8; i++) cpu.v[8 + i] = cpu.mem.read(at + 8L * (13 + i), 8);
        long mask = cpu.mem.read(at + 8 * 21, 8);
        if (mask != -1) s.signalMask = mask;
        cpu.jump = cpu.x[30];
        return value;
      };
      default -> null;
    };
  }
}
