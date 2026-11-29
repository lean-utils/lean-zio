/* The Lean side of zig/src/loop.zig: Lean objects are made and read here,
   where lean.h's inline functions can be used. The pattern is lean-zio-http's
   zig/src/glue.c at c968774fde3a220a1ed156066130f4a66b50f12e. */
#include <lean/lean.h>
#include <stdint.h>
#include <string.h>

typedef struct lz_handle lz_handle;

uint32_t lz_create(lz_handle **out);
uint64_t lz_id(lz_handle *h);
uint32_t lz_share(lz_handle *h);
void lz_release(lz_handle *h);
uint32_t lz_arm(lz_handle *h, uint32_t fd, uint8_t write, uint64_t *token);
uint32_t lz_watch_exit(lz_handle *h, uint32_t pid, uint64_t *token);
uint32_t lz_watch_signal(lz_handle *h, uint8_t signal, uint64_t *token);
uint32_t lz_cancel(lz_handle *h, uint64_t loop, uint64_t token);
uint32_t lz_wait(lz_handle *h, uint8_t block, const uint64_t **events, size_t *len);
uint32_t lz_close(lz_handle *h);
uint32_t lz_wake(lz_handle *h);

static void finalize(void *p) { lz_release((lz_handle *)p); }
static void foreach(void *p, b_lean_obj_arg f) { (void)p; (void)f; }

/* Created by the first loop; two threads may race to it. */
static _Atomic(lean_external_class *) handle_class;

static lean_object *box_handle(lz_handle *h) {
    lean_external_class *cls = handle_class;
    if (cls == NULL) {
        lean_external_class *fresh = lean_register_external_class(finalize, foreach);
        lean_external_class *expected = NULL;
        cls = __c11_atomic_compare_exchange_strong(&handle_class, &expected, fresh,
            __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST) ? fresh : expected;
    }
    return lean_alloc_external(cls, h);
}

static lz_handle *unbox(b_lean_obj_arg h) { return (lz_handle *)lean_get_external_data(h); }

/* `Except UInt32 α`: error is constructor 0, ok constructor 1. */
static lean_obj_res except(uint8_t tag, lean_object *value) {
    lean_object *e = lean_alloc_ctor(tag, 1, 0);
    lean_ctor_set(e, 0, value);
    return lean_io_result_mk_ok(e);
}
static lean_obj_res failed(uint32_t status) { return except(0, lean_box_uint32(status)); }
static lean_obj_res done(uint32_t status) {
    return status ? failed(status) : except(1, lean_box(0));
}
static lean_obj_res token_result(uint32_t status, uint64_t token) {
    return status ? failed(status) : except(1, lean_box_uint64(token));
}

LEAN_EXPORT lean_obj_res lean_zio_create(void) {
    lz_handle *h = NULL;
    uint32_t status = lz_create(&h);
    return status ? failed(status) : except(1, box_handle(h));
}

LEAN_EXPORT uint64_t lean_zio_id(b_lean_obj_arg h) { return lz_id(unbox(h)); }

/* A second object on the same handle, with a reference of its own. */
LEAN_EXPORT lean_obj_res lean_zio_share(b_lean_obj_arg h) {
    uint32_t status = lz_share(unbox(h));
    return status ? failed(status) : except(1, box_handle(unbox(h)));
}

LEAN_EXPORT lean_obj_res lean_zio_arm(b_lean_obj_arg h, uint32_t fd, uint8_t write) {
    uint64_t token = 0;
    uint32_t status = lz_arm(unbox(h), fd, write, &token);
    return token_result(status, token);
}

LEAN_EXPORT lean_obj_res lean_zio_watch_exit(b_lean_obj_arg h, uint32_t pid) {
    uint64_t token = 0;
    uint32_t status = lz_watch_exit(unbox(h), pid, &token);
    return token_result(status, token);
}

LEAN_EXPORT lean_obj_res lean_zio_watch_signal(b_lean_obj_arg h, uint8_t signal) {
    uint64_t token = 0;
    uint32_t status = lz_watch_signal(unbox(h), signal, &token);
    return token_result(status, token);
}

LEAN_EXPORT lean_obj_res lean_zio_cancel(b_lean_obj_arg h, uint64_t loop, uint64_t token) {
    return done(lz_cancel(unbox(h), loop, token));
}

LEAN_EXPORT lean_obj_res lean_zio_wait(b_lean_obj_arg h, uint8_t block) {
    const uint64_t *events = NULL;
    size_t len = 0;
    uint32_t status = lz_wait(unbox(h), block, &events, &len);
    if (status) return failed(status);
    lean_object *array = lean_alloc_array(len, len);
    for (size_t i = 0; i < len; i++) lean_array_set_core(array, i, lean_box_uint64(events[i]));
    return except(1, array);
}

LEAN_EXPORT lean_obj_res lean_zio_close(b_lean_obj_arg h) { return done(lz_close(unbox(h))); }

LEAN_EXPORT lean_obj_res lean_zio_wake(b_lean_obj_arg h) { return done(lz_wake(unbox(h))); }
