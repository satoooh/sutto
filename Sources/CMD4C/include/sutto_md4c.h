#ifndef SUTTO_MD4C_H
#define SUTTO_MD4C_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    SUTTO_BLOCK_PARAGRAPH = 0,
    SUTTO_BLOCK_HEADING = 1,
    SUTTO_BLOCK_CODE = 2,
    SUTTO_BLOCK_QUOTE = 3,
    SUTTO_BLOCK_LIST = 4,
    SUTTO_BLOCK_TABLE = 5,
    SUTTO_BLOCK_HR = 6,
    SUTTO_BLOCK_ALERT = 7,
    SUTTO_BLOCK_MATH = 8,
    SUTTO_BLOCK_OTHER = 9,
    SUTTO_BLOCK_FOOTNOTE_SECTION = 10
} SuttoBlockKind;

typedef enum {
    SUTTO_OPT_NONE = 0,
    SUTTO_OPT_GITHUB_ALERTS = 1 << 0,
    SUTTO_OPT_TEX_MATH = 1 << 1,
    SUTTO_OPT_MERMAID = 1 << 2,
    SUTTO_OPT_MARKMAP = 1 << 3
} SuttoRenderOptions;

typedef enum {
    SUTTO_BLOCK_FLAG_NONE = 0,
    SUTTO_BLOCK_FLAG_HAS_MATH = 1 << 0,
    SUTTO_BLOCK_FLAG_HAS_MERMAID = 1 << 1,
    SUTTO_BLOCK_FLAG_HAS_ALERT = 1 << 2,
    SUTTO_BLOCK_FLAG_HAS_MEDIA = 1 << 3,
    SUTTO_BLOCK_FLAG_HAS_MARKMAP = 1 << 4
} SuttoBlockFlags;

typedef struct {
    SuttoBlockKind kind;
    uint32_t src_byte_start;
    uint32_t src_byte_end;
    uint32_t line_start;
    uint32_t line_end;
    uint32_t utf16_start;
    uint32_t utf16_end;
    uint64_t content_hash;
    uint32_t flags;
    /* Distance to a preceding block with identical raw HTML, or zero. */
    uint32_t html_backref;
    const char *html;
    size_t html_len;
} SuttoRenderedBlock;

typedef struct {
    SuttoRenderedBlock *blocks;
    size_t block_count;
    uint32_t doc_flags;
    int status;
    void *_storage;
} SuttoRenderResult;

SuttoRenderResult sutto_md4c_render(const char *utf8_data, size_t utf8_len, uint32_t options);
void sutto_md4c_free(SuttoRenderResult *result);

#ifdef __cplusplus
}
#endif

#endif
