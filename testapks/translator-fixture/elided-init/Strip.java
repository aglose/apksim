import java.nio.file.Files;
import java.nio.file.Path;
import org.objectweb.asm.*;

/** Leave the invoke-direct instructions but omit the empty constructors. */
public class Strip {
  public static void main(String[] args) throws Exception {
    for (String file : args) {
      Path path = Path.of(file);
      ClassWriter out = new ClassWriter(0);
      new ClassReader(Files.readAllBytes(path)).accept(new ClassVisitor(Opcodes.ASM9, out) {
        @Override public MethodVisitor visitMethod(int flags, String name, String desc, String sig, String[] exceptions) {
          return name.equals("<init>") ? null : super.visitMethod(flags, name, desc, sig, exceptions);
        }
      }, 0);
      Files.write(path, out.toByteArray());
    }
  }
}
