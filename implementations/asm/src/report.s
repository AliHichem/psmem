# report.s: shared report helpers. Port of main.c top_count and share_of.
# Program { char *name; int64 procs; uint64 pss_kb }   size 24
# Report  { Program *programs; size_t len, cap; uint64 used_kb, total_kb;
#           int skipped }                                size 48

    .set REP_LEN, 8
    .set REP_USED, 24

    .section .rodata
    .align 8
.Lk100: .double 100.0

    .text

# size_t top_count(const Report *rep, long top): top<=0 or >= len gives len.
    .globl top_count
    .type top_count, @function
top_count:
    movq REP_LEN(%rdi), %rax
    testq %rsi, %rsi
    jle 1f
    cmpq %rax, %rsi
    jae 1f
    movq %rsi, %rax
1:  ret
    .size top_count, .-top_count

# double share_of(const Report *rep, const Program *p): percent of used_kb.
    .globl share_of
    .type share_of, @function
share_of:
    movq REP_USED(%rdi), %rax
    testq %rax, %rax
    je 1f
    movq 16(%rsi), %rcx
    cvtsi2sdq %rcx, %xmm0
    mulsd .Lk100(%rip), %xmm0
    cvtsi2sdq %rax, %xmm1
    divsd %xmm1, %xmm0
    ret
1:  xorpd %xmm0, %xmm0
    ret
    .size share_of, .-share_of

    .section .note.GNU-stack,"",@progbits
