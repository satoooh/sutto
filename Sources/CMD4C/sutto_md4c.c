#include "sutto_md4c.h"
#include "md4c.h"
#include <stdlib.h>
#include <string.h>

SuttoRenderResult sutto_md4c_render(const char *utf8_data, size_t utf8_len, uint32_t options) {
    (void)utf8_data;
    (void)utf8_len;
    (void)options;
    SuttoRenderResult result;
    memset(&result, 0, sizeof(result));
    return result;
}

void sutto_md4c_free(SuttoRenderResult *result) {
    if (result == NULL) {
        return;
    }
    free(result->_storage);
    memset(result, 0, sizeof(*result));
}
