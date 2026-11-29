/* The tests' externs for what lean-posix does not bind: a descriptor's
   non-blocking flag, one read or write with its errno, open, ttyname and a wait
   for a child's end that leaves it unreaped. Linked into `tests` only. */
#include <lean/lean.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>

static lean_obj_res except(uint8_t tag, lean_object *value) {
    lean_object *e = lean_alloc_ctor(tag, 1, 0);
    lean_ctor_set(e, 0, value);
    return lean_io_result_mk_ok(e);
}
static lean_obj_res failed(void) { return except(0, lean_box_uint32((uint32_t)errno)); }

LEAN_EXPORT lean_obj_res lzt_set_nonblocking(uint32_t fd, uint8_t on) {
    int flags = fcntl((int)fd, F_GETFL);
    if (flags < 0) return failed();
    flags = on ? flags | O_NONBLOCK : flags & ~O_NONBLOCK;
    if (fcntl((int)fd, F_SETFL, flags) < 0) return failed();
    return except(1, lean_box(0));
}

LEAN_EXPORT lean_obj_res lzt_read(uint32_t fd, size_t n) {
    lean_object *bytes = lean_alloc_sarray(1, 0, n);
    ssize_t r;
    do r = read((int)fd, lean_sarray_cptr(bytes), n);
    while (r < 0 && errno == EINTR);
    if (r < 0) {
        int e = errno;
        lean_dec(bytes);
        errno = e;
        return failed();
    }
    lean_sarray_set_size(bytes, (size_t)r);
    return except(1, bytes);
}

LEAN_EXPORT lean_obj_res lzt_write(uint32_t fd, b_lean_obj_arg bytes, size_t offset) {
    size_t size = lean_sarray_size(bytes);
    if (offset > size) offset = size;
    ssize_t r;
    do r = write((int)fd, lean_sarray_cptr((lean_object *)bytes) + offset, size - offset);
    while (r < 0 && errno == EINTR);
    if (r < 0) return failed();
    return except(1, lean_box_usize((size_t)r));
}

/* Read and write, not the controlling terminal, closed on exec. */
LEAN_EXPORT lean_obj_res lzt_open(b_lean_obj_arg path) {
    int fd = open(lean_string_cstr(path), O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return failed();
    return except(1, lean_box_uint32((uint32_t)fd));
}

LEAN_EXPORT lean_obj_res lzt_ttyname(uint32_t fd) {
    char name[1024];
    int e = ttyname_r((int)fd, name, sizeof name);
    if (e != 0) {
        errno = e;
        return failed();
    }
    return except(1, lean_mk_string(name));
}

LEAN_EXPORT lean_obj_res lzt_wait_unreaped(uint32_t pid) {
    siginfo_t info;
    int r;
    do r = waitid(P_PID, (id_t)pid, &info, WEXITED | WNOWAIT);
    while (r < 0 && errno == EINTR);
    if (r < 0) return failed();
    return except(1, lean_box(0));
}
