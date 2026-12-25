.intel_syntax noprefix
.text
push rbx
push r12
pop r15
pop rbp
mov rbx, rdi
mov r12, rsi
mov rax, r13
mov r9, r8
mov r15, qword ptr [r12]
mov rax, qword ptr [rbx + 16]
mov rcx, qword ptr [rsp + 8]
mov rdx, qword ptr [rbp]
mov r8, qword ptr [r13]
mov rsi, qword ptr [rdi + 4096]
mov rdi, qword ptr [r12 - 8]
mov qword ptr [r12 + 40], r13
mov qword ptr [rsp], rax
mov qword ptr [rbp - 200], r14
mov rax, 5
mov r10, -56
mov r11, 2147483647
movabs rax, 0x123456789abcdef0
movabs r14, 0x0123456789abcdef
mov eax, 336
mov r9d, 4000000000
mov qword ptr [r12 + 48], 0
mov qword ptr [rsp + 16], -1
lea rdx, [r12 + 40]
lea rax, [rsp + 1024]
add rax, r14
sub rbx, r15
and rcx, rdx
or rsi, rdi
xor r8, r9
cmp r14, r15
add rax, qword ptr [rbx + 8]
cmp r10, qword ptr [rsp + 24]
add rax, 8
add rax, 1000
sub r9, 16
cmp rcx, 300
and rdx, -8
or r11, 1
xor rax, 127
cmp rax, -129
add qword ptr [rbx + 8], 2
sub qword ptr [rsp], 1000
cmp qword ptr [r13 + 16], 0
xor r13d, r13d
xor eax, eax
xor r8d, r9d
test rdx, rdx
test r14, rax
test rax, 7
test rcx, 7
test r12, 1024
shl rax, 3
shl r9, 1
shr rdx, 32
sar r11, 3
imul rax, r14
imul r9, rcx
cmovl rax, rdx
cmove r10, r11
branch1: jmp branch1+0x1000
branch2: jmp branch2-0x1000
branch3: jge branch3+0x1000
branch4: jo branch4-200
branch5: call branch5+0x10000
call rax
call r11
jmp r10
ret
movd xmm0, eax
movd xmm9, r10d
movd eax, xmm1
movd r11d, xmm12
addss xmm0, xmm1
subss xmm8, xmm2
mulss xmm3, xmm15
ucomiss xmm0, xmm1
ucomiss xmm10, xmm2
