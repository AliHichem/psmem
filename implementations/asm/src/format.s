# format.s: format_kb and share_text (C ABI). Port of format.c.
# Numeric formatting goes through libc snprintf/strtod, as in the C reference.

    .section .rodata
    .align 16
.Lk1024:    .double 1024.0
.Lk1e15:    .double 1e15
.Lk1em6:    .double 1e-6
    .align 16
.Labs_mask: .quad 0x7FFFFFFFFFFFFFFF, 0
.Lf_llu:    .string "%llu KiB"
.Lf_mib:    .string "%.1f MiB"
.Lf_gib:    .string "%.2f GiB"
.Lf_zero:   .string "0"
.Lf_lld:    .string "%lld"
.Lf_e:      .string "%.*e"
.Lf_f:      .string "%.*f"
.Lf_17f:    .string "%.17f"

    .text

# void format_kb(char *buf, size_t bufsz, uint64_t kb)
    .globl format_kb
    .type format_kb, @function
format_kb:
    pushq %rbx
    pushq %r12
    pushq %r13
    movq %rdi, %rbx
    movq %rsi, %r12
    movq %rdx, %r13
    cmpq $1024, %r13
    jae 1f
    leaq .Lf_llu(%rip), %rdx
    movq %r13, %rcx
    xorl %eax, %eax
    call snprintf@PLT
    jmp 4f
1:  # mib = (double)kb / 1024.0, unsigned conversion
    testq %r13, %r13
    js 2f
    cvtsi2sdq %r13, %xmm0
    jmp 3f
2:  movq %r13, %rax
    movq %r13, %rcx
    shrq $1, %rax
    andl $1, %ecx
    orq %rcx, %rax
    cvtsi2sdq %rax, %xmm0
    addsd %xmm0, %xmm0
3:  divsd .Lk1024(%rip), %xmm0
    ucomisd .Lk1024(%rip), %xmm0
    jae 5f
    movq %rbx, %rdi
    movq %r12, %rsi
    leaq .Lf_mib(%rip), %rdx
    movl $1, %eax
    call snprintf@PLT
    jmp 4f
5:  divsd .Lk1024(%rip), %xmm0
    movq %rbx, %rdi
    movq %r12, %rsi
    leaq .Lf_gib(%rip), %rdx
    movl $1, %eax
    call snprintf@PLT
4:  popq %r13
    popq %r12
    popq %rbx
    ret
    .size format_kb, .-format_kb

# void share_text(char *buf, size_t bufsz, double v)
# rbx=buf r12=bufsz r13=precision counter r14=exponent pointer; v at 0(%rsp).
    .globl share_text
    .type share_text, @function
share_text:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $16, %rsp
    movq %rdi, %rbx
    movq %rsi, %r12
    movsd %xmm0, (%rsp)

    # v == 0.0 -> "0"
    xorpd %xmm1, %xmm1
    ucomisd %xmm1, %xmm0
    jp 10f
    jne 10f
    movq %rbx, %rdi
    movq %r12, %rsi
    leaq .Lf_zero(%rip), %rdx
    xorl %eax, %eax
    call snprintf@PLT
    jmp .Lst_ret

    # v == floor(v) && fabs(v) < 1e15 -> "%lld"
10: movsd (%rsp), %xmm0
    call floor@PLT
    ucomisd (%rsp), %xmm0
    jp 11f
    jne 11f
    movsd (%rsp), %xmm0
    andpd .Labs_mask(%rip), %xmm0
    ucomisd .Lk1e15(%rip), %xmm0
    jae 11f
    movq %rbx, %rdi
    movq %r12, %rsi
    leaq .Lf_lld(%rip), %rdx
    cvttsd2siq (%rsp), %rcx
    xorl %eax, %eax
    call snprintf@PLT
    jmp .Lst_ret

    # v < 1e-6 -> exponent form
11: movsd (%rsp), %xmm0
    ucomisd .Lk1em6(%rip), %xmm0
    jp 20f
    jae 20f
    movl $1, %r13d
12: cmpl $17, %r13d
    ja 13f
    movq %rbx, %rdi
    movq %r12, %rsi
    leaq .Lf_e(%rip), %rdx
    movl %r13d, %ecx
    movsd (%rsp), %xmm0
    movl $1, %eax
    call snprintf@PLT
    movq %rbx, %rdi
    xorl %esi, %esi
    call strtod@PLT
    ucomisd (%rsp), %xmm0
    jp 14f
    je 15f
14: incl %r13d
    jmp 12b
15: # e = strchr(buf, 'e'); strip ".0" before exponent
    movq %rbx, %rdi
    movl $'e', %esi
    call strchr@PLT
    testq %rax, %rax
    je .Lst_ret
    movq %rax, %r14
    movq %r14, %rcx
    subq %rbx, %rcx                 # e - buf
    cmpq $2, %rcx
    jb 16f
    cmpb $'.', -2(%r14)
    jne 16f
    cmpb $'0', -1(%r14)
    jne 16f
    subq $2, %r14                   # memmove(e-2, e, strlen(e)+1)
    movq %r14, %rdi
    leaq 2(%r14), %rsi
    call .Lmove_tail
16: # exp = e + 1; skip sign; strip leading zeros, keep the last digit
    leaq 1(%r14), %r15
    cmpb $'-', (%r15)
    je 17f
    cmpb $'+', (%r15)
    jne 18f
17: incq %r15
18: cmpb $'0', (%r15)
    jne .Lst_ret
    cmpb $0, 1(%r15)
    je .Lst_ret
    movq %r15, %rdi                 # memmove(exp, exp+1, strlen(exp))
    leaq 1(%r15), %rsi
    call .Lmove_tail
    jmp 18b
13: # fallback: "%.*e" with 17
    movq %rbx, %rdi
    movq %r12, %rsi
    leaq .Lf_e(%rip), %rdx
    movl $17, %ecx
    movsd (%rsp), %xmm0
    movl $1, %eax
    call snprintf@PLT
    jmp .Lst_ret

    # fixed notation: "%.*f" for p = 1..20
20: movl $1, %r13d
21: cmpl $20, %r13d
    ja 22f
    movq %rbx, %rdi
    movq %r12, %rsi
    leaq .Lf_f(%rip), %rdx
    movl %r13d, %ecx
    movsd (%rsp), %xmm0
    movl $1, %eax
    call snprintf@PLT
    movq %rbx, %rdi
    xorl %esi, %esi
    call strtod@PLT
    ucomisd (%rsp), %xmm0
    jp 23f
    je .Lst_ret
23: incl %r13d
    jmp 21b
22: movq %rbx, %rdi
    movq %r12, %rsi
    leaq .Lf_17f(%rip), %rdx
    movsd (%rsp), %xmm0
    movl $1, %eax
    call snprintf@PLT

.Lst_ret:
    addq $16, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret
    .size share_text, .-share_text

# Internal: copy the NUL-terminated string at rsi (including NUL) to rdi.
# Used for the in-buffer memmove calls (dst < src, so a forward copy is safe).
    .type .Lmove_tail, @function
.Lmove_tail:
19: movb (%rsi), %al
    movb %al, (%rdi)
    testb %al, %al
    je 29f
    incq %rsi
    incq %rdi
    jmp 19b
29: ret
    .size .Lmove_tail, .-.Lmove_tail

    .section .note.GNU-stack,"",@progbits
