# main.s: argument parsing and program flow. Port of main.c main and parse_args.
# Flags { long top @0; const char *needle @8; int json @16 }   size 24
# Report { programs 0; len 8; cap 16; used 24; total 32; int skipped 40 }

    .set FL_TOP, 0
    .set FL_NEEDLE, 8
    .set FL_JSON, 16

    .section .rodata
.Lopt_h: .asciz "-h"
.Lopt_help: .asciz "--help"
.Lopt_version: .asciz "--version"
.Lopt_json: .asciz "--json"
.Lopt_n: .asciz "-n"
.Lopt_p: .asciz "-p"
.Lfmt_bad_n: .asciz "invalid value for -n: '%.63s'"
.Lfmt_unexpected: .asciz "unexpected argument '%s'"
.Lmsg_n_missing: .asciz "option -n requires a value"
.Lmsg_p_missing: .asciz "option -p requires a value"
.Lusage:
    .ascii "usage: psmem_asm [-n N] [-p NAME] [--json]\n\n"
    .ascii "  -n N        show the top N programs (default 50, 0 = all)\n"
    .ascii "  -p NAME     only programs whose name contains NAME (case-insensitive)\n"
    .ascii "  --json      print JSON instead of a table\n"
    .ascii "  --version   print the version and exit\n"
    .ascii "  -h, --help  print this help and exit\n\0"
.Lversion: .asciz "psmem_asm 0.1.0\n"
.Lproc: .asciz "/proc"
.Lno_color: .asciz "NO_COLOR"
.Lerr_fmt: .asciz "psmem_asm: %s\nrun 'psmem_asm --help' for usage\n"
.Lsys_fmt: .asciz "psmem_asm: %s\n"
.Lskip_fmt: .asciz "note: skipped %d process(es) that vanished or were unreadable; run as root for full results\n"

    .text

# int parse_args(int argc, char **argv, Flags *f, char *msg)
# 0 run, 1 help, 2 version, -1 error (msg filled).
# rbx=argc r12=flags rbp=argv r13=msg r14=index r15=current/value
    .type parse_args, @function
parse_args:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $24, %rsp
    movl %edi, %ebx
    movq %rsi, %rbp
    movq %rdx, %r12
    movq %rcx, %r13
    movl $1, %r14d
1:  cmpl %ebx, %r14d
    jge 90f
    movslq %r14d, %rax
    movq (%rbp,%rax,8), %r15
    movq %r15, %rdi
    leaq .Lopt_h(%rip), %rsi
    call strcmp@PLT
    testl %eax, %eax
    je 91f
    movq %r15, %rdi
    leaq .Lopt_help(%rip), %rsi
    call strcmp@PLT
    testl %eax, %eax
    je 91f
    movq %r15, %rdi
    leaq .Lopt_version(%rip), %rsi
    call strcmp@PLT
    testl %eax, %eax
    je 92f
    movq %r15, %rdi
    leaq .Lopt_json(%rip), %rsi
    call strcmp@PLT
    testl %eax, %eax
    jne 2f
    movl $1, FL_JSON(%r12)
    jmp 9f
2:  movq %r15, %rdi
    leaq .Lopt_n(%rip), %rsi
    movl $2, %edx
    call strncmp@PLT
    testl %eax, %eax
    jne 4f
    leaq 2(%r15), %r15
    cmpb $0, (%r15)
    jne 3f
    leal 1(%r14), %ecx
    cmpl %ebx, %ecx
    jge 6f
    movl %ecx, %r14d
    movslq %ecx, %rcx
    movq (%rbp,%rcx,8), %r15
3:  call __errno_location@PLT
    movl $0, (%rax)
    movq %r15, %rdi
    leaq 0(%rsp), %rsi
    movl $10, %edx
    call strtol@PLT
    movq %rax, 8(%rsp)
    call __errno_location@PLT
    cmpl $0, (%rax)
    jne 5f
    movq 0(%rsp), %rax
    cmpq %r15, %rax
    je 5f
    cmpb $0, (%rax)
    jne 5f
    movq 8(%rsp), %rax
    testq %rax, %rax
    jg 7f
    xorl %eax, %eax
7:  movq %rax, FL_TOP(%r12)
    jmp 9f
5:  movq %r13, %rdi
    movl $256, %esi
    leaq .Lfmt_bad_n(%rip), %rdx
    movq %r15, %rcx
    xorl %eax, %eax
    call snprintf@PLT
    movl $-1, %eax
    jmp 99f
6:  movq %r13, %rdi
    movl $256, %esi
    leaq .Lmsg_n_missing(%rip), %rdx
    xorl %eax, %eax
    call snprintf@PLT
    movl $-1, %eax
    jmp 99f
4:  movq %r15, %rdi
    leaq .Lopt_p(%rip), %rsi
    movl $2, %edx
    call strncmp@PLT
    testl %eax, %eax
    jne 8f
    leaq 2(%r15), %r15
    cmpb $0, (%r15)
    jne 10f
    leal 1(%r14), %ecx
    cmpl %ebx, %ecx
    jge 11f
    movl %ecx, %r14d
    movslq %ecx, %rcx
    movq (%rbp,%rcx,8), %r15
10: movq %r15, FL_NEEDLE(%r12)
    jmp 9f
11: movq %r13, %rdi
    movl $256, %esi
    leaq .Lmsg_p_missing(%rip), %rdx
    xorl %eax, %eax
    call snprintf@PLT
    movl $-1, %eax
    jmp 99f
8:  movq %r13, %rdi
    movl $256, %esi
    leaq .Lfmt_unexpected(%rip), %rdx
    movq %r15, %rcx
    xorl %eax, %eax
    call snprintf@PLT
    movl $-1, %eax
    jmp 99f
9:  incl %r14d
    jmp 1b
90: xorl %eax, %eax
    jmp 99f
91: movl $1, %eax
    jmp 99f
92: movl $2, %eax
99: addq $24, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
    .size parse_args, .-parse_args

# void report_errno(void): fprintf(stderr, "psmem_asm: %s\n", strerror(errno))
    .type report_errno, @function
report_errno:
    subq $8, %rsp
    call __errno_location@PLT
    movl (%rax), %edi
    call strerror@PLT
    movq stderr@GOTPCREL(%rip), %rcx
    movq (%rcx), %rdi
    leaq .Lsys_fmt(%rip), %rsi
    movq %rax, %rdx
    xorl %eax, %eax
    call fprintf@PLT
    addq $8, %rsp
    ret
    .size report_errno, .-report_errno

# int main(int argc, char **argv)
# Frame 392: Flags 0..23; Report 24..71; Str out 72..95; msg 96..351;
# winsize 352..359; pretty 360 (int); width 368.
# rbx=argc r12=argv r13=rc
    .globl main
    .type main, @function
main:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $392, %rsp
    movl %edi, %ebx
    movq %rsi, %r12
    xorl %r13d, %r13d
    movl $13, %edi
    movl $1, %esi
    call signal@PLT
    movq $50, 0(%rsp)
    movq $0, 8(%rsp)
    movq $0, 16(%rsp)
    movl %ebx, %edi
    movq %r12, %rsi
    movq %rsp, %rdx
    leaq 96(%rsp), %rcx
    call parse_args
    cmpl $-1, %eax
    jne 1f
    movq stderr@GOTPCREL(%rip), %rcx
    movq (%rcx), %rdi
    leaq .Lerr_fmt(%rip), %rsi
    leaq 96(%rsp), %rdx
    xorl %eax, %eax
    call fprintf@PLT
    movl $1, %r13d
    jmp 99f
1:  cmpl $1, %eax
    jne 2f
    movq stdout@GOTPCREL(%rip), %rcx
    movq (%rcx), %rsi
    leaq .Lusage(%rip), %rdi
    call fputs@PLT
    jmp 99f
2:  cmpl $2, %eax
    jne 3f
    movq stdout@GOTPCREL(%rip), %rcx
    movq (%rcx), %rsi
    leaq .Lversion(%rip), %rdi
    call fputs@PLT
    jmp 99f
3:  movq $0, 24(%rsp)
    movq $0, 32(%rsp)
    movq $0, 40(%rsp)
    movq $0, 48(%rsp)
    movq $0, 56(%rsp)
    movq $0, 64(%rsp)
    movq $0, 72(%rsp)
    movq $0, 80(%rsp)
    movq $0, 88(%rsp)
    leaq .Lproc(%rip), %rdi
    leaq 24(%rsp), %rsi
    call scan@PLT
    testq %rax, %rax
    je 4f
    movq stderr@GOTPCREL(%rip), %rcx
    movq (%rcx), %rdi
    leaq .Lsys_fmt(%rip), %rsi
    movq %rax, %rdx
    xorl %eax, %eax
    call fprintf@PLT
    movl $1, %r13d
    jmp 99f
4:  movq 8(%rsp), %rax
    testq %rax, %rax
    je 5f
    cmpb $0, (%rax)
    je 5f
    leaq 24(%rsp), %rdi
    movq %rax, %rsi
    call filter_report@PLT
5:  cmpl $0, 16(%rsp)
    je 6f
    leaq 72(%rsp), %rdi
    leaq 24(%rsp), %rsi
    movq 0(%rsp), %rdx
    call render_json@PLT
    jmp 8f
6:  movl $0, 360(%rsp)
    movl $1, %edi
    call isatty@PLT
    cmpl $1, %eax
    jne 61f
    leaq .Lno_color(%rip), %rdi
    call getenv@PLT
    testq %rax, %rax
    je 62f
    cmpb $0, (%rax)
    je 62f
    jmp 61f
62: movl $1, 360(%rsp)
61: movq $80, 368(%rsp)
    movl $1, %edi
    movl $0x5413, %esi
    leaq 352(%rsp), %rdx
    xorl %eax, %eax
    call ioctl@PLT
    testl %eax, %eax
    jne 63f
    movzwl 354(%rsp), %eax
    testl %eax, %eax
    je 63f
    movq %rax, 368(%rsp)
63: leaq 72(%rsp), %rdi
    leaq 24(%rsp), %rsi
    movq 0(%rsp), %rdx
    movq 368(%rsp), %rcx
    movl 360(%rsp), %r8d
    call render_table@PLT
    cmpl $0, 64(%rsp)
    je 7f
    call geteuid@PLT
    testl %eax, %eax
    je 7f
    leaq 96(%rsp), %rdi
    movl $256, %esi
    leaq .Lskip_fmt(%rip), %rdx
    movslq 64(%rsp), %rcx
    xorl %eax, %eax
    call snprintf@PLT
    leaq 72(%rsp), %rdi
    leaq 96(%rsp), %rsi
    call str_add@PLT
7:
8:  movq 72(%rsp), %rdi
    movl $1, %esi
    movq 80(%rsp), %rdx
    movq stdout@GOTPCREL(%rip), %rcx
    movq (%rcx), %rcx
    call fwrite@PLT
    cmpq 80(%rsp), %rax
    je 81f
    call __errno_location@PLT
    cmpl $32, (%rax)
    je 81f
    call report_errno
    movl $1, %r13d
81: movq stdout@GOTPCREL(%rip), %rcx
    movq (%rcx), %rdi
    call fflush@PLT
    testl %eax, %eax
    je 99f
    call __errno_location@PLT
    cmpl $32, (%rax)
    je 99f
    testl %r13d, %r13d
    jne 99f
    call report_errno
    movl $1, %r13d
99: movl %r13d, %eax
    addq $392, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
    .size main, .-main

    .section .note.GNU-stack,"",@progbits
