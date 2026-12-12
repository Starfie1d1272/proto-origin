#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct { uint8_t *data; size_t len; } POBuffer;
void po_free(POBuffer buffer);
POBuffer po_argon2id(const uint8_t *password, size_t len, const uint8_t salt[16]);
POBuffer po_record(const uint8_t key[32], const char *vault, const char *context,
                   const uint8_t *data, size_t len, bool encrypt);
POBuffer po_box(const uint8_t key[32], const uint8_t *data, size_t len, bool encrypt);
