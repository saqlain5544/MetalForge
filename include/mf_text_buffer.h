#ifndef MF_TEXT_BUFFER_H
#define MF_TEXT_BUFFER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * MetalForge v3.0 — High-Performance Multi-Line UTF-8 Text Buffer &
 * Zero-Alloc Single-Pass Syntax Highlighter (Pure Zig 0.17 Core)
 * ========================================================================= */

#define MF_TEXTBUF_DEFAULT_CAPACITY (4u * 1024u * 1024u) /* 4 MiB default bounded capacity */
#define MF_TEXTBUF_MAX_DIAGNOSTICS  128u
#define MF_DIAG_MSG_MAX             128u

typedef struct MfTextBuffer MfTextBuffer;

typedef enum {
    MF_NAV_LEFT = 0,
    MF_NAV_RIGHT = 1,
    MF_NAV_WORD_LEFT = 2,
    MF_NAV_WORD_RIGHT = 3,
    MF_NAV_UP = 4,
    MF_NAV_DOWN = 5,
    MF_NAV_LINE_START = 6,
    MF_NAV_LINE_END = 7,
    MF_NAV_DOC_START = 8,
    MF_NAV_DOC_END = 9,
    MF_NAV_SELECT_ALL = 10,
} MfNavAction;

typedef enum {
    MF_LANG_PLAIN = 0,
    MF_LANG_ZIG = 1,
    MF_LANG_C_OBJC = 2,
    MF_LANG_JSON = 3,
    MF_LANG_MARKDOWN = 4,
} MfSyntaxLang;

typedef enum {
    MF_TOK_PLAIN = 0,
    MF_TOK_KEYWORD = 1,
    MF_TOK_TYPE = 2,
    MF_TOK_STRING = 3,
    MF_TOK_NUMBER = 4,
    MF_TOK_COMMENT = 5,
    MF_TOK_PREPROC = 6,
    MF_TOK_FUNCTION = 7,
    MF_TOK_OPERATOR = 8,
    MF_TOK_PUNCTUATION = 9,
    MF_TOK_HEADING = 10,
    MF_TOK_EMPHASIS = 11,
} MfTokenKind;

typedef enum {
    MF_DIAG_INFO = 0,
    MF_DIAG_WARNING = 1,
    MF_DIAG_ERROR = 2,
} MfDiagSeverity;

typedef struct {
    uint32_t start_byte;
    uint32_t len_bytes;
    uint32_t kind; /* MfTokenKind */
} MfSyntaxToken;

typedef struct {
    uint32_t line;
    uint32_t start_col;
    uint32_t end_col;
    uint32_t severity; /* MfDiagSeverity */
    char msg[MF_DIAG_MSG_MAX];
} MfDiagnostic;

typedef struct {
    uint32_t open_byte;
    uint32_t close_byte;
    uint8_t  open_char;
    uint8_t  close_char;
    bool     found;
    uint8_t  _pad;
} MfBracketMatch;

typedef struct {
    size_t byte_len;
    size_t capacity;
    uint32_t line_count;
    size_t cursor_byte;
    size_t anchor_byte;
    uint32_t cursor_line;
    uint32_t cursor_col;
    uint32_t preferred_col;
    bool has_selection;
    bool can_undo;
    bool can_redo;
} MfTextBufferState;

/* =========================================================================
 * 1. Lifecycle & Whole-Document Access
 *    Strictly bounded Gap Buffer: zero per-keystroke heap allocations.
 * ========================================================================= */

/* Allocates a bounded Gap Buffer with `capacity_bytes` storage (returns NULL if 0 or OOM). */
MfTextBuffer *mf_textbuf_create(size_t capacity_bytes);

/* Destroys a buffer created with `mf_textbuf_create`. Safe on NULL. */
void mf_textbuf_destroy(MfTextBuffer *buf);

/* Clears text, selection, cursor, and undo/redo history in O(1). */
void mf_textbuf_clear(MfTextBuffer *buf);

/* Replaces the entire document with `utf8[0..len]` and resets cursor/undo history.
 * Returns false if `len > capacity`. */
bool mf_textbuf_set_text(MfTextBuffer *buf, const char *utf8, size_t len);

size_t mf_textbuf_len(const MfTextBuffer *buf);
size_t mf_textbuf_capacity(const MfTextBuffer *buf);
/* Returns exact sizeof(TextBuffer) from Zig side for memory/ABI introspection. */
size_t mf_textbuf_struct_size(void);

/* Ergonomic inline C helpers (zero ABI impact) */
static inline bool mf_textbuf_is_empty(const MfTextBuffer *buf) {
    return mf_textbuf_len(buf) == 0;
}

static inline size_t mf_textbuf_remaining_capacity(const MfTextBuffer *buf) {
    size_t cap = mf_textbuf_capacity(buf);
    size_t len = mf_textbuf_len(buf);
    return (cap >= len) ? (cap - len) : 0;
}

/* Copies the entire document into `out_buf` (NUL-terminated if `out_cap > 0`).
 * Returns number of content bytes copied (excluding NUL). */
size_t mf_textbuf_copy_all(const MfTextBuffer *buf, char *out_buf, size_t out_cap);

/* Copies logical byte range `[start_byte, start_byte + len)` into `out_buf` (NUL-terminated if `out_cap > 0`). */
size_t mf_textbuf_copy_range(const MfTextBuffer *buf, size_t start_byte, size_t len,
                             char *out_buf, size_t out_cap);

/* Snapshot of cursor, selection, line count, and undo/redo availability. */
MfTextBufferState mf_textbuf_state(MfTextBuffer *buf);

/* =========================================================================
 * 2. Incremental Line-Start Index (O(1) Line Lookup, O(log L) Byte->Line)
 * ========================================================================= */

uint32_t mf_textbuf_line_count(MfTextBuffer *buf);

/* Returns byte start and content length (excluding trailing '\n') of `line_idx`. */
bool mf_textbuf_line_range(MfTextBuffer *buf, uint32_t line_idx,
                           size_t *out_start_byte, size_t *out_len_bytes);

/* Maps logical `byte_offset` to 0-based `(line, cluster_col)` in O(log L). */
bool mf_textbuf_byte_to_line_col(MfTextBuffer *buf, size_t byte_offset,
                                 uint32_t *out_line, uint32_t *out_col);

/* Maps 0-based `(line, cluster_col)` to a valid UTF-8 cluster-boundary logical byte offset. */
size_t mf_textbuf_line_col_to_byte(MfTextBuffer *buf, uint32_t line, uint32_t col);

/* Copies line `line_idx` (excluding trailing '\n') into `out_buf` (NUL-terminated if `out_cap > 0`).
 * Returns bytes written (excluding NUL). */
size_t mf_textbuf_copy_line(MfTextBuffer *buf, uint32_t line_idx,
                            char *out_buf, size_t out_cap);

/* =========================================================================
 * 3. UTF-8 Cluster-Safe Editing, Selection & Cursor Navigation
 * ========================================================================= */

size_t   mf_textbuf_cursor_byte(const MfTextBuffer *buf);
size_t   mf_textbuf_anchor_byte(const MfTextBuffer *buf);
uint32_t mf_textbuf_preferred_col(const MfTextBuffer *buf);
bool     mf_textbuf_has_selection(const MfTextBuffer *buf);
bool     mf_textbuf_selection_range(const MfTextBuffer *buf, size_t *out_start, size_t *out_end);

/* Moves cursor to `byte_offset` (clamped & snapped to UTF-8 cluster boundary). */
void mf_textbuf_set_cursor(MfTextBuffer *buf, size_t byte_offset, bool extend_selection);

/* Inserts `utf8[0..len]` at cursor (replaces active selection atomically if present).
 * Returns false if bounded capacity would be exceeded. */
bool mf_textbuf_insert(MfTextBuffer *buf, const char *utf8, size_t len);

/* Deletes active selection, or deletes one grapheme cluster backward via `utf8.prevCluster`. */
bool mf_textbuf_backspace(MfTextBuffer *buf);

/* Deletes active selection, or deletes one grapheme cluster forward via `utf8.nextCluster`. */
bool mf_textbuf_delete_forward(MfTextBuffer *buf);

/* Deletes active selection if present. Returns true if anything was deleted. */
bool mf_textbuf_delete_selection(MfTextBuffer *buf);

/* Copies active selection into `out_buf` (NUL-terminated if `out_cap > 0`). */
size_t mf_textbuf_copy_selection(const MfTextBuffer *buf, char *out_buf, size_t out_cap);

/* Performs cluster-safe cursor/selection navigation (`LEFT`, `WORD_RIGHT`, `UP`/`DOWN` w/ `preferred_col`, etc.). */
void mf_textbuf_navigate(MfTextBuffer *buf, MfNavAction action, bool extend_selection);

/* =========================================================================
 * 4. Bounded Zero-Churn Undo / Redo Ring (Coalesces Single-Char Typing)
 * ========================================================================= */

bool mf_textbuf_undo(MfTextBuffer *buf);
bool mf_textbuf_redo(MfTextBuffer *buf);
bool mf_textbuf_can_undo(const MfTextBuffer *buf);
bool mf_textbuf_can_redo(const MfTextBuffer *buf);
void mf_textbuf_break_undo_group(MfTextBuffer *buf);

/* =========================================================================
 * 5. Bracket Matching & Fast Substring Search
 * ========================================================================= */

/* Finds matching `()` / `{}` / `[]` bracket at or immediately before `byte_offset`. */
MfBracketMatch mf_textbuf_match_bracket(const MfTextBuffer *buf, size_t byte_offset);

/* Fast gap-aware substring search starting at `start_byte`.
 * Writes logical match byte offset to `out_match_byte` and returns true if found. */
bool mf_textbuf_find(const MfTextBuffer *buf, const char *needle, size_t needle_len,
                     size_t start_byte, bool case_sensitive, size_t *out_match_byte);

/* =========================================================================
 * 6. Diagnostic Spans (For Wavy GPU Underlines)
 * ========================================================================= */

/* Replaces attached diagnostics (up to MF_TEXTBUF_MAX_DIAGNOSTICS). Returns count stored. */
uint32_t mf_textbuf_set_diagnostics(MfTextBuffer *buf, const MfDiagnostic *diags, uint32_t count);

/* Copies up to `max_count` diagnostics into `out_diags` (if NULL, returns total count). */
uint32_t mf_textbuf_get_diagnostics(const MfTextBuffer *buf, MfDiagnostic *out_diags, uint32_t max_count);

uint32_t mf_textbuf_diagnostic_count(const MfTextBuffer *buf);
void     mf_textbuf_clear_diagnostics(MfTextBuffer *buf);

/* =========================================================================
 * 7. Zero-Alloc Single-Pass Syntax Highlighter
 *    - PLAIN:    single PLAIN span
 *    - ZIG:      line comments, \\ multiline strings, "..."/'...', @builtins (PREPROC),
 *                keywords, uN/iN & primitive types, hex/bin/oct/float numbers, fn calls
 *    - C_OBJC:   line and cross-line block comments, #directives (PREPROC),
 *                @interface/@implementation/@end (KEYWORD), @"..." (STRING), C/ObjC types
 *    - JSON:     object keys (TYPE), string values (STRING), numbers, true/false/null (KEYWORD)
 *    - MARKDOWN: # headings (HEADING), fenced ``` blocks (cross-line state), `code` (STRING),
 *                bold and italic (EMPHASIS), > blockquotes (COMMENT)
 * ========================================================================= */

uint32_t mf_syntax_tokenize_line(MfSyntaxLang lang,
                                 const char *line_utf8,
                                 size_t line_len,
                                 bool in_block_comment,
                                 MfSyntaxToken *out_tokens,
                                 uint32_t max_tokens,
                                 bool *out_block_comment);

#ifdef __cplusplus
}
#endif

#endif /* MF_TEXT_BUFFER_H */
