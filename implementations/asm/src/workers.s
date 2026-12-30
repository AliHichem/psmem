# workers.s: per-worker aggregation, the lock-xadd scan worker, the program
# comparator for qsort, and the case-insensitive name filter. Port of main.c.
#
# Program   { char *name; int64 procs; uint64 pss_kb }          size 24
# Report    { Program *programs; size_t len, cap; uint64 used_kb, total_kb;
#             int skipped }                                       size 48
# Worker    { const char *root; char **pids; size_t count;
#             size_t *next; Report rep }                          size 80

    .set PROG_SIZE, 24
    .set REP_PROGRAMS, 0
    .set REP_LEN, 8
    .set REP_CAP, 16
    .set REP_USED, 24
    .set REP_SKIPPED, 40
    .set W_ROOT, 0
    .set W_PIDS, 8
    .set W_COUNT, 16
    .set W_NEXT, 24
    .set W_REP, 32
    .set W_SIZE, 80
    .set PK_COUNTED, 0
    .set PK_UNREADABLE, 2

    .text

# void report_add(Report *rep, char *name, int64 procs, uint64 pss)
# Takes ownership of name: freed when the program already exists.
# rbx=rep r12=name r13=pss r15=procs r14=index
    .globl report_add
    .type report_add, @function
report_add:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %rdi, %rbx
    movq %rsi, %r12
    movq %rcx, %r13
    movq %rdx, %r15
    xorl %r14d, %r14d
1:  cmpq REP_LEN(%rbx), %r14
    jae 2f
    leaq (%r14,%r14,2), %rax
    movq REP_PROGRAMS(%rbx), %rcx
    movq (%rcx,%rax,8), %rdi
    movq %r12, %rsi
    call strcmp@PLT
    testl %eax, %eax
    je 3f
    incq %r14
    jmp 1b
2:  # not found: append, growing the array (cap starts at 64, doubles)
    movq REP_LEN(%rbx), %rax
    cmpq REP_CAP(%rbx), %rax
    jne 5f
    movq REP_CAP(%rbx), %rsi
    testq %rsi, %rsi
    jne 6f
    movl $64, %esi
    jmp 7f
6:  shlq $1, %rsi
7:  movq %rsi, REP_CAP(%rbx)
    imulq $PROG_SIZE, %rsi, %rsi
    movq REP_PROGRAMS(%rbx), %rdi
    call realloc@PLT
    movq %rax, REP_PROGRAMS(%rbx)
5:  movq REP_LEN(%rbx), %rax
    leaq (%rax,%rax,2), %rax
    movq REP_PROGRAMS(%rbx), %rcx
    leaq (%rcx,%rax,8), %rcx
    movq %r12, (%rcx)
    movq %r15, 8(%rcx)
    movq %r13, 16(%rcx)
    incq REP_LEN(%rbx)
    jmp 4f
3:  # found: free the duplicate name, bump the existing entry
    movq %r12, %rdi
    call free@PLT
    movq REP_PROGRAMS(%rbx), %rcx
    leaq (%r14,%r14,2), %rax
    leaq (%rcx,%rax,8), %rcx
    addq %r15, 8(%rcx)
    addq %r13, 16(%rcx)
4:  popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret
    .size report_add, .-report_add

# void *scan_worker(void *arg): pull pids from the shared counter until
# exhausted. Each worker owns its aggregation in arg->rep.
# rbx=worker r12=counter pointer; 0(%rsp)=name, 8(%rsp)=pss
    .globl scan_worker
    .type scan_worker, @function
scan_worker:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $16, %rsp
    movq %rdi, %rbx
    movq W_NEXT(%rbx), %r12
1:  movq $1, %rax
    lock xaddq %rax, (%r12)         # rax = i
    cmpq W_COUNT(%rbx), %rax
    jae 4f
    movq W_PIDS(%rbx), %rcx
    movq W_ROOT(%rbx), %rdi
    movq (%rcx,%rax,8), %rsi
    movq %rsp, %rdx
    leaq 8(%rsp), %rcx
    call read_process@PLT
    cmpl $PK_UNREADABLE, %eax
    jne 2f
    incl (W_REP + REP_SKIPPED)(%rbx)
    jmp 1b
2:  cmpl $PK_COUNTED, %eax
    jne 1b
    leaq W_REP(%rbx), %rdi
    movq (%rsp), %rsi
    movl $1, %edx
    movq 8(%rsp), %rcx
    call report_add
    jmp 1b
4:  xorl %eax, %eax
    addq $16, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret
    .size scan_worker, .-scan_worker

# int program_cmp(const void *a, const void *b): PSS descending, then name.
    .globl program_cmp
    .type program_cmp, @function
program_cmp:
    movq 16(%rdi), %rax
    cmpq 16(%rsi), %rax
    je 1f
    movl $1, %eax
    jb 2f
    movl $-1, %eax
2:  ret
1:  movq (%rdi), %rdi
    movq (%rsi), %rsi
    jmp strcmp@PLT
    .size program_cmp, .-program_cmp

# void filter_report(Report *rep, const char *needle)
# Keeps programs whose name contains needle (ASCII case-insensitive).
# rbx=rep r12=needle r13=nlen r14=i r15=w rbp=used; r8=entry r9=p r10=j
    .globl filter_report
    .type filter_report, @function
filter_report:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    pushq %rbp
    subq $8, %rsp
    movq %rdi, %rbx
    movq %rsi, %r12
    movq %rsi, %rdi
    call strlen@PLT
    movq %rax, %r13
    xorl %r14d, %r14d
    xorl %r15d, %r15d
    xorl %ebp, %ebp
.Lfr_i:
    cmpq REP_LEN(%rbx), %r14
    jae .Lfr_done
    movq REP_PROGRAMS(%rbx), %rax
    leaq (%r14,%r14,2), %rcx
    leaq (%rax,%rcx,8), %r8
    movq (%r8), %r9
.Lfr_p:
    movzbl (%r9), %eax
    testl %eax, %eax
    je .Lfr_nf
    xorl %r10d, %r10d
.Lfr_j:
    movzbl (%r12,%r10), %ecx
    testl %ecx, %ecx
    je .Lfr_jd
    movzbl (%r9,%r10), %edx
    testl %edx, %edx
    je .Lfr_jd
    movl %ecx, %esi
    subl $65, %esi
    cmpl $25, %esi
    ja 1f
    addl $32, %ecx
1:  movl %edx, %esi
    subl $65, %esi
    cmpl $25, %esi
    ja 2f
    addl $32, %edx
2:  cmpl %edx, %ecx
    jne .Lfr_jd
    incq %r10
    jmp .Lfr_j
.Lfr_jd:
    cmpq %r13, %r10
    je .Lfr_found
    incq %r9
    jmp .Lfr_p
.Lfr_nf:
    movq (%r8), %rdi
    call free@PLT
    incq %r14
    jmp .Lfr_i
.Lfr_found:
    movq REP_PROGRAMS(%rbx), %rdx
    leaq (%r15,%r15,2), %rcx
    leaq (%rdx,%rcx,8), %rdx
    movq (%r8), %rax
    movq %rax, (%rdx)
    movq 8(%r8), %rax
    movq %rax, 8(%rdx)
    movq 16(%r8), %rax
    movq %rax, 16(%rdx)
    addq 16(%r8), %rbp
    incq %r15
    incq %r14
    jmp .Lfr_i
.Lfr_done:
    movq %r15, REP_LEN(%rbx)
    movq %rbp, REP_USED(%rbx)
    addq $8, %rsp
    popq %rbp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret
    .size filter_report, .-filter_report

    .section .note.GNU-stack,"",@progbits
