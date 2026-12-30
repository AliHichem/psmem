! Pure parsing helpers mirroring implementations/c/src/parse.c.
module psmem_parse
  use, intrinsic :: iso_fortran_env, only: int64
  implicit none
  private

  public :: PE_OK, PE_MISSING, PE_NO_VALUE, PE_BAD_VALUE
  public :: kb_field, smaps_rollup_pss, mem_total, is_pid_name, strip_comm, lossy_utf8

  integer, parameter :: PE_OK = 0, PE_MISSING = 1, PE_NO_VALUE = 2, PE_BAD_VALUE = 3
  character(len=*), parameter :: REPL = char(239) // char(191) // char(189)

contains

  logical function is_space(c)
    integer, intent(in) :: c
    is_space = c == 32 .or. (c >= 9 .and. c <= 13)
  end function is_space

  logical function is_digit(c)
    integer, intent(in) :: c
    is_digit = c >= 48 .and. c <= 57
  end function is_digit

  ! Find the first line starting with key and parse its unsigned integer value.
  ! Lines are separated by LF; empty lines are skipped.
  subroutine kb_field(text, key, val, rc)
    character(len=*), intent(in) :: text, key
    integer(int64), intent(out) :: val
    integer, intent(out) :: rc
    integer :: n, keylen, p, eol, lend, linelen, v, d
    integer(int64) :: acc

    n = len(text)
    keylen = len(key)
    val = 0_int64
    rc = PE_MISSING
    p = 1
    do while (p <= n)
      eol = index(text(p:n), achar(10))
      if (eol == 0) then
        lend = n
      else
        lend = p + eol - 2
      end if
      linelen = lend - p + 1
      if (linelen >= keylen .and. linelen > 0) then
        if (text(p:p + keylen - 1) == key) then
          v = p + keylen
          do while (v <= lend)
            if (.not. is_space(ichar(text(v:v)))) exit
            v = v + 1
          end do
          if (v > lend) then
            rc = PE_NO_VALUE
            return
          end if
          d = v
          acc = 0_int64
          do while (d <= lend)
            if (.not. is_digit(ichar(text(d:d)))) exit
            acc = acc * 10_int64 + int(ichar(text(d:d)) - 48, int64)
            d = d + 1
          end do
          if (d == v) then
            rc = PE_BAD_VALUE
            return
          end if
          val = acc
          rc = PE_OK
          return
        end if
      end if
      if (eol == 0) exit
      p = p + eol
    end do
  end subroutine kb_field

  subroutine smaps_rollup_pss(text, val, rc)
    character(len=*), intent(in) :: text
    integer(int64), intent(out) :: val
    integer, intent(out) :: rc
    call kb_field(text, 'Pss:', val, rc)
  end subroutine smaps_rollup_pss

  subroutine mem_total(text, val, rc)
    character(len=*), intent(in) :: text
    integer(int64), intent(out) :: val
    integer, intent(out) :: rc
    call kb_field(text, 'MemTotal:', val, rc)
  end subroutine mem_total

  ! True when s is non-empty and all ASCII digits.
  logical function is_pid_name(s)
    character(len=*), intent(in) :: s
    is_pid_name = len(s) > 0
    if (is_pid_name) is_pid_name = verify(s, '0123456789') == 0
  end function is_pid_name

  ! Remove one trailing LF, as C strip_comm does.
  function strip_comm(s) result(r)
    character(len=*), intent(in) :: s
    character(len=:), allocatable :: r
    integer :: n
    n = len(s)
    if (n > 0) then
      if (s(n:n) == achar(10)) n = n - 1
    end if
    r = s(1:n)
  end function strip_comm

  ! Byte length of the valid UTF-8 sequence starting at s(i:i) with avail bytes
  ! remaining, or 0 when those bytes are not one valid sequence.
  integer function utf8_seq_len(s, i, avail)
    character(len=*), intent(in) :: s
    integer, intent(in) :: i, avail
    integer :: c, len, cp, k, cb

    c = ichar(s(i:i))
    len = 0
    cp = 0
    if (c < 128) then
      utf8_seq_len = 1
      return
    else if (c >= 192 .and. c <= 223) then
      len = 2
      cp = iand(c, 31)
    else if (c >= 224 .and. c <= 239) then
      len = 3
      cp = iand(c, 15)
    else if (c >= 240 .and. c <= 247) then
      len = 4
      cp = iand(c, 7)
    else
      utf8_seq_len = 0
      return
    end if
    if (avail < len) then
      utf8_seq_len = 0
      return
    end if
    do k = 1, len - 1
      cb = ichar(s(i + k:i + k))
      if (iand(cb, 192) /= 128) then
        utf8_seq_len = 0
        return
      end if
      cp = ior(ishft(cp, 6), iand(cb, 63))
    end do
    if ((len == 2 .and. cp < 128) .or. (len == 3 .and. cp < 2048) .or. &
        (len == 4 .and. cp < 65536) .or. cp > 1114111 .or. &
        (cp >= 55296 .and. cp <= 57343)) then
      utf8_seq_len = 0
    else
      utf8_seq_len = len
    end if
  end function utf8_seq_len

  ! Copy s, replacing each byte that does not start a valid UTF-8 sequence with U+FFFD.
  function lossy_utf8(s) result(r)
    character(len=*), intent(in) :: s
    character(len=:), allocatable :: r
    character(len=:), allocatable :: tmp
    integer :: n, i, oi, sl

    n = len(s)
    allocate (character(len=3 * n) :: tmp)
    oi = 0
    i = 1
    do while (i <= n)
      sl = utf8_seq_len(s, i, n - i + 1)
      if (sl > 0) then
        tmp(oi + 1:oi + sl) = s(i:i + sl - 1)
        oi = oi + sl
        i = i + sl
      else
        tmp(oi + 1:oi + 3) = REPL
        oi = oi + 3
        i = i + 1
      end if
    end do
    r = tmp(1:oi)
  end function lossy_utf8

end module psmem_parse
