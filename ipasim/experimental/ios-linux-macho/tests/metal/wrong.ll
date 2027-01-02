; Functions that no compiler of shaders makes of a sensible source, for safe.c. Where a name begins with llvm_ the test writes llvm. in its place, as LLVM
; itself does not take functions of its own with other types.
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64"
@big = external addrspace(2) constant float
declare i1 @air.is_function_constant_defined(ptr addrspace(2))
define float @defined(float %a) {
  %d = call i1 @air.is_function_constant_defined(ptr addrspace(2) @big)
  %r = uitofp i1 %d to float
  ret float %r
}
define float @marked(float %a) {  ; a number that looked like the address of a variable of a group
  %c = fcmp olt float %a, 1.0e9
  %p = select i1 %c, ptr inttoptr (i64 8817203577815564288 to ptr), ptr null
  %n = ptrtoint ptr %p to i64
  %l = trunc i64 %n to i32
  %r = uitofp i32 %l to float
  ret float %r
}
declare [4096 x float] @air.sincos.f(float, ptr)
define float @sincos(float %a) {
  %p = alloca float
  %r = call [4096 x float] @air.sincos.f(float %a, ptr %p)
  %x = extractvalue [4096 x float] %r, 4000
  ret float %x
}
declare [4096 x i32] @llvm_expect.i32(i32, i32)
define float @expect(float %a) {
  %i = fptosi float %a to i32
  %r = call [4096 x i32] @llvm_expect.i32(i32 %i, i32 1)
  %x = extractvalue [4096 x i32] %r, 4000
  %y = sitofp i32 %x to float
  ret float %y
}
declare [4096 x i32] @llvm_fptosi.sat.i32.f32(float)
define float @saturated(float %a) {
  %r = call [4096 x i32] @llvm_fptosi.sat.i32.f32(float %a)
  %x = extractvalue [4096 x i32] %r, 4000
  %y = sitofp i32 %x to float
  ret float %y
}
declare i32 @llvm_vector.reduce.add.i32({})
define float @reduced(float %a) {
  %r = call i32 @llvm_vector.reduce.add.i32({} undef)
  %y = sitofp i32 %r to float
  ret float %y
}
declare i32 @llvm_sadd.with.overflow.i32(i32, i32)
define float @overflow(float %a) {
  %i = fptosi float %a to i32
  %r = call i32 @llvm_sadd.with.overflow.i32(i32 %i, i32 %i)
  %y = sitofp i32 %r to float
  ret float %y
}
declare float @llvm_lifetime.start.p0(i64, ptr)
define float @nothing(float %a) {  ; one that does nothing, but is said to have a result
  %p = alloca float
  %r = call float @llvm_lifetime.start.p0(i64 4, ptr %p)
  ret float %r
}
declare void @g([40 x i32], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float], [5000 x float])
define float @large(float %a) {
  call void @g([40 x i32] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef, [5000 x float] undef)
  ret float %a
}
define float @late(float %a) {  ; b and c are a loop with two ways in, of which one is known not to be taken
e:
  br i1 false, label %a1, label %c
a1:
  br i1 true, label %b, label %c
b:
  %t = fcmp olt float %a, 1.0e9
  br i1 %t, label %x, label %c
c:
  br label %b
x:
  ret float 7.0
}
define float @exchanged(float %a) {
  %p = alloca i32
  store i32 3, ptr %p
  %r = cmpxchg ptr %p, i32 3, i32 5 monotonic monotonic
  %o = extractvalue {i32, i1} %r, 0
  %s = extractvalue {i32, i1} %r, 1
  %n = load i32, ptr %p
  %t = zext i1 %s to i32
  %u = shl i32 %o, 4
  %v = or i32 %u, %n
  %w = shl i32 %v, 4
  %y = or i32 %w, %t
  %z = uitofp i32 %y to float
  ret float %z
}
define float @empty(float %a) {  ; a part behind a billion others that are empty
  %p = alloca {[1000000000 x {}], float}
  %q = load {[1000000000 x {}], float}, ptr %p
  %i = insertvalue {[1000000000 x {}], float} %q, float %a, 1
  %j = insertvalue {[1000000000 x {}], float} %i, {} undef, 0, 999999999
  %r = extractvalue {[1000000000 x {}], float} %j, 1
  ret float %r
}
declare <4 x float> @air.sample_texture_2d.v4f32(ptr, ptr, <2 x float>, i1, <2 x i32>, i1, float, float, i32)
define float @doubled(float %a) {  ; a sampler whose address is a sum of sums
  %x0 = or i64 1, 2
  %x1 = add i64 %x0, %x0
  %x2 = add i64 %x1, %x1
  %x3 = add i64 %x2, %x2
  %x4 = add i64 %x3, %x3
  %x5 = add i64 %x4, %x4
  %x6 = add i64 %x5, %x5
  %x7 = add i64 %x6, %x6
  %x8 = add i64 %x7, %x7
  %x9 = add i64 %x8, %x8
  %x10 = add i64 %x9, %x9
  %x11 = add i64 %x10, %x10
  %x12 = add i64 %x11, %x11
  %x13 = add i64 %x12, %x12
  %x14 = add i64 %x13, %x13
  %x15 = add i64 %x14, %x14
  %x16 = add i64 %x15, %x15
  %x17 = add i64 %x16, %x16
  %x18 = add i64 %x17, %x17
  %x19 = add i64 %x18, %x18
  %x20 = add i64 %x19, %x19
  %x21 = add i64 %x20, %x20
  %x22 = add i64 %x21, %x21
  %x23 = add i64 %x22, %x22
  %x24 = add i64 %x23, %x23
  %x25 = add i64 %x24, %x24
  %x26 = add i64 %x25, %x25
  %x27 = add i64 %x26, %x26
  %x28 = add i64 %x27, %x27
  %x29 = add i64 %x28, %x28
  %x30 = add i64 %x29, %x29
  %x31 = add i64 %x30, %x30
  %x32 = add i64 %x31, %x31
  %x33 = add i64 %x32, %x32
  %x34 = add i64 %x33, %x33
  %x35 = add i64 %x34, %x34
  %x36 = add i64 %x35, %x35
  %x37 = add i64 %x36, %x36
  %x38 = add i64 %x37, %x37
  %x39 = add i64 %x38, %x38
  %x40 = add i64 %x39, %x39
  %x41 = add i64 %x40, %x40
  %x42 = add i64 %x41, %x41
  %x43 = add i64 %x42, %x42
  %x44 = add i64 %x43, %x43
  %x45 = add i64 %x44, %x44
  %x46 = add i64 %x45, %x45
  %x47 = add i64 %x46, %x46
  %x48 = add i64 %x47, %x47
  %x49 = add i64 %x48, %x48
  %x50 = add i64 %x49, %x49
  %x51 = add i64 %x50, %x50
  %x52 = add i64 %x51, %x51
  %x53 = add i64 %x52, %x52
  %x54 = add i64 %x53, %x53
  %x55 = add i64 %x54, %x54
  %x56 = add i64 %x55, %x55
  %x57 = add i64 %x56, %x56
  %x58 = add i64 %x57, %x57
  %x59 = add i64 %x58, %x58
  %s = inttoptr i64 %x59 to ptr
  %r = call <4 x float> @air.sample_texture_2d.v4f32(ptr null, ptr %s, <2 x float> zeroinitializer, i1 true, <2 x i32> zeroinitializer, i1 false, float 0.0, float 0.0, i32 0)
  %e = extractelement <4 x float> %r, i32 0
  ret float %e
}
define internal void @call40() {
  ret void
}
define internal void @call39() {
  call void @call40()
  call void @call40()
  ret void
}
define internal void @call38() {
  call void @call39()
  call void @call39()
  ret void
}
define internal void @call37() {
  call void @call38()
  call void @call38()
  ret void
}
define internal void @call36() {
  call void @call37()
  call void @call37()
  ret void
}
define internal void @call35() {
  call void @call36()
  call void @call36()
  ret void
}
define internal void @call34() {
  call void @call35()
  call void @call35()
  ret void
}
define internal void @call33() {
  call void @call34()
  call void @call34()
  ret void
}
define internal void @call32() {
  call void @call33()
  call void @call33()
  ret void
}
define internal void @call31() {
  call void @call32()
  call void @call32()
  ret void
}
define internal void @call30() {
  call void @call31()
  call void @call31()
  ret void
}
define internal void @call29() {
  call void @call30()
  call void @call30()
  ret void
}
define internal void @call28() {
  call void @call29()
  call void @call29()
  ret void
}
define internal void @call27() {
  call void @call28()
  call void @call28()
  ret void
}
define internal void @call26() {
  call void @call27()
  call void @call27()
  ret void
}
define internal void @call25() {
  call void @call26()
  call void @call26()
  ret void
}
define internal void @call24() {
  call void @call25()
  call void @call25()
  ret void
}
define internal void @call23() {
  call void @call24()
  call void @call24()
  ret void
}
define internal void @call22() {
  call void @call23()
  call void @call23()
  ret void
}
define internal void @call21() {
  call void @call22()
  call void @call22()
  ret void
}
define internal void @call20() {
  call void @call21()
  call void @call21()
  ret void
}
define internal void @call19() {
  call void @call20()
  call void @call20()
  ret void
}
define internal void @call18() {
  call void @call19()
  call void @call19()
  ret void
}
define internal void @call17() {
  call void @call18()
  call void @call18()
  ret void
}
define internal void @call16() {
  call void @call17()
  call void @call17()
  ret void
}
define internal void @call15() {
  call void @call16()
  call void @call16()
  ret void
}
define internal void @call14() {
  call void @call15()
  call void @call15()
  ret void
}
define internal void @call13() {
  call void @call14()
  call void @call14()
  ret void
}
define internal void @call12() {
  call void @call13()
  call void @call13()
  ret void
}
define internal void @call11() {
  call void @call12()
  call void @call12()
  ret void
}
define internal void @call10() {
  call void @call11()
  call void @call11()
  ret void
}
define internal void @call9() {
  call void @call10()
  call void @call10()
  ret void
}
define internal void @call8() {
  call void @call9()
  call void @call9()
  ret void
}
define internal void @call7() {
  call void @call8()
  call void @call8()
  ret void
}
define internal void @call6() {
  call void @call7()
  call void @call7()
  ret void
}
define internal void @call5() {
  call void @call6()
  call void @call6()
  ret void
}
define internal void @call4() {
  call void @call5()
  call void @call5()
  ret void
}
define internal void @call3() {
  call void @call4()
  call void @call4()
  ret void
}
define internal void @call2() {
  call void @call3()
  call void @call3()
  ret void
}
define internal void @call1() {
  call void @call2()
  call void @call2()
  ret void
}
define float @calls(float %a) {
  call void @call5()
  ret float %a
}
define {[64 x float]} @position() {
  ret {[64 x float]} zeroinitializer
}
define {<4 x float>} @attribute([64 x float] %a) {
  %x = extractvalue [64 x float] %a, 63
  %v = insertelement <4 x float> zeroinitializer, float %x, i32 0
  %r = insertvalue {<4 x float>} undef, <4 x float> %v, 0
  ret {<4 x float>} %r
}
define {[64 x float]} @color() {
  ret {[64 x float]} zeroinitializer
}
define void @within(ptr addrspace(1) %p) {
  ret void
}
define void @branching(ptr addrspace(1) %p) {
  ret void
}
!none = !{}
!0 = !{}
declare i32 @air.pack.unorm4x8.v4f32()
declare void @air.unpack.unorm4x8.v4f32(i32)
define float @packed(float %x) {  ; what packs nothing
  call void @air.unpack.unorm4x8.v4f32(i32 7)
  %a = call i32 @air.pack.unorm4x8.v4f32()
  %b = bitcast i32 %a to float
  ret float %b
}
!air.visible = !{!1, !2, !3, !4, !5, !6, !7, !8, !9, !10, !11, !12, !13, !14, !98}
!98 = !{ptr @packed, !0, !50}
!1 = !{ptr @defined, !0, !50}
!2 = !{ptr @marked, !0, !50}
!3 = !{ptr @sincos, !0, !50}
!4 = !{ptr @expect, !0, !50}
!5 = !{ptr @saturated, !0, !50}
!6 = !{ptr @reduced, !0, !50}
!7 = !{ptr @overflow, !0, !50}
!8 = !{ptr @nothing, !0, !50}
!9 = !{ptr @large, !0, !50}
!10 = !{ptr @late, !0, !50}
!11 = !{ptr @exchanged, !0, !50}
!12 = !{ptr @empty, !0, !50}
!13 = !{ptr @doubled, !0, !50}
!14 = !{ptr @calls, !0, !50}
!50 = !{!51}
!51 = !{i32 0, !"air.visible_input", !"air.arg_type_name", !"float"}
!air.function_constants = !{!52}
!52 = !{ptr addrspace(2) @big, !"float", !"big", i32 0, i32 0}
!air.vertex = !{!53, !54}
!53 = !{ptr @position, !55, !0}
!55 = !{!56}
!56 = !{!"air.position", !"air.arg_type_name", !"float4"}
!54 = !{ptr @attribute, !55, !57}
!57 = !{!58}
!58 = !{i32 0, !"air.vertex_input", !"air.location_index", i32 0, i32 1, !"air.arg_type_name", !"float4"}
!air.fragment = !{!59}
!59 = !{ptr @color, !60, !0}
!60 = !{!61}
!61 = !{!"air.render_target", i32 8, i32 0, !"air.arg_type_name", !"float4"}
!air.kernel = !{!62, !66}
!62 = !{ptr @within, !0, !63}
!63 = !{!64}
!64 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.struct_type_info", !65, !"air.arg_type_name", !"s"}
!65 = distinct !{!"air.struct_type_info", !65, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !65, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !65, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !65, i32 0, i32 4, i32 0, !"s", !"m"}
!66 = !{ptr @branching, !0, !67}
!67 = !{!68}
!68 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.struct_type_info", !70, !"air.arg_type_name", !"s"}
!70 = !{!"air.struct_type_info", !71, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !71, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !71, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !71, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !71, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !71, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !71, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !71, i32 0, i32 4, i32 0, !"s", !"m"}
!71 = !{!"air.struct_type_info", !72, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !72, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !72, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !72, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !72, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !72, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !72, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !72, i32 0, i32 4, i32 0, !"s", !"m"}
!72 = !{!"air.struct_type_info", !73, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !73, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !73, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !73, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !73, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !73, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !73, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !73, i32 0, i32 4, i32 0, !"s", !"m"}
!73 = !{!"air.struct_type_info", !74, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !74, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !74, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !74, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !74, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !74, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !74, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !74, i32 0, i32 4, i32 0, !"s", !"m"}
!74 = !{!"air.struct_type_info", !75, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !75, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !75, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !75, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !75, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !75, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !75, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !75, i32 0, i32 4, i32 0, !"s", !"m"}
!75 = !{!"air.struct_type_info", !76, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !76, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !76, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !76, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !76, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !76, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !76, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !76, i32 0, i32 4, i32 0, !"s", !"m"}
!76 = !{!"air.struct_type_info", !77, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !77, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !77, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !77, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !77, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !77, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !77, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !77, i32 0, i32 4, i32 0, !"s", !"m"}
!77 = !{!"air.struct_type_info", !78, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !78, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !78, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !78, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !78, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !78, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !78, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !78, i32 0, i32 4, i32 0, !"s", !"m"}
!78 = !{!"air.struct_type_info", !79, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !79, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !79, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !79, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !79, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !79, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !79, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !79, i32 0, i32 4, i32 0, !"s", !"m"}
!79 = !{!"air.struct_type_info", !80, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !80, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !80, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !80, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !80, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !80, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !80, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !80, i32 0, i32 4, i32 0, !"s", !"m"}
!80 = !{!"air.struct_type_info", !81, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !81, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !81, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !81, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !81, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !81, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !81, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !81, i32 0, i32 4, i32 0, !"s", !"m"}
!81 = !{!"air.struct_type_info", !82, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !82, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !82, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !82, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !82, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !82, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !82, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !82, i32 0, i32 4, i32 0, !"s", !"m"}
!82 = !{!"air.struct_type_info", !83, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !83, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !83, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !83, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !83, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !83, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !83, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !83, i32 0, i32 4, i32 0, !"s", !"m"}
!83 = !{!"air.struct_type_info", !84, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !84, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !84, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !84, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !84, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !84, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !84, i32 0, i32 4, i32 0, !"s", !"m", !"air.struct_type_info", !84, i32 0, i32 4, i32 0, !"s", !"m"}
!84 = !{i32 0, i32 4, i32 0, !"float", !"x"}
