#ifndef APX_ASSERT_MACROS_H
#define APX_ASSERT_MACROS_H
// Each jumps to LABEL when the check fails. `_Quiet` is the same: none of them prints here.
#define __Require(ok, label) do { if (__builtin_expect(!(ok), 0)) goto label; } while (0)
#define __Require_Action(ok, label, action) do { if (__builtin_expect(!(ok), 0)) { { action; } goto label; } } while (0)
#define __Require_noErr(error, label) __Require(0 == (error), label)
#define __Require_noErr_Action(error, label, action) __Require_Action(0 == (error), label, action)
#define __Require_Quiet __Require
#define __Require_Action_Quiet __Require_Action
#define __Require_noErr_Quiet __Require_noErr
#define __Require_noErr_Action_Quiet __Require_noErr_Action
#define __Require_String(ok, label, message) __Require(ok, label)
#define __Check(ok) do { (void)(ok); } while (0)
#define __Check_noErr(error) __Check(0 == (error))
#define __Verify(ok) __Check(ok)
#define __Verify_noErr(error) __Check(0 == (error))
#endif
