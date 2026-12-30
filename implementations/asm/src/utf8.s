# utf8.s: lossy UTF-8 conversion (C ABI). Port of parse.c utf8_seq_len and
# lossy_utf8: each invalid byte becomes U+FFFD (EF BF BD), one byte consumed.

    .text

# Internal: size_t utf8_seq_len(const unsigned char *s, size_t n)
# rdi=s rsi=n -> eax = sequence length, 0 if not one valid sequence.
# Clobbers caller-saved registers only.
    .type .Lutf8_seq_len, @function
.Lutf8_seq_len:
    testq %rsi, %rsi
    je .Lu8_zero
    movzbl (%rdi), %eax
    cmpl $0x80, %eax
    jb .Lu8_one
    movl %eax, %ecx
    subl $0xC0, %ecx
    cmpl $0x1F, %ecx
    ja 1f
    movl $2, %r8d
    movl %eax, %edx
    andl $0x1F, %edx
    jmp 4f
1:  movl %eax, %ecx
    subl $0xE0, %ecx
    cmpl $0x0F, %ecx
    ja 2f
    movl $3, %r8d
    movl %eax, %edx
    andl $0x0F, %edx
    jmp 4f
2:  movl %eax, %ecx
    subl $0xF0, %ecx
    cmpl $7, %ecx
    ja .Lu8_zero
    movl $4, %r8d
    movl %eax, %edx
    andl $7, %edx
4:  cmpq %r8, %rsi
    jb .Lu8_zero                    # fewer bytes available than the lead byte needs
    movq $1, %r9
3:  cmpq %r8, %r9
    jae 5f
    movzbl (%rdi,%r9), %eax
    movl %eax, %ecx
    andl $0xC0, %ecx
    cmpl $0x80, %ecx
    jne .Lu8_zero
    shll $6, %edx
    andl $0x3F, %eax
    orl %eax, %edx
    incq %r9
    jmp 3b
5:  movl $0x10000, %ecx             # minimum code point for len 4
    cmpq $2, %r8
    jne 6f
    movl $0x80, %ecx
    jmp 7f
6:  cmpq $3, %r8
    jne 7f
    movl $0x800, %ecx
7:  cmpl %ecx, %edx
    jb .Lu8_zero                    # overlong
    cmpl $0x10FFFF, %edx
    ja .Lu8_zero
    movl %edx, %ecx
    subl $0xD800, %ecx
    cmpl $0x7FF, %ecx
    jbe .Lu8_zero                   # surrogate
    movl %r8d, %eax
    ret
.Lu8_one:
    movl $1, %eax
    ret
.Lu8_zero:
    xorl %eax, %eax
    ret
    .size .Lutf8_seq_len, .-.Lutf8_seq_len

# char *lossy_utf8(const char *s)
    .globl lossy_utf8
    .type lossy_utf8, @function
lossy_utf8:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %rdi, %r12                 # s
    call strlen@PLT
    movq %rax, %r13                 # n
    leaq 1(%rax,%rax,2), %rdi       # 3n + 1
    call malloc@PLT
    testq %rax, %rax
    je .Llossy_ret
    movq %rax, %r14                 # out
    xorl %ebx, %ebx                 # i
    xorl %r15d, %r15d               # oi
.Llossy_loop:
    cmpq %r13, %rbx
    jae .Llossy_done
    leaq (%r12,%rbx), %rdi
    movq %r13, %rsi
    subq %rbx, %rsi
    call .Lutf8_seq_len
    testl %eax, %eax
    je .Llossy_bad
    movl %eax, %ecx                 # len
    leaq (%r12,%rbx), %rsi
    leaq (%r14,%r15), %rdi
    xorl %r8d, %r8d
8:  cmpl %ecx, %r8d
    jae 9f
    movb (%rsi,%r8), %dl
    movb %dl, (%rdi,%r8)
    incl %r8d
    jmp 8b
9:  addq %rcx, %rbx
    addq %rcx, %r15
    jmp .Llossy_loop
.Llossy_bad:
    movb $0xEF, (%r14,%r15)
    movb $0xBF, 1(%r14,%r15)
    movb $0xBD, 2(%r14,%r15)
    addq $3, %r15
    incq %rbx
    jmp .Llossy_loop
.Llossy_done:
    movb $0, (%r14,%r15)
    movq %r14, %rax
.Llossy_ret:
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret
    .size lossy_utf8, .-lossy_utf8

    .section .note.GNU-stack,"",@progbits
