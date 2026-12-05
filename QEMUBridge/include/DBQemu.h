// DBQemu — thin C layer between the Swift app and the QEMU library it loads at runtime.
//
// QEMU is NOT linked into the app. scripts/build-qemu-ios.sh produces one framework per QEMU target and engine
// (JIT or TCI) plus its dependencies; db_load() dlopen()s the right one. The `droidbox_*` symbols it resolves are
// implemented in qemu-ext/ui/droidbox.c, which the build script compiles *into* QEMU.
#ifndef DBQemu_h
#define DBQemu_h

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*db_frame_cb)(void *ctx);

typedef struct {
    int      width;
    int      height;
    int      stride;        // bytes per row; pixels are always BGRA8 (QEMU converts any guest format for us)
    uint64_t generation;    // bumps on every frame/mode change
} db_fb_info;

/// Load the QEMU library at `path`. Returns 0 on success; on failure writes a reason into `err`.
int  db_load(const char *path, char *err, size_t errlen);
/// dlclose the library (best effort — see README "restarting a VM in one process").
void db_unload(void);
int  db_is_loaded(void);

/// Redirect this process's stderr (QEMU's error_report goes there) into a file.
void db_redirect_stderr(const char *path);

/// Blocks until QEMU exits. Call from a dedicated thread with a large stack (≥ 16 MiB).
int  db_run(int argc, char **argv);
/// Ask the guest for ACPI/PSCI power-off (graceful).
void db_request_powerdown(void);
/// Stop QEMU now.
void db_request_quit(void);

void db_set_frame_callback(db_frame_cb cb, void *ctx);

/// Locks the shared framebuffer and returns its description + a pointer. Must be paired with db_fb_unlock().
/// Returns 0 if a frame exists, -1 if nothing has been drawn yet.
int  db_fb_lock(db_fb_info *info, const uint8_t **pixels);
void db_fb_unlock(void);

/// Multitouch: type 0=begin 1=update 2=end 3=cancel. x/y are guest framebuffer pixels.
void db_touch(int type, int slot, int tracking_id, int x, int y);
/// Ask QEMU to redraw the guest display now. No-op while frames are already arriving. Safe to call at display rate.
void db_pump(void);
/// Counters for the boot overlay. Returns 1 when the display listener is registered.
int  db_display_stats(int *refreshes, int *surfaces, int *w, int *h);

/// Press/release a key by QEMU QKeyCode name ("a", "ret", "ac_back"…). Returns 0 on success, -1 if the name is unknown.
int  db_key(const char *qcode_name, int down);

#ifdef __cplusplus
}
#endif
#endif
