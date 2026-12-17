#include "sutto_md4c.h"
#include "md4c.h"
#include "entity.h"
#include <ctype.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

typedef struct {
    char *data;
    size_t len;
    size_t cap;
    int oom;
} SuttoBuf;

static void buf_init(SuttoBuf *b, size_t initial_cap) {
    b->len = 0;
    b->cap = 0;
    b->oom = 0;
    b->data = NULL;
    if (initial_cap > 0) {
        b->data = (char *)malloc(initial_cap);
        if (b->data == NULL) {
            b->oom = 1;
            return;
        }
        b->cap = initial_cap;
        b->data[0] = '\0';
    }
}

static void buf_free(SuttoBuf *b) {
    free(b->data);
    b->data = NULL;
    b->len = 0;
    b->cap = 0;
}

static int buf_reserve(SuttoBuf *b, size_t extra) {
    if (b->oom) return -1;
    if (extra > SIZE_MAX - b->len - 1) {
        b->oom = 1;
        return -1;
    }
    size_t needed = b->len + extra + 1;
    if (needed <= b->cap) return 0;

    size_t next = b->cap == 0 ? 256 : b->cap;
    while (next < needed) {
        if (next > SIZE_MAX / 2) {
            next = needed;
            break;
        }
        next *= 2;
    }
    char *p = (char *)realloc(b->data, next);
    if (p == NULL) {
        b->oom = 1;
        return -1;
    }
    b->data = p;
    b->cap = next;
    return 0;
}

static void buf_append(SuttoBuf *b, const char *s, size_t n) {
    if (n == 0 || b->oom) return;
    if (buf_reserve(b, n) != 0) return;
    memcpy(b->data + b->len, s, n);
    b->len += n;
    b->data[b->len] = '\0';
}

static void buf_append_cstr(SuttoBuf *b, const char *s) {
    buf_append(b, s, strlen(s));
}

static void buf_append_escaped_html(SuttoBuf *b, const char *s, size_t n) {
    size_t i = 0;
    size_t run_start = 0;
    while (i < n) {
        const char *rep = NULL;
        switch (s[i]) {
            case '&':  rep = "&amp;"; break;
            case '<':  rep = "&lt;"; break;
            case '>':  rep = "&gt;"; break;
            case '"':  rep = "&quot;"; break;
            case '\'': rep = "&#39;"; break;
            default: break;
        }
        if (rep != NULL) {
            if (i > run_start) buf_append(b, s + run_start, i - run_start);
            buf_append_cstr(b, rep);
            run_start = i + 1;
        }
        i++;
    }
    if (i > run_start) buf_append(b, s + run_start, i - run_start);
}

static void append_utf8_codepoint_raw(SuttoBuf *b, unsigned cp) {
    char tmp[4];
    size_t n = 0;
    if (cp == 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
        cp = 0xFFFD;
    }
    if (cp < 0x80) {
        tmp[0] = (char)cp;
        n = 1;
    } else if (cp < 0x800) {
        tmp[0] = (char)(0xC0 | (cp >> 6));
        tmp[1] = (char)(0x80 | (cp & 0x3F));
        n = 2;
    } else if (cp < 0x10000) {
        tmp[0] = (char)(0xE0 | (cp >> 12));
        tmp[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
        tmp[2] = (char)(0x80 | (cp & 0x3F));
        n = 3;
    } else {
        tmp[0] = (char)(0xF0 | (cp >> 18));
        tmp[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
        tmp[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
        tmp[3] = (char)(0x80 | (cp & 0x3F));
        n = 4;
    }
    buf_append(b, tmp, n);
}

static void append_utf8_codepoint_escaped(SuttoBuf *b, unsigned cp) {
    SuttoBuf tmp;
    buf_init(&tmp, 8);
    append_utf8_codepoint_raw(&tmp, cp);
    if (!tmp.oom && tmp.len > 0) {
        buf_append_escaped_html(b, tmp.data, tmp.len);
    } else if (tmp.oom) {
        b->oom = 1;
    }
    buf_free(&tmp);
}

static void decode_entity_into(SuttoBuf *b, const char *text, size_t size, int escape_html) {
    if (size > 3 && text[0] == '&' && text[1] == '#') {
        unsigned cp = 0;
        if (text[2] == 'x' || text[2] == 'X') {
            for (size_t i = 3; i + 1 < size; i++) {
                char c = text[i];
                unsigned d = 0;
                if (c >= '0' && c <= '9') d = (unsigned)(c - '0');
                else if (c >= 'a' && c <= 'f') d = (unsigned)(c - 'a' + 10);
                else if (c >= 'A' && c <= 'F') d = (unsigned)(c - 'A' + 10);
                cp = (cp <= 0x10FFFF) ? (cp * 16 + d) : 0x110000;
            }
        } else {
            for (size_t i = 2; i + 1 < size; i++) {
                char c = text[i];
                if (c >= '0' && c <= '9') {
                    cp = (cp <= 0x10FFFF) ? (cp * 10 + (unsigned)(c - '0')) : 0x110000;
                }
            }
        }
        if (escape_html) append_utf8_codepoint_escaped(b, cp);
        else append_utf8_codepoint_raw(b, cp);
        return;
    }
    const ENTITY *ent = entity_lookup(text, size);
    if (ent != NULL) {
        if (escape_html) {
            append_utf8_codepoint_escaped(b, ent->codepoints[0]);
            if (ent->codepoints[1] != 0) append_utf8_codepoint_escaped(b, ent->codepoints[1]);
        } else {
            append_utf8_codepoint_raw(b, ent->codepoints[0]);
            if (ent->codepoints[1] != 0) append_utf8_codepoint_raw(b, ent->codepoints[1]);
        }
        return;
    }
    if (escape_html) buf_append_escaped_html(b, text, size);
    else buf_append(b, text, size);
}

static void decode_attribute_plain(SuttoBuf *out, const MD_ATTRIBUTE *attr) {
    if (attr == NULL || attr->text == NULL || attr->size == 0) return;
    for (int i = 0; attr->substr_offsets[i] < attr->size; i++) {
        MD_TEXTTYPE type = attr->substr_types[i];
        MD_OFFSET off = attr->substr_offsets[i];
        MD_SIZE sz = attr->substr_offsets[i + 1] - off;
        if (type == MD_TEXT_NULLCHAR) {
            append_utf8_codepoint_raw(out, 0xFFFD);
        } else if (type == MD_TEXT_ENTITY) {
            decode_entity_into(out, attr->text + off, sz, 0);
        } else {
            buf_append(out, attr->text + off, sz);
        }
    }
}

static void render_attribute_escaped(SuttoBuf *out, const MD_ATTRIBUTE *attr) {
    if (attr == NULL || attr->text == NULL || attr->size == 0) return;
    for (int i = 0; attr->substr_offsets[i] < attr->size; i++) {
        MD_TEXTTYPE type = attr->substr_types[i];
        MD_OFFSET off = attr->substr_offsets[i];
        MD_SIZE sz = attr->substr_offsets[i + 1] - off;
        if (type == MD_TEXT_NULLCHAR) {
            append_utf8_codepoint_escaped(out, 0xFFFD);
        } else if (type == MD_TEXT_ENTITY) {
            decode_entity_into(out, attr->text + off, sz, 1);
        } else {
            buf_append_escaped_html(out, attr->text + off, sz);
        }
    }
}

static int is_safe_http_or_fragment_href(const char *href, size_t len) {
    size_t i = 0;
    while (i < len && (unsigned char)href[i] <= 0x20) i++;
    if (i >= len) return 0;

    size_t rem = len - i;
    if (href[i] == '#' && rem > 1) return 1;
    if (rem >= 7 && strncasecmp(href + i, "http://", 7) == 0) return 1;
    if (rem >= 8 && strncasecmp(href + i, "https://", 8) == 0) return 1;
    return 0;
}

static int href_has_uri_scheme(const char *href, size_t len) {
    size_t i = 0;
    while (i < len && (unsigned char)href[i] <= 0x20) i++;
    for (; i < len; i++) {
        char c = href[i];
        if (c == ':') return 1;
        if (c == '/' || c == '?' || c == '#') return 0;
    }
    return 0;
}

typedef struct {
    uint32_t byte_start;
    uint32_t utf16_start;
} SuttoLineEntry;

typedef struct {
    SuttoLineEntry *lines;
    size_t line_count;
    size_t line_cap;
    const char *input;
    size_t input_len;
} SuttoLineIndex;

static int line_index_push(SuttoLineIndex *idx, uint32_t byte_start, uint32_t utf16_start) {
    if (idx->line_count >= idx->line_cap) {
        size_t next = idx->line_cap == 0 ? 64 : idx->line_cap * 2;
        if (next < idx->line_cap || next > SIZE_MAX / sizeof(SuttoLineEntry)) {
            return -1;
        }
        SuttoLineEntry *grown = (SuttoLineEntry *)realloc(idx->lines, next * sizeof(SuttoLineEntry));
        if (grown == NULL) {
            return -1;
        }
        idx->lines = grown;
        idx->line_cap = next;
    }
    idx->lines[idx->line_count].byte_start = byte_start;
    idx->lines[idx->line_count].utf16_start = utf16_start;
    idx->line_count++;
    return 0;
}

static int line_index_build(SuttoLineIndex *idx, const char *data, size_t len) {
    memset(idx, 0, sizeof(*idx));
    idx->input = data;
    idx->input_len = len;
    if (line_index_push(idx, 0, 0) != 0) {
        return -1;
    }

    uint32_t utf16 = 0;
    size_t i = 0;
    while (i < len) {
        unsigned char c = (unsigned char)data[i];
        if (c == '\r') {
            utf16 += 1;
            i += 1;
            if (i < len && data[i] == '\n') {
                utf16 += 1;
                i += 1;
            }
            if (line_index_push(idx, (uint32_t)i, utf16) != 0) return -1;
        } else if (c == '\n') {
            utf16 += 1;
            i += 1;
            if (line_index_push(idx, (uint32_t)i, utf16) != 0) return -1;
        } else if (c < 0x80) {
            utf16 += 1;
            i += 1;
        } else if ((c & 0xE0) == 0xC0) {
            utf16 += 1;
            i += (i + 2 <= len) ? 2 : (len - i);
        } else if ((c & 0xF0) == 0xE0) {
            utf16 += 1;
            i += (i + 3 <= len) ? 3 : (len - i);
        } else if ((c & 0xF8) == 0xF0) {
            utf16 += 2;
            i += (i + 4 <= len) ? 4 : (len - i);
        } else {
            utf16 += 1;
            i += 1;
        }
    }
    return 0;
}

static void line_index_free(SuttoLineIndex *idx) {
    free(idx->lines);
    idx->lines = NULL;
    idx->line_count = 0;
    idx->line_cap = 0;
}

static void line_index_lookup(const SuttoLineIndex *idx, uint32_t byte_off, uint32_t *out_line, uint32_t *out_utf16) {
    if (byte_off > idx->input_len) byte_off = (uint32_t)idx->input_len;
    if (idx->line_count == 0) {
        *out_line = 0;
        *out_utf16 = 0;
        return;
    }

    size_t lo = 0;
    size_t hi = idx->line_count;
    while (lo + 1 < hi) {
        size_t mid = lo + (hi - lo) / 2;
        if (idx->lines[mid].byte_start <= byte_off) {
            lo = mid;
        } else {
            hi = mid;
        }
    }

    *out_line = (uint32_t)lo;
    uint32_t utf16 = idx->lines[lo].utf16_start;
    size_t i = idx->lines[lo].byte_start;
    while (i < byte_off) {
        unsigned char c = (unsigned char)idx->input[i];
        if (c < 0x80) {
            utf16 += 1;
            i += 1;
        } else if ((c & 0xE0) == 0xC0) {
            utf16 += 1;
            i += (i + 2 <= byte_off) ? 2 : (byte_off - i);
        } else if ((c & 0xF0) == 0xE0) {
            utf16 += 1;
            i += (i + 3 <= byte_off) ? 3 : (byte_off - i);
        } else if ((c & 0xF8) == 0xF0) {
            utf16 += 2;
            i += (i + 4 <= byte_off) ? 4 : (byte_off - i);
        } else {
            utf16 += 1;
            i += 1;
        }
    }
    *out_utf16 = utf16;
}

static uint64_t fnv1a_hash(uint32_t kind, uint32_t flags, const char *data, size_t len) {
    uint64_t h = 14695981039346656037ULL;
    h ^= (uint64_t)kind;
    h *= 1099511628211ULL;
    h ^= (uint64_t)flags;
    h *= 1099511628211ULL;
    for (size_t i = 0; i < len; i++) {
        h ^= (uint8_t)data[i];
        h *= 1099511628211ULL;
    }
    return h;
}

typedef struct {
    SuttoBlockKind kind;
    uint32_t src_byte_start;
    uint32_t src_byte_end;
    uint32_t flags;
    size_t html_offset;
    size_t html_len;
} SuttoPendingBlock;

typedef struct {
    SuttoBuf arena;
    SuttoRenderedBlock *blocks;
} SuttoResultStorage;

#define SUTTO_MAX_LINK_DEPTH 32

typedef struct {
    char *key;
    uint64_t hash;
    unsigned next_suffix;
} SuttoSlugSlot;

typedef struct {
    SuttoSlugSlot *slots;
    size_t cap;
    size_t count;
} SuttoSlugMap;

typedef struct {
    unsigned int *ref_ids;
    size_t count;
    size_t cap;
} SuttoFootnoteRefList;

typedef struct {
    uint32_t options;
    SuttoLineIndex line_index;
    SuttoBuf arena;
    SuttoPendingBlock *pending;
    size_t pending_count;
    size_t pending_cap;

    int block_depth;
    int top_active;
    SuttoPendingBlock cur_top;

    uint32_t last_span_beg;
    uint32_t last_span_end;
    int has_last_span;

    int image_depth;
    SuttoBuf image_alt;
    SuttoBuf image_src;

    uint8_t link_safe_stack[SUTTO_MAX_LINK_DEPTH];
    int link_depth;

    int in_heading;
    unsigned heading_level;
    size_t heading_inner_start;
    SuttoBuf heading_text;
    SuttoSlugMap emitted_slugs;
    SuttoSlugMap base_slugs;

    int in_code_block;
    int code_is_math;
    int code_is_mermaid;
    int code_is_markmap;
    SuttoBuf code_raw;

    int in_footnote_section;
    uint32_t input_utf8_len;
    SuttoFootnoteRefList *fn_refs;
    size_t fn_refs_cap;

    uint32_t doc_flags;
    int oom;
} SuttoRenderCtx;

static void fn_refs_free(SuttoRenderCtx *r) {
    if (r->fn_refs != NULL) {
        for (size_t i = 0; i < r->fn_refs_cap; i++) {
            free(r->fn_refs[i].ref_ids);
        }
        free(r->fn_refs);
        r->fn_refs = NULL;
        r->fn_refs_cap = 0;
    }
}

static void fn_refs_record(SuttoRenderCtx *r, unsigned int fn_id, unsigned int ref_id) {
    if (r->oom || fn_id == 0) return;
    size_t idx = (size_t)fn_id;
    if (idx >= r->fn_refs_cap) {
        size_t next_cap = r->fn_refs_cap == 0 ? 16 : r->fn_refs_cap;
        while (next_cap <= idx) {
            if (next_cap > SIZE_MAX / 2 / sizeof(SuttoFootnoteRefList)) {
                r->oom = 1;
                return;
            }
            next_cap *= 2;
        }
        SuttoFootnoteRefList *grown = (SuttoFootnoteRefList *)realloc(
            r->fn_refs,
            next_cap * sizeof(SuttoFootnoteRefList)
        );
        if (grown == NULL) {
            r->oom = 1;
            return;
        }
        memset(grown + r->fn_refs_cap, 0, (next_cap - r->fn_refs_cap) * sizeof(SuttoFootnoteRefList));
        r->fn_refs = grown;
        r->fn_refs_cap = next_cap;
    }
    SuttoFootnoteRefList *list = &r->fn_refs[idx];
    if (list->count >= 256) return;
    if (list->count == list->cap) {
        size_t next_cap = list->cap == 0 ? 4 : list->cap * 2;
        unsigned int *grown = (unsigned int *)realloc(list->ref_ids, next_cap * sizeof(unsigned int));
        if (grown == NULL) {
            r->oom = 1;
            return;
        }
        list->ref_ids = grown;
        list->cap = next_cap;
    }
    list->ref_ids[list->count++] = ref_id;
}

static void slug_map_free(SuttoSlugMap *m) {
    if (m->slots != NULL) {
        for (size_t i = 0; i < m->cap; i++) {
            free(m->slots[i].key);
        }
        free(m->slots);
        m->slots = NULL;
        m->cap = 0;
        m->count = 0;
    }
}

static void slugs_free(SuttoRenderCtx *r) {
    slug_map_free(&r->emitted_slugs);
    slug_map_free(&r->base_slugs);
}

static int slug_map_grow(SuttoSlugMap *m, size_t new_cap) {
    if (new_cap == 0 || new_cap > SIZE_MAX / sizeof(SuttoSlugSlot)) return -1;
    SuttoSlugSlot *next = (SuttoSlugSlot *)calloc(new_cap, sizeof(SuttoSlugSlot));
    if (next == NULL) return -1;
    size_t mask = new_cap - 1;
    for (size_t i = 0; i < m->cap; i++) {
        if (m->slots[i].key != NULL) {
            size_t idx = (size_t)(m->slots[i].hash & mask);
            while (next[idx].key != NULL) {
                idx = (idx + 1) & mask;
            }
            next[idx] = m->slots[i];
        }
    }
    free(m->slots);
    m->slots = next;
    m->cap = new_cap;
    return 0;
}

static SuttoSlugSlot *slug_map_find(const SuttoSlugMap *m, const char *key, uint64_t hash) {
    if (m->cap == 0 || m->slots == NULL) return NULL;
    size_t mask = m->cap - 1;
    size_t idx = (size_t)(hash & mask);
    while (m->slots[idx].key != NULL) {
        if (m->slots[idx].hash == hash && strcmp(m->slots[idx].key, key) == 0) {
            return &m->slots[idx];
        }
        idx = (idx + 1) & mask;
    }
    return NULL;
}

static SuttoSlugSlot *slug_map_insert(SuttoSlugMap *m, const char *key, size_t len, uint64_t hash, unsigned initial_suffix) {
    if (m->cap == 0 || (m->count + 1) * 10 >= m->cap * 7) {
        size_t next_cap = m->cap == 0 ? 32 : m->cap * 2;
        if (next_cap < m->cap || slug_map_grow(m, next_cap) != 0) {
            return NULL;
        }
    }
    size_t mask = m->cap - 1;
    size_t idx = (size_t)(hash & mask);
    while (m->slots[idx].key != NULL) {
        if (m->slots[idx].hash == hash && strcmp(m->slots[idx].key, key) == 0) {
            return &m->slots[idx];
        }
        idx = (idx + 1) & mask;
    }
    char *copy = (char *)malloc(len + 1);
    if (copy == NULL) return NULL;
    memcpy(copy, key, len);
    copy[len] = '\0';
    m->slots[idx].key = copy;
    m->slots[idx].hash = hash;
    m->slots[idx].next_suffix = initial_suffix;
    m->count++;
    return &m->slots[idx];
}

static int is_all_ascii_digits(const char *s, size_t len) {
    if (len == 0) return 0;
    for (size_t i = 0; i < len; i++) {
        if (s[i] < '0' || s[i] > '9') return 0;
    }
    return 1;
}

static int is_reserved_footnote_slug(const char *candidate, size_t len) {
    /* Reserve sutto-fn-<digits> and sutto-fnref-<digits>-<digits> so heading slugs never collide. */
    if (len > 9 && memcmp(candidate, "sutto-fn-", 9) == 0) {
        return is_all_ascii_digits(candidate + 9, len - 9);
    }
    if (len > 12 && memcmp(candidate, "sutto-fnref-", 12) == 0) {
        const char *rest = candidate + 12;
        size_t rest_len = len - 12;
        const char *dash = (const char *)memchr(rest, '-', rest_len);
        if (dash == NULL) return 0;
        size_t first_len = (size_t)(dash - rest);
        size_t second_len = rest_len - first_len - 1;
        return is_all_ascii_digits(rest, first_len) && is_all_ascii_digits(dash + 1, second_len);
    }
    return 0;
}

static int slug_is_taken(const SuttoRenderCtx *r, const char *candidate, size_t len) {
    if (len == 10 && memcmp(candidate, "sutto-root", 10) == 0) {
        return 1;
    }
    if (is_reserved_footnote_slug(candidate, len)) {
        return 1;
    }
    uint64_t h = fnv1a_hash(0, 0, candidate, len);
    return slug_map_find(&r->emitted_slugs, candidate, h) != NULL;
}

static void build_unique_slug(SuttoRenderCtx *r, const char *raw, size_t len, SuttoBuf *out) {
    SuttoBuf base;
    buf_init(&base, len + 16);
    if (base.oom) {
        r->oom = 1;
        return;
    }
    int prev_was_dash = 0;
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)raw[i];
        if (c >= 'A' && c <= 'Z') {
            char lc = (char)(c - 'A' + 'a');
            buf_append(&base, &lc, 1);
            prev_was_dash = 0;
        } else if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_') {
            char ch = (char)c;
            buf_append(&base, &ch, 1);
            prev_was_dash = 0;
        } else if (c == ' ' || c == '\t' || c == '-') {
            if (base.len > 0 && !prev_was_dash) {
                buf_append(&base, "-", 1);
                prev_was_dash = 1;
            }
        } else if (c >= 0x80) {
            char ch = (char)c;
            buf_append(&base, &ch, 1);
            prev_was_dash = 0;
        }
    }
    while (base.len > 0 && base.data[base.len - 1] == '-') {
        base.len--;
        base.data[base.len] = '\0';
    }
    if (base.oom || base.len == 0) {
        if (base.oom) r->oom = 1;
        buf_free(&base);
        return;
    }

    uint64_t base_hash = fnv1a_hash(0, 0, base.data, base.len);
    SuttoSlugSlot *base_entry = slug_map_find(&r->base_slugs, base.data, base_hash);

    SuttoBuf candidate;
    buf_init(&candidate, base.len + 24);
    if (candidate.oom) {
        r->oom = 1;
        buf_free(&base);
        return;
    }

    unsigned dup_index = 1;
    if (base_entry == NULL && !slug_is_taken(r, base.data, base.len)) {
        buf_append(&candidate, base.data, base.len);
        if (slug_map_insert(&r->base_slugs, base.data, base.len, base_hash, 1) == NULL) {
            r->oom = 1;
        }
    } else {
        if (base_entry == NULL) {
            base_entry = slug_map_insert(&r->base_slugs, base.data, base.len, base_hash, 1);
            if (base_entry == NULL) {
                r->oom = 1;
                buf_free(&candidate);
                buf_free(&base);
                return;
            }
        }
        dup_index = base_entry->next_suffix;
        for (;;) {
            candidate.len = 0;
            candidate.data[0] = '\0';
            buf_append(&candidate, base.data, base.len);
            char suffix[24];
            snprintf(suffix, sizeof(suffix), "-%u", dup_index);
            buf_append_cstr(&candidate, suffix);
            dup_index++;
            if (candidate.oom || !slug_is_taken(r, candidate.data, candidate.len)) {
                break;
            }
        }
        base_entry->next_suffix = dup_index;
    }

    if (candidate.oom || r->oom) {
        r->oom = 1;
        buf_free(&candidate);
        buf_free(&base);
        return;
    }

    uint64_t cand_hash = fnv1a_hash(0, 0, candidate.data, candidate.len);
    if (slug_map_insert(&r->emitted_slugs, candidate.data, candidate.len, cand_hash, 0) == NULL) {
        r->oom = 1;
    } else {
        buf_append(out, candidate.data, candidate.len);
    }
    buf_free(&candidate);
    buf_free(&base);
}

static SuttoBlockKind map_top_block_kind(MD_BLOCKTYPE type) {
    switch (type) {
        case MD_BLOCK_P: return SUTTO_BLOCK_PARAGRAPH;
        case MD_BLOCK_H: return SUTTO_BLOCK_HEADING;
        case MD_BLOCK_CODE: return SUTTO_BLOCK_CODE;
        case MD_BLOCK_QUOTE: return SUTTO_BLOCK_QUOTE;
        case MD_BLOCK_UL:
        case MD_BLOCK_OL: return SUTTO_BLOCK_LIST;
        case MD_BLOCK_TABLE: return SUTTO_BLOCK_TABLE;
        case MD_BLOCK_HR: return SUTTO_BLOCK_HR;
        case MD_BLOCK_ADMONITION: return SUTTO_BLOCK_ALERT;
        case MD_BLOCK_FOOTNOTE_DEF_SECTION: return SUTTO_BLOCK_FOOTNOTE_SECTION;
        default: return SUTTO_BLOCK_OTHER;
    }
}

static int is_container_block(MD_BLOCKTYPE type) {
    return type == MD_BLOCK_QUOTE || type == MD_BLOCK_ADMONITION ||
           type == MD_BLOCK_UL || type == MD_BLOCK_OL || type == MD_BLOCK_LI ||
           type == MD_BLOCK_FOOTNOTE_DEF_SECTION || type == MD_BLOCK_FOOTNOTE_DEF;
}

static void on_block_span(MD_BLOCKTYPE type, MD_OFFSET beg, MD_OFFSET end, int is_closer, void *userdata) {
    SuttoRenderCtx *r = (SuttoRenderCtx *)userdata;
    if (type == MD_BLOCK_DOC) return;
    if (r->in_footnote_section) return;
    r->last_span_beg = beg;
    r->last_span_end = end;
    r->has_last_span = 1;

    if (r->top_active) {
        if (is_closer && is_container_block(type)) {
            return;
        }
        if (!is_closer && beg < r->cur_top.src_byte_start) {
            r->cur_top.src_byte_start = beg;
        }
        if (end > r->cur_top.src_byte_end) {
            r->cur_top.src_byte_end = end;
        }
    }
}

static void finish_top_block(SuttoRenderCtx *r) {
    if (!r->top_active) return;
    r->cur_top.html_len = r->arena.len - r->cur_top.html_offset;
    buf_append(&r->arena, "\0", 1);

    if (r->pending_count >= r->pending_cap) {
        size_t next = r->pending_cap == 0 ? 32 : r->pending_cap * 2;
        if (next < r->pending_cap || next > SIZE_MAX / sizeof(SuttoPendingBlock)) {
            r->oom = 1;
            r->top_active = 0;
            return;
        }
        SuttoPendingBlock *p = (SuttoPendingBlock *)realloc(r->pending, next * sizeof(SuttoPendingBlock));
        if (p == NULL) {
            r->oom = 1;
            r->top_active = 0;
            return;
        }
        r->pending = p;
        r->pending_cap = next;
    }
    r->pending[r->pending_count++] = r->cur_top;
    r->doc_flags |= r->cur_top.flags;
    r->top_active = 0;
}

static int is_code_lang(const MD_ATTRIBUTE *lang, const char *target) {
    if (lang == NULL || lang->text == NULL || lang->size == 0) return 0;
    size_t tlen = strlen(target);
    if (lang->size != tlen) return 0;
    return strncasecmp(lang->text, target, tlen) == 0;
}

static int check_ctx_oom(SuttoRenderCtx *r) {
    if (r->oom || r->arena.oom || r->image_alt.oom || r->image_src.oom || r->code_raw.oom || r->heading_text.oom) {
        r->oom = 1;
        return -1;
    }
    return 0;
}

static int on_enter_block(MD_BLOCKTYPE type, void *detail, void *userdata) {
    SuttoRenderCtx *r = (SuttoRenderCtx *)userdata;
    if (type == MD_BLOCK_DOC) return 0;

    r->block_depth++;
    if (r->block_depth == 1) {
        memset(&r->cur_top, 0, sizeof(r->cur_top));
        r->cur_top.kind = map_top_block_kind(type);
        if (type == MD_BLOCK_FOOTNOTE_DEF_SECTION) {
            r->in_footnote_section = 1;
            r->cur_top.src_byte_start = r->input_utf8_len;
            r->cur_top.src_byte_end = r->input_utf8_len;
        } else {
            r->cur_top.src_byte_start = r->has_last_span ? r->last_span_beg : 0;
            r->cur_top.src_byte_end = r->has_last_span ? r->last_span_end : r->cur_top.src_byte_start;
        }
        r->cur_top.html_offset = r->arena.len;
        r->top_active = 1;
    }

    switch (type) {
        case MD_BLOCK_P:
            buf_append_cstr(&r->arena, "<p>");
            break;
        case MD_BLOCK_H: {
            const MD_BLOCK_H_DETAIL *d = (const MD_BLOCK_H_DETAIL *)detail;
            r->heading_level = (d && d->level >= 1 && d->level <= 6) ? d->level : 1;
            r->in_heading = 1;
            r->heading_text.len = 0;
            r->heading_inner_start = r->arena.len;
            break;
        }
        case MD_BLOCK_QUOTE:
            buf_append_cstr(&r->arena, "<blockquote>");
            break;
        case MD_BLOCK_ADMONITION: {
            const MD_BLOCK_ADMONITION_DETAIL *d = (const MD_BLOCK_ADMONITION_DETAIL *)detail;
            r->cur_top.flags |= SUTTO_BLOCK_FLAG_HAS_ALERT;
            SuttoBuf type_buf;
            buf_init(&type_buf, 16);
            if (d) decode_attribute_plain(&type_buf, &d->type);
            if (type_buf.oom) {
                r->oom = 1;
                buf_free(&type_buf);
                return -1;
            }
            const char *tstr = type_buf.len > 0 ? type_buf.data : "note";
            const char *label = "Note";
            if (strcasecmp(tstr, "tip") == 0) label = "Tip";
            else if (strcasecmp(tstr, "important") == 0) label = "Important";
            else if (strcasecmp(tstr, "warning") == 0) label = "Warning";
            else if (strcasecmp(tstr, "caution") == 0) label = "Caution";

            buf_append_cstr(&r->arena, "<div class=\"sutto-alert sutto-alert-");
            buf_append_escaped_html(&r->arena, tstr, strlen(tstr));
            buf_append_cstr(&r->arena, "\"><div class=\"sutto-alert-title\">");
            buf_append_cstr(&r->arena, label);
            buf_append_cstr(&r->arena, "</div>");
            buf_free(&type_buf);
            break;
        }
        case MD_BLOCK_UL:
            buf_append_cstr(&r->arena, "<ul>");
            break;
        case MD_BLOCK_OL: {
            const MD_BLOCK_OL_DETAIL *d = (const MD_BLOCK_OL_DETAIL *)detail;
            if (d && d->start != 1) {
                char tag[32];
                snprintf(tag, sizeof(tag), "<ol start=\"%u\">", d->start);
                buf_append_cstr(&r->arena, tag);
            } else {
                buf_append_cstr(&r->arena, "<ol>");
            }
            break;
        }
        case MD_BLOCK_LI: {
            const MD_BLOCK_LI_DETAIL *d = (const MD_BLOCK_LI_DETAIL *)detail;
            if (d && d->is_task) {
                uint32_t block_line = 0, block_utf16 = 0;
                uint32_t task_line = 0, task_utf16 = 0;
                line_index_lookup(&r->line_index, r->cur_top.src_byte_start, &block_line, &block_utf16);
                line_index_lookup(&r->line_index, d->task_mark_offset, &task_line, &task_utf16);
                buf_append_cstr(&r->arena, "<li class=\"task-list-item\"><input type=\"checkbox\" disabled");
                if (task_utf16 >= block_utf16) {
                    char attr[48];
                    snprintf(attr, sizeof(attr), " data-task-rel-utf16=\"%u\"", task_utf16 - block_utf16);
                    buf_append_cstr(&r->arena, attr);
                }
                if (d->task_mark == 'x' || d->task_mark == 'X') {
                    buf_append_cstr(&r->arena, " checked");
                }
                buf_append_cstr(&r->arena, "> ");
            } else {
                buf_append_cstr(&r->arena, "<li>");
            }
            break;
        }
        case MD_BLOCK_HR:
            buf_append_cstr(&r->arena, "<hr>");
            break;
        case MD_BLOCK_CODE: {
            const MD_BLOCK_CODE_DETAIL *d = (const MD_BLOCK_CODE_DETAIL *)detail;
            r->in_code_block = 1;
            r->code_is_math = 0;
            r->code_is_mermaid = 0;
            r->code_is_markmap = 0;
            r->code_raw.len = 0;

            if (d && (r->options & SUTTO_OPT_TEX_MATH) && (d->fence_char == '$' || is_code_lang(&d->lang, "math"))) {
                r->code_is_math = 1;
                r->cur_top.flags |= SUTTO_BLOCK_FLAG_HAS_MATH;
                if (r->block_depth == 1) r->cur_top.kind = SUTTO_BLOCK_MATH;
                break;
            }
            if (d && (r->options & SUTTO_OPT_MERMAID) && is_code_lang(&d->lang, "mermaid")) {
                r->code_is_mermaid = 1;
                r->cur_top.flags |= SUTTO_BLOCK_FLAG_HAS_MERMAID;
                break;
            }
            if (d && (r->options & SUTTO_OPT_MARKMAP) && is_code_lang(&d->lang, "markmap")) {
                r->code_is_markmap = 1;
                r->cur_top.flags |= SUTTO_BLOCK_FLAG_HAS_MARKMAP;
                break;
            }

            buf_append_cstr(&r->arena, "<pre><code");
            if (d && d->lang.size > 0) {
                buf_append_cstr(&r->arena, " class=\"language-");
                render_attribute_escaped(&r->arena, &d->lang);
                buf_append_cstr(&r->arena, "\"");
            }
            buf_append_cstr(&r->arena, ">");
            break;
        }
        case MD_BLOCK_TABLE:
            buf_append_cstr(&r->arena, "<div class=\"sutto-table-wrap\"><table>");
            break;
        case MD_BLOCK_THEAD:
            buf_append_cstr(&r->arena, "<thead>");
            break;
        case MD_BLOCK_TBODY:
            buf_append_cstr(&r->arena, "<tbody>");
            break;
        case MD_BLOCK_TR:
            buf_append_cstr(&r->arena, "<tr>");
            break;
        case MD_BLOCK_TH:
        case MD_BLOCK_TD: {
            const MD_BLOCK_TD_DETAIL *d = (const MD_BLOCK_TD_DETAIL *)detail;
            buf_append_cstr(&r->arena, type == MD_BLOCK_TH ? "<th" : "<td");
            if (d) {
                switch (d->align) {
                    case MD_ALIGN_LEFT:   buf_append_cstr(&r->arena, " style=\"text-align:left\""); break;
                    case MD_ALIGN_CENTER: buf_append_cstr(&r->arena, " style=\"text-align:center\""); break;
                    case MD_ALIGN_RIGHT:  buf_append_cstr(&r->arena, " style=\"text-align:right\""); break;
                    default: break;
                }
            }
            buf_append_cstr(&r->arena, ">");
            break;
        }
        case MD_BLOCK_FOOTNOTE_DEF_SECTION:
            buf_append_cstr(&r->arena, "<section class=\"sutto-footnotes\" role=\"doc-endnotes\"><hr><ol>");
            break;
        case MD_BLOCK_FOOTNOTE_DEF: {
            const MD_BLOCK_FOOTNOTE_DEF_DETAIL *d = (const MD_BLOCK_FOOTNOTE_DEF_DETAIL *)detail;
            char tag[64];
            snprintf(tag, sizeof(tag), "<li id=\"sutto-fn-%u\" class=\"sutto-footnote-item\">", d ? d->id : 0);
            buf_append_cstr(&r->arena, tag);
            break;
        }
        default:
            break;
    }
    return check_ctx_oom(r);
}

static int on_leave_block(MD_BLOCKTYPE type, void *detail, void *userdata) {
    SuttoRenderCtx *r = (SuttoRenderCtx *)userdata;
    if (type == MD_BLOCK_DOC) return 0;

    switch (type) {
        case MD_BLOCK_P:
            buf_append_cstr(&r->arena, "</p>");
            break;
        case MD_BLOCK_H: {
            unsigned lvl = (r->heading_level >= 1 && r->heading_level <= 6) ? r->heading_level : 1;
            SuttoBuf slug;
            buf_init(&slug, 32);
            if (r->heading_text.len > 0) {
                build_unique_slug(r, r->heading_text.data, r->heading_text.len, &slug);
            }
            SuttoBuf open_tag;
            buf_init(&open_tag, slug.len + 24);
            char head_prefix[12];
            snprintf(head_prefix, sizeof(head_prefix), "<h%u", lvl);
            buf_append_cstr(&open_tag, head_prefix);
            if (!slug.oom && slug.len > 0) {
                buf_append_cstr(&open_tag, " id=\"");
                buf_append_escaped_html(&open_tag, slug.data, slug.len);
                buf_append_cstr(&open_tag, "\"");
            }
            buf_append_cstr(&open_tag, ">");

            if (!open_tag.oom && !slug.oom && buf_reserve(&r->arena, open_tag.len + 8) == 0) {
                size_t inner_len = r->arena.len - r->heading_inner_start;
                memmove(
                    r->arena.data + r->heading_inner_start + open_tag.len,
                    r->arena.data + r->heading_inner_start,
                    inner_len
                );
                memcpy(r->arena.data + r->heading_inner_start, open_tag.data, open_tag.len);
                r->arena.len += open_tag.len;
                r->arena.data[r->arena.len] = '\0';
            } else {
                r->oom = 1;
            }
            buf_free(&open_tag);
            buf_free(&slug);

            char close_tag[12];
            snprintf(close_tag, sizeof(close_tag), "</h%u>", lvl);
            buf_append_cstr(&r->arena, close_tag);
            r->in_heading = 0;
            r->heading_text.len = 0;
            break;
        }
        case MD_BLOCK_QUOTE:
            buf_append_cstr(&r->arena, "</blockquote>");
            break;
        case MD_BLOCK_ADMONITION:
            buf_append_cstr(&r->arena, "</div>");
            break;
        case MD_BLOCK_UL:
            buf_append_cstr(&r->arena, "</ul>");
            break;
        case MD_BLOCK_OL:
            buf_append_cstr(&r->arena, "</ol>");
            break;
        case MD_BLOCK_LI:
            buf_append_cstr(&r->arena, "</li>");
            break;
        case MD_BLOCK_CODE:
            if (r->code_is_math) {
                buf_append_cstr(&r->arena, "<div class=\"sutto-math-block\" data-math-display=\"true\"><pre class=\"sutto-math-source\"><code>");
                buf_append_escaped_html(&r->arena, r->code_raw.data ? r->code_raw.data : "", r->code_raw.len);
                buf_append_cstr(&r->arena, "</code></pre></div>");
            } else if (r->code_is_mermaid) {
                buf_append_cstr(&r->arena, "<div class=\"sutto-mermaid-block\"><pre class=\"sutto-mermaid-source\"><code class=\"language-mermaid\">");
                buf_append_escaped_html(&r->arena, r->code_raw.data ? r->code_raw.data : "", r->code_raw.len);
                buf_append_cstr(&r->arena, "</code></pre></div>");
            } else if (r->code_is_markmap) {
                buf_append_cstr(&r->arena, "<div class=\"sutto-markmap-block\"><pre class=\"sutto-markmap-source\"><code class=\"language-markmap\">");
                buf_append_escaped_html(&r->arena, r->code_raw.data ? r->code_raw.data : "", r->code_raw.len);
                buf_append_cstr(&r->arena, "</code></pre></div>");
            } else {
                buf_append_cstr(&r->arena, "</code></pre>");
            }
            r->in_code_block = 0;
            r->code_is_math = 0;
            r->code_is_mermaid = 0;
            r->code_is_markmap = 0;
            r->code_raw.len = 0;
            break;
        case MD_BLOCK_TABLE:
            buf_append_cstr(&r->arena, "</table></div>");
            break;
        case MD_BLOCK_THEAD:
            buf_append_cstr(&r->arena, "</thead>");
            break;
        case MD_BLOCK_TBODY:
            buf_append_cstr(&r->arena, "</tbody>");
            break;
        case MD_BLOCK_TR:
            buf_append_cstr(&r->arena, "</tr>");
            break;
        case MD_BLOCK_TH:
            buf_append_cstr(&r->arena, "</th>");
            break;
        case MD_BLOCK_TD:
            buf_append_cstr(&r->arena, "</td>");
            break;
        case MD_BLOCK_FOOTNOTE_DEF: {
            const MD_BLOCK_FOOTNOTE_DEF_DETAIL *d = (const MD_BLOCK_FOOTNOTE_DEF_DETAIL *)detail;
            if (d && d->id > 0 && (size_t)d->id < r->fn_refs_cap) {
                const SuttoFootnoteRefList *list = &r->fn_refs[d->id];
                if (list->count > 0) {
                    buf_append_cstr(&r->arena, "<span class=\"sutto-footnote-backrefs\">");
                    for (size_t k = 0; k < list->count; k++) {
                        unsigned int rid = list->ref_ids[k];
                        char link[256];
                        if (list->count > 1) {
                            snprintf(
                                link,
                                sizeof(link),
                                " <a href=\"#sutto-fnref-%u-%u\" class=\"sutto-footnote-backref\" data-fn-id=\"%u\" data-fn-occ=\"%u\" aria-label=\"Back to reference %u (%u)\">&#8617;</a>",
                                d->id,
                                rid,
                                d->id,
                                (unsigned int)(k + 1),
                                d->id,
                                (unsigned int)(k + 1)
                            );
                        } else {
                            snprintf(
                                link,
                                sizeof(link),
                                " <a href=\"#sutto-fnref-%u-%u\" class=\"sutto-footnote-backref\" data-fn-id=\"%u\" aria-label=\"Back to reference %u\">&#8617;</a>",
                                d->id,
                                rid,
                                d->id,
                                d->id
                            );
                        }
                        buf_append_cstr(&r->arena, link);
                    }
                    buf_append_cstr(&r->arena, "</span>");
                }
            }
            buf_append_cstr(&r->arena, "</li>");
            break;
        }
        case MD_BLOCK_FOOTNOTE_DEF_SECTION:
            buf_append_cstr(&r->arena, "</ol></section>");
            r->in_footnote_section = 0;
            break;
        default:
            break;
    }

    if (r->block_depth == 1) {
        finish_top_block(r);
    }
    if (r->block_depth > 0) r->block_depth--;
    return check_ctx_oom(r);
}

static int on_enter_span(MD_SPANTYPE type, void *detail, void *userdata) {
    SuttoRenderCtx *r = (SuttoRenderCtx *)userdata;
    if (r->image_depth > 0) {
        if (type == MD_SPAN_IMG) r->image_depth++;
        return 0;
    }

    switch (type) {
        case MD_SPAN_EM:
            buf_append_cstr(&r->arena, "<em>");
            break;
        case MD_SPAN_STRONG:
            buf_append_cstr(&r->arena, "<strong>");
            break;
        case MD_SPAN_DEL:
            buf_append_cstr(&r->arena, "<del>");
            break;
        case MD_SPAN_CODE:
            buf_append_cstr(&r->arena, "<code>");
            break;
        case MD_SPAN_A: {
            const MD_SPAN_A_DETAIL *d = (const MD_SPAN_A_DETAIL *)detail;
            SuttoBuf href_decoded;
            buf_init(&href_decoded, 64);
            if (d) decode_attribute_plain(&href_decoded, &d->href);
            if (href_decoded.oom) {
                r->oom = 1;
                buf_free(&href_decoded);
                return -1;
            }
            int safe = (href_decoded.len > 0 && is_safe_http_or_fragment_href(href_decoded.data, href_decoded.len)) ? 1 : 0;
            if (r->link_depth < SUTTO_MAX_LINK_DEPTH) {
                r->link_safe_stack[r->link_depth] = (uint8_t)safe;
            }
            r->link_depth++;

            if (safe) {
                buf_append_cstr(&r->arena, "<a href=\"");
                buf_append_escaped_html(&r->arena, href_decoded.data, href_decoded.len);
                buf_append_cstr(&r->arena, "\"");
                if (d && d->title.size > 0) {
                    buf_append_cstr(&r->arena, " title=\"");
                    render_attribute_escaped(&r->arena, &d->title);
                    buf_append_cstr(&r->arena, "\"");
                }
                buf_append_cstr(&r->arena, " rel=\"noopener noreferrer\">");
            } else {
                buf_append_cstr(&r->arena, "<span class=\"sutto-disabled-link\"");
                if (href_decoded.len > 0 && !href_has_uri_scheme(href_decoded.data, href_decoded.len)) {
                    r->cur_top.flags |= SUTTO_BLOCK_FLAG_HAS_MEDIA;
                    buf_append_cstr(&r->arena, " data-local-href=\"");
                    buf_append_escaped_html(&r->arena, href_decoded.data, href_decoded.len);
                    buf_append_cstr(&r->arena, "\"");
                }
                buf_append_cstr(&r->arena, ">");
            }
            buf_free(&href_decoded);
            break;
        }
        case MD_SPAN_IMG: {
            const MD_SPAN_IMG_DETAIL *d = (const MD_SPAN_IMG_DETAIL *)detail;
            r->image_depth = 1;
            r->image_alt.len = 0;
            r->image_src.len = 0;
            if (d) render_attribute_escaped(&r->image_src, &d->src);
            break;
        }
        case MD_SPAN_LATEXMATH:
            r->cur_top.flags |= SUTTO_BLOCK_FLAG_HAS_MATH;
            buf_append_cstr(&r->arena, "<span class=\"sutto-math-inline\" data-math-display=\"false\">");
            break;
        case MD_SPAN_LATEXMATH_DISPLAY:
            r->cur_top.flags |= SUTTO_BLOCK_FLAG_HAS_MATH;
            buf_append_cstr(&r->arena, "<span class=\"sutto-math-display\" data-math-display=\"true\">");
            break;
        case MD_SPAN_FOOTNOTE_REF: {
            const MD_SPAN_FOOTNOTE_REF_DETAIL *d = (const MD_SPAN_FOOTNOTE_REF_DETAIL *)detail;
            if (d && d->id > 0) {
                unsigned int ref_id = d->ref_id > 0 ? d->ref_id : 1;
                fn_refs_record(r, d->id, ref_id);
                char ref_html[160];
                snprintf(
                    ref_html,
                    sizeof(ref_html),
                    "<sup id=\"sutto-fnref-%u-%u\" class=\"sutto-footnote-ref\"><a href=\"#sutto-fn-%u\">%u</a></sup>",
                    d->id,
                    ref_id,
                    d->id,
                    d->id
                );
                buf_append_cstr(&r->arena, ref_html);
            }
            break;
        }
        default:
            break;
    }
    return check_ctx_oom(r);
}

static int on_leave_span(MD_SPANTYPE type, void *detail, void *userdata) {
    (void)detail;
    SuttoRenderCtx *r = (SuttoRenderCtx *)userdata;
    if (r->image_depth > 0) {
        if (type == MD_SPAN_IMG) {
            r->image_depth--;
            if (r->image_depth == 0) {
                buf_append_cstr(&r->arena, "<span class=\"sutto-image-placeholder\"");
                if (r->image_src.len > 0) {
                    r->cur_top.flags |= SUTTO_BLOCK_FLAG_HAS_MEDIA;
                    buf_append_cstr(&r->arena, " data-media-src=\"");
                    buf_append(&r->arena, r->image_src.data, r->image_src.len);
                    buf_append_cstr(&r->arena, "\"");
                }
                buf_append_cstr(&r->arena, "><span class=\"sutto-image-badge\">Image</span>");
                if (r->image_alt.len > 0) {
                    buf_append_cstr(&r->arena, "<span class=\"sutto-image-alt\">");
                    buf_append(&r->arena, r->image_alt.data, r->image_alt.len);
                    buf_append_cstr(&r->arena, "</span>");
                }
                if (r->image_src.len > 0) {
                    buf_append_cstr(&r->arena, "<span class=\"sutto-image-src\">(");
                    buf_append(&r->arena, r->image_src.data, r->image_src.len);
                    buf_append_cstr(&r->arena, ")</span>");
                }
                buf_append_cstr(&r->arena, "</span>");
            }
        }
        return check_ctx_oom(r);
    }

    switch (type) {
        case MD_SPAN_EM:
            buf_append_cstr(&r->arena, "</em>");
            break;
        case MD_SPAN_STRONG:
            buf_append_cstr(&r->arena, "</strong>");
            break;
        case MD_SPAN_DEL:
            buf_append_cstr(&r->arena, "</del>");
            break;
        case MD_SPAN_CODE:
            buf_append_cstr(&r->arena, "</code>");
            break;
        case MD_SPAN_A: {
            int safe = 0;
            if (r->link_depth > 0) {
                r->link_depth--;
                if (r->link_depth < SUTTO_MAX_LINK_DEPTH) {
                    safe = r->link_safe_stack[r->link_depth];
                }
            }
            buf_append_cstr(&r->arena, safe ? "</a>" : "</span>");
            break;
        }
        case MD_SPAN_LATEXMATH:
        case MD_SPAN_LATEXMATH_DISPLAY:
            buf_append_cstr(&r->arena, "</span>");
            break;
        default:
            break;
    }
    return check_ctx_oom(r);
}

static int on_text(MD_TEXTTYPE type, const MD_CHAR *text, MD_SIZE size, void *userdata) {
    SuttoRenderCtx *r = (SuttoRenderCtx *)userdata;
    if (r->image_depth > 0) {
        if (type == MD_TEXT_ENTITY) {
            decode_entity_into(&r->image_alt, text, size, 1);
        } else if (type == MD_TEXT_NULLCHAR) {
            append_utf8_codepoint_escaped(&r->image_alt, 0xFFFD);
        } else if (type == MD_TEXT_BR || type == MD_TEXT_SOFTBR) {
            buf_append(&r->image_alt, " ", 1);
        } else {
            buf_append_escaped_html(&r->image_alt, text, size);
        }
        return check_ctx_oom(r);
    }

    if (r->in_code_block && (r->code_is_math || r->code_is_mermaid || r->code_is_markmap)) {
        buf_append(&r->code_raw, text, size);
        return check_ctx_oom(r);
    }

    if (r->in_heading) {
        if (type == MD_TEXT_ENTITY) {
            decode_entity_into(&r->heading_text, text, size, 0);
        } else if (type == MD_TEXT_BR || type == MD_TEXT_SOFTBR) {
            buf_append(&r->heading_text, " ", 1);
        } else if (type != MD_TEXT_NULLCHAR) {
            buf_append(&r->heading_text, text, size);
        }
    }

    switch (type) {
        case MD_TEXT_NULLCHAR:
            append_utf8_codepoint_escaped(&r->arena, 0xFFFD);
            break;
        case MD_TEXT_BR:
            buf_append_cstr(&r->arena, "<br>\n");
            break;
        case MD_TEXT_SOFTBR:
            buf_append(&r->arena, "\n", 1);
            break;
        case MD_TEXT_ENTITY:
            decode_entity_into(&r->arena, text, size, 1);
            break;
        case MD_TEXT_NORMAL:
        case MD_TEXT_CODE:
        case MD_TEXT_HTML:
        case MD_TEXT_LATEXMATH:
            buf_append_escaped_html(&r->arena, text, size);
            break;
    }
    return check_ctx_oom(r);
}

SuttoRenderResult sutto_md4c_render(const char *utf8_data, size_t utf8_len, uint32_t options) {
    SuttoRenderResult result;
    memset(&result, 0, sizeof(result));
    if (utf8_data == NULL || utf8_len == 0) {
        return result;
    }
    if (utf8_len > (size_t)UINT32_MAX) {
        result.status = -1;
        return result;
    }

    SuttoRenderCtx ctx;
    memset(&ctx, 0, sizeof(ctx));
    ctx.options = options;
    ctx.input_utf8_len = (uint32_t)utf8_len;
    if (line_index_build(&ctx.line_index, utf8_data, utf8_len) != 0) {
        line_index_free(&ctx.line_index);
        result.status = -1;
        return result;
    }

    size_t initial_arena = utf8_len <= (SIZE_MAX / 2 - 256) ? (utf8_len + (utf8_len / 2) + 256) : utf8_len;
    buf_init(&ctx.arena, initial_arena);
    buf_init(&ctx.image_alt, 64);
    buf_init(&ctx.image_src, 64);
    buf_init(&ctx.code_raw, 128);
    buf_init(&ctx.heading_text, 64);
    if (check_ctx_oom(&ctx) != 0) {
        line_index_free(&ctx.line_index);
        buf_free(&ctx.arena);
        buf_free(&ctx.image_alt);
        buf_free(&ctx.image_src);
        buf_free(&ctx.code_raw);
        buf_free(&ctx.heading_text);
        result.status = -1;
        return result;
    }

    MD_PARSER parser;
    memset(&parser, 0, sizeof(parser));
    parser.abi_version = 0;
    parser.flags = MD_FLAG_TABLES
                 | MD_FLAG_STRIKETHROUGH
                 | MD_FLAG_TASKLISTS
                 | MD_FLAG_NOHTML
                 | MD_FLAG_PERMISSIVEAUTOLINKS
                 | MD_FLAG_FOOTNOTES;
    if (options & SUTTO_OPT_GITHUB_ALERTS) {
        parser.flags |= MD_FLAG_ADMONITIONS;
    }
    if (options & SUTTO_OPT_TEX_MATH) {
        parser.flags |= MD_FLAG_LATEXMATHSPANS;
    }

    parser.enter_block = on_enter_block;
    parser.leave_block = on_leave_block;
    parser.enter_span = on_enter_span;
    parser.leave_span = on_leave_span;
    parser.text = on_text;

    int rc = md_parse_sutto(utf8_data, (MD_SIZE)utf8_len, &parser, on_block_span, &ctx);

    buf_free(&ctx.image_alt);
    buf_free(&ctx.image_src);
    buf_free(&ctx.code_raw);
    buf_free(&ctx.heading_text);
    slugs_free(&ctx);
    fn_refs_free(&ctx);

    if (rc != 0 || check_ctx_oom(&ctx) != 0) {
        line_index_free(&ctx.line_index);
        buf_free(&ctx.arena);
        free(ctx.pending);
        result.status = -1;
        return result;
    }

    SuttoResultStorage *storage = (SuttoResultStorage *)calloc(1, sizeof(SuttoResultStorage));
    SuttoRenderedBlock *blocks = NULL;
    if (ctx.pending_count > 0) {
        blocks = (SuttoRenderedBlock *)calloc(ctx.pending_count, sizeof(SuttoRenderedBlock));
    }
    if (storage == NULL || (ctx.pending_count > 0 && blocks == NULL)) {
        free(storage);
        free(blocks);
        line_index_free(&ctx.line_index);
        buf_free(&ctx.arena);
        free(ctx.pending);
        result.status = -1;
        return result;
    }

    for (size_t i = 0; i < ctx.pending_count; i++) {
        SuttoPendingBlock *pb = &ctx.pending[i];
        SuttoRenderedBlock *ob = &blocks[i];
        ob->kind = pb->kind;
        ob->src_byte_start = pb->src_byte_start;
        ob->src_byte_end = pb->src_byte_end >= pb->src_byte_start ? pb->src_byte_end : pb->src_byte_start;

        line_index_lookup(&ctx.line_index, ob->src_byte_start, &ob->line_start, &ob->utf16_start);
        uint32_t end_lookup_byte = ob->src_byte_end;
        if (end_lookup_byte > ob->src_byte_start) {
            uint32_t end_line = 0;
            uint32_t end_utf16 = 0;
            line_index_lookup(&ctx.line_index, end_lookup_byte, &end_line, &end_utf16);
            ob->utf16_end = end_utf16;
            uint32_t last_content_byte = end_lookup_byte - 1;
            while (last_content_byte > ob->src_byte_start &&
                   (utf8_data[last_content_byte] == '\n' || utf8_data[last_content_byte] == '\r')) {
                last_content_byte--;
            }
            uint32_t dummy_u16 = 0;
            line_index_lookup(&ctx.line_index, last_content_byte, &ob->line_end, &dummy_u16);
        } else {
            ob->line_end = ob->line_start;
            ob->utf16_end = ob->utf16_start;
        }

        const char *html_ptr = ctx.arena.data + pb->html_offset;
        ob->html = html_ptr;
        ob->html_len = pb->html_len;
        ob->flags = pb->flags;
        ob->content_hash = fnv1a_hash((uint32_t)pb->kind, pb->flags, html_ptr, pb->html_len);
    }

    storage->arena = ctx.arena;
    storage->blocks = blocks;

    line_index_free(&ctx.line_index);
    free(ctx.pending);

    result.blocks = blocks;
    result.block_count = ctx.pending_count;
    result.doc_flags = ctx.doc_flags;
    result.status = 0;
    result._storage = storage;
    return result;
}

void sutto_md4c_free(SuttoRenderResult *result) {
    if (result == NULL || result->_storage == NULL) {
        return;
    }
    SuttoResultStorage *storage = (SuttoResultStorage *)result->_storage;
    buf_free(&storage->arena);
    free(storage->blocks);
    free(storage);
    memset(result, 0, sizeof(*result));
}
