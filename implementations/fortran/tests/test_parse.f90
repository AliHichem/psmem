! Unit tests for parse, format and text helpers (mirrors implementations/c/tests/test_parse.c).
program test_parse
  use, intrinsic :: iso_c_binding, only: c_int
  use, intrinsic :: iso_fortran_env, only: int64, real64
  use psmem_libc, only: c_exit
  use psmem_parse
  use psmem_format
  implicit none

  integer :: failures
  integer(int64) :: kb
  integer :: rc
  character(len=:), allocatable :: s, t

  failures = 0

  ! kb_field
  call kb_field('Pss: 1234 kB' // achar(10), 'Pss:', kb, rc)
  call check(rc == PE_OK .and. kb == 1234, 'kb_field basic')
  call kb_field('Rss: 1 kB' // achar(10) // 'Pss: 42 kB' // achar(10), 'Pss:', kb, rc)
  call check(rc == PE_OK .and. kb == 42, 'kb_field second line')
  call kb_field('Rss: 1 kB' // achar(10), 'Pss:', kb, rc)
  call check(rc == PE_MISSING, 'kb_field missing')
  call kb_field('Pss:' // achar(10), 'Pss:', kb, rc)
  call check(rc == PE_NO_VALUE, 'kb_field no value')
  call kb_field('Pss:  ' // achar(10), 'Pss:', kb, rc)
  call check(rc == PE_NO_VALUE, 'kb_field blank value')
  call kb_field('Pss: abc kB' // achar(10), 'Pss:', kb, rc)
  call check(rc == PE_BAD_VALUE, 'kb_field bad value')
  call kb_field('Pss: -5 kB' // achar(10), 'Pss:', kb, rc)
  call check(rc == PE_BAD_VALUE, 'kb_field negative')
  call kb_field('xxPss: 9 kB' // achar(10), 'Pss:', kb, rc)
  call check(rc == PE_MISSING, 'kb_field key must start a line')
  call kb_field('MemTotal: 16384000 kB' // achar(10), 'MemTotal:', kb, rc)
  call check(rc == PE_OK .and. kb == 16384000_int64, 'kb_field MemTotal')

  call smaps_rollup_pss('Pss: 7 kB', kb, rc)
  call check(rc == PE_OK .and. kb == 7_int64, 'smaps_rollup_pss without trailing newline')

  ! is_pid_name
  call check(is_pid_name('1234'), 'is_pid_name digits')
  call check(.not. is_pid_name(''), 'is_pid_name empty')
  call check(.not. is_pid_name('12a'), 'is_pid_name mixed')
  call check(.not. is_pid_name('self'), 'is_pid_name self')

  ! strip_comm
  s = strip_comm('my prog' // achar(10))
  call check(s == 'my prog' .and. len(s) == 7, 'strip_comm trailing newline')
  s = strip_comm('nonl')
  call check(s == 'nonl' .and. len(s) == 4, 'strip_comm without newline')

  ! lossy_utf8
  s = lossy_utf8('plain')
  call check(s == 'plain', 'lossy_utf8 ascii')
  s = lossy_utf8('caf' // char(195) // char(169))
  call check(s == 'caf' // char(195) // char(169), 'lossy_utf8 valid two-byte')
  s = lossy_utf8('a' // char(255) // 'b')
  call check(s == 'a' // char(239) // char(191) // char(189) // 'b', 'lossy_utf8 invalid byte')
  s = lossy_utf8(char(192) // char(128))
  call check(s == repeat(char(239) // char(191) // char(189), 2), 'lossy_utf8 overlong NUL')

  ! format_kb
  s = format_kb(512_int64)
  call check(s == '512 KiB', 'format_kb KiB')
  s = format_kb(1536_int64)
  call check(s == '1.5 MiB', 'format_kb MiB')
  s = format_kb(3_int64 * 1024_int64 * 1024_int64)
  call check(s == '3.00 GiB', 'format_kb GiB')

  ! share_text
  s = share_text(0.0_real64)
  call check(s == '0', 'share_text zero')
  s = share_text(100.0_real64)
  call check(s == '100', 'share_text integral')
  s = share_text(12.5_real64)
  call check(s == '12.5', 'share_text fraction')
  s = share_text(0.5_real64)
  call check(s == '0.5', 'share_text leading zero')
  s = share_text(1.0e-7_real64)
  call check(s == '1e-7', 'share_text exponent form')

  ! cp_count / cp_truncate
  call check(cp_count('abc') == 3, 'cp_count ascii')
  call check(cp_count(char(226) // char(128) // char(166)) == 1, 'cp_count ellipsis')
  t = cp_truncate('abcdefghij', 4)
  call check(t == 'abc' // char(226) // char(128) // char(166), 'cp_truncate cuts with ellipsis')
  t = cp_truncate('abc', 4)
  call check(t == 'abc', 'cp_truncate short string unchanged')

  if (failures > 0) then
    write (*, '(I0,A)') failures, ' failure(s)'
    call c_exit(1_c_int)
  end if
  write (*, '(A)') 'all tests passed'

contains

  subroutine check(cond, name)
    logical, intent(in) :: cond
    character(len=*), intent(in) :: name
    if (.not. cond) then
      write (*, '(A,A)') 'FAIL: ', name
      failures = failures + 1
    end if
  end subroutine check

end program test_parse
