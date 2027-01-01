import java.nio.file.Files;
import java.nio.file.Path;
import org.objectweb.asm.*;

/** Give the enum its original names while leaving its fields and the annotation references minified. */
public class Names {
  public static void main(String[] args) throws Exception {
    Path path = Path.of(args[0]);
    ClassWriter out = new ClassWriter(0);
    new ClassReader(Files.readAllBytes(path)).accept(new ClassVisitor(Opcodes.ASM9, out) {
      @Override public MethodVisitor visitMethod(int flags, String name, String desc, String sig, String[] exceptions) {
        MethodVisitor mv = super.visitMethod(flags, name, desc, sig, exceptions);
        if (!name.equals("<clinit>")) return mv;
        return new MethodVisitor(Opcodes.ASM9, mv) {
          @Override public void visitLdcInsn(Object v) {
            super.visitLdcInsn("a".equals(v) ? "FIRST" : "b".equals(v) ? "SECOND" : "i".equals(v) ? "NINTH" : v);
          }
        };
      }
    }, 0);
    Files.write(path, out.toByteArray());
  }
}
