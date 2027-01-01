// Message dispatch and the other places where Darwin's calling convention needs assembly.
    .text
    .arch armv8-a

// Cache (objc.c ApxCache): { u64 mask; u64 pad; { sel, imp } entries[mask + 1] }, at class + 16, open addressing by
// selector address. An entry's imp is stored before its selector (release), so reading it after an acquiring load of a
// matching selector is safe while another thread fills the cache.
.macro CACHE_LOOKUP cls, miss
    ldr x10, [\cls, #16]
    ldr x11, [x10], #16
    lsr x12, x1, #3
1:  and x12, x12, x11
    add x13, x10, x12, lsl #4
    ldar x14, [x13]
    cmp x14, x1
    b.ne 2f
    ldr x16, [x13, #8]
    br x16
2:  cbz x14, \miss
    add x12, x12, #1
    b 1b
.endm

// Functions with a frame describe it to the unwinder (eh.c), since what they call may throw.
.macro PUSH_FRAME size
    stp x29, x30, [sp, #-\size]!
    .cfi_def_cfa_offset \size
    .cfi_offset 29, -\size
    .cfi_offset 30, 8 - \size
.endm
.macro POP_FRAME size
    ldp x29, x30, [sp], #\size
    .cfi_def_cfa_offset 0
    .cfi_restore 29
    .cfi_restore 30
.endm

// Keeps every argument register over a call to C.
.macro SAVE_ARGS
    PUSH_FRAME 224
    mov x29, sp
    stp x0, x1, [sp, #16]
    stp x2, x3, [sp, #32]
    stp x4, x5, [sp, #48]
    stp x6, x7, [sp, #64]
    str x8, [sp, #80]
    stp q0, q1, [sp, #96]
    stp q2, q3, [sp, #128]
    stp q4, q5, [sp, #160]
    stp q6, q7, [sp, #192]
.endm
.macro RESTORE_ARGS
    ldp q6, q7, [sp, #192]
    ldp q4, q5, [sp, #160]
    ldp q2, q3, [sp, #128]
    ldp q0, q1, [sp, #96]
    ldr x8, [sp, #80]
    ldp x6, x7, [sp, #64]
    ldp x4, x5, [sp, #48]
    ldp x2, x3, [sp, #32]
    ldp x0, x1, [sp, #16]
    POP_FRAME 224
.endm

    .set in_function, 0
.macro FUNC name
    .if in_function
    .cfi_endproc
    .endif
    .set in_function, 1
    .p2align 4
    .globl \name
    .type \name, %function
\name:
    .cfi_startproc
.endm

FUNC objc_msgSend
    cbz x0, apx_return_zero
    ldr x9, [x0]
    CACHE_LOOKUP x9, 3f
3:  SAVE_ARGS
    mov x2, x9
    bl apx_objc_lookup              // (self, sel, class) -> imp, never NULL
    mov x16, x0
    RESTORE_ARGS
    br x16

FUNC apx_return_zero
    mov x0, #0
    mov x1, #0
    movi v0.2d, #0
    movi v1.2d, #0
    movi v2.2d, #0
    movi v3.2d, #0
    ret

// x0: struct objc_super *. objc_msgSendSuper2's second field is the current class, objc_msgSendSuper's its superclass.
FUNC objc_msgSendSuper2
    ldp x0, x9, [x0]
    ldr x9, [x9, #8]
    b 4f
FUNC objc_msgSendSuper
    ldp x0, x9, [x0]
4:  cbz x0, apx_return_zero
    cbz x9, apx_return_zero
    CACHE_LOOKUP x9, 5f
5:  SAVE_ARGS
    mov x2, x9
    bl apx_objc_lookup
    mov x16, x0
    RESTORE_ARGS
    br x16

// The IMP of a message nobody implements. Builds an ApxCallFrame {x0-x8, pad, q0-q7, sp} for apx_objc_forward, which returns
// a new receiver to send to (forwardingTargetForSelector:), or NULL with the result in the frame.
FUNC apx_forward_imp
    PUSH_FRAME 240
    mov x29, sp
    stp x0, x1, [sp, #16]
    stp x2, x3, [sp, #32]
    stp x4, x5, [sp, #48]
    stp x6, x7, [sp, #64]
    stp x8, xzr, [sp, #80]
    stp q0, q1, [sp, #96]
    stp q2, q3, [sp, #128]
    stp q4, q5, [sp, #160]
    stp q6, q7, [sp, #192]
    add x9, sp, #240
    str x9, [sp, #224]
    add x0, sp, #16
    bl apx_objc_forward
    mov x9, x0
    ldp q0, q1, [sp, #96]
    ldp q2, q3, [sp, #128]
    ldp x0, x1, [sp, #16]
    cbnz x9, 6f
    .cfi_remember_state
    POP_FRAME 240
    ret
    .cfi_restore_state
6:  ldp x2, x3, [sp, #32]
    ldp x4, x5, [sp, #48]
    ldp x6, x7, [sp, #64]
    ldr x8, [sp, #80]
    ldp q4, q5, [sp, #160]
    ldp q6, q7, [sp, #192]
    POP_FRAME 240
    mov x0, x9
    b objc_msgSend

// The same for apps, which install it as a method's code (Aspects, ReactiveCocoa). Of its own address, since a method that has
// it counts as implemented.
FUNC _objc_msgForward
    b apx_forward_imp

// method_invoke(receiver, method, args...): a Method is {selector, types, imp} (objc.c).
FUNC method_invoke
    ldr x16, [x1, #16]
    ldr x1, [x1]
    br x16

// void apx_invoke(void *fn, ApxCallFrame *frame, size_t stack_len)
FUNC apx_invoke
    PUSH_FRAME 32
    mov x29, sp
    .cfi_def_cfa_register 29
    stp x19, x20, [sp, #16]
    .cfi_offset 19, -16
    .cfi_offset 20, -8
    mov x19, x1
    mov x16, x0
    add x9, x2, #15
    and x9, x9, #~15
    sub sp, sp, x9
    ldr x10, [x19, #208]            // frame->sp
    mov x11, sp
7:  cbz x9, 8f
    ldp x12, x13, [x10], #16
    stp x12, x13, [x11], #16
    sub x9, x9, #16
    b 7b
8:  ldp q0, q1, [x19, #80]
    ldp q2, q3, [x19, #112]
    ldp q4, q5, [x19, #144]
    ldp q6, q7, [x19, #176]
    ldp x0, x1, [x19]
    ldp x2, x3, [x19, #16]
    ldp x4, x5, [x19, #32]
    ldp x6, x7, [x19, #48]
    ldr x8, [x19, #64]
    blr x16
    stp x0, x1, [x19]
    stp q0, q1, [x19, #80]
    stp q2, q3, [x19, #112]
    mov sp, x29
    .cfi_def_cfa_register 31
    ldp x19, x20, [sp, #16]
    .cfi_restore 19
    .cfi_restore 20
    POP_FRAME 32
    ret

// void apx_callout(void *fn, void *a, size_t b): see host.h.
FUNC apx_callout
    .cfi_personality 0x1b, apx_callout_personality
    PUSH_FRAME 16
    mov x29, sp
    mov x9, x0
    mov x0, x1
    mov x1, x2
    blr x9
    POP_FRAME 16
    ret

// objc_retain_xN / objc_release_xN: the ordinary call with the argument in register N.
.macro CUSTOM_RR n
FUNC objc_retain_x\n
    mov x0, x\n
    b objc_retain
FUNC objc_release_x\n
    mov x0, x\n
    b objc_release
.endm
    CUSTOM_RR 0
    CUSTOM_RR 1
    CUSTOM_RR 2
    CUSTOM_RR 3
    CUSTOM_RR 4
    CUSTOM_RR 5
    CUSTOM_RR 6
    CUSTOM_RR 7
    CUSTOM_RR 8
    CUSTOM_RR 9
    CUSTOM_RR 10
    CUSTOM_RR 11
    CUSTOM_RR 12
    CUSTOM_RR 13
    CUSTOM_RR 14
    CUSTOM_RR 15
    CUSTOM_RR 19
    CUSTOM_RR 20
    CUSTOM_RR 21
    CUSTOM_RR 22
    CUSTOM_RR 23
    CUSTOM_RR 24
    CUSTOM_RR 25
    CUSTOM_RR 26
    CUSTOM_RR 27
    CUSTOM_RR 28

// Where thunks (thunks.c) go. x17 = the name; logs a gap once per call site name and returns zeros.
FUNC apx_missing_common
    PUSH_FRAME 16
    mov x29, sp
    mov x0, x17
    bl apx_missing_called
    POP_FRAME 16
    b apx_return_zero

// Darwin's thread-local access: x0 = descriptor {thunk, image, offset}; returns the address in x0 and may change only x0,
// x16, x17 and flags.
FUNC apx_tlv_get
    PUSH_FRAME 400
    mov x29, sp
    stp x1, x2, [sp, #16]
    stp x3, x4, [sp, #32]
    stp x5, x6, [sp, #48]
    stp x7, x8, [sp, #64]
    stp x9, x10, [sp, #80]
    stp x11, x12, [sp, #96]
    stp x13, x14, [sp, #112]
    str x15, [sp, #128]
    stp q0, q1, [sp, #144]
    stp q2, q3, [sp, #176]
    stp q4, q5, [sp, #208]
    stp q6, q7, [sp, #240]
    stp q16, q17, [sp, #272]
    stp q18, q19, [sp, #304]
    stp q20, q21, [sp, #336]
    stp q22, q23, [sp, #368]
    sub sp, sp, #128
    .cfi_adjust_cfa_offset 128
    stp q24, q25, [sp]
    stp q26, q27, [sp, #32]
    stp q28, q29, [sp, #64]
    stp q30, q31, [sp, #96]
    bl apx_tlv_address
    ldp q24, q25, [sp]
    ldp q26, q27, [sp, #32]
    ldp q28, q29, [sp, #64]
    ldp q30, q31, [sp, #96]
    add sp, sp, #128
    .cfi_adjust_cfa_offset -128
    ldp x1, x2, [sp, #16]
    ldp x3, x4, [sp, #32]
    ldp x5, x6, [sp, #48]
    ldp x7, x8, [sp, #64]
    ldp x9, x10, [sp, #80]
    ldp x11, x12, [sp, #96]
    ldp x13, x14, [sp, #112]
    ldr x15, [sp, #128]
    ldp q0, q1, [sp, #144]
    ldp q2, q3, [sp, #176]
    ldp q4, q5, [sp, #208]
    ldp q6, q7, [sp, #240]
    ldp q16, q17, [sp, #272]
    ldp q18, q19, [sp, #304]
    ldp q20, q21, [sp, #336]
    ldp q22, q23, [sp, #368]
    POP_FRAME 400
    ret

// Variadic C functions: Darwin passes the variable arguments on the stack only, so the address of the first one is SP at
// entry. Each stub hands it to the C function in the next free argument register (libc.c).
.macro VARIADIC name, reg
FUNC apx_va_\name
    mov \reg, sp
    b sh_\name
.endm
    VARIADIC printf, x1
    VARIADIC fprintf, x2
    VARIADIC sprintf, x2
    VARIADIC snprintf, x3
    VARIADIC asprintf, x2
    VARIADIC sscanf, x2
    VARIADIC fscanf, x2
    VARIADIC dprintf, x2
    VARIADIC err, x2
    VARIADIC errx, x2
    VARIADIC errc, x3
    VARIADIC warn, x1
    VARIADIC warnx, x1
    VARIADIC warnc, x2
    VARIADIC open, x2
    VARIADIC openat, x3
    VARIADIC fcntl, x2
    VARIADIC ioctl, x2
    VARIADIC sprintf_chk, x4
    VARIADIC snprintf_chk, x5
    VARIADIC fprintf_chk, x3
    VARIADIC printf_chk, x2
    VARIADIC scanf, x1
    VARIADIC snprintf_l, x4
    VARIADIC sprintf_l, x3
    VARIADIC fprintf_l, x3
    VARIADIC asprintf_l, x3
    VARIADIC sscanf_l, x3
    VARIADIC syslog, x2
    VARIADIC sem_open, x2
    VARIADIC swprintf, x3
    VARIADIC sqlite3_mprintf, x1
    VARIADIC sqlite3_snprintf, x3
    VARIADIC sqlite3_str_appendf, x2
    VARIADIC sqlite3_log, x2
    VARIADIC sqlite3_config, x1
    VARIADIC sqlite3_db_config, x2
    VARIADIC sqlite3_vtab_config, x2

// setjmp/longjmp for Darwin's 192-byte jmp_buf (glibc's is larger). No signal mask.
FUNC apx_setjmp
    stp x19, x20, [x0]
    stp x21, x22, [x0, #16]
    stp x23, x24, [x0, #32]
    stp x25, x26, [x0, #48]
    stp x27, x28, [x0, #64]
    stp x29, x30, [x0, #80]
    mov x2, sp
    str x2, [x0, #96]
    stp d8, d9, [x0, #112]
    stp d10, d11, [x0, #128]
    stp d12, d13, [x0, #144]
    stp d14, d15, [x0, #160]
    mov w0, #0
    ret
FUNC apx_longjmp
    ldp x19, x20, [x0]
    ldp x21, x22, [x0, #16]
    ldp x23, x24, [x0, #32]
    ldp x25, x26, [x0, #48]
    ldp x27, x28, [x0, #64]
    ldp x29, x30, [x0, #80]
    ldr x2, [x0, #96]
    mov sp, x2
    ldp d8, d9, [x0, #112]
    ldp d10, d11, [x0, #128]
    ldp d12, d13, [x0, #144]
    ldp d14, d15, [x0, #160]
    cmp w1, #0
    csinc w0, w1, wzr, ne
    ret
    .cfi_endproc

    .section .note.GNU-stack,"",%progbits
