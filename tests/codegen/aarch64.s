.text
movz x0, #0x150
movz x9, #0xffff, lsl #16
movz x28, #0x1, lsl #48
movn x1, #0x37
movk x2, #0x1234, lsl #32
mov x19, x0
mov x0, x30
add x9, x9, #2
add x29, sp, #0
add sp, sp, #4095
adds x3, x4, #8
sub sp, sp, #64
subs x5, x6, #1
cmp x22, #10
add x0, x1, x2
adds x9, x21, x22
sub x7, x8, x9
subs x10, x11, x12
cmp x22, x23
and x0, x1, x2
orr x3, x4, x5
eor x6, x7, x8
tst x9, x10
and x0, x1, #0x7
and x2, x3, #0xfffffffffffffff8
orr x4, x5, #0x5555555555555555
eor x6, x7, #0xff00ff00ff00ff00
tst x8, #0x7
tst x0, #0x8000000000000000
lsl x9, x9, #3
lsl x0, x1, #1
lsr x2, x3, #32
asr x4, x5, #3
mul x6, x7, x8
smulh x9, x10, x11
csel x0, x1, x2, eq
csel x3, x4, x5, lt
cset x6, ne
cset x7, vs
ldr x9, [x19, #8]
ldr x23, [x20]
ldr x0, [sp, #32760]
str x9, [x20, #16]
str x21, [sp]
ldur x0, [x16, #-3]
ldur x9, [x17, #253]
stur x16, [x20, #-8]
stur x9, [x17, #255]
ldurb w0, [x16, #-3]
ldurb w2, [x3, #255]
ldr x16, .+16
ldr x1, .-1048576
stp x29, x30, [sp, #-64]!
stp x19, x20, [sp, #16]
stp x21, x22, [x20, #40]
ldp x29, x30, [sp], #64
ldp x21, x22, [sp, #32]
ldp x0, x1, [x2, #-512]!
stp x3, x4, [x5], #504
b .+16
b .-24
bl .+4096
bl .-134217728
b.ge .+40
b.vs .-12
b.eq .+1048572
cbnz x1, .+8
cbz x0, .-1048576
cbnz x22, .+64
ret
blr x16
br x17
brk #0
brk #1000
fadd s0, s1, s2
fsub s3, s4, s5
fmul s6, s7, s31
fcmp s0, s1
fmov s0, w1
fmov w2, s3
