# json.s: JSON rendering. Port of main.c render_json and its string escaping.
# Report  { programs 0; len 8; cap 16; used 24; total 32; int skipped 40 }
# Program { name 0; procs 8; pss 16 }   size 24

    .set REP_LEN, 8
    .set REP_USED, 24
    .set REP_TOTAL, 32
    .set REP_SKIPPED, 40
    .set PROG_SIZE, 24

    .section .rodata
.Lhdr_fmt:
    .ascii "{\n  \"total_kb\": %llu,\n  \"used_kb\": %llu,\n  \"program_count\": %zu,\n  \"skipped\": %d,\n  \"programs\": \0"
.Lempty_arr: .asciz "[]\n}\n"
.Lopen_arr: .asciz "[\n"
.Lclose_arr: .asciz "  ]\n}\n"
.Lrow_head: .asciz "    {\n      \"name\": "
.Lrow_fmt:
    .asciz ",\n      \"procs\": %ld,\n      \"pss_kb\": %llu,\n      \"share_percent\": %s\n    }%s\n"
.Lcomma: .asciz ","
.Lnone: .asciz ""
.Lquote: .ascii "\""
.Lesc_quote: .ascii "\\\""
.Lesc_bslash: .ascii "\\\\"
.Lesc_n: .ascii "\\n"
.Lesc_r: .ascii "\\r"
.Lesc_t: .ascii "\\t"
.Lesc_b: .ascii "\\b"
.Lesc_f: .ascii "\\f"
.Lu00: .ascii "\\u00"
.Lhex: .ascii "0123456789abcdef"

    .text

# void json_write_string(Str *s, const char *text): quoted, escaped JSON string.
# rbx=s r12=cursor r13d=current byte; frame: 0(%rsp) scratch byte, 8..9 hex pair.
    .type json_write_string, @function
json_write_string:
    pushq %rbx
    pushq %r12
    pushq %r13
    subq $32, %rsp
    movq %rdi, %rbx
    movq %rsi, %r12
    movq %rbx, %rdi
    leaq .Lquote(%rip), %rsi
    movl $1, %edx
    call str_addn@PLT
1:  movzbl (%r12), %r13d
    testl %r13d, %r13d
    je 9f
    leaq .Lesc_quote(%rip), %rsi
    cmpl $0x22, %r13d
    je 2f
    leaq .Lesc_bslash(%rip), %rsi
    cmpl $0x5c, %r13d
    je 2f
    leaq .Lesc_n(%rip), %rsi
    cmpl $0x0a, %r13d
    je 2f
    leaq .Lesc_r(%rip), %rsi
    cmpl $0x0d, %r13d
    je 2f
    leaq .Lesc_t(%rip), %rsi
    cmpl $0x09, %r13d
    je 2f
    leaq .Lesc_b(%rip), %rsi
    cmpl $0x08, %r13d
    je 2f
    leaq .Lesc_f(%rip), %rsi
    cmpl $0x0c, %r13d
    je 2f
    cmpl $0x20, %r13d
    jb 3f
    movb %r13b, (%rsp)
    movq %rbx, %rdi
    movq %rsp, %rsi
    movl $1, %edx
    call str_addn@PLT
    jmp 4f
2:  movq %rbx, %rdi
    movl $2, %edx
    call str_addn@PLT
    jmp 4f
3:  # other control byte: \u00XX
    movq %rbx, %rdi
    leaq .Lu00(%rip), %rsi
    movl $4, %edx
    call str_addn@PLT
    movl %r13d, %eax
    shrl $4, %eax
    leaq .Lhex(%rip), %rcx
    movzbl (%rcx,%rax), %eax
    movb %al, 8(%rsp)
    movl %r13d, %eax
    andl $15, %eax
    movzbl (%rcx,%rax), %eax
    movb %al, 9(%rsp)
    movq %rbx, %rdi
    leaq 8(%rsp), %rsi
    movl $2, %edx
    call str_addn@PLT
4:  incq %r12
    jmp 1b
9:  movq %rbx, %rdi
    leaq .Lquote(%rip), %rsi
    movl $1, %edx
    call str_addn@PLT
    addq $32, %rsp
    popq %r13
    popq %r12
    popq %rbx
    ret
    .size json_write_string, .-json_write_string

# void render_json(Str *out, const Report *rep, long top)
# rbx=out r12=rep r13=shown r14=index r15=program pointer
# frame 344: 0 stack arg, 16 header buf (256), 272 share buf (64)
    .globl render_json
    .type render_json, @function
render_json:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $344, %rsp
    movq %rdi, %rbx
    movq %rsi, %r12
    movq %rsi, %rdi
    movq %rdx, %rsi
    call top_count@PLT
    movq %rax, %r13
    movq 40(%r12), %rax
    movq %rax, 0(%rsp)                  # skipped as stack arg (only low 32 bits read)
    leaq 16(%rsp), %rdi
    movl $256, %esi
    leaq .Lhdr_fmt(%rip), %rdx
    movq REP_TOTAL(%r12), %rcx
    movq REP_USED(%r12), %r8
    movq REP_LEN(%r12), %r9
    xorl %eax, %eax
    call snprintf@PLT
    movq %rbx, %rdi
    leaq 16(%rsp), %rsi
    call str_add@PLT
    testq %r13, %r13
    jne 1f
    movq %rbx, %rdi
    leaq .Lempty_arr(%rip), %rsi
    call str_add@PLT
    jmp 9f
1:  movq %rbx, %rdi
    leaq .Lopen_arr(%rip), %rsi
    call str_add@PLT
    xorl %r14d, %r14d
    movq (%r12), %r15
2:  cmpq %r13, %r14
    jae 5f
    movq %rbx, %rdi
    leaq .Lrow_head(%rip), %rsi
    call str_add@PLT
    movq %rbx, %rdi
    movq (%r15), %rsi
    call json_write_string
    movq %r12, %rdi
    movq %r15, %rsi
    call share_of@PLT
    leaq 272(%rsp), %rdi
    movl $64, %esi
    call share_text@PLT
    leaq 1(%r14), %rax
    leaq .Lcomma(%rip), %rcx
    cmpq %r13, %rax
    jb 3f
    leaq .Lnone(%rip), %rcx
3:  movq %rcx, 0(%rsp)
    leaq 16(%rsp), %rdi
    movl $256, %esi
    leaq .Lrow_fmt(%rip), %rdx
    movq 8(%r15), %rcx
    movq 16(%r15), %r8
    leaq 272(%rsp), %r9
    xorl %eax, %eax
    call snprintf@PLT
    movq %rbx, %rdi
    leaq 16(%rsp), %rsi
    call str_add@PLT
    addq $PROG_SIZE, %r15
    incq %r14
    jmp 2b
5:  movq %rbx, %rdi
    leaq .Lclose_arr(%rip), %rsi
    call str_add@PLT
9:  addq $344, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
    .size render_json, .-render_json

    .section .note.GNU-stack,"",@progbits
