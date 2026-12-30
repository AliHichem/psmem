# procfs.s: capped procfs reads and per-process sampling. Port of main.c
# read_capped and read_process.
#   RD_OK=0 RD_NOT_FOUND=1 RD_OTHER=2
#   PK_COUNTED=0 PK_NO_ADDRESS_SPACE=1 PK_UNREADABLE=2

    .set RD_NOT_FOUND, 1
    .set RD_OTHER, 2
    .set PK_COUNTED, 0
    .set PK_NO_ADDRESS_SPACE, 1
    .set PK_UNREADABLE, 2
    .set PE_OK, 0
    .set PE_MISSING, 1
    .set ENOENT, 2
    .set READ_CAP, 65536

    .section .rodata
.Lfmt_rollup:  .string "%s/%s/smaps_rollup"
.Lfmt_comm:    .string "%s/%s/comm"

    .text

# char *read_capped(const char *path, size_t max, enum read_err *err)
# Reads to EOF (procfs reports size 0). Over max bytes is RD_OTHER.
# rbx=max r12=err r13=fd r14=buf r15=len rbp=cap
    .globl read_capped
    .type read_capped, @function
read_capped:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    pushq %rbp
    subq $8, %rsp
    movq %rsi, %rbx
    movq %rdx, %r12
    xorl %esi, %esi                 # O_RDONLY
    call open@PLT
    movl %eax, %r13d
    testl %eax, %eax
    jns 1f
    call __errno_location@PLT
    movl $RD_OTHER, %ecx
    cmpl $ENOENT, (%rax)
    jne 2f
    movl $RD_NOT_FOUND, %ecx
2:  movl %ecx, (%r12)
    xorl %eax, %eax
    jmp .Lrc_ret
1:  movq $4096, %rbp
    movq %rbp, %rdi
    call malloc@PLT
    testq %rax, %rax
    je .Lrc_fail_close
    movq %rax, %r14
    xorl %r15d, %r15d
.Lrc_loop:
    cmpq %rbp, %r15
    jne 3f
    shlq $1, %rbp
    movq %r14, %rdi
    movq %rbp, %rsi
    call realloc@PLT
    testq %rax, %rax
    je .Lrc_fail_free
    movq %rax, %r14
3:  movq %rbp, %rdx
    subq %r15, %rdx                 # want = cap - len
    leaq 1(%rbx), %rcx
    subq %r15, %rcx                 # t = max + 1 - len
    cmpq %rcx, %rdx
    jbe 4f
    movq %rcx, %rdx
4:  testq %rdx, %rdx
    je .Lrc_fail_free
    movl %r13d, %edi
    leaq (%r14,%r15), %rsi
    call read@PLT
    testq %rax, %rax
    js .Lrc_fail_free
    je .Lrc_eof
    addq %rax, %r15
    jmp .Lrc_loop
.Lrc_eof:
    movl %r13d, %edi
    call close@PLT
    cmpq %rbx, %r15
    ja .Lrc_fail_nofd
    movq %r14, %rdi
    leaq 1(%r15), %rsi
    call realloc@PLT
    movq %rax, %r14
    movb $0, (%r14,%r15)
    movl $0, (%r12)
    movq %r14, %rax
    jmp .Lrc_ret
.Lrc_fail_free:
    movq %r14, %rdi
    call free@PLT
    movl %r13d, %edi
    call close@PLT
    movl $RD_OTHER, (%r12)
    xorl %eax, %eax
    jmp .Lrc_ret
.Lrc_fail_nofd:
    movq %r14, %rdi
    call free@PLT
    movl $RD_OTHER, (%r12)
    xorl %eax, %eax
    jmp .Lrc_ret
.Lrc_fail_close:
    movl %r13d, %edi
    call close@PLT
    movl $RD_OTHER, (%r12)
    xorl %eax, %eax
.Lrc_ret:
    addq $8, %rsp
    popq %rbp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret
    .size read_capped, .-read_capped

# enum proc_kind read_process(const char *root, const char *pid,
#                             char **name_out, uint64_t *pss_out)
# Frame: 0..4095 path buffer, 4096 pss, 4104 err.
# rbx=name_out r12=pss_out r13=root r14=pid r15=rollup/comm
    .globl read_process
    .type read_process, @function
read_process:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $4128, %rsp
    movq %rdx, %rbx
    movq %rcx, %r12
    movq %rdi, %r13
    movq %rsi, %r14
    # smaps_rollup first: a skipped process then costs one failed read
    movq %rsp, %rdi
    movq $4096, %rsi
    leaq .Lfmt_rollup(%rip), %rdx
    movq %r13, %rcx
    movq %r14, %r8
    xorl %eax, %eax
    call snprintf@PLT
    movq %rsp, %rdi
    movq $(1 << 16), %rsi
    leaq 4104(%rsp), %rdx
    call read_capped
    testq %rax, %rax
    je .Lrp_err_rollup
    movq %rax, %r15
    movq %rsp, %rdi
    movq $4096, %rsi
    leaq .Lfmt_comm(%rip), %rdx
    movq %r13, %rcx
    movq %r14, %r8
    xorl %eax, %eax
    call snprintf@PLT
    movq %rsp, %rdi
    movq $READ_CAP, %rsi
    leaq 4104(%rsp), %rdx
    call read_capped
    testq %rax, %rax
    je .Lrp_err_comm
    movq %rax, 4112(%rsp)           # comm pointer
    movq %r15, %rdi
    leaq 4096(%rsp), %rsi           # pss is at 4096(%rsp)
    call smaps_rollup_pss@PLT
    movq %r15, %rdi
    movl %eax, %r13d                # pe (r13 no longer needed)
    call free@PLT
    cmpl $PE_MISSING, %r13d
    jne 5f
    movq 4112(%rsp), %rdi
    call free@PLT
    jmp .Lrp_no_space
5:  testl %r13d, %r13d
    je 6f
    movq 4112(%rsp), %rdi
    call free@PLT
    jmp .Lrp_unreadable
6:  movq 4112(%rsp), %rdi
    call strip_comm@PLT
    movq 4112(%rsp), %rdi
    call lossy_utf8@PLT
    movq %rax, %r15
    movq 4112(%rsp), %rdi
    call free@PLT
    testq %r15, %r15
    je .Lrp_unreadable
    movq %r15, (%rbx)
    movq 4096(%rsp), %rax
    movq %rax, (%r12)
    xorl %eax, %eax                 # PK_COUNTED
    jmp .Lrp_ret
.Lrp_err_rollup:
    movl 4104(%rsp), %eax
    cmpl $RD_NOT_FOUND, %eax
    je .Lrp_no_space
    jmp .Lrp_unreadable
.Lrp_err_comm:
    movq %r15, %rdi
    call free@PLT
    movl 4104(%rsp), %eax
    cmpl $RD_NOT_FOUND, %eax
    je .Lrp_no_space
    jmp .Lrp_unreadable
.Lrp_no_space:
    movl $PK_NO_ADDRESS_SPACE, %eax
    jmp .Lrp_ret
.Lrp_unreadable:
    movl $PK_UNREADABLE, %eax
.Lrp_ret:
    addq $4128, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret
    .size read_process, .-read_process

    .section .note.GNU-stack,"",@progbits
