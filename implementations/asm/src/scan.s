# scan.s: whole-system scan. Port of main.c scan().
# const char *scan(const char *root, Report *rep)
# Returns NULL on success or a static error message. rep must be zeroed.
# Frame (4136 bytes): 0..4095 path buffer, 4096 pid cap, 4104 shared next,
# 4112 threads array, 4120 err / pid count, 4128 MemTotal out.
# rbp=workers rbx=root/j r12=rep r13=pids/W r14=index r15=nworkers

    .set REP_LEN, 8
    .set REP_PROGRAMS, 0
    .set REP_USED, 24
    .set REP_TOTAL, 32
    .set REP_SKIPPED, 40
    .set W_PIDS, 8
    .set W_REP, 32
    .set W_SIZE, 80
    .set PROG_SIZE, 24
    .set PE_OK, 0
    .set SC_NPROCESSORS_ONLN, 84
    .set MEMINFO_CAP, 1048576

    .section .rodata
.Lfmt_meminfo:  .string "%s/meminfo"
.Lmsg_meminfo:  .string "cannot read /proc/meminfo"
.Lmsg_memtotal: .string "cannot parse MemTotal in /proc/meminfo"
.Lmsg_proc:     .string "cannot read /proc"

    .text
    .globl scan
    .type scan, @function
scan:
    pushq %rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $4136, %rsp
    movq %rdi, %rbx
    movq %rsi, %r12

    # MemTotal from root/meminfo
    movq %rsp, %rdi
    movl $4096, %esi
    leaq .Lfmt_meminfo(%rip), %rdx
    movq %rbx, %rcx
    xorl %eax, %eax
    call snprintf@PLT
    movq %rsp, %rdi
    movl $MEMINFO_CAP, %esi
    leaq 4120(%rsp), %rdx
    call read_capped@PLT
    testq %rax, %rax
    je .Lsc_fail_meminfo
    movq %rax, %r13
    movq %rax, %rdi
    leaq 4128(%rsp), %rsi
    call mem_total@PLT
    movl %eax, %r14d
    movq %r13, %rdi
    call free@PLT
    cmpl $PE_OK, %r14d
    jne .Lsc_fail_memtotal
    movq 4128(%rsp), %rax
    movq %rax, REP_TOTAL(%r12)

    # enumerate pids
    movq %rbx, %rdi
    call opendir@PLT
    testq %rax, %rax
    je .Lsc_fail_proc
    movq %rax, %r15
    movl $1024, %edi
    call malloc@PLT
    movq %rax, %r13
    movq $128, 4096(%rsp)
    xorl %r14d, %r14d
.Lsc_readdir:
    movq %r15, %rdi
    call readdir@PLT
    testq %rax, %rax
    je .Lsc_readdir_done
    movq %rax, %rbp
    leaq 19(%rbp), %rdi
    call is_pid_name@PLT
    testl %eax, %eax
    je .Lsc_readdir
    cmpq 4096(%rsp), %r14
    jb 1f
    shlq $1, 4096(%rsp)
    movq 4096(%rsp), %rsi
    shlq $3, %rsi
    movq %r13, %rdi
    call realloc@PLT
    movq %rax, %r13
1:  leaq 19(%rbp), %rdi
    call strdup@PLT
    movq %rax, (%r13,%r14,8)
    incq %r14
    jmp .Lsc_readdir
.Lsc_readdir_done:
    movq %r15, %rdi
    call closedir@PLT
    movq %r14, 4120(%rsp)

    # workers = clamp(min(nprocs, npids), 1, ...)
    movl $SC_NPROCESSORS_ONLN, %edi
    call sysconf@PLT
    movq %rax, %r15
    cmpq %r14, %r15
    jle 2f
    movq %r14, %r15
2:  cmpq $1, %r15
    jge 3f
    movl $1, %r15d
3:  movq %r15, %rdi
    movl $W_SIZE, %esi
    call calloc@PLT
    movq %rax, %rbp
    movq %r15, %rdi
    movl $8, %esi
    call calloc@PLT
    movq %rax, 4112(%rsp)
    movq $0, 4104(%rsp)
    xorl %ecx, %ecx
4:  cmpq %r15, %rcx
    jae 5f
    imulq $W_SIZE, %rcx, %rax
    addq %rbp, %rax
    movq %rbx, (%rax)
    movq %r13, W_PIDS(%rax)
    movq 4120(%rsp), %rdx
    movq %rdx, 16(%rax)
    leaq 4104(%rsp), %rdx
    movq %rdx, 24(%rax)
    incq %rcx
    jmp 4b
5:
    # workers 1..n-1 on threads; worker 0 runs inline
    movl $1, %r14d
6:  cmpq %r15, %r14
    jae 7f
    movq 4112(%rsp), %rdi
    leaq (%rdi,%r14,8), %rdi
    xorl %esi, %esi
    leaq scan_worker(%rip), %rdx
    imulq $W_SIZE, %r14, %rcx
    addq %rbp, %rcx
    call pthread_create@PLT
    incq %r14
    jmp 6b
7:  movq %rbp, %rdi
    call scan_worker@PLT
    movl $1, %r14d
8:  cmpq %r15, %r14
    jae 9f
    movq 4112(%rsp), %rax
    movq (%rax,%r14,8), %rdi
    testq %rdi, %rdi
    je 10f
    xorl %esi, %esi
    call pthread_join@PLT
10: incq %r14
    jmp 8b
9:
    # pids are no longer needed; names are only read by workers
    xorl %ebx, %ebx
11: cmpq 4120(%rsp), %rbx
    jae 12f
    movq (%r13,%rbx,8), %rdi
    call free@PLT
    incq %rbx
    jmp 11b
12: movq %r13, %rdi
    call free@PLT
    movq 4112(%rsp), %rdi
    call free@PLT

    # merge worker reports into rep; names move with ownership
    xorl %r14d, %r14d
13: cmpq %r15, %r14
    jae 16f
    imulq $W_SIZE, %r14, %r13
    addq %rbp, %r13
    movl W_REP+REP_SKIPPED(%r13), %eax
    addl %eax, REP_SKIPPED(%r12)
    xorl %ebx, %ebx
14: cmpq W_REP+REP_LEN(%r13), %rbx
    jae 15f
    movq W_REP+REP_PROGRAMS(%r13), %rax
    leaq (%rbx,%rbx,2), %rcx
    leaq (%rax,%rcx,8), %rcx
    movq (%rcx), %rsi
    movq 8(%rcx), %rdx
    movq 16(%rcx), %rcx
    movq %r12, %rdi
    call report_add@PLT
    incq %rbx
    jmp 14b
15: movq W_REP+REP_PROGRAMS(%r13), %rdi
    call free@PLT
    incq %r14
    jmp 13b
16: movq %rbp, %rdi
    call free@PLT

    # sort by PSS desc, then name; used = sum of PSS
    movq REP_PROGRAMS(%r12), %rdi
    movq REP_LEN(%r12), %rsi
    movl $PROG_SIZE, %edx
    leaq program_cmp(%rip), %rcx
    call qsort@PLT
    xorl %eax, %eax
    xorl %ecx, %ecx
    movq REP_PROGRAMS(%r12), %rdx
17: cmpq REP_LEN(%r12), %rcx
    jae 18f
    leaq (%rcx,%rcx,2), %rsi
    addq 16(%rdx,%rsi,8), %rax
    incq %rcx
    jmp 17b
18: movq %rax, REP_USED(%r12)
    xorl %eax, %eax
    jmp .Lsc_ret

.Lsc_fail_meminfo:
    leaq .Lmsg_meminfo(%rip), %rax
    jmp .Lsc_ret
.Lsc_fail_memtotal:
    leaq .Lmsg_memtotal(%rip), %rax
    jmp .Lsc_ret
.Lsc_fail_proc:
    leaq .Lmsg_proc(%rip), %rax
.Lsc_ret:
    addq $4136, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    popq %rbp
    ret
    .size scan, .-scan

    .section .note.GNU-stack,"",@progbits
