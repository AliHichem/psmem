! Table and JSON rendering (mirrors main.c render_table / render_json).
module psmem_render
  use, intrinsic :: iso_fortran_env, only: int64, real64
  use psmem_format
  use psmem_report
  implicit none
  private

  public :: strbuf_t, sb_add, render_table, render_json

  integer, parameter :: NAME_MAX = 32, BAR_MIN = 10, BAR_MAX = 60
  character(len=*), parameter :: MIDDOT = char(194) // char(183)
  character(len=*), parameter :: ESC = achar(27)
  character(len=*), parameter :: RESET = achar(27) // '[0m'
  character(len=*), parameter :: HEX = '0123456789abcdef'

  type :: strbuf_t
    character(len=:), allocatable :: buf
    integer :: n = 0
  end type strbuf_t

contains

  subroutine sb_add(sb, text)
    type(strbuf_t), intent(inout) :: sb
    character(len=*), intent(in) :: text
    character(len=:), allocatable :: tmp
    integer :: cap

    if (.not. allocated(sb%buf)) allocate (character(len=256) :: sb%buf)
    if (sb%n + len(text) > len(sb%buf)) then
      cap = max(2 * len(sb%buf), sb%n + len(text))
      allocate (character(len=cap) :: tmp)
      tmp(1:sb%n) = sb%buf(1:sb%n)
      call move_alloc(tmp, sb%buf)
    end if
    sb%buf(sb%n + 1:sb%n + len(text)) = text
    sb%n = sb%n + len(text)
  end subroutine sb_add

  subroutine sb_fill(sb, ch, count)
    type(strbuf_t), intent(inout) :: sb
    character, intent(in) :: ch
    integer, intent(in) :: count
    integer :: i
    do i = 1, count
      call sb_add(sb, ch)
    end do
  end subroutine sb_fill

  subroutine pad_left(sb, text, width)
    type(strbuf_t), intent(inout) :: sb
    character(len=*), intent(in) :: text
    integer, intent(in) :: width
    call sb_add(sb, text)
    if (width > cp_count(text)) call sb_fill(sb, ' ', width - cp_count(text))
  end subroutine pad_left

  subroutine pad_right(sb, text, width)
    type(strbuf_t), intent(inout) :: sb
    character(len=*), intent(in) :: text
    integer, intent(in) :: width
    if (width > cp_count(text)) call sb_fill(sb, ' ', width - cp_count(text))
    call sb_add(sb, text)
  end subroutine pad_right

  function level_color(share) result(c)
    real(real64), intent(in) :: share
    character(len=:), allocatable :: c
    if (share < 10.0_real64) then
      c = ESC // '[32m'
    else if (share <= 25.0_real64) then
      c = ESC // '[33m'
    else
      c = ESC // '[31m'
    end if
  end function level_color

  ! Append text as a JSON string literal (quotes included).
  subroutine json_write_string(sb, text)
    type(strbuf_t), intent(inout) :: sb
    character(len=*), intent(in) :: text
    integer :: i, c
    character(len=1) :: bs

    bs = achar(92)
    call sb_add(sb, '"')
    do i = 1, len(text)
      c = ichar(text(i:i))
      select case (c)
      case (34)
        call sb_add(sb, bs // '"')
      case (92)
        call sb_add(sb, bs // bs)
      case (10)
        call sb_add(sb, bs // 'n')
      case (13)
        call sb_add(sb, bs // 'r')
      case (9)
        call sb_add(sb, bs // 't')
      case (8)
        call sb_add(sb, bs // 'b')
      case (12)
        call sb_add(sb, bs // 'f')
      case (0:7, 11, 14:31)
        call sb_add(sb, bs // 'u00' // HEX(c / 16 + 1:c / 16 + 1) // HEX(mod(c, 16) + 1:mod(c, 16) + 1))
      case default
        call sb_add(sb, text(i:i))
      end select
    end do
    call sb_add(sb, '"')
  end subroutine json_write_string

  subroutine render_json(sb, rep, top)
    type(strbuf_t), intent(inout) :: sb
    type(report_t), intent(in) :: rep
    integer(int64), intent(in) :: top
    integer :: shown, i

    shown = top_count(rep, top)
    call sb_add(sb, '{' // achar(10) // '  "total_kb": ' // int_str(rep%total_kb) // ',' // achar(10))
    call sb_add(sb, '  "used_kb": ' // int_str(rep%used_kb) // ',' // achar(10))
    call sb_add(sb, '  "program_count": ' // int_str(rep%nprog) // ',' // achar(10))
    call sb_add(sb, '  "skipped": ' // int_str(rep%skipped) // ',' // achar(10))
    call sb_add(sb, '  "programs": ')
    if (shown == 0) then
      call sb_add(sb, '[]' // achar(10) // '}' // achar(10))
      return
    end if
    call sb_add(sb, '[' // achar(10))
    do i = 1, shown
      call sb_add(sb, '    {' // achar(10) // '      "name": ')
      call json_write_string(sb, rep%programs(i)%name)
      call sb_add(sb, ',' // achar(10) // '      "procs": ' // int_str(rep%programs(i)%procs) // ',' // achar(10))
      call sb_add(sb, '      "pss_kb": ' // int_str(rep%programs(i)%pss_kb) // ',' // achar(10))
      call sb_add(sb, '      "share_percent": ' // share_text(share_of(rep, rep%programs(i)%pss_kb)) // achar(10))
      if (i < shown) then
        call sb_add(sb, '    },' // achar(10))
      else
        call sb_add(sb, '    }' // achar(10))
      end if
    end do
    call sb_add(sb, '  ]' // achar(10) // '}' // achar(10))
  end subroutine render_json

  subroutine render_table(sb, rep, top, width, pretty)
    type(strbuf_t), intent(inout) :: sb
    type(report_t), intent(in) :: rep
    integer(int64), intent(in) :: top, width
    logical, intent(in) :: pretty
    integer :: rows, idx, name_w, procs_w, mem_w, pct_w, nw
    integer(int64) :: max_pss, bar_w, filled, fixed
    integer(int64) :: pss
    real(real64) :: share
    character(len=:), allocatable :: disp, membuf, numbuf, pctbuf, plural

    rows = top_count(rep, top)
    name_w = len('PROGRAM')
    procs_w = len('PROCS')
    mem_w = len('MEMORY')
    max_pss = 1_int64
    do idx = 1, rows
      nw = min(cp_count(rep%programs(idx)%name), NAME_MAX)
      name_w = max(name_w, nw)
      procs_w = max(procs_w, len(int_str(rep%programs(idx)%procs)))
      mem_w = max(mem_w, len(format_kb(rep%programs(idx)%pss_kb)))
      max_pss = max(max_pss, rep%programs(idx)%pss_kb)
    end do
    if (rows == 0) then
      pct_w = len('USE%')
    else
      pct_w = 6
    end if
    fixed = int(name_w + procs_w + mem_w + 6 + pct_w + 4, int64)
    if (rows == 0) then
      bar_w = int(len('SHARE'), int64)
    else
      bar_w = width - fixed
      bar_w = max(bar_w, int(BAR_MIN, int64))
      bar_w = min(bar_w, int(BAR_MAX, int64))
    end if

    if (rep%nprog == 1) then
      plural = ''
    else
      plural = 's'
    end if
    call sb_add(sb, int_str(rep%nprog) // ' program' // plural // ' ' // MIDDOT // ' ' // &
                    format_kb(rep%used_kb) // ' used ' // MIDDOT // ' ' // format_kb(rep%total_kb) // ' total' // achar(10))

    call sb_add(sb, ' ')
    call pad_left(sb, 'PROGRAM', name_w)
    call sb_add(sb, '  ')
    call pad_right(sb, 'PROCS', procs_w)
    call sb_add(sb, '  ')
    call pad_right(sb, 'MEMORY', mem_w)
    call sb_add(sb, '  ')
    call pad_left(sb, 'SHARE', int(bar_w))
    call sb_add(sb, '  ')
    call pad_right(sb, 'USE%', pct_w)
    call sb_add(sb, ' ' // achar(10))

    do idx = rows, 1, -1
      pss = rep%programs(idx)%pss_kb
      share = share_of(rep, pss)
      filled = 0_int64
      if (max_pss /= 0_int64 .and. bar_w /= 0_int64) then
        filled = nint(real(pss, real64) / real(max_pss, real64) * real(bar_w, real64), int64)
        if (pss > 0_int64 .and. filled < 1_int64) filled = 1_int64
      end if
      disp = cp_truncate(rep%programs(idx)%name, name_w)
      membuf = format_kb(pss)
      numbuf = int_str(rep%programs(idx)%procs)
      pctbuf = fixed1(share) // '%'

      call sb_add(sb, ' ')
      call pad_left(sb, disp, name_w)
      call sb_add(sb, '  ')
      call pad_right(sb, numbuf, procs_w)
      call sb_add(sb, '  ')
      call pad_right(sb, membuf, mem_w)
      call sb_add(sb, '  ')
      if (pretty) call sb_add(sb, level_color(share))
      call sb_fill(sb, '#', int(filled))
      call sb_fill(sb, ' ', int(bar_w - filled))
      if (pretty) call sb_add(sb, RESET)
      call sb_add(sb, '  ')
      if (pretty) call sb_add(sb, level_color(share))
      call pad_right(sb, pctbuf, pct_w)
      if (pretty) call sb_add(sb, RESET)
      call sb_add(sb, ' ' // achar(10))
    end do
  end subroutine render_table

end module psmem_render
