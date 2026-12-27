; RUN: llc < %s -mtriple=thumb-apple-darwin -verify-machineinstrs | FileCheck %s
; RUN: llc < %s -mtriple=thumb-pc-linux-gnueabi -verify-machineinstrs | FileCheck -check-prefix=CHECK-EABI %s

define i32 @f1(i32 %a.s) {
entry:
    %tmp = icmp eq i32 %a.s, 4
    %tmp1.s = select i1 %tmp, i32 2, i32 3
    ret i32 %tmp1.s
}
; CHECK-LABEL: f1:
; CHECK: beq
; CHECK-EABI-LABEL: f1:
; CHECK-EABI: beq

define i32 @f2(i32 %a.s) {
entry:
    %tmp = icmp sgt i32 %a.s, 4
    %tmp1.s = select i1 %tmp, i32 2, i32 3
    ret i32 %tmp1.s
}
; CHECK-LABEL: f2:
; CHECK: bgt
; CHECK-EABI-LABEL: f2:
; CHECK-EABI: bgt

define i32 @f3(i32 %a.s, i32 %b.s) {
entry:
    %tmp = icmp slt i32 %a.s, %b.s
    %tmp1.s = select i1 %tmp, i32 2, i32 3
    ret i32 %tmp1.s
}
; CHECK-LABEL: f3:
; CHECK: blt
; CHECK-EABI-LABEL: f3:
; CHECK-EABI: blt

define i32 @f4(i32 %a.s, i32 %b.s) {
entry:
    %tmp = icmp sle i32 %a.s, %b.s
    %tmp1.s = select i1 %tmp, i32 2, i32 3
    ret i32 %tmp1.s
}
; CHECK-LABEL: f4:
; CHECK: ble
; CHECK-EABI-LABEL: f4:
; CHECK-EABI: ble

define i32 @f5(i32 %a.u, i32 %b.u) {
entry:
    %tmp = icmp ule i32 %a.u, %b.u
    %tmp1.s = select i1 %tmp, i32 2, i32 3
    ret i32 %tmp1.s
}
; CHECK-LABEL: f5:
; CHECK: bls
; CHECK-EABI-LABEL: f5:
; CHECK-EABI: bls

define i32 @f6(i32 %a.u, i32 %b.u) {
entry:
    %tmp = icmp ugt i32 %a.u, %b.u
    %tmp1.s = select i1 %tmp, i32 2, i32 3
    ret i32 %tmp1.s
}
; CHECK-LABEL: f6:
; CHECK: bhi
; CHECK-EABI-LABEL: f6:
; CHECK-EABI: bhi

define double @f7(double %a, double %b) {
    %tmp = fcmp olt double %a, 1.234e+00
    %tmp1 = select i1 %tmp, double -1.000e+00, double %b
    ret double %tmp1
}
; CHECK-LABEL: f7:
; CHECK: {{bmi|bpl}}
; CHECK: {{bmi|bpl}}
; CHECK: __ltdf2
; CHECK-EABI-LABEL: f7:
; CHECK-EABI: __aeabi_dcmplt
; CHECK-EABI: {{bne|beq}}
; CHECK-EABI: {{bne|beq}}

define {i32, i32} @f8(i32 %a, i32 %b, i32 %c, i32 %d) {
entry:
    %cmp = icmp slt i32 %a, %b
    %r1 = select i1 %cmp, i32 %c, i32 %a
    %r2 = select i1 %cmp, i32 %d, i32 %b
    %z = insertvalue { i32, i32 } undef, i32 %r1, 0
    %z2 = insertvalue { i32, i32 } %z, i32 %r2, 1
    ret { i32, i32 } %z2
}

; CHECK-LABEL: f8:
; CHECK: cmp r0, r1
; CHECK: blt
; CHECK: mov
; CHECK: mov
; CHECK: blt
; CHECK: movs
; CHECK: movs
; CHECK: movs
; CHECK: bx lr

; Keep one move above the compare so only the conditional branch is needed.
define i32 @select_constants(i32 %x, i32 %y) minsize {
  %t = icmp eq i32 %x, 7
  %c = select i1 %t, i32 12, i32 32
  %sum = add i32 %y, %c
  ret i32 %sum
}
; CHECK-LABEL: select_constants:
; CHECK: movs [[VAL:r[0-7]]], #12
; CHECK-NEXT: cmp r0, #7
; CHECK-NEXT: beq
; CHECK: movs [[VAL]], #32
; CHECK-NOT: b {{.*}}
; CHECK: adds r0, r1, [[VAL]]
; CHECK-NEXT: bx lr

; Without minsize, keep the moves on their respective paths.
define i32 @select_default(i32 %x, i32 %y) {
  %t = icmp eq i32 %x, 7
  %c = select i1 %t, i32 12, i32 32
  %sum = add i32 %y, %c
  ret i32 %sum
}
; CHECK-LABEL: select_default:
; CHECK: cmp r0, #7
; CHECK-NEXT: beq
; CHECK: movs r0, #32
; CHECK: movs r0, #12

; The mask needs another register between the move and the compare.
define i32 @select_with_mask(i32 %x, i32 %y) minsize {
  %bit = and i32 %x, 40
  %t = icmp eq i32 %bit, 0
  %c = select i1 %t, i32 12, i32 32
  %sum = add i32 %y, %c
  ret i32 %sum
}
; CHECK-LABEL: select_with_mask:
; CHECK: movs [[MASK:r[0-7]]], #40
; CHECK-NEXT: tst r0, [[MASK]]
; CHECK-NEXT: beq
; CHECK: movs r0, #32
; CHECK: movs r0, #12

; Keep sinking when the PHI value is needed only on a later branch.
define void @select_later_use(i32 %x, i32 %y, ptr %p) minsize {
entry:
  %t = icmp eq i32 %x, 7
  br i1 %t, label %join, label %rhs
rhs:
  store volatile i32 %x, ptr %p
  br label %join
join:
  %c = phi i32 [12, %entry], [32, %rhs]
  %u = icmp eq i32 %y, 0
  br i1 %u, label %store, label %exit
store:
  store volatile i32 %c, ptr %p
  br label %exit
exit:
  ret void
}
; CHECK-LABEL: select_later_use:
; CHECK: cmp r0, #7
; CHECK-NEXT: bne
; CHECK: movs r0, #12
; CHECK-NEXT: b
; CHECK: movs r0, #32

; Keep the constant off the hot path when the direct edge is unlikely.
; CHECK-LABEL: cold_constant:
; CHECK-NOT: movs {{r[0-7]}}, #1
; CHECK: cmp {{r[0-7]}}, #0
; CHECK-NEXT: beq
; CHECK: movs r0, #1
define i32 @cold_constant(i32 %x) minsize {
entry:
  %cmp = icmp eq i32 %x, 0
  br i1 %cmp, label %end, label %work, !prof !0

work:
  call void @work()
  br label %end

end:
  %result = phi i32 [ 1, %entry ], [ 0, %work ]
  ret i32 %result
}

declare void @work()
!0 = !{!"branch_weights", i32 1, i32 9}
