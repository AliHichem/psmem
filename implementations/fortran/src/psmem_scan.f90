! procfs scanning with a pthread worker pool (mirrors main.c scan/read_process).
module psmem_scan
  use, intrinsic :: iso_c_binding
  use, intrinsic :: iso_fortran_env, only: int64
  use psmem_libc
  use psmem_parse
  use psmem_report
  implicit none
  private

  public :: scan_procs, RD_OK, RD_NOT_FOUND, RD_OTHER, read_capped

  integer, parameter :: RD_OK = 0, RD_NOT_FOUND = 1, RD_OTHER = 2
  integer, parameter :: PK_COUNTED = 0, PK_NO_ADDRESS_SPACE = 1, PK_UNREADABLE = 2
  integer, parameter :: ROLLUP_CAP = 65536, MEMINFO_CAP = 1048576
  integer, parameter :: DIRENT_NAME_OFFSET = 19

  type :: pidname_t
    character(len=:), allocatable :: s
  end type pidname_t

  ! Shared scan state. pids and npids are read-only while workers run.
  ! next_idx is advanced under scan_mutex.
  type(pidname_t), allocatable, save :: pids(:)
  integer, save :: npids = 0
  integer, save :: next_idx = 1
  integer(c_long), target, save :: scan_mutex(5) = 0_c_long
  type(report_t), allocatable, save :: worker_reports(:)

contains

  integer function proc_error(rd)
    integer, intent(in) :: rd
    if (rd == RD_NOT_FOUND) then
      proc_error = PK_NO_ADDRESS_SPACE
    else
      proc_error = PK_UNREADABLE
    end if
  end function proc_error

  ! Read a whole procfs file, capped at maxb bytes (over the cap is RD_OTHER).
  ! The text is cut at the first NUL, like C strlen.
  subroutine read_capped(path, maxb, text, rd)
    character(len=*), intent(in) :: path
    integer, intent(in) :: maxb
    character(len=:), allocatable, intent(out) :: text
    integer, intent(out) :: rd
    character(len=:), allocatable :: buf, tmp
    integer(c_int) :: fd
    integer(c_long) :: r
    integer :: cap, nlen, want, k

    fd = c_open(path // c_null_char, O_RDONLY)
    if (fd < 0) then
      if (get_errno() == ENOENT) then
        rd = RD_NOT_FOUND
      else
        rd = RD_OTHER
      end if
      return
    end if

    cap = 4096
    nlen = 0
    allocate (character(len=cap) :: buf)
    do
      if (nlen == cap) then
        allocate (character(len=2 * cap) :: tmp)
        tmp(1:nlen) = buf(1:nlen)
        call move_alloc(tmp, buf)
        cap = 2 * cap
      end if
      want = min(cap - nlen, maxb + 1 - nlen)
      if (want <= 0) then
        r = c_close(fd)
        rd = RD_OTHER
        return
      end if
      r = c_read(fd, buf(nlen + 1:cap), int(want, c_size_t))
      if (r < 0) then
        k = c_close(fd)
        rd = RD_OTHER
        return
      end if
      if (r == 0) exit
      nlen = nlen + int(r)
    end do
    k = c_close(fd)

    if (nlen > maxb) then
      rd = RD_OTHER
      return
    end if
    k = index(buf(1:nlen), achar(0))
    if (k > 0) nlen = k - 1
    text = buf(1:nlen)
    rd = RD_OK
  end subroutine read_capped

  ! Read one process. kind is PK_COUNTED (name/pss set), PK_NO_ADDRESS_SPACE or PK_UNREADABLE.
  subroutine read_process(root, pid, name, pss, kind)
    character(len=*), intent(in) :: root, pid
    character(len=:), allocatable, intent(out) :: name
    integer(int64), intent(out) :: pss
    integer, intent(out) :: kind
    character(len=:), allocatable :: rollup, comm
    integer :: rd, rc

    pss = 0_int64
    call read_capped(root // '/' // pid // '/smaps_rollup', ROLLUP_CAP, rollup, rd)
    if (rd /= RD_OK) then
      kind = proc_error(rd)
      return
    end if
    call read_capped(root // '/' // pid // '/comm', ROLLUP_CAP, comm, rd)
    if (rd /= RD_OK) then
      kind = proc_error(rd)
      return
    end if

    call smaps_rollup_pss(rollup, pss, rc)
    if (rc == PE_MISSING) then
      kind = PK_NO_ADDRESS_SPACE
      return
    end if
    if (rc /= PE_OK) then
      kind = PK_UNREADABLE
      return
    end if
    name = lossy_utf8(strip_comm(comm))
    kind = PK_COUNTED
  end subroutine read_process

  ! Claim the next pid index (1-based) under the mutex; returns npids+1 when done.
  integer function next_item()
    integer(c_int) :: rc
    rc = c_pthread_mutex_lock(c_loc(scan_mutex))
    next_item = next_idx
    next_idx = next_idx + 1
    rc = c_pthread_mutex_unlock(c_loc(scan_mutex))
  end function next_item

  ! pthread entry point. arg carries the worker index into worker_reports.
  function scan_worker(arg) bind(C) result(res)
    type(c_ptr), value :: arg
    type(c_ptr) :: res
    integer :: k, idx, kind
    character(len=:), allocatable :: name
    integer(int64) :: pss

    k = int(transfer(arg, 0_c_intptr_t))
    res = c_null_ptr
    do
      idx = next_item()
      if (idx > npids) exit
      call read_process('/proc', pids(idx)%s, name, pss, kind)
      if (kind == PK_UNREADABLE) then
        worker_reports(k)%skipped = worker_reports(k)%skipped + 1
      else if (kind == PK_COUNTED) then
        call add_program(worker_reports(k), name, 1_int64, pss)
      end if
    end do
  end function scan_worker

  subroutine push_pid(nm)
    character(len=*), intent(in) :: nm
    type(pidname_t), allocatable :: tmp(:)
    integer :: i

    if (.not. allocated(pids)) then
      allocate (pids(128))
    else if (npids == size(pids)) then
      allocate (tmp(2 * size(pids)))
      do i = 1, npids
        call move_alloc(pids(i)%s, tmp(i)%s)
      end do
      call move_alloc(tmp, pids)
    end if
    npids = npids + 1
    pids(npids)%s = nm
  end subroutine push_pid

  ! Name of a struct dirent (glibc x86-64 layout: d_name at offset 19).
  function dirent_name(ent) result(nm)
    type(c_ptr), intent(in) :: ent
    character(len=:), allocatable :: nm
    type(c_ptr) :: p
    p = transfer(transfer(ent, 0_c_intptr_t) + int(DIRENT_NAME_OFFSET, c_intptr_t), c_null_ptr)
    nm = c_string(p)
  end function dirent_name

  ! Scan /proc into rep. On failure errmsg is allocated with the message.
  subroutine scan_procs(rep, errmsg)
    type(report_t), intent(inout) :: rep
    character(len=:), allocatable, intent(out) :: errmsg
    character(len=:), allocatable :: text, nm
    type(c_ptr) :: dir, ent
    integer :: rd, rc, k, nworkers, ncreated, ncpu, used_idx
    integer(int64) :: total
    integer(c_long), allocatable, target :: threads(:)
    type(c_ptr) :: unused

    call read_capped('/proc/meminfo', MEMINFO_CAP, text, rd)
    if (rd /= RD_OK) then
      errmsg = 'cannot read /proc/meminfo'
      return
    end if
    call mem_total(text, total, rc)
    if (rc /= PE_OK) then
      errmsg = 'cannot parse MemTotal in /proc/meminfo'
      return
    end if
    rep%total_kb = total

    dir = c_opendir('/proc' // c_null_char)
    if (.not. c_associated(dir)) then
      errmsg = 'cannot read /proc'
      return
    end if
    if (allocated(pids)) deallocate (pids)
    npids = 0
    do
      ent = c_readdir(dir)
      if (.not. c_associated(ent)) exit
      nm = dirent_name(ent)
      if (is_pid_name(nm)) call push_pid(nm)
    end do
    rc = c_closedir(dir)

    if (npids > 0) then
      ncpu = int(c_sysconf(int(SC_NPROCESSORS_ONLN, c_int)))
      nworkers = max(ncpu, 1)
      nworkers = min(nworkers, npids)
      if (allocated(worker_reports)) deallocate (worker_reports)
      allocate (worker_reports(nworkers))
      allocate (threads(nworkers))
      threads = 0_c_long
      next_idx = 1
      ncreated = 0
      do k = 1, nworkers
        rc = c_pthread_create(c_loc(threads(k)), c_null_ptr, c_funloc(scan_worker), &
                              transfer(int(k, c_intptr_t), c_null_ptr))
        if (rc == 0) then
          ncreated = ncreated + 1
        else
          threads(k) = 0_c_long
        end if
      end do
      if (ncreated == 0) then
        unused = scan_worker(transfer(1_c_intptr_t, c_null_ptr))
      end if
      do k = 1, nworkers
        if (threads(k) /= 0_c_long) rc = c_pthread_join(threads(k), c_null_ptr)
      end do
      do k = 1, nworkers
        rep%skipped = rep%skipped + worker_reports(k)%skipped
        call merge_report(rep, worker_reports(k))
      end do
      deallocate (worker_reports)
    end if
    npids = 0
    if (allocated(pids)) deallocate (pids)

    call sort_programs(rep)
    rep%used_kb = 0_int64
    do used_idx = 1, rep%nprog
      rep%used_kb = rep%used_kb + rep%programs(used_idx)%pss_kb
    end do
  end subroutine scan_procs

end module psmem_scan
