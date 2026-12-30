import java.nio.file.*;
import org.objectweb.asm.*;

/** build.sh: retargets the fixture's super calls (SuperCall$Impl's of SuperCall$Mid.who to SuperCall$Base.who, and the like) as R8 does. */
public class RetargetSuper {
  public static void main(String[] a) throws Exception {
    for (String c : new String[] {"SuperCall$Impl.class", "SuperCall2$Impl.class", "SuperCall3$Impl.class", "SuperCall4$Impl.class", "MultiImpl$Impl.class",
        "ProtectedSibling$Item.class", "ProtectedSibling$Distant.class"}) {
    Path p = Path.of(a[0], "fixture", c);
    if (!Files.exists(p)) continue;
    ClassReader cr = new ClassReader(Files.readAllBytes(p));
    ClassWriter cw = new ClassWriter(0);
    cr.accept(new ClassVisitor(Opcodes.ASM9, cw) {
      @Override
      public MethodVisitor visitMethod(int acc, String n, String d, String s, String[] e) {
        return new MethodVisitor(Opcodes.ASM9, super.visitMethod(acc, n, d, s, e)) {
          @Override
          public void visitMethodInsn(int op, String o, String mn, String md, boolean itf) {
            if (op == Opcodes.INVOKESPECIAL && o.equals("fixture/SuperCall$Mid")) o = "fixture/SuperCall$Base";
            if (op == Opcodes.INVOKESPECIAL && o.equals("fixture/SuperCall2$J")) { o = "fixture/SuperCall2$Base"; itf = true; }
            if (op == Opcodes.INVOKESPECIAL && o.equals("fixture/SuperCall3$S") && mn.equals("who")) { o = "fixture/SuperCall3$K"; itf = true; }
            if (op == Opcodes.INVOKESPECIAL && o.equals("fixture/SuperCall4$C") && mn.equals("who")) o = "fixture/SuperCall4$B";
            if (op == Opcodes.INVOKESPECIAL && o.equals("fixture/MultiImpl$J")) { o = "fixture/MultiLib$Base"; itf = true; }
            if (o.equals("fixture/ProtectedSibling$Asset") && mn.equals("stubReadValue")) mn = "readValue";
            super.visitMethodInsn(op, o, mn, md, itf);
          }

          @Override
          public void visitFieldInsn(int op, String o, String fn, String fd) {
            if (o.equals("fixture/ProtectedSibling$Asset")) fn = fn.equals("stubNote") ? "note" : fn.equals("stubCount") ? "count" : fn;
            super.visitFieldInsn(op, o, fn, fd);
          }
        };
      }
    }, 0);
    Files.write(p, cw.toByteArray());
    }
  }
}
