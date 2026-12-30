! libc bindings for psmem_fortran (glibc x86-64).
module psmem_libc
  use, intrinsic :: iso_c_binding
  implicit none
  private

  public :: c_opendir, c_readdir, c_closedir, c_open, c_read, c_write, c_close
  public :: c_strlen, c_sysconf, c_isatty, c_ioctl, c_getenv, c_geteuid
  public :: c_signal, c_strerror, c_errno_location, c_exit
  public :: c_pthread_create, c_pthread_join, c_pthread_mutex_lock, c_pthread_mutex_unlock
  public :: get_errno, c_string, write_fd, write_err

  integer, parameter, public :: O_RDONLY = 0
  integer(c_long), parameter, public :: SC_NPROCESSORS_ONLN = 84_c_long
  integer(c_long), parameter, public :: TIOCGWINSZ = int(z'5413', c_long)
  integer(c_intptr_t), parameter, public :: SIG_IGN = 1_c_intptr_t
  integer, parameter, public :: SIGPIPE = 13
  integer, parameter, public :: ENOENT = 2
  integer, parameter, public :: EPIPE = 32
  integer, parameter, public :: STDOUT = 1
  integer, parameter, public :: STDERR = 2

  interface
    function c_opendir(name) bind(C, name='opendir') result(p)
      import :: c_ptr, c_char
      character(kind=c_char), intent(in) :: name(*)
      type(c_ptr) :: p
    end function c_opendir

    function c_readdir(dir) bind(C, name='readdir') result(p)
      import :: c_ptr
      type(c_ptr), value :: dir
      type(c_ptr) :: p
    end function c_readdir

    function c_closedir(dir) bind(C, name='closedir') result(rc)
      import :: c_ptr, c_int
      type(c_ptr), value :: dir
      integer(c_int) :: rc
    end function c_closedir

    function c_open(name, flags) bind(C, name='open') result(fd)
      import :: c_int, c_char
      character(kind=c_char), intent(in) :: name(*)
      integer(c_int), value :: flags
      integer(c_int) :: fd
    end function c_open

    function c_read(fd, buf, count) bind(C, name='read') result(n)
      import :: c_int, c_char, c_size_t, c_long
      integer(c_int), value :: fd
      character(kind=c_char), intent(inout) :: buf(*)
      integer(c_size_t), value :: count
      integer(c_long) :: n
    end function c_read

    function c_write(fd, buf, count) bind(C, name='write') result(n)
      import :: c_int, c_char, c_size_t, c_long
      integer(c_int), value :: fd
      character(kind=c_char), intent(in) :: buf(*)
      integer(c_size_t), value :: count
      integer(c_long) :: n
    end function c_write

    function c_close(fd) bind(C, name='close') result(rc)
      import :: c_int
      integer(c_int), value :: fd
      integer(c_int) :: rc
    end function c_close

    function c_strlen(s) bind(C, name='strlen') result(n)
      import :: c_ptr, c_size_t
      type(c_ptr), value :: s
      integer(c_size_t) :: n
    end function c_strlen

    function c_sysconf(name) bind(C, name='sysconf') result(v)
      import :: c_int, c_long
      integer(c_int), value :: name
      integer(c_long) :: v
    end function c_sysconf

    function c_isatty(fd) bind(C, name='isatty') result(rc)
      import :: c_int
      integer(c_int), value :: fd
      integer(c_int) :: rc
    end function c_isatty

    function c_ioctl(fd, req, arg) bind(C, name='ioctl') result(rc)
      import :: c_int, c_long, c_ptr
      integer(c_int), value :: fd
      integer(c_long), value :: req
      type(c_ptr), value :: arg
      integer(c_int) :: rc
    end function c_ioctl

    function c_getenv(name) bind(C, name='getenv') result(p)
      import :: c_ptr, c_char
      character(kind=c_char), intent(in) :: name(*)
      type(c_ptr) :: p
    end function c_getenv

    function c_geteuid() bind(C, name='geteuid') result(uid)
      import :: c_int
      integer(c_int) :: uid
    end function c_geteuid

    function c_signal(sig, handler) bind(C, name='signal') result(old)
      import :: c_int, c_intptr_t
      integer(c_int), value :: sig
      integer(c_intptr_t), value :: handler
      integer(c_intptr_t) :: old
    end function c_signal

    function c_strerror(err) bind(C, name='strerror') result(p)
      import :: c_int, c_ptr
      integer(c_int), value :: err
      type(c_ptr) :: p
    end function c_strerror

    function c_errno_location() bind(C, name='__errno_location') result(p)
      import :: c_ptr
      type(c_ptr) :: p
    end function c_errno_location

    subroutine c_exit(code) bind(C, name='exit')
      import :: c_int
      integer(c_int), value :: code
    end subroutine c_exit

    function c_pthread_create(thread, attr, start, arg) bind(C, name='pthread_create') result(rc)
      import :: c_int, c_ptr, c_funptr
      type(c_ptr), value :: thread
      type(c_ptr), value :: attr
      type(c_funptr), value :: start
      type(c_ptr), value :: arg
      integer(c_int) :: rc
    end function c_pthread_create

    function c_pthread_join(thread, retval) bind(C, name='pthread_join') result(rc)
      import :: c_int, c_long, c_ptr
      integer(c_long), value :: thread
      type(c_ptr), value :: retval
      integer(c_int) :: rc
    end function c_pthread_join

    function c_pthread_mutex_lock(m) bind(C, name='pthread_mutex_lock') result(rc)
      import :: c_int, c_ptr
      type(c_ptr), value :: m
      integer(c_int) :: rc
    end function c_pthread_mutex_lock

    function c_pthread_mutex_unlock(m) bind(C, name='pthread_mutex_unlock') result(rc)
      import :: c_int, c_ptr
      type(c_ptr), value :: m
      integer(c_int) :: rc
    end function c_pthread_mutex_unlock
  end interface

contains

  ! Current value of errno for the calling thread.
  integer function get_errno()
    integer(c_int), pointer :: e
    call c_f_pointer(c_errno_location(), e)
    get_errno = int(e)
  end function get_errno

  ! Copy a NUL-terminated C string into a Fortran string (no NUL).
  function c_string(p) result(s)
    type(c_ptr), intent(in) :: p
    character(len=:), allocatable :: s
    character(kind=c_char), pointer :: chars(:)
    integer :: n, i
    if (.not. c_associated(p)) then
      s = ''
      return
    end if
    n = int(c_strlen(p))
    call c_f_pointer(p, chars, [n])
    allocate (character(len=n) :: s)
    do i = 1, n
      s(i:i) = chars(i)
    end do
  end function c_string

  ! Write all of text to fd, retrying short writes. Returns errno on failure, 0 on success.
  integer function write_fd(fd, text) result(err)
    integer, intent(in) :: fd
    character(len=*), intent(in) :: text
    integer(c_long) :: n
    integer(c_size_t) :: done, total
    character(kind=c_char), allocatable :: buf(:)
    integer :: i

    err = 0
    total = len(text, c_size_t)
    if (total == 0) return
    allocate (buf(total))
    do i = 1, int(total)
      buf(i) = text(i:i)
    end do
    done = 0
    do while (done < total)
      n = c_write(int(fd, c_int), buf(done + 1:), total - done)
      if (n < 0) then
        err = get_errno()
        return
      end if
      done = done + int(n, c_size_t)
    end do
  end function write_fd

  subroutine write_err(text)
    character(len=*), intent(in) :: text
    integer :: rc
    rc = write_fd(STDERR, text)
  end subroutine write_err

end module psmem_libc
