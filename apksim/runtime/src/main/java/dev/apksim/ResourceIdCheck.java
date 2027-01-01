package dev.apksim;

/**
 * Checks {@link Nodes#isResourceId} and {@link InspectTree#isId} on a plain JVM (scripts/check-resource-ids.sh):
 * non-resource view ids (NO_ID = -1, 0, View.generateViewId(), React Native Fabric view tags, small negative ints and
 * type-0 values) must be rejected before reaching {@code Resources.getResource*Name}, while framework (0x01),
 * shared/split (0x02..0x7e, 0x80..0xfe) and app (0x7f) resource ids must pass.
 */
public final class ResourceIdCheck {
  private ResourceIdCheck() {}

  public static void main(String[] args) {
    int failed = 0;
    int[] nonResource = {
      -1,  // View.NO_ID
      0,
      1,
      0x0000009e,
      0x000005b4,
      0x00ffffff,
      -2,
      -100,
      0x01000000,
      0x01000001,
      0x7f000000,
      0x7f000001,
      0x80000001,
      0xfe000001,
      0xff000000,
      0xff010001,
    };
    for (int id : nonResource) {
      failed += expect("Nodes.isResourceId(" + hex(id) + ")", Nodes.isResourceId(id), false);
    }

    int[] validResource = {
      0x01010000,
      0x01020002,
      0x02010001,
      0x7e010001,
      0x7f080001,
      0x80010001,
      0xfeff0000,
    };
    for (int id : validResource) {
      failed += expect("Nodes.isResourceId(" + hex(id) + ")", Nodes.isResourceId(id), true);
    }

    int[] notLayoutParamId = {
      0,
      -1,  // View.NO_ID
      -2,
      0x000005b4,
      0x40000064,
      0x01000001,
      0x7f000001,
      0x80000001,
      0xff123456,
    };
    for (int id : notLayoutParamId) {
      failed += expect("InspectTree.isId(" + hex(id) + ")", InspectTree.isId(id), false);
    }

    int[] layoutParamId = {
      0x01020002,
      0x7f080001,
      0x80010001,
      0xfeff0000,
    };
    for (int id : layoutParamId) {
      failed += expect("InspectTree.isId(" + hex(id) + ")", InspectTree.isId(id), true);
    }

    if (failed > 0) {
      System.err.println("resource ids: " + failed + " check(s) failed");
      System.exit(1);
    }
    System.out.println("resource ids: passed");
  }

  private static String hex(int id) {
    return String.format("0x%08x", id);
  }

  private static int expect(String name, boolean got, boolean want) {
    if (got == want) return 0;
    System.err.println("FAIL " + name + ": want " + want + ", got " + got);
    return 1;
  }
}
