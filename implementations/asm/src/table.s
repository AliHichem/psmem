# table.s: aligned table rendering. Port of main.c render_table, pad_left/pad_right, level_color.
# Report  { programs 0; len 8; cap 16; used 24; total 32; skipped 40 }
# Program { name 0; procs 8; pss 16 }   size 24

    .section .rodata
    .align 8
.Lk10: .double 10.0
.Lk25: .double 25.0
.Lfmt_ld: .asciz "%ld"
.Lfmt_pct: .asciz "%.1f%%"
.Lhdr: .asciz "%zu program%s \xC2\xB7 %s used \xC2\xB7 %s total\n"
.Lplural_s: .asciz "s"
.Lplural_none: .asciz ""
.Lsp: .asciz " "
.Ltwo: .asciz "  "
.Lendrow: .asciz " \n"
.Lreset: .asciz "\x1b[0m"
.Lgreen: .asciz "\x1b[32m"
.Lyellow: .asciz "\x1b[33m"
.Lred: .asciz "\x1b[31m"
.Lh_program: .asciz "PROGRAM"
.Lh_procs: .asciz "PROCS"
.Lh_memory: .asciz "MEMORY"
.Lh_share: .asciz "SHARE"
.Lh_use: .asciz "USE%"

    .text

# void pad_cell(Str *s, const char *text, size_t width, int right)
# right=0: text then spaces (pad_left); right=1: spaces then text (pad_right).
# rbx=s r12=text r13=pad count r14d=right
    .type pad_cell, @function
pad_cell:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    subq $8, %rsp
    movq %rdi, %rbx
    movq %rsi, %r12
    movq %rdx, %r13
    movl %ecx, %r14d
    movq %r12, %rdi
    call cp_count@PLT
    cmpq %rax, %r13
    jbe 1f
    subq %rax, %r13
    jmp 2f
1:  xorl %r13d, %r13d
2:  testl %r14d, %r14d
    jne 3f
    movq %rbx, %rdi
    movq %r12, %rsi
    call str_add@PLT
    jmp 4f
3:  movq %rbx, %rdi
    movl $32, %esi
    movq %r13, %rdx
    call str_repeat@PLT
    movq %rbx, %rdi
    movq %r12, %rsi
    call str_add@PLT
    addq $8, %rsp
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret
4:  movq %rbx, %rdi
    movl $32, %esi
    movq %r13, %rdx
    call str_repeat@PLT
    addq $8, %rsp
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret
    .size pad_cell, .-pad_cell

# const char *level_color(double share): xmm0 in, rax out.
    .type level_color, @function
level_color:
    ucomisd .Lk10(%rip), %xmm0
    jb 1f
    ucomisd .Lk25(%rip), %xmm0
    jbe 2f
    leaq .Lred(%rip), %rax
    ret
1:  leaq .Lgreen(%rip), %rax
    ret
2:  leaq .Lyellow(%rip), %rax
    ret
    .size level_color, .-level_color

# void render_table(Str *out, const Report *rep, long top, long width, int pretty)
# Frame 648: 0 stack arg; 8 pretty; 16 name_w; 24 procs_w; 32 mem_w; 40 pct_w;
# 48 bar_w; 56 max_pss; 64 numbuf; 96 membuf; 160 pctbuf; 224 usedbuf;
# 288 totalbuf; 352 hdr; 608 disp; 616 filled; 624 share.
# rbx=out r12=rep r13=rows r14=index r15=program pointer rbp=width
    .globl render_table
    .type render_table, @function
render_table:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $648, %rsp
    movq %rdi, %rbx
    movq %rsi, %r12
    movq %rcx, %rbp
    movl %r8d, 8(%rsp)
    movq %r12, %rdi
    call top_count@PLT
    movq %rax, %r13
    movq $7, 16(%rsp)
    movq $5, 24(%rsp)
    movq $6, 32(%rsp)
    movq $1, 56(%rsp)
    xorl %r14d, %r14d
1:  cmpq %r13, %r14
    jae 2f
    imulq $24, %r14, %r15
    addq (%r12), %r15
    movq (%r15), %rdi
    call cp_count@PLT
    cmpq $32, %rax
    jbe 3f
    movl $32, %eax
3:  cmpq 16(%rsp), %rax
    jbe 4f
    movq %rax, 16(%rsp)
4:  leaq 64(%rsp), %rdi
    movl $32, %esi
    leaq .Lfmt_ld(%rip), %rdx
    movq 8(%r15), %rcx
    xorl %eax, %eax
    call snprintf@PLT
    leaq 64(%rsp), %rdi
    call strlen@PLT
    cmpq 24(%rsp), %rax
    jbe 5f
    movq %rax, 24(%rsp)
5:  leaq 96(%rsp), %rdi
    movl $64, %esi
    movq 16(%r15), %rdx
    call format_kb@PLT
    leaq 96(%rsp), %rdi
    call strlen@PLT
    cmpq 32(%rsp), %rax
    jbe 6f
    movq %rax, 32(%rsp)
6:  movq 16(%r15), %rax
    cmpq 56(%rsp), %rax
    jbe 7f
    movq %rax, 56(%rsp)
7:  incq %r14
    jmp 1b
2:  movq $4, 40(%rsp)
    testq %r13, %r13
    je 8f
    movq $6, 40(%rsp)
8:  movq 16(%rsp), %rax
    addq 24(%rsp), %rax
    addq 32(%rsp), %rax
    addq 40(%rsp), %rax
    addq $10, %rax
    movq %rbp, %rcx
    subq %rax, %rcx
    testq %r13, %r13
    jne 9f
    movq $5, 48(%rsp)
    jmp 10f
9:  cmpq $10, %rcx
    jge 11f
    movl $10, %ecx
11: cmpq $60, %rcx
    jle 12f
    movl $60, %ecx
12: movq %rcx, 48(%rsp)
10: leaq 224(%rsp), %rdi
    movl $64, %esi
    movq 24(%r12), %rdx
    call format_kb@PLT
    leaq 288(%rsp), %rdi
    movl $64, %esi
    movq 32(%r12), %rdx
    call format_kb@PLT
    leaq 288(%rsp), %rax
    movq %rax, 0(%rsp)
    leaq .Lplural_s(%rip), %r8
    cmpq $1, 8(%r12)
    jne 13f
    leaq .Lplural_none(%rip), %r8
13: leaq 352(%rsp), %rdi
    movl $256, %esi
    leaq .Lhdr(%rip), %rdx
    movq 8(%r12), %rcx
    leaq 224(%rsp), %r9
    xorl %eax, %eax
    call snprintf@PLT
    movq %rbx, %rdi
    leaq 352(%rsp), %rsi
    call str_add@PLT
    # column header
    movq %rbx, %rdi
    leaq .Lsp(%rip), %rsi
    call str_add@PLT
    movq %rbx, %rdi
    leaq .Lh_program(%rip), %rsi
    movq 16(%rsp), %rdx
    xorl %ecx, %ecx
    call pad_cell
    movq %rbx, %rdi
    leaq .Ltwo(%rip), %rsi
    call str_add@PLT
    movq %rbx, %rdi
    leaq .Lh_procs(%rip), %rsi
    movq 24(%rsp), %rdx
    movl $1, %ecx
    call pad_cell
    movq %rbx, %rdi
    leaq .Ltwo(%rip), %rsi
    call str_add@PLT
    movq %rbx, %rdi
    leaq .Lh_memory(%rip), %rsi
    movq 32(%rsp), %rdx
    movl $1, %ecx
    call pad_cell
    movq %rbx, %rdi
    leaq .Ltwo(%rip), %rsi
    call str_add@PLT
    movq %rbx, %rdi
    leaq .Lh_share(%rip), %rsi
    movq 48(%rsp), %rdx
    xorl %ecx, %ecx
    call pad_cell
    movq %rbx, %rdi
    leaq .Ltwo(%rip), %rsi
    call str_add@PLT
    movq %rbx, %rdi
    leaq .Lh_use(%rip), %rsi
    movq 40(%rsp), %rdx
    movl $1, %ecx
    call pad_cell
    movq %rbx, %rdi
    leaq .Lendrow(%rip), %rsi
    call str_add@PLT
    # rows, last to first
    movq %r13, %r14
14: testq %r14, %r14
    je 15f
    decq %r14
    imulq $24, %r14, %r15
    addq (%r12), %r15
    movq %r12, %rdi
    movq %r15, %rsi
    call share_of@PLT
    movsd %xmm0, 624(%rsp)
    cvtsi2sdq 16(%r15), %xmm0
    cvtsi2sdq 56(%rsp), %xmm1
    divsd %xmm1, %xmm0
    cvtsi2sdq 48(%rsp), %xmm1
    mulsd %xmm1, %xmm0
    call lround@PLT
    movq %rax, 616(%rsp)
    cmpq $0, 16(%r15)
    je 16f
    cmpq $1, 616(%rsp)
    jge 16f
    movq $1, 616(%rsp)
16: movq (%r15), %rdi
    movq 16(%rsp), %rsi
    call cp_truncate@PLT
    movq %rax, 608(%rsp)
    leaq 96(%rsp), %rdi
    movl $64, %esi
    movq 16(%r15), %rdx
    call format_kb@PLT
    leaq 64(%rsp), %rdi
    movl $32, %esi
    leaq .Lfmt_ld(%rip), %rdx
    movq 8(%r15), %rcx
    xorl %eax, %eax
    call snprintf@PLT
    leaq 160(%rsp), %rdi
    movl $64, %esi
    leaq .Lfmt_pct(%rip), %rdx
    movsd 624(%rsp), %xmm0
    movl $1, %eax
    call snprintf@PLT
    movq %rbx, %rdi
    leaq .Lsp(%rip), %rsi
    call str_add@PLT
    movq %rbx, %rdi
    movq 608(%rsp), %rsi
    movq 16(%rsp), %rdx
    xorl %ecx, %ecx
    call pad_cell
    movq 608(%rsp), %rdi
    call free@PLT
    movq %rbx, %rdi
    leaq .Ltwo(%rip), %rsi
    call str_add@PLT
    movq %rbx, %rdi
    leaq 64(%rsp), %rsi
    movq 24(%rsp), %rdx
    movl $1, %ecx
    call pad_cell
    movq %rbx, %rdi
    leaq .Ltwo(%rip), %rsi
    call str_add@PLT
    movq %rbx, %rdi
    leaq 96(%rsp), %rsi
    movq 32(%rsp), %rdx
    movl $1, %ecx
    call pad_cell
    movq %rbx, %rdi
    leaq .Ltwo(%rip), %rsi
    call str_add@PLT
    cmpl $0, 8(%rsp)
    je 17f
    movsd 624(%rsp), %xmm0
    call level_color
    movq %rbx, %rdi
    movq %rax, %rsi
    call str_add@PLT
17: movq %rbx, %rdi
    movl $35, %esi
    movq 616(%rsp), %rdx
    call str_repeat@PLT
    movq %rbx, %rdi
    movl $32, %esi
    movq 48(%rsp), %rdx
    subq 616(%rsp), %rdx
    call str_repeat@PLT
    cmpl $0, 8(%rsp)
    je 18f
    movq %rbx, %rdi
    leaq .Lreset(%rip), %rsi
    call str_add@PLT
18: movq %rbx, %rdi
    leaq .Ltwo(%rip), %rsi
    call str_add@PLT
    cmpl $0, 8(%rsp)
    je 19f
    movsd 624(%rsp), %xmm0
    call level_color
    movq %rbx, %rdi
    movq %rax, %rsi
    call str_add@PLT
19: movq %rbx, %rdi
    leaq 160(%rsp), %rsi
    movq 40(%rsp), %rdx
    movl $1, %ecx
    call pad_cell
    cmpl $0, 8(%rsp)
    je 20f
    movq %rbx, %rdi
    leaq .Lreset(%rip), %rsi
    call str_add@PLT
20: movq %rbx, %rdi
    leaq .Lendrow(%rip), %rsi
    call str_add@PLT
    jmp 14b
15: addq $648, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
    .size render_table, .-render_table

    .section .note.GNU-stack,"",@progbits
