! Command-line parsing (mirrors main.c parse_args and strtol semantics for -n).
module psmem_args
  use, intrinsic :: iso_fortran_env, only: int64
  use psmem_report, only: str_eq
  implicit none
  private

  public :: parse_args, ACT_RUN, ACT_HELP, ACT_VERSION, ACT_BAD, DEFAULT_TOP

  integer, parameter :: ACT_RUN = 0, ACT_HELP = 1, ACT_VERSION = 2, ACT_BAD = -1
  integer(int64), parameter :: DEFAULT_TOP = 50_int64
  integer, parameter :: VALUE_CAP = 63, BAD_CAP = 255
  character(len=*), parameter :: LONG_MAX_S = '9223372036854775807'
  character(len=*), parameter :: LONG_MIN_MAG_S = '9223372036854775808'

contains

  function get_arg(i) result(s)
    integer, intent(in) :: i
    character(len=:), allocatable :: s
    integer :: n
    call get_command_argument(i, length=n)
    allocate (character(len=n) :: s)
    call get_command_argument(i, s)
  end function get_arg

  logical function is_space(c)
    character, intent(in) :: c
    integer :: v
    v = ichar(c)
    is_space = v == 32 .or. (v >= 9 .and. v <= 13)
  end function is_space

  logical function is_digit(c)
    character, intent(in) :: c
    is_digit = c >= '0' .and. c <= '9'
  end function is_digit

  ! strtol(value, &end, 10) that must consume the whole string.
  ! ok is false on no digits, trailing bytes, or long overflow (C: errno = ERANGE).
  subroutine parse_long(value, n, ok)
    character(len=*), intent(in) :: value
    integer(int64), intent(out) :: n
    logical, intent(out) :: ok
    integer :: k, len_v, dstart, j, ls
    logical :: neg
    character(len=:), allocatable :: sig

    n = 0_int64
    ok = .false.
    len_v = len(value)
    k = 1
    do while (k <= len_v)
      if (.not. is_space(value(k:k))) exit
      k = k + 1
    end do
    neg = .false.
    if (k <= len_v) then
      if (value(k:k) == '+' .or. value(k:k) == '-') then
        neg = value(k:k) == '-'
        k = k + 1
      end if
    end if
    dstart = k
    do while (k <= len_v)
      if (.not. is_digit(value(k:k))) exit
      k = k + 1
    end do
    if (k == dstart .or. k <= len_v) return

    ! Drop leading zeros so the digit count reflects the magnitude.
    j = dstart
    do while (j < k - 1)
      if (value(j:j) /= '0') exit
      j = j + 1
    end do
    sig = value(j:k - 1)
    ls = len(sig)
    if (ls > 19) return
    if (ls == 19) then
      if (neg .and. sig > LONG_MIN_MAG_S) return
      if (.not. neg .and. sig > LONG_MAX_S) return
    end if
    ok = .true.
    if (neg) return
    read (sig, *) n
  end subroutine parse_long

  ! Parse argv. needle is '' when no -p filter is set (empty filters nothing).
  subroutine parse_args(top, json, needle, action, bad_msg)
    integer(int64), intent(out) :: top
    logical, intent(out) :: json
    character(len=:), allocatable, intent(out) :: needle
    integer, intent(out) :: action
    character(len=:), allocatable, intent(out) :: bad_msg
    integer :: i, nargs
    character(len=:), allocatable :: a, value
    integer(int64) :: n
    logical :: ok

    top = DEFAULT_TOP
    json = .false.
    needle = ''
    action = ACT_RUN
    nargs = command_argument_count()
    i = 1
    do while (i <= nargs)
      a = get_arg(i)
      if (str_eq(a, '-h') .or. str_eq(a, '--help')) then
        action = ACT_HELP
        return
      else if (str_eq(a, '--version')) then
        action = ACT_VERSION
        return
      else if (str_eq(a, '--json')) then
        json = .true.
      else if (len(a) >= 2 .and. a(1:2) == '-n') then
        if (len(a) > 2) then
          value = a(3:)
        else
          i = i + 1
          if (i > nargs) then
            bad_msg = 'option -n requires a value'
            action = ACT_BAD
            return
          end if
          value = get_arg(i)
        end if
        call parse_long(value, n, ok)
        if (.not. ok) then
          bad_msg = "invalid value for -n: '" // value(1:min(len(value), VALUE_CAP)) // "'"
          action = ACT_BAD
          return
        end if
        if (n <= 0_int64) then
          top = 0_int64
        else
          top = n
        end if
      else if (len(a) >= 2 .and. a(1:2) == '-p') then
        if (len(a) > 2) then
          needle = a(3:)
        else
          i = i + 1
          if (i > nargs) then
            bad_msg = 'option -p requires a value'
            action = ACT_BAD
            return
          end if
          needle = get_arg(i)
        end if
      else
        bad_msg = "unexpected argument '" // a // "'"
        bad_msg = bad_msg(1:min(len(bad_msg), BAD_CAP))
        action = ACT_BAD
        return
      end if
      i = i + 1
    end do
  end subroutine parse_args

end module psmem_args
