! Per-program aggregation, ordering and filtering (mirrors main.c Report helpers).
module psmem_report
  use, intrinsic :: iso_fortran_env, only: int64, real64
  implicit none
  private

  public :: program_t, report_t
  public :: add_program, merge_report, sort_programs, filter_report
  public :: top_count, share_of, bytes_less, str_eq

  type :: program_t
    character(len=:), allocatable :: name
    integer(int64) :: procs = 0_int64
    integer(int64) :: pss_kb = 0_int64
  end type program_t

  type :: report_t
    type(program_t), allocatable :: programs(:)
    integer :: nprog = 0
    integer(int64) :: used_kb = 0_int64
    integer(int64) :: total_kb = 0_int64
    integer :: skipped = 0
  end type report_t

contains

  ! Exact string equality (lengths must match: Fortran == pads with blanks).
  logical function str_eq(a, b)
    character(len=*), intent(in) :: a, b
    str_eq = len(a) == len(b)
    if (str_eq) str_eq = a == b
  end function str_eq

  ! Byte-wise unsigned comparison, equivalent to strcmp(a, b) < 0.
  logical function bytes_less(a, b)
    character(len=*), intent(in) :: a, b
    integer :: k, m, ca, cb
    m = min(len(a), len(b))
    do k = 1, m
      ca = ichar(a(k:k))
      cb = ichar(b(k:k))
      if (ca /= cb) then
        bytes_less = ca < cb
        return
      end if
    end do
    bytes_less = len(a) < len(b)
  end function bytes_less

  integer function find_program(rep, name)
    type(report_t), intent(in) :: rep
    character(len=*), intent(in) :: name
    integer :: i
    find_program = 0
    do i = 1, rep%nprog
      if (str_eq(rep%programs(i)%name, name)) then
        find_program = i
        return
      end if
    end do
  end function find_program

  ! Ensure capacity for at least n programs.
  subroutine reserve(rep, n)
    type(report_t), intent(inout) :: rep
    integer, intent(in) :: n
    type(program_t), allocatable :: tmp(:)
    integer :: cap, i

    if (allocated(rep%programs)) then
      if (size(rep%programs) >= n) return
      cap = max(2 * size(rep%programs), 64)
    else
      cap = 64
    end if
    do while (cap < n)
      cap = 2 * cap
    end do
    allocate (tmp(cap))
    do i = 1, rep%nprog
      call move_alloc(rep%programs(i)%name, tmp(i)%name)
      tmp(i)%procs = rep%programs(i)%procs
      tmp(i)%pss_kb = rep%programs(i)%pss_kb
    end do
    call move_alloc(tmp, rep%programs)
  end subroutine reserve

  ! Add procs and pss to the program called name, creating it when absent.
  subroutine add_program(rep, name, procs, pss)
    type(report_t), intent(inout) :: rep
    character(len=*), intent(in) :: name
    integer(int64), intent(in) :: procs, pss
    integer :: i

    i = find_program(rep, name)
    if (i > 0) then
      rep%programs(i)%procs = rep%programs(i)%procs + procs
      rep%programs(i)%pss_kb = rep%programs(i)%pss_kb + pss
      return
    end if
    call reserve(rep, rep%nprog + 1)
    rep%nprog = rep%nprog + 1
    rep%programs(rep%nprog)%name = name
    rep%programs(rep%nprog)%procs = procs
    rep%programs(rep%nprog)%pss_kb = pss
  end subroutine add_program

  ! Merge every program of src into dst.
  subroutine merge_report(dst, src)
    type(report_t), intent(inout) :: dst
    type(report_t), intent(in) :: src
    integer :: i
    do i = 1, src%nprog
      call add_program(dst, src%programs(i)%name, src%programs(i)%procs, src%programs(i)%pss_kb)
    end do
  end subroutine merge_report

  ! True when a sorts before b: larger PSS first, then name bytewise ascending.
  logical function before(rep, a, b)
    type(report_t), intent(in) :: rep
    integer, intent(in) :: a, b
    if (rep%programs(a)%pss_kb /= rep%programs(b)%pss_kb) then
      before = rep%programs(a)%pss_kb > rep%programs(b)%pss_kb
    else
      before = bytes_less(rep%programs(a)%name, rep%programs(b)%name)
    end if
  end function before

  ! Sort programs(1:nprog) by pss descending, then name ascending (bottom-up merge sort).
  subroutine sort_programs(rep)
    type(report_t), intent(inout) :: rep
    integer, allocatable :: idx(:), tmpidx(:)
    type(program_t), allocatable :: sorted(:)
    integer :: n, i, width, lo, mid, hi, a, b, k
    integer :: j

    n = rep%nprog
    if (n < 2) return
    allocate (idx(n), tmpidx(n))
    do i = 1, n
      idx(i) = i
    end do
    width = 1
    do while (width < n)
      lo = 1
      do while (lo <= n)
        mid = min(lo + width - 1, n)
        hi = min(lo + 2 * width - 1, n)
        a = lo
        b = mid + 1
        k = lo
        do while (a <= mid .and. b <= hi)
          if (before(rep, idx(b), idx(a))) then
            tmpidx(k) = idx(b)
            b = b + 1
          else
            tmpidx(k) = idx(a)
            a = a + 1
          end if
          k = k + 1
        end do
        do while (a <= mid)
          tmpidx(k) = idx(a)
          a = a + 1
          k = k + 1
        end do
        do while (b <= hi)
          tmpidx(k) = idx(b)
          b = b + 1
          k = k + 1
        end do
        lo = lo + 2 * width
      end do
      idx = tmpidx
      width = 2 * width
    end do

    allocate (sorted(size(rep%programs)))
    do j = 1, n
      call move_alloc(rep%programs(idx(j))%name, sorted(j)%name)
      sorted(j)%procs = rep%programs(idx(j))%procs
      sorted(j)%pss_kb = rep%programs(idx(j))%pss_kb
    end do
    call move_alloc(sorted, rep%programs)
  end subroutine sort_programs

  ! ASCII-only lowercase copy.
  function ascii_lower(s) result(r)
    character(len=*), intent(in) :: s
    character(len=len(s)) :: r
    integer :: i, c
    do i = 1, len(s)
      c = ichar(s(i:i))
      if (c >= 65 .and. c <= 90) then
        r(i:i) = achar(c + 32)
      else
        r(i:i) = s(i:i)
      end if
    end do
  end function ascii_lower

  ! Keep programs whose name contains needle (ASCII case-insensitive). Needle must be non-empty.
  subroutine filter_report(rep, needle)
    type(report_t), intent(inout) :: rep
    character(len=*), intent(in) :: needle
    integer :: i, w
    integer(int64) :: used
    character(len=len(needle)) :: lneedle

    lneedle = ascii_lower(needle)
    w = 0
    used = 0_int64
    do i = 1, rep%nprog
      if (index(ascii_lower(rep%programs(i)%name), lneedle) == 0) cycle
      w = w + 1
      if (w /= i) then
        call move_alloc(rep%programs(i)%name, rep%programs(w)%name)
        rep%programs(w)%procs = rep%programs(i)%procs
        rep%programs(w)%pss_kb = rep%programs(i)%pss_kb
      end if
      used = used + rep%programs(w)%pss_kb
    end do
    rep%nprog = w
    rep%used_kb = used
  end subroutine filter_report

  ! Number of rows shown for a --top value (<= 0 or too large means all).
  integer function top_count(rep, top)
    type(report_t), intent(in) :: rep
    integer(int64), intent(in) :: top
    if (top <= 0_int64 .or. top > int(rep%nprog, int64)) then
      top_count = rep%nprog
    else
      top_count = int(top)
    end if
  end function top_count

  ! Share of used memory, in percent.
  real(real64) function share_of(rep, pss)
    type(report_t), intent(in) :: rep
    integer(int64), intent(in) :: pss
    if (rep%used_kb == 0_int64) then
      share_of = 0.0_real64
    else
      share_of = real(pss, real64) * 100.0_real64 / real(rep%used_kb, real64)
    end if
  end function share_of

end module psmem_report
