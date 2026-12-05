/* How to reproduce (Linux, no macOS needed):
 *
 *   1. get QEMU the way UTM does it
 *        git clone --depth 1 -b v4.7.5 https://github.com/utmapp/UTM /tmp/utm
 *        curl -L -o /tmp/qemu.tar.xz https://github.com/utmapp/qemu/releases/download/v10.0.2-utm/qemu-10.0.2-utm.tar.xz
 *        tar -xf /tmp/qemu.tar.xz -C /tmp && patch -p1 -d /tmp/qemu-10.0.2-utm < /tmp/utm/patches/qemu-10.0.2-utm.patch
 *        cp -r /tmp/utm/patches/data/qemu-10.0.2-utm/. /tmp/qemu-10.0.2-utm/
 *        bash qemu-ext/apply.sh /tmp/qemu-10.0.2-utm
 *   2. build the shared library UTM's iOS build produces (Debian: apt install build-essential ninja-build meson
 *      python3-venv pkg-config libglib2.0-dev libpixman-1-dev libfdt-dev git). On Linux meson refuses non-PIC static
 *      libraries inside a shared library, so set b_staticpic=true in meson.build first (macOS needs no such change):
 *        sed -i "s/'b_staticpic=false'/'b_staticpic=true'/" /tmp/qemu-10.0.2-utm/meson.build
 *        cd /tmp/qemu-10.0.2-utm && ./configure --target-list=x86_64-softmmu --enable-shared-lib --disable-docs \
 *            --disable-gtk --disable-sdl --disable-vnc --disable-spice --disable-slirp --disable-tools && ninja -C build
 *   3. compile and run this file
 *        gcc -O1 -o smoke qemu_smoke.c -ldl -lpthread
 *        ./smoke /tmp/qemu-10.0.2-utm/build/libqemu-x86_64-softmmu.so /tmp/qemu-10.0.2-utm/pc-bios
 *
 * Expected output (measured 2026-12-05):
 *   calling droidbox_qemu_run
 *   key 'ret' down -> 0
 *   key 'ret' up   -> 0
 *   key 'nosuchkey' -> -1 (expect -1)
 *   touch begin/update/end sent
 *   request_powerdown
 *   request_quit
 *   droidbox_qemu_run returned 0 (did not exit)
 *   framebuffer 720x400 stride 2880 generation 197
 *   non-zero bytes: 15849 / 1152000
 */
/* Smoke test: load the QEMU shared library the way the app does (dlopen), start a VM with droidbox_qemu_run(),
 * let it run for a moment, stop it with SIGTERM, and read the mirrored framebuffer. Proves that the entry point
 * returns instead of calling exit(), and that the display listener mirrors real pixels. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <pthread.h>

typedef int (*run_t)(int, char **);
typedef struct { int width, height, stride; unsigned long long generation; } fb_info;
typedef int (*lock_t)(fb_info *, const unsigned char **);
typedef void (*unlock_t)(void);
typedef int (*keyfn_t)(const char *, int);
typedef void (*touch_t)(int, int, int, int, int);
typedef void (*void_t)(void);

static run_t run;
static keyfn_t key_fn;
static touch_t touch_fn;
static void_t powerdown_fn, quit_fn;

static void *injector(void *arg)
{
    sleep(3);
    printf("key 'ret' down -> %d\n", key_fn("ret", 1));
    printf("key 'ret' up   -> %d\n", key_fn("ret", 0));
    printf("key 'nosuchkey' -> %d (expect -1)\n", key_fn("nosuchkey", 1));
    touch_fn(0, 0, 0, 360, 200);
    touch_fn(1, 0, 0, 300, 250);
    touch_fn(2, 0, 0, 300, 250);
    printf("touch begin/update/end sent\n"); fflush(stdout);
    sleep(1);
    printf("request_powerdown\n"); fflush(stdout);
    powerdown_fn();
    sleep(1);
    printf("request_quit\n"); fflush(stdout);
    quit_fn();
    return NULL;
}

int main(int argc, char **argv)
{
    if (argc < 3) { fprintf(stderr, "usage: smoke <libqemu.so> <pc-bios-dir>\n"); return 2; }
    void *h = dlopen(argv[1], RTLD_NOW | RTLD_GLOBAL);
    if (!h) { fprintf(stderr, "dlopen: %s\n", dlerror()); return 2; }
    run = (run_t)dlsym(h, "droidbox_qemu_run");
    lock_t lock = (lock_t)dlsym(h, "droidbox_fb_lock");
    unlock_t unlock = (unlock_t)dlsym(h, "droidbox_fb_unlock");
    key_fn = (keyfn_t)dlsym(h, "droidbox_key");
    touch_fn = (touch_t)dlsym(h, "droidbox_touch");
    powerdown_fn = (void_t)dlsym(h, "droidbox_request_powerdown");
    quit_fn = (void_t)dlsym(h, "droidbox_request_quit");
    if (!run || !lock || !unlock || !key_fn || !touch_fn || !powerdown_fn || !quit_fn) {
        fprintf(stderr, "missing droidbox symbols\n"); return 2;
    }

    char *qargv[] = {
        "qemu-system-x86_64", "-M", "q35", "-m", "256", "-smp", "1",
        "-display", "none", "-vga", "std", "-nodefaults", "-no-reboot",
        "-L", argv[2], "-qmp", "unix:/tmp/qmp.sock,server=on,wait=off", NULL
    };
    int n = 0; while (qargv[n]) n++;

    pthread_t th;
    pthread_create(&th, NULL, injector, NULL);

    printf("calling droidbox_qemu_run\n"); fflush(stdout);
    int rc = run(n, qargv);
    printf("droidbox_qemu_run returned %d (did not exit)\n", rc); fflush(stdout);
    pthread_join(th, NULL);

    fb_info info; const unsigned char *px = NULL;
    memset(&info, 0, sizeof info);
    if (lock(&info, &px) == 0) {
        printf("framebuffer %dx%d stride %d generation %llu\n",
               info.width, info.height, info.stride, info.generation);
        if (px && info.stride > 0 && info.height > 0) {
            long total = (long)info.stride * info.height, nz = 0;
            for (long i = 0; i < total; i++) { if (px[i]) nz++; }
            printf("non-zero bytes: %ld / %ld\n", nz, total);
        }
        unlock();
    } else {
        printf("no framebuffer was mirrored\n");
    }
    dlclose(h);
    return 0;
}
