# cp.s: code-point counting and truncation (C ABI). Port of format.c.
# A code point starts at every byte whose top two bits are not 10.

    .text

# size_t cp_count(const char *s)
    .globl cp_count
    .type cp_count, @function
cp_count:
    xorl %eax, %eax
1:  movzbl (%rdi), %ecx
    testl %ecx, %ecx
    je 2f
    andl $0xC0, %ecx
    cmpl $0x80, %ecx
    je 3f
    incq %rax
3:  incq %rdi
    jmp 1b
2:  ret
    .size cp_count, .-cp_count

# size_t cp_prefix_bytes(const char *s, size_t n): byte offset after n code points.
    .globl cp_prefix_bytes
    .type cp_prefix_bytes, @function
cp_prefix_bytes:
    xorl %eax, %eax                 # i
    xorl %ecx, %ecx                 # count
1:  cmpq %rsi, %rcx
    jae 4f
    movzbl (%rdi,%rax), %edx
    testl %edx, %edx
    je 4f
    incq %rax
2:  movzbl (%rdi,%rax), %edx
    testl %edx, %edx
    je 3f
    andl $0xC0, %edx
    cmpl $0x80, %edx
    jne 3f
    incq %rax
    jmp 2b
3:  incq %rcx
    jmp 1b
4:  ret
    .size cp_prefix_bytes, .-cp_prefix_bytes

# char *cp_truncate(const char *s, size_t width)
# Keeps width-1 code points and appends U+2026 when s is longer than width.
    .globl cp_truncate
    .type cp_truncate, @function
cp_truncate:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    subq $8, %rsp
    movq %rdi, %rbx
    movq %rsi, %r12
    call cp_count
    cmpq %r12, %rax
    ja 1f
    movq %rbx, %rdi
    call strdup@PLT
    jmp 2f
1:  movq %rbx, %rdi
    leaq -1(%r12), %rsi
    call cp_prefix_bytes
    movq %rax, %r13                 # bytes
    leaq 4(%rax), %rdi
    call malloc@PLT
    testq %rax, %rax
    je 2f
    movq %rax, %r14                 # out
    movq %rax, %rdi
    movq %rbx, %rsi
    movq %r13, %rdx
    call memcpy@PLT
    movb $0xE2, (%r14,%r13)
    movb $0x80, 1(%r14,%r13)
    movb $0xA6, 2(%r14,%r13)
    movb $0, 3(%r14,%r13)
    movq %r14, %rax
2:  addq $8, %rsp
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret
    .size cp_truncate, .-cp_truncate

    .section .note.GNU-stack,"",@progbits
