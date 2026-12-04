#include <stdio.h>
#include <string.h>
#include <mpv/client.h>
#ifdef _WIN32
#include <windows.h>
#define LOAD(path) LoadLibraryA(path)
#define SYMBOL(handle, name) GetProcAddress(handle, name)
#else
#include <dlfcn.h>
#define LOAD(path) dlopen(path, RTLD_NOW | RTLD_LOCAL)
#define SYMBOL(handle, name) dlsym(handle, name)
#endif

/* Load the extracted archive explicitly, never a system-installed libmpv. */
int main(int argc, char **argv) {
    if (argc != 5) return 1;
#if defined(__aarch64__) || defined(_M_ARM64)
    const char *arch = "arm64";
#elif defined(__x86_64__) || defined(_M_X64)
    const char *arch = "x64";
#else
#error Unsupported target architecture
#endif
    if (strcmp(argv[3], arch) != 0) return 1;
    void *library = LOAD(argv[1]);
    if (!library) {
#ifdef _WIN32
        fprintf(stderr, "Cannot load %s: Win32 error %lu\n", argv[1], GetLastError());
#else
        fprintf(stderr, "Cannot load %s: %s\n", argv[1], dlerror());
#endif
        return 1;
    }
    mpv_handle *(*create)(void) = (void *)SYMBOL(library, "mpv_create");
    int (*initialize)(mpv_handle *) = (void *)SYMBOL(library, "mpv_initialize");
    char *(*property)(mpv_handle *, const char *) = (void *)SYMBOL(library, "mpv_get_property_string");
    void (*destroy)(mpv_handle *) = (void *)SYMBOL(library, "mpv_terminate_destroy");
    void (*release)(void *) = (void *)SYMBOL(library, "mpv_free");
    int (*option)(mpv_handle *, const char *, const char *) = (void *)SYMBOL(library, "mpv_set_option_string");
    int (*command)(mpv_handle *, const char **) = (void *)SYMBOL(library, "mpv_command");
    mpv_event *(*wait_event)(mpv_handle *, double) = (void *)SYMBOL(library, "mpv_wait_event");
    if (!create || !initialize || !property || !destroy || !release ||
        !option || !command || !wait_event || !SYMBOL(library, "mpv_render_context_create")) return 1;
    mpv_handle *player = create();
    if (!player || option(player, "config", "no") < 0 || option(player, "ao", "null") < 0 ||
        option(player, "vo", "null") < 0 || initialize(player) < 0) return 1;
    char *ffmpeg = property(player, "ffmpeg-version");
    char *mpv = property(player, "mpv-version");
    printf("mpv=%s ffmpeg=%s\n", mpv ? mpv : "unknown", ffmpeg ? ffmpeg : "unknown");
    int passed = mpv && strcmp(mpv, argv[4]) == 0 && ffmpeg && strcmp(ffmpeg, argv[2]) == 0;
    const char *load[] = {"loadfile", "fixture.wav", NULL};
    int decoded = 0;
    if (passed && command(player, load) >= 0) {
        for (int i = 0; i < 50; i++) {
            mpv_event *event = wait_event(player, 0.25);
            if (event->event_id == MPV_EVENT_END_FILE) {
                mpv_event_end_file *end = event->data;
                decoded = end && end->reason == MPV_END_FILE_REASON_EOF;
                break;
            }
        }
    }
    release(ffmpeg);
    release(mpv);
    destroy(player);
    return decoded ? 0 : 1;
}
