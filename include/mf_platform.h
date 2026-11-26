#ifndef MF_PLATFORM_H
#define MF_PLATFORM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    MF_HAPTIC_GENERIC = 0,
    MF_HAPTIC_ALIGNMENT = 1,
    MF_HAPTIC_LEVEL_CHANGE = 2
} MfHapticKind;

typedef enum {
    MF_CURSOR_ARROW = 0,
    MF_CURSOR_POINTING_HAND = 1,
    MF_CURSOR_IBEAM = 2,
    MF_CURSOR_RESIZE_LR = 3,
    MF_CURSOR_RESIZE_UD = 4
} MfCursorKind;

/* Full UTF-8 macOS Clipboard (NSPasteboard) */
bool   mf_clipboard_set(const char *utf8);
size_t mf_clipboard_get(char *out_buf, size_t cap);

/* Native macOS Force Touch Trackpad Haptics */
void mf_haptic_perform(MfHapticKind kind);

/* Native macOS Pointer Cursor Management (NSCursor) */
void mf_cursor_set(MfCursorKind kind);

/* System Appearance Detection */
bool mf_os_is_dark_mode(void);

/* Atomic Crash-Safe File Persistence (write temp + rename) */
bool mf_file_write_atomic(const char *path, const void *data, size_t len);

/* Native macOS Open / Save Panels (writes chosen UTF-8 path into out_path, returns true if OK) */
bool mf_dialog_open_file(const char *title, const char *allowed_ext, char *out_path, size_t cap);
bool mf_dialog_save_file(const char *title, const char *default_name, char *out_path, size_t cap);

#ifdef __cplusplus
}
#endif

#endif /* MF_PLATFORM_H */
