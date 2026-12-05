/*
 * DroidBox display + input backend for QEMU.
 *
 * Compiled INTO the QEMU library (not into the app). Provides:
 *   - droidbox_qemu_run():   qemu_init() + main loop (returns, never exit()s), plus registration of a
 *                            DisplayChangeListener once the machine is ready, so the guest framebuffer is mirrored
 *                            into a BGRA8 buffer the app can read
 *   - droidbox_touch()/droidbox_key(): inject virtio-multitouch / virtio-keyboard events
 *   - droidbox_request_powerdown()/droidbox_request_quit()
 *
 * Written against UTM's QEMU 10.0.2 tree (qemu-10.0.2-utm). The display/input API usage was checked by compiling this
 * file inside that source tree (Linux host, x86_64-softmmu): it builds with no warnings. It is also built into the
 * iOS dylibs and runs on device. Other QEMU versions will likely need header/signature changes
 * (docs/QEMU-INTEGRATION.md).
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 */
#include "qemu/osdep.h"
#include "qemu/main-loop.h"
#include "qemu/notify.h"
#include "qemu/error-report.h"
#include "qapi/error.h"
#include "qapi/util.h"
#include "qapi/qapi-types-ui.h"
#include "qapi/qapi-types-run-state.h"
#include "ui/console.h"
#include "ui/input.h"
#include "hw/core/cpu.h"
#include "system/system.h"
#include "system/runstate.h"
#include "system/replay.h"
#include "qemu/timer.h"
#include <pthread.h>
#include <setjmp.h>
#include <unistd.h>

#define DB_LOCK()   bql_lock()
#define DB_UNLOCK() bql_unlock()

/*
 * QEMU reports a fatal configuration problem by calling exit() — error_fatal, for instance when the TCG code buffer
 * cannot be mapped. This code lives inside the app, so that would take DroidBox down with it and leave nothing to read.
 * The call is trapped here instead: droidbox_qemu_run() returns the status and droidbox_qemu_fatal() says the library
 * must not be used again.
 */
static jmp_buf      db_exit_jmp;
static volatile int db_exit_armed;
static int          db_exit_status;
static int          db_fatal;

void exit(int status);
void exit(int status)
{
    if (db_exit_armed) {
        db_exit_armed = 0;
        db_exit_status = status;
        db_fatal = 1;
        longjmp(db_exit_jmp, 1);
    }
    _exit(status);
}

int droidbox_qemu_fatal(void) { return db_fatal; }

typedef void (*droidbox_frame_cb)(void *ctx);
typedef struct { int width, height, stride; uint64_t generation; } droidbox_fb_info;

/* Exported entry points (resolved by dlsym from QEMUBridge/DBQemu.c). The attribute keeps them in the
 * shared library even if the build compiles with hidden visibility or the linker garbage-collects sections. */
#define DB_EXPORT __attribute__((visibility("default"), used))
DB_EXPORT int  droidbox_qemu_run(int argc, char **argv);
DB_EXPORT int  droidbox_qemu_fatal(void);
DB_EXPORT void droidbox_set_frame_callback(droidbox_frame_cb cb, void *ctx);
DB_EXPORT int  droidbox_fb_lock(droidbox_fb_info *i, const uint8_t **px);
DB_EXPORT void droidbox_fb_unlock(void);
DB_EXPORT void droidbox_touch(int type, int slot, int tracking_id, int x, int y);
DB_EXPORT int  droidbox_key(const char *name, int down);
DB_EXPORT void droidbox_request_powerdown(void);
DB_EXPORT void droidbox_request_quit(void);

static struct {
    pthread_mutex_t   mu;
    uint8_t          *buf;
    int               w, h, stride;
    uint64_t          gen;
    droidbox_frame_cb cb;
    void             *ctx;
    DisplayChangeListener dcl;
    bool              registered;
    int               refreshes;    /* db_refresh() calls: proves the QEMU main loop is turning over */
    int               surfaces;     /* db_gfx_switch() calls: proves the guest programmed the video device */
    int               con_w, con_h;
    int64_t           last_frame_ms;
} G = { .mu = PTHREAD_MUTEX_INITIALIZER };

static struct touch_slot touch_slots[INPUT_EVENT_SLOTS_MAX];

/* Declared here so the exported wrappers further down can use them. */
DB_EXPORT void droidbox_pump(void);
DB_EXPORT int  droidbox_display_stats(int *refreshes, int *surfaces, int *w, int *h);

void droidbox_set_frame_callback(droidbox_frame_cb cb, void *ctx) { G.cb = cb; G.ctx = ctx; }

/* ---- framebuffer mirror -------------------------------------------------------------------------------------- */

/* Convert [x,y,w,h] of whatever format the guest uses into BGRA8 (PIXMAN_x8r8g8b8) in G.buf. Caller holds G.mu. */
static void db_blit(DisplaySurface *s, int x, int y, int w, int h)
{
    if (!G.buf || x < 0 || y < 0) { return; }
    if (x + w > G.w) { w = G.w - x; }
    if (y + h > G.h) { h = G.h - y; }
    if (w <= 0 || h <= 0) { return; }
    pixman_image_t *dst = pixman_image_create_bits(PIXMAN_x8r8g8b8, G.w, G.h, (uint32_t *)G.buf, G.stride);
    pixman_image_composite(PIXMAN_OP_SRC, s->image, NULL, dst, x, y, 0, 0, x, y, w, h);
    pixman_image_unref(dst);
    G.gen++;
}

static void db_notify(void)
{
    droidbox_frame_cb cb = G.cb;
    G.last_frame_ms = qemu_clock_get_ms(QEMU_CLOCK_REALTIME);
    if (cb) { cb(G.ctx); }
}

static void db_gfx_switch(DisplayChangeListener *dcl, DisplaySurface *s)
{
    pthread_mutex_lock(&G.mu);
    int w = surface_width(s), h = surface_height(s);
    free(G.buf);
    G.w = w; G.h = h; G.stride = w * 4;
    G.buf = calloc((size_t)h, (size_t)G.stride);
    db_blit(s, 0, 0, w, h);
    pthread_mutex_unlock(&G.mu);
    G.surfaces++; G.con_w = w; G.con_h = h;
    fprintf(stderr, "droidbox: console surface %dx%d\n", w, h);
    db_notify();
}

static void db_gfx_update(DisplayChangeListener *dcl, int x, int y, int w, int h)
{
    DisplaySurface *s = qemu_console_surface(dcl->con);
    if (!s) { return; }
    pthread_mutex_lock(&G.mu);
    db_blit(s, x, y, w, h);
    pthread_mutex_unlock(&G.mu);
    db_notify();
}

static void db_refresh(DisplayChangeListener *dcl)
{
    static int64_t last_report;
    static int refreshes;

    graphic_hw_update(dcl->con);
    refreshes++;
    G.refreshes = refreshes;
    int64_t now = qemu_clock_get_ms(QEMU_CLOCK_REALTIME);
    if (now - last_report >= 5000) {
        last_report = now;
        QemuConsole *con = dcl->con;
        DisplaySurface *s = qemu_console_surface(con);
        fprintf(stderr, "droidbox: main loop alive, %d refreshes, console %dx%d, surface %s\n",
                refreshes, qemu_console_get_width(con, 0), qemu_console_get_height(con, 0),
                s ? "present" : "null");
        /* Where is the guest CPU? Read straight from QEMU, so this works even when QMP never answers. The PC is only
         * synced when the vCPU leaves translated code, so a value that never changes over many reports means the vCPU
         * is stuck, and a value that moves means the guest is running (slowly, if the display is still blank). */
        CPUState *vcpu = qemu_get_cpu(0);
        if (!vcpu) {
            fprintf(stderr, "droidbox: vcpu0 does not exist (runstate running=%d)\n", runstate_is_running());
        } else {
            CPUClass *cc = CPU_GET_CLASS(vcpu);
            uint64_t pc = cc->get_pc ? (uint64_t)cc->get_pc(vcpu) : 0;
            fprintf(stderr, "droidbox: vcpu0 created=%d stopped=%d halted=%u exc=%d pc=0x%" PRIx64 " vm_running=%d\n",
                    vcpu->created, vcpu->stopped, vcpu->halted, vcpu->exception_index, pc, runstate_is_running());
        }
        fflush(stderr);
    }
}

static const DisplayChangeListenerOps db_ops = {
    .dpy_name        = "droidbox",
    .dpy_refresh     = db_refresh,
    .dpy_gfx_update  = db_gfx_update,
    .dpy_gfx_switch  = db_gfx_switch,
};

static void db_machine_ready(Notifier *n, void *opaque)
{
    QemuConsole *con = qemu_console_lookup_by_index(0);
    if (!con) { error_report("droidbox: machine has no graphic console (is a virtio-gpu/vga device configured?)"); return; }
    for (int i = 0; i < INPUT_EVENT_SLOTS_MAX; i++) { touch_slots[i].tracking_id = -1; }
    G.dcl.ops = &db_ops;
    G.dcl.con = con;
    register_displaychangelistener(&G.dcl);
    G.registered = true;
    fprintf(stderr, "droidbox: display listener registered on console 0\n");
}
static Notifier db_ready_notifier = { .notify = db_machine_ready };

int droidbox_fb_lock(droidbox_fb_info *i, const uint8_t **px)
{
    pthread_mutex_lock(&G.mu);          /* always returns with the mutex held; pair with droidbox_fb_unlock() */
    if (!G.buf) { return -1; }
    i->width = G.w; i->height = G.h; i->stride = G.stride; i->generation = G.gen;
    *px = G.buf;
    return 0;
}
void droidbox_fb_unlock(void) { pthread_mutex_unlock(&G.mu); }

/* ---- entry point ---------------------------------------------------------------------------------------------- */

/*
 * system/main.c is compiled into the QEMU *executable* only, not into the shared library UTM's build produces, so there
 * is no main() or qemu_default_main() to call. This reproduces what main() + qemu_default_main() do, on the calling
 * thread, but returns instead of calling exit(): exit() would terminate the whole app when a VM shuts down.
 */
int droidbox_qemu_run(int argc, char **argv)
{
    qemu_add_machine_init_done_notifier(&db_ready_notifier);
    if (setjmp(db_exit_jmp) != 0) {
        /* QEMU called exit(): a fatal init error. Its state is unusable, so the caller must not call back in. */
        return db_exit_status ? db_exit_status : 1;
    }
    db_exit_armed = 1;
    qemu_init(argc, argv);
    bql_unlock();
    replay_mutex_unlock();

    replay_mutex_lock();
    bql_lock();
    int status = qemu_main_loop();
    qemu_cleanup(status);
    bql_unlock();
    replay_mutex_unlock();
    db_exit_armed = 0;
    return status;
}

/* ---- input ------------------------------------------------------------------------------------------------------- */

/*
 * Uses QEMU's own console_handle_touch_event() (the helper GTK and D-Bus use). It owns the tracking ids, re-sends every
 * active slot on each update and emits the touch button — details a hand-rolled version gets wrong.
 */
void droidbox_touch(int type, int slot, int tracking_id, int x, int y)
{
    (void)tracking_id;
    if (!G.registered || slot < 0) { return; }
    InputMultiTouchType t;
    switch (type) {
    case 0:  t = INPUT_MULTI_TOUCH_TYPE_BEGIN;  break;
    case 1:  t = INPUT_MULTI_TOUCH_TYPE_UPDATE; break;
    default: t = INPUT_MULTI_TOUCH_TYPE_END;    break;   /* end and cancel both lift the finger, as in ui/gtk.c */
    }
    DB_LOCK();
    console_handle_touch_event(G.dcl.con, touch_slots, (uint64_t)slot, G.w, G.h, x, y, t, NULL);
    DB_UNLOCK();
}

int droidbox_key(const char *name, int down)
{
    if (!G.registered) { return -1; }
    int q = qapi_enum_parse(&QKeyCode_lookup, name, -1, NULL);   /* QEMU resolves "a", "ret", "ac_back"… itself */
    if (q < 0) { return -1; }
    DB_LOCK();
    qemu_input_event_send_key_qcode(G.dcl.con, (QKeyCode)q, down != 0);
    DB_UNLOCK();
    return 0;
}

void droidbox_request_powerdown(void) { DB_LOCK(); qemu_system_powerdown_request(); DB_UNLOCK(); }
void droidbox_request_quit(void)      { DB_LOCK(); qemu_system_shutdown_request(SHUTDOWN_CAUSE_HOST_QMP_QUIT); DB_UNLOCK(); }

/* Force one display refresh from the app's side. QEMU normally refreshes from a GUI timer in its main loop; if that
 * timer never runs (or the loop is parked in poll), nothing is ever drawn and the console keeps showing QEMU's
 * initial placeholder. Taking the BQL here is what every other entry point does, so this is safe to call from the
 * app's display thread, and it does nothing while frames are already arriving. */
DB_EXPORT void droidbox_pump(void)
{
    if (!G.registered || !G.dcl.con) { return; }
    if (qemu_clock_get_ms(QEMU_CLOCK_REALTIME) - G.last_frame_ms < 100) { return; }
    bql_lock();
    graphic_hw_update(G.dcl.con);
    bql_unlock();
}

/* Plain counters for the boot overlay: "the main loop is turning over" and "the guest has programmed a mode" are
 * different facts, and the app shows both instead of guessing from a blank screen. */
DB_EXPORT int droidbox_display_stats(int *refreshes, int *surfaces, int *w, int *h)
{
    if (refreshes) { *refreshes = G.refreshes; }
    if (surfaces)  { *surfaces  = G.surfaces; }
    if (w)         { *w         = G.con_w; }
    if (h)         { *h         = G.con_h; }
    return G.registered ? 1 : 0;
}
