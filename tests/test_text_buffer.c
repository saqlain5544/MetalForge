#include "mf_text_buffer.h"
#include "mf_utf8.h"
#include <mach/mach_time.h>
#include <stdio.h>
#include <string.h>

static int g_pass = 0;
#define CHECK(cond, msg) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL: %s (%s:%d)\n", msg, __FILE__, __LINE__); \
        return 1; \
    } \
    g_pass++; \
} while (0)

static double now_ms(void) {
    static mach_timebase_info_data_t tb = {0, 0};
    if (tb.denom == 0) mach_timebase_info(&tb);
    uint64_t t = mach_absolute_time();
    return (double)t * (double)tb.numer / (double)tb.denom / 1e6;
}

int main(void) {
    /* 1. NULL / OOM / Boundary safety & ABI checks */
    _Static_assert(sizeof(MfBracketMatch) == 12, "MfBracketMatch must be tightly packed 12 bytes");
    CHECK(mf_textbuf_struct_size() > 0 && mf_textbuf_struct_size() < 100000, "compact TextBuffer struct size");
    CHECK(mf_textbuf_create(0) == NULL, "zero-capacity create rejected");
    CHECK(mf_textbuf_len(NULL) == 0 && mf_textbuf_is_empty(NULL), "len/is_empty(NULL) safe");
    CHECK(mf_textbuf_remaining_capacity(NULL) == 0, "remaining_capacity(NULL) == 0");
    CHECK(mf_textbuf_line_count(NULL) == 0, "line_count(NULL) == 0");
    CHECK(!mf_textbuf_insert(NULL, "a", 1), "insert(NULL) returns false");
    CHECK(!mf_textbuf_undo(NULL) && !mf_textbuf_redo(NULL), "undo/redo(NULL) safe");

    /* 2. Gap-Buffer lifecycle, localized edits & bounded capacity */
    MfTextBuffer *small = mf_textbuf_create(16);
    CHECK(small != NULL && mf_textbuf_capacity(small) == 16, "create bounded 16B buffer");
    CHECK(mf_textbuf_insert(small, "0123456789abcdef", 16), "fill to exact capacity");
    CHECK(!mf_textbuf_insert(small, "X", 1), "reject overflow beyond capacity");
    mf_textbuf_set_cursor(small, 4, false);
    mf_textbuf_set_cursor(small, 8, true);
    CHECK(mf_textbuf_insert(small, "WXYZ", 4), "replace selection fits within full capacity");
    char out[256];
    size_t n = mf_textbuf_copy_all(small, out, sizeof(out));
    CHECK(n == 16 && strcmp(out, "0123WXYZ89abcdef") == 0, "gap buffer replacement exact");
    mf_textbuf_destroy(small);

    /* 3. UTF-8 Cluster-safe editing (Arabic Harakat & Emoji+ZWJ) */
    MfTextBuffer *buf = mf_textbuf_create(64 * 1024);
    CHECK(buf != NULL, "create 64KB buffer");

    const char *arabic = "\xD8\xA8\xD9\x90\xD8\xA7\xD9\x84\xD9\x92\xD8\xB9\xD9\x8E\xD9\x85\xD9\x8E\xD9\x84\xD9\x90"; /* "بِالْعَمَلِ" */
    CHECK(mf_textbuf_insert(buf, arabic, strlen(arabic)), "insert Arabic Harakat");
    CHECK(mf_textbuf_backspace(buf), "cluster-safe Arabic backspace");
    n = mf_textbuf_copy_all(buf, out, sizeof(out));
    const char *arabic_after = "\xD8\xA8\xD9\x90\xD8\xA7\xD9\x84\xD9\x92\xD8\xB9\xD9\x8E\xD9\x85\xD9\x8E"; /* "بِالْعَمَ" */
    CHECK(n == strlen(arabic_after) && strcmp(out, arabic_after) == 0, "Arabic lam+kasra deleted together");

    /* Emoji+ZWJ family: 👨‍👩‍👧‍👦 (25 bytes, 1 cluster) */
    const char *zwj = "X\xF0\x9F\x91\xA8\xE2\x80\x8D\xF0\x9F\x91\xA9\xE2\x80\x8D\xF0\x9F\x91\xA7\xE2\x80\x8D\xF0\x9F\x91\xA6Y";
    CHECK(mf_textbuf_set_text(buf, zwj, strlen(zwj)), "set_text Emoji+ZWJ");
    mf_textbuf_navigate(buf, MF_NAV_DOC_END, false);
    mf_textbuf_navigate(buf, MF_NAV_LEFT, false); /* before Y */
    mf_textbuf_navigate(buf, MF_NAV_LEFT, false); /* before entire 25B ZWJ family */
    CHECK(mf_textbuf_cursor_byte(buf) == 1, "LEFT steps over entire Emoji+ZWJ cluster");
    CHECK(mf_textbuf_delete_forward(buf), "delete_forward deletes entire Emoji+ZWJ cluster");
    n = mf_textbuf_copy_all(buf, out, sizeof(out));
    CHECK(n == 2 && strcmp(out, "XY") == 0, "Emoji+ZWJ removed cleanly");

    /* 4. Multi-line index, navigation, preferred_col & selection */
    const char *doc = "line_zero_long\nhi\nline_two_long_again";
    CHECK(mf_textbuf_set_text(buf, doc, strlen(doc)), "set multi-line doc");
    CHECK(mf_textbuf_line_count(buf) == 3, "3 lines indexed");

    size_t lstart = 0, llen = 0;
    CHECK(mf_textbuf_line_range(buf, 1, &lstart, &llen) && lstart == 15 && llen == 2, "line 1 range exact");
    n = mf_textbuf_copy_line(buf, 1, out, sizeof(out));
    CHECK(n == 2 && strcmp(out, "hi") == 0, "copy_line exact");

    mf_textbuf_set_cursor(buf, 9, false); /* line 0, col 9 */
    CHECK(mf_textbuf_preferred_col(buf) == 9, "preferred_col set to 9");
    mf_textbuf_navigate(buf, MF_NAV_DOWN, false);
    uint32_t ln = 0, col = 0;
    CHECK(mf_textbuf_byte_to_line_col(buf, mf_textbuf_cursor_byte(buf), &ln, &col), "byte_to_line_col");
    CHECK(ln == 1 && col == 2 && mf_textbuf_preferred_col(buf) == 9, "DOWN clamps to short line, preserves preferred_col");
    mf_textbuf_navigate(buf, MF_NAV_DOWN, false);
    CHECK(mf_textbuf_byte_to_line_col(buf, mf_textbuf_cursor_byte(buf), &ln, &col) && ln == 2 && col == 9,
          "DOWN restores col 9 on long line 2");

    CHECK(mf_textbuf_line_col_to_byte(buf, 2, 9) == mf_textbuf_cursor_byte(buf), "line_col_to_byte inverse exact");

    /* Extend selection with SHIFT+LINE_START, copy & delete */
    mf_textbuf_navigate(buf, MF_NAV_LINE_START, true);
    CHECK(mf_textbuf_has_selection(buf), "extend_selection creates selection");
    n = mf_textbuf_copy_selection(buf, out, sizeof(out));
    CHECK(n == 9 && strcmp(out, "line_two_") == 0, "copy_selection exact");
    CHECK(mf_textbuf_delete_selection(buf), "delete_selection succeeds");
    CHECK(!mf_textbuf_has_selection(buf), "selection cleared after delete");
    CHECK(mf_textbuf_undo(buf), "undo restores deleted selection");
    n = mf_textbuf_copy_line(buf, 2, out, sizeof(out));
    CHECK(strcmp(out, "line_two_long_again") == 0, "undo restored exact line 2");

    /* SELECT_ALL & WORD_RIGHT / WORD_LEFT */
    mf_textbuf_navigate(buf, MF_NAV_SELECT_ALL, false);
    size_t s0 = 0, s1 = 0;
    CHECK(mf_textbuf_selection_range(buf, &s0, &s1) && s0 == 0 && s1 == strlen(doc), "SELECT_ALL covers whole doc");
    mf_textbuf_navigate(buf, MF_NAV_DOC_START, false);
    mf_textbuf_navigate(buf, MF_NAV_WORD_RIGHT, false);
    CHECK(mf_textbuf_cursor_byte(buf) == 14, "WORD_RIGHT skips identifier");

    /* 5. Undo/Redo Coalescing single-char typing */
    mf_textbuf_clear(buf);
    const char *word = "MetalForge";
    for (size_t i = 0; word[i] != '\0'; i++) {
        CHECK(mf_textbuf_insert(buf, &word[i], 1), "single-char typing insert");
    }
    CHECK(mf_textbuf_can_undo(buf) && !mf_textbuf_can_redo(buf), "can_undo true after typing");
    CHECK(mf_textbuf_undo(buf), "single undo reverts coalesced typing");
    CHECK(mf_textbuf_len(buf) == 0 && !mf_textbuf_can_undo(buf), "entire word coalesced into 1 undo step");
    CHECK(mf_textbuf_redo(buf), "redo restores coalesced word");
    n = mf_textbuf_copy_all(buf, out, sizeof(out));
    CHECK(strcmp(out, "MetalForge") == 0, "redo text exact");

    MfTextBufferState st = mf_textbuf_state(buf);
    CHECK(st.byte_len == 10 && st.line_count == 1 && st.cursor_col == 10 && st.can_undo && !st.can_redo,
          "state snapshot accurate");

    /* 6. Bracket matching & fast substring search */
    const char *code = "int calc(int a[4]) { return (a[0] + 42); }";
    CHECK(mf_textbuf_set_text(buf, code, strlen(code)), "set C code");
    MfBracketMatch bm = mf_textbuf_match_bracket(buf, 19); /* '{' */
    CHECK(bm.found && bm.open_byte == 19 && bm.close_byte == strlen(code) - 1 &&
          bm.open_char == '{' && bm.close_char == '}', "match outer braces");
    MfBracketMatch bm2 = mf_textbuf_match_bracket(buf, 18); /* right after ')' at 17 */
    CHECK(bm2.found && bm2.open_byte == 8 && bm2.close_byte == 17, "match parens before cursor");

    size_t match_pos = 0;
    CHECK(mf_textbuf_find(buf, "return", 6, 0, true, &match_pos) && match_pos == 21, "find case-sensitive");
    CHECK(!mf_textbuf_find(buf, "RETURN", 6, 0, true, &match_pos), "find case-sensitive miss");
    CHECK(mf_textbuf_find(buf, "RETURN", 6, 0, false, &match_pos) && match_pos == 21, "find case-insensitive");

    /* 7. Diagnostics spans */
    MfDiagnostic diags[2];
    memset(diags, 0, sizeof(diags));
    diags[0].line = 0;
    diags[0].start_col = 4;
    diags[0].end_col = 8;
    diags[0].severity = MF_DIAG_ERROR;
    snprintf(diags[0].msg, sizeof(diags[0].msg), "undefined symbol 'calc'");
    diags[1].line = 2;
    diags[1].start_col = 0;
    diags[1].end_col = 5;
    diags[1].severity = MF_DIAG_WARNING;
    snprintf(diags[1].msg, sizeof(diags[1].msg), "unused variable");

    CHECK(mf_textbuf_set_diagnostics(buf, diags, 2) == 2, "set 2 diagnostics");
    CHECK(mf_textbuf_diagnostic_count(buf) == 2, "diagnostic_count == 2");
    CHECK(mf_textbuf_get_diagnostics(buf, NULL, 0) == 2, "get_diagnostics(NULL) returns count");
    MfDiagnostic dout[4];
    CHECK(mf_textbuf_get_diagnostics(buf, dout, 4) == 2, "get_diagnostics copies 2");
    CHECK(dout[0].severity == MF_DIAG_ERROR && strcmp(dout[0].msg, "undefined symbol 'calc'") == 0, "diag[0] intact");
    mf_textbuf_clear_diagnostics(buf);
    CHECK(mf_textbuf_diagnostic_count(buf) == 0, "clear_diagnostics resets count");
    mf_textbuf_destroy(buf);

    /* 8. Zero-Alloc Single-Pass Syntax Highlighter (all 5 languages) */
    MfSyntaxToken toks[64];
    bool bc = false;

    const char *zline = "export fn add(a: u32) u32 { return @addWithOverflow(a, 0x10)[0]; } // zig";
    uint32_t tc = mf_syntax_tokenize_line(MF_LANG_ZIG, zline, strlen(zline), false, toks, 64, &bc);
    CHECK(tc >= 12 && !bc, "ZIG tokenize count");
    CHECK(toks[0].kind == MF_TOK_KEYWORD && toks[1].kind == MF_TOK_KEYWORD && toks[2].kind == MF_TOK_FUNCTION,
          "ZIG export fn add classified");

    const char *objc1 = "@interface ForgeView : NSView /* multi";
    tc = mf_syntax_tokenize_line(MF_LANG_C_OBJC, objc1, strlen(objc1), false, toks, 64, &bc);
    CHECK(tc >= 5 && bc && toks[0].kind == MF_TOK_KEYWORD, "C_OBJC @interface + open block comment");
    const char *objc2 = "comment end */ #define X 1";
    tc = mf_syntax_tokenize_line(MF_LANG_C_OBJC, objc2, strlen(objc2), bc, toks, 64, &bc);
    CHECK(tc >= 4 && !bc && toks[0].kind == MF_TOK_COMMENT && toks[1].kind == MF_TOK_PREPROC,
          "C_OBJC close block comment followed by #define");

    const char *cif = "#if a < b && c > d";
    tc = mf_syntax_tokenize_line(MF_LANG_C_OBJC, cif, strlen(cif), false, toks, 64, &bc);
    CHECK(tc >= 4 && toks[0].kind == MF_TOK_PREPROC, "C_OBJC #if preproc");
    for (uint32_t k = 0; k < tc; k++) {
        CHECK(toks[k].kind != MF_TOK_STRING, "#if angle brackets not treated as header string");
    }

    const char *jline = "{\"version\": 3.0, \"ok\": true, \"lang\": \"zig\"}";
    tc = mf_syntax_tokenize_line(MF_LANG_JSON, jline, strlen(jline), false, toks, 64, &bc);
    CHECK(tc >= 10 && !bc && toks[1].kind == MF_TOK_TYPE && toks[3].kind == MF_TOK_NUMBER,
          "JSON key/number classified");

    const char *md1 = "# Title Heading";
    tc = mf_syntax_tokenize_line(MF_LANG_MARKDOWN, md1, strlen(md1), false, toks, 64, &bc);
    CHECK(tc == 1 && toks[0].kind == MF_TOK_HEADING, "Markdown heading classified");

    const char *md_snake = "snake_case_name **** _italic_";
    tc = mf_syntax_tokenize_line(MF_LANG_MARKDOWN, md_snake, strlen(md_snake), false, toks, 64, &bc);
    CHECK(tc == 2 && toks[0].kind == MF_TOK_PLAIN && toks[1].kind == MF_TOK_EMPHASIS,
          "Markdown preserves snake_case & empty **** as plain while highlighting _italic_");

    /* Invalid UTF-8 continuation bytes & bracket fallback regression via C-ABI */
    MfTextBuffer *reg = mf_textbuf_create(1024);
    CHECK(reg != NULL && mf_textbuf_is_empty(reg) && mf_textbuf_remaining_capacity(reg) == 1024, "helpers on empty buf");
    char bad_utf8[300];
    memset(bad_utf8, 0x80, sizeof(bad_utf8));
    bad_utf8[0] = 'A';
    CHECK(mf_textbuf_set_text(reg, bad_utf8, sizeof(bad_utf8)), "set invalid UTF-8 bytes");
    mf_textbuf_set_cursor(reg, 200, false);
    CHECK(mf_textbuf_cursor_byte(reg) <= 200, "set_cursor on invalid UTF-8 continuation bytes never underflows");
    CHECK(mf_textbuf_set_text(reg, "(ab)(", 5), "set bracket fallback test");
    MfBracketMatch bm_fb = mf_textbuf_match_bracket(reg, 4);
    CHECK(bm_fb.found && bm_fb.open_byte == 0 && bm_fb.close_byte == 3, "match_bracket falls back from unmatched '(' to ')'");
    mf_textbuf_destroy(reg);

    const char *pl = "Plain text line";
    tc = mf_syntax_tokenize_line(MF_LANG_PLAIN, pl, strlen(pl), false, toks, 64, &bc);
    CHECK(tc == 1 && toks[0].kind == MF_TOK_PLAIN && toks[0].len_bytes == strlen(pl), "PLAIN span exact");

    /* 9. 10,000-line Document Benchmark (Edit + Line Lookup + Zero-Alloc Tokenize) */
    MfTextBuffer *big = mf_textbuf_create(MF_TEXTBUF_DEFAULT_CAPACITY);
    CHECK(big != NULL, "create 4MiB buffer");
    const char *src_line = "pub fn renderFrame(dt: f32, idx: u32) void { const v = @as(f32, 1.5) * dt; // 120Hz }\n";
    const size_t src_len = strlen(src_line);
    const uint32_t NLINES = 10000;
    for (uint32_t i = 0; i < NLINES; i++) {
        CHECK(mf_textbuf_insert(big, src_line, src_len), "insert 10k lines");
    }
    CHECK(mf_textbuf_line_count(big) == NLINES + 1, "10,001 lines indexed");

    size_t mid = mf_textbuf_line_col_to_byte(big, 5000, 12);
    mf_textbuf_set_cursor(big, mid, false);

    double t0 = now_ms();
    for (int i = 0; i < 1000; i++) {
        char c = (char)('a' + (i % 26));
        CHECK(mf_textbuf_insert(big, &c, 1), "10k-line localized insert");
        CHECK(mf_textbuf_line_range(big, 5000, &lstart, &llen), "10k-line O(1) line_range(5000)");
        CHECK(mf_textbuf_line_range(big, 9999, &lstart, &llen), "10k-line O(1) line_range(9999)");
    }
    double edit_1000_ms = now_ms() - t0;

    char line_tmp[256];
    uint64_t total_toks = 0;
    bc = false;
    double t1 = now_ms();
    for (uint32_t i = 0; i < NLINES; i++) {
        size_t ln_bytes = mf_textbuf_copy_line(big, i, line_tmp, sizeof(line_tmp));
        total_toks += mf_syntax_tokenize_line(MF_LANG_ZIG, line_tmp, ln_bytes, bc, toks, 64, &bc);
    }
    double tok_10k_ms = now_ms() - t1;
    CHECK(total_toks > (uint64_t)NLINES * 10, "tokenized all 10k lines");

    printf("ALL %d C-ABI text_buffer tests PASSED! "
           "(10k-line: 1000 edits+lookups = %.3f ms [%.3f us/edit], 10k-line tokenize = %.3f ms [%llu tokens])\n",
           g_pass, edit_1000_ms, (edit_1000_ms * 1000.0) / 1000.0, tok_10k_ms, (unsigned long long)total_toks);

    mf_textbuf_destroy(big);
    return 0;
}
