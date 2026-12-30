# str.s: growable output buffer. Port of main.c Str helpers.
# Str { char *buf; size_t len; size_t cap; }   size 24

    .text

# void str_addn(Str *s, const char *text, size_t n)
# rbx=s r12=text r13=n
    .globl str_addn
    .type str_addn, @function
str_addn:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    subq $8, %rsp
    movq %rdi, %rbx
    movq %rsi, %r12
    movq %rdx, %r13
    movq 8(%rbx), %rax
    addq %r13, %rax
    incq %rax                       # need = len + n + 1
    cmpq 16(%rbx), %rax
    jbe 1f
    movq 16(%rbx), %rcx
    testq %rcx, %rcx
    jne 2f
    movl $256, %ecx
2:  cmpq %rax, %rcx
    jae 3f
    shlq $1, %rcx
    jmp 2b
3:  movq %rcx, 16(%rbx)
    movq (%rbx), %rdi
    movq %rcx, %rsi
    call realloc@PLT
    movq %rax, (%rbx)
1:  movq (%rbx), %rdi
    addq 8(%rbx), %rdi
    movq %r12, %rsi
    movq %r13, %rdx
    call memcpy@PLT
    addq %r13, 8(%rbx)
    movq (%rbx), %rax
    movq 8(%rbx), %rcx
    movb $0, (%rax,%rcx)
    addq $8, %rsp
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret
    .size str_addn, .-str_addn

# void str_add(Str *s, const char *text)
    .globl str_add
    .type str_add, @function
str_add:
    pushq %rbx
    pushq %r12
    subq $8, %rsp
    movq %rdi, %rbx
    movq %rsi, %r12
    movq %rsi, %rdi
    call strlen@PLT
    movq %rbx, %rdi
    movq %r12, %rsi
    movq %rax, %rdx
    addq $8, %rsp
    popq %r12
    popq %rbx
    jmp str_addn
    .size str_add, .-str_add

# void str_repeat(Str *s, int c, size_t n)
    .globl str_repeat
    .type str_repeat, @function
str_repeat:
    pushq %rbx
    pushq %r12
    pushq %r13
    subq $16, %rsp
    movq %rdi, %rbx
    movl %esi, %r12d
    movq %rdx, %r13
1:  testq %r13, %r13
    je 2f
    movb %r12b, (%rsp)
    movq %rbx, %rdi
    movq %rsp, %rsi
    movl $1, %edx
    call str_addn
    decq %r13
    jmp 1b
2:  addq $16, %rsp
    popq %r13
    popq %r12
    popq %rbx
    ret
    .size str_repeat, .-str_repeat

    .section .note.GNU-stack,"",@progbits
