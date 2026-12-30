# parse.s: procfs value parser, pid name check, comm strip (C ABI).
# Port of implementations/c/src/parse.c. Errors: PE_* codes from parse.h.

    .set PE_OK, 0
    .set PE_MISSING, 1
    .set PE_NO_VALUE, 2
    .set PE_BAD_VALUE, 3

    .section .rodata
.Lkey_pss:
    .string "Pss:"
.Lkey_memtotal:
    .string "MemTotal:"

    .text

# enum parse_err kb_field(const char *text, const char *key, uint64_t *out)
# rdi=text rsi=key rdx=out. Callee-saved: rbx=line start, r12=keylen,
# r13=key, r14=out, r15=line end (eol or NUL).
    .globl kb_field
    .type kb_field, @function
kb_field:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %rdi, %rbx
    movq %rsi, %r13
    movq %rdx, %r14
    movq %rsi, %rdi
    call strlen@PLT
    movq %rax, %r12
.Lkb_line:
    cmpb $0, (%rbx)
    je .Lkb_missing
    movq %rbx, %rdi
    movl $10, %esi
    call strchr@PLT
    testq %rax, %rax
    jne 1f
    movq %rbx, %rdi
    call strlen@PLT
    leaq (%rbx,%rax), %r15
    jmp 2f
1:  movq %rax, %r15
2:  movq %r15, %rax
    subq %rbx, %rax                 # linelen
    cmpq %r12, %rax
    jb .Lkb_next                    # also skips empty lines (keylen > 0)
    movq %rbx, %rdi
    movq %r13, %rsi
    movq %r12, %rdx
    call strncmp@PLT
    testl %eax, %eax
    jne .Lkb_next
    leaq (%rbx,%r12), %rsi          # v = line + keylen
.Lkb_ws:
    cmpq %r15, %rsi
    jae .Lkb_ws_done
    movzbl (%rsi), %eax
    cmpl $32, %eax
    je 3f
    subl $9, %eax                   # isspace: \t \n \v \f \r
    cmpl $4, %eax
    ja .Lkb_ws_done
3:  incq %rsi
    jmp .Lkb_ws
.Lkb_ws_done:
    cmpq %r15, %rsi
    jae .Lkb_no_value
    xorl %eax, %eax                 # val
    movq %rsi, %rcx                 # d
.Lkb_digit:
    cmpq %r15, %rcx
    jae .Lkb_digits_done
    movzbl (%rcx), %edx
    subl $48, %edx
    cmpl $9, %edx
    ja .Lkb_digits_done
    leaq (%rax,%rax,4), %rax        # val * 5
    leaq (%rdx,%rax,2), %rax        # + d, then *2 => val*10 + d
    incq %rcx
    jmp .Lkb_digit
.Lkb_digits_done:
    cmpq %rsi, %rcx
    je .Lkb_bad_value
    movq %rax, (%r14)
    xorl %eax, %eax                 # PE_OK
    jmp .Lkb_ret
.Lkb_no_value:
    movl $PE_NO_VALUE, %eax
    jmp .Lkb_ret
.Lkb_bad_value:
    movl $PE_BAD_VALUE, %eax
    jmp .Lkb_ret
.Lkb_next:
    cmpb $10, (%r15)                # eol present?
    jne .Lkb_missing
    leaq 1(%r15), %rbx
    jmp .Lkb_line
.Lkb_missing:
    movl $PE_MISSING, %eax
.Lkb_ret:
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret
    .size kb_field, .-kb_field

# enum parse_err smaps_rollup_pss(const char *text, uint64_t *out)
    .globl smaps_rollup_pss
    .type smaps_rollup_pss, @function
smaps_rollup_pss:
    movq %rsi, %rdx
    leaq .Lkey_pss(%rip), %rsi
    jmp kb_field
    .size smaps_rollup_pss, .-smaps_rollup_pss

# enum parse_err mem_total(const char *text, uint64_t *out)
    .globl mem_total
    .type mem_total, @function
mem_total:
    movq %rsi, %rdx
    leaq .Lkey_memtotal(%rip), %rsi
    jmp kb_field
    .size mem_total, .-mem_total

# int is_pid_name(const char *s): non-empty and all ASCII digits.
    .globl is_pid_name
    .type is_pid_name, @function
is_pid_name:
    cmpb $0, (%rdi)
    je 4f
1:  movzbl (%rdi), %eax
    testl %eax, %eax
    je 3f
    subl $48, %eax
    cmpl $9, %eax
    ja 4f
    incq %rdi
    jmp 1b
3:  movl $1, %eax
    ret
4:  xorl %eax, %eax
    ret
    .size is_pid_name, .-is_pid_name

# void strip_comm(char *s): drop one trailing '\n'.
    .globl strip_comm
    .type strip_comm, @function
strip_comm:
    pushq %rbx
    movq %rdi, %rbx
    call strlen@PLT
    testq %rax, %rax
    je 1f
    cmpb $10, -1(%rbx,%rax)
    jne 1f
    movb $0, -1(%rbx,%rax)
1:  popq %rbx
    ret
    .size strip_comm, .-strip_comm

    .section .note.GNU-stack,"",@progbits
