#include "DBQemu.h"
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <pthread.h>

static void *g_lib;
static int   g_poisoned;          /* QEMU hit a fatal error; its state cannot be reused in this process */
static pthread_mutex_t g_mu = PTHREAD_MUTEX_INITIALIZER;

static int  (*p_run)(int, char **);
static int  (*p_fatal)(void);
static void (*p_powerdown)(void);
static void (*p_quit)(void);
static void (*p_set_cb)(db_frame_cb, void *);
static int  (*p_fb_lock)(db_fb_info *, const uint8_t **);
static void (*p_fb_unlock)(void);
static void (*p_touch)(int, int, int, int, int);
static int  (*p_key)(const char *, int);
static void (*p_pump)(void);
static int  (*p_stats)(int *, int *, int *, int *);

#define RESOLVE(var, name) do { *(void **)&(var) = dlsym(g_lib, name); \
    if (!(var)) { if (err) snprintf(err, errlen, "missing symbol %s in %s", name, path); dlclose(g_lib); g_lib = NULL; return -1; } } while (0)

int db_load(const char *path, char *err, size_t errlen)
{
    pthread_mutex_lock(&g_mu);
    if (g_lib) { pthread_mutex_unlock(&g_mu); return 0; }
    if (g_poisoned) {
        if (err) snprintf(err, errlen, "QEMU hit a fatal error earlier in this session; restart DroidBox");
        pthread_mutex_unlock(&g_mu); return -1;
    }
    g_lib = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!g_lib) { if (err) snprintf(err, errlen, "%s", dlerror()); pthread_mutex_unlock(&g_mu); return -1; }
    RESOLVE(p_run,       "droidbox_qemu_run");
    RESOLVE(p_fatal,     "droidbox_qemu_fatal");
    RESOLVE(p_powerdown, "droidbox_request_powerdown");
    RESOLVE(p_quit,      "droidbox_request_quit");
    RESOLVE(p_set_cb,    "droidbox_set_frame_callback");
    RESOLVE(p_fb_lock,   "droidbox_fb_lock");
    RESOLVE(p_fb_unlock, "droidbox_fb_unlock");
    RESOLVE(p_touch,     "droidbox_touch");
    RESOLVE(p_key,       "droidbox_key");
    /* Optional: a dylib built before the display pump existed simply has no pump. */
    p_pump  = dlsym(g_lib, "droidbox_pump");
    p_stats = dlsym(g_lib, "droidbox_display_stats");
    pthread_mutex_unlock(&g_mu);
    return 0;
}

/* After a fatal error QEMU may still have its own threads inside the image, so the library is left loaded. */
void db_unload(void)
{
    pthread_mutex_lock(&g_mu);
    if (g_lib) {
        if (p_fatal && p_fatal()) { g_poisoned = 1; }
        else { dlclose(g_lib); }
        g_lib = NULL; p_run = NULL; p_fatal = NULL;
    }
    pthread_mutex_unlock(&g_mu);
}
int  db_is_loaded(void) { return g_lib != NULL; }

void db_redirect_stderr(const char *path) { freopen(path, "w", stderr); setvbuf(stderr, NULL, _IOLBF, 0); }

int  db_run(int argc, char **argv)           { return p_run ? p_run(argc, argv) : -1; }
void db_request_powerdown(void)              { if (p_powerdown) p_powerdown(); }
void db_request_quit(void)                   { if (p_quit) p_quit(); }
void db_set_frame_callback(db_frame_cb cb, void *ctx) { if (p_set_cb) p_set_cb(cb, ctx); }
int  db_fb_lock(db_fb_info *i, const uint8_t **px) { return p_fb_lock ? p_fb_lock(i, px) : -1; }
void db_fb_unlock(void)                      { if (p_fb_unlock) p_fb_unlock(); }
void db_touch(int t, int s, int id, int x, int y) { if (p_touch) p_touch(t, s, id, x, y); }
int  db_key(const char *n, int d)            { return p_key ? p_key(n, d) : -1; }
void db_pump(void)                           { if (p_pump) { p_pump(); } }
int  db_display_stats(int *r, int *s, int *w, int *h) { return p_stats ? p_stats(r, s, w, h) : 0; }
