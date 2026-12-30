! Number and text formatting mirroring implementations/c/src/format.c.
module psmem_format
  use, intrinsic :: iso_fortran_env, only: int64, real64
  implicit none
  private

  public :: int_str, format_kb, share_text, fixed1, cp_count, cp_prefix_bytes, cp_truncate
  public :: ELLIPSIS

  character(len=*), parameter :: ELLIPSIS = char(226) // char(128) // char(166)

  interface int_str
    module procedure int_str64
    module procedure int_str32
  end interface int_str

contains

  function int_str64(v) result(s)
    integer(int64), intent(in) :: v
    character(len=:), allocatable :: s
    character(len=24) :: buf
    write (buf, '(I0)') v
    s = trim(buf)
  end function int_str64

  function int_str32(v) result(s)
    integer, intent(in) :: v
    character(len=:), allocatable :: s
    s = int_str64(int(v, int64))
  end function int_str32

  ! Round-half-even of num/den to the nearest integer, exact in integer arithmetic.
  integer(int64) function round_div(num, den) result(q)
    integer(int64), intent(in) :: num, den
    integer(int64) :: r
    q = num / den
    r = mod(num, den)
    if (2_int64 * r > den) then
      q = q + 1_int64
    else if (2_int64 * r == den .and. mod(q, 2_int64) == 1_int64) then
      q = q + 1_int64
    end if
  end function round_div

  ! Equivalent to C format_kb: "N KiB", "%.1f MiB" or "%.2f GiB".
  function format_kb(kb) result(s)
    integer(int64), intent(in) :: kb
    character(len=:), allocatable :: s
    integer(int64) :: ip, frac, rem
    integer(int64), parameter :: K = 1024_int64, M = 1048576_int64

    if (kb < K) then
      s = int_str(kb) // ' KiB'
    else if (kb < M) then
      ip = kb / K
      frac = round_div(mod(kb, K) * 10_int64, K)
      if (frac == 10_int64) then
        ip = ip + 1_int64
        frac = 0_int64
      end if
      s = int_str(ip) // '.' // int_str(frac) // ' MiB'
    else
      ip = kb / M
      frac = round_div(mod(kb, M) * 100_int64, M)
      if (frac == 100_int64) then
        ip = ip + 1_int64
        frac = 0_int64
      end if
      rem = frac
      if (rem < 10_int64) then
        s = int_str(ip) // '.0' // int_str(rem) // ' GiB'
      else
        s = int_str(ip) // '.' // int_str(rem) // ' GiB'
      end if
    end if
  end function format_kb

  ! Format v with the given Fortran edit descriptor, trimmed.
  function fmt_real(v, fmt) result(s)
    real(real64), intent(in) :: v
    character(len=*), intent(in) :: fmt
    character(len=:), allocatable :: s
    character(len=128) :: buf
    write (buf, fmt) v
    s = trim(adjustl(buf))
    if (s(1:1) == '.') s = '0' // s
  end function fmt_real

  ! C "%.1f" for values where fixed notation is wanted (share column).
  function fixed1(v) result(s)
    real(real64), intent(in) :: v
    character(len=:), allocatable :: s
    s = fmt_real(v, '(F0.1)')
  end function fixed1

  ! Shortest decimal that round-trips to v, following C share_text.
  function share_text(v) result(s)
    real(real64), intent(in) :: v
    character(len=:), allocatable :: s
    character(len=:), allocatable :: t
    real(real64) :: back
    integer :: p, ios, e, ex, ew
    character(len=16) :: fmt

    if (abs(v) <= 0.0_real64) then
      s = '0'
      return
    end if
    if (abs(v - aint(v)) <= 0.0_real64 .and. abs(v) < 1.0e15_real64) then
      s = int_str(int(v, int64))
      return
    end if
    if (v < 1.0e-6_real64) then
      ex = int(floor(log10(v)))
      if (ex > -10) then
        ew = 1
      else if (ex > -100) then
        ew = 2
      else
        ew = 3
      end if
      do p = 1, 17
        write (fmt, '(A,I0,A,I0,A)') '(ES40.', p, 'E', ew, ')'
        t = fmt_real(v, fmt)
        read (t, *, iostat=ios) back
        if (ios == 0 .and. abs(back - v) <= 0.0_real64) then
          do e = 1, len(t)
            if (t(e:e) == 'E') t(e:e) = 'e'
          end do
          e = index(t, 'e')
          if (e >= 3) then
            if (t(e - 2:e - 2) == '.' .and. t(e - 1:e - 1) == '0') then
              t = t(1:e - 3) // t(e:)
            end if
          end if
          s = t
          return
        end if
      end do
      write (fmt, '(A,I0,A,I0,A)') '(ES40.', 17, 'E', ew, ')'
      s = fmt_real(v, fmt)
      return
    end if
    do p = 1, 20
      write (fmt, '(A,I0,A)') '(F0.', p, ')'
      t = fmt_real(v, fmt)
      read (t, *, iostat=ios) back
      if (ios == 0 .and. abs(back - v) <= 0.0_real64) then
        s = t
        return
      end if
    end do
    s = fmt_real(v, '(F0.17)')
  end function share_text

  ! Number of UTF-8 code points in s (count of non-continuation bytes).
  integer function cp_count(s)
    character(len=*), intent(in) :: s
    integer :: i
    cp_count = 0
    do i = 1, len(s)
      if (iand(ichar(s(i:i)), 192) /= 128) cp_count = cp_count + 1
    end do
  end function cp_count

  ! Byte length of the first n code points of s (or all of s if shorter).
  integer function cp_prefix_bytes(s, n)
    character(len=*), intent(in) :: s
    integer, intent(in) :: n
    integer :: i, count

    i = 0
    count = 0
    do while (i < len(s) .and. count < n)
      i = i + 1
      do while (i < len(s))
        if (iand(ichar(s(i + 1:i + 1)), 192) /= 128) exit
        i = i + 1
      end do
      count = count + 1
    end do
    cp_prefix_bytes = i
  end function cp_prefix_bytes

  ! Truncate s to width code points, ending with an ellipsis when cut.
  function cp_truncate(s, width) result(r)
    character(len=*), intent(in) :: s
    integer, intent(in) :: width
    character(len=:), allocatable :: r
    integer :: bytes

    if (cp_count(s) <= width) then
      r = s
      return
    end if
    bytes = cp_prefix_bytes(s, width - 1)
    r = s(1:bytes) // ELLIPSIS
  end function cp_truncate

end module psmem_format
