#ifndef MF_UTF8_H
#define MF_UTF8_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    bool has_arabic;
    bool has_rtl;
    bool rtl_dominant;
    bool has_combining_marks;
    bool has_emoji;
    uint32_t codepoint_count;
    uint32_t cluster_count;
} MfScriptInfo;

/* Codepoint classification */
bool mf_cp_is_arabic(uint32_t cp);
bool mf_cp_is_arabic_mark(uint32_t cp);
bool mf_cp_is_rtl(uint32_t cp);
bool mf_cp_is_combining(uint32_t cp);
bool mf_cp_is_emoji(uint32_t cp);

/* Full UTF-8 script & BiDi analysis (NEON 16-byte ASCII accelerated) */
MfScriptInfo mf_utf8_analyze(const char *utf8, size_t byte_len);
bool         mf_utf8_is_ascii(const char *utf8, size_t byte_len);

/* Grapheme/cluster-safe cursor navigation (never splits multi-byte UTF-8, Harakat, or ZWJ Emoji) */
size_t mf_utf8_prev_cluster(const char *utf8, size_t byte_len, size_t byte_index);
size_t mf_utf8_next_cluster(const char *utf8, size_t byte_len, size_t byte_index);

/* Cluster-safe UTF-8 truncation with U+2026 ellipsis (returns bytes written, NUL-terminated) */
size_t mf_utf8_truncate_clusters(const char *utf8, size_t max_clusters, char *out, size_t out_cap);

/* Wraps text with Unicode FSI (U+2068) ... PDI (U+2069) BiDi isolation for safe mixed LTR/RTL menus */
size_t mf_utf8_bidi_isolate(const char *utf8, char *out, size_t out_cap);

#ifdef __cplusplus
}
#endif

#endif /* MF_UTF8_H */
