// Windows HotSpot -> Android x86_64. Each permanent RegisterNatives entry
// identifies a method. No generated or writable executable memory.
.text
.p2align 4
.globl jni_entries
jni_entries:
.set slot, 0
.rept 4096
  movl $slot, %r10d
  jmp enter_guest
  .p2align 4,0x90
  .set slot, slot+1
.endr

// Spill the four Windows parameter positions to the caller's home space.
// prepare_guest splits them and the remaining stack arguments into the
// independent SysV register banks, with excess words in outgoing stack order.
.seh_proc enter_guest
enter_guest:
  movq %rcx, 8(%rsp)
  movq %rdx, 16(%rsp)
  movq %r8, 24(%rsp)
  movq %r9, 32(%rsp)
  pushq %rdi
  .seh_pushreg rdi
  pushq %rsi
  .seh_pushreg rsi
  subq $2376, %rsp
  .seh_stackalloc 2376
  .set offset, 2208
  .irp reg,6,7,8,9,10,11,12,13,14,15
    movaps %xmm\reg, offset(%rsp)
    .seh_savexmm %xmm\reg, offset
    .set offset, offset+16
  .endr
  .seh_endprologue
  movl %r10d, %ecx
  leaq 2400(%rsp), %rdx
  movq %xmm2, %r8
  movq %xmm3, %r9
  leaq 48(%rsp), %rax
  movq %rax, 32(%rsp)
  call prepare_guest
  // GuestFrame starts at rsp+48: 256 spill slots, 6 GPRs, 8 vector slots.
  movq 2096(%rsp), %rdi
  movq 2104(%rsp), %rsi
  movq 2112(%rsp), %rdx
  movq 2120(%rsp), %rcx
  movq 2128(%rsp), %r8
  movq 2136(%rsp), %r9
  .set offset, 2144
  .irp reg,0,1,2,3,4,5,6,7
    movq offset(%rsp), %xmm\reg
    .set offset, offset+8
  .endr
  addq $48, %rsp
  call *%rax
  subq $48, %rsp
  .set offset, 2208
  .irp reg,6,7,8,9,10,11,12,13,14,15
    movaps offset(%rsp), %xmm\reg
    .set offset, offset+16
  .endr
  addq $2376, %rsp
  popq %rsi
  popq %rdi
  ret
.seh_endproc

// Android jmp_buf saves the SysV nonvolatile registers. Do not unwind
// Windows frames or pass a guest buffer to the Windows CRT.
.globl guest_setjmp
guest_setjmp:
  movq %rbx, 0(%rdi)
  movq %rbp, 8(%rdi)
  movq %r12, 16(%rdi)
  movq %r13, 24(%rdi)
  movq %r14, 32(%rdi)
  movq %r15, 40(%rdi)
  leaq 8(%rsp), %rax
  movq %rax, 48(%rdi)
  movq (%rsp), %rax
  movq %rax, 56(%rdi)
  xorl %eax, %eax
  ret

.globl guest_longjmp
guest_longjmp:
  movq 0(%rdi), %rbx
  movq 8(%rdi), %rbp
  movq 16(%rdi), %r12
  movq 24(%rdi), %r13
  movq 32(%rdi), %r14
  movq 40(%rdi), %r15
  movq 48(%rdi), %rsp
  cmpl $1, %esi
  movl %esi, %eax
  adcl $0, %eax
  jmp *56(%rdi)
