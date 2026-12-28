/* Include-style benchmark provider. The host supplies LPKeyRef, atomic_bool
 * locked, and CCRandomGenerateBytes before including this file.
 * One cipher context per benchmark worker. Initialize before issuing refs,
 * and revoke refs before freeing the context.
 */
#include <wolfssl/wolfcrypt/aes.h>
#include <wolfssl/wolfcrypt/error-crypt.h>
#include <limits.h>
#include <stddef.h>

static Aes bench_cipher;
static int bench_cipher_live;

static void bench_wipe(unsigned char *p, size_t n)
{
    volatile unsigned char *v = p;
    while (n--) *v++ = 0;
}

static void *bench_crypto_context(void)
{
    return &bench_cipher;
}

static int bench_crypto_init(const unsigned char *key)
{
    int rc = wc_AesInit(&bench_cipher, NULL, INVALID_DEVID);
    if (rc != 0) return rc;
    bench_cipher_live = 1;
    rc = wc_AesGcmSetKey(&bench_cipher, key, 32);
    if (rc != 0) {
        wc_AesFree(&bench_cipher);
        bench_cipher_live = 0;
    }
    return rc;
}

static void bench_crypto_free(void)
{
    if (bench_cipher_live) wc_AesFree(&bench_cipher);
    bench_cipher_live = 0;
    bench_wipe((unsigned char *)&bench_cipher, sizeof bench_cipher);
}

static int valid(const LPKeyRef *ref)
{
    return ref && ref->context == &bench_cipher &&
        bench_cipher_live && !atomic_load(&locked);
}

static int frame(const LPKeyRef *ref, unsigned char *wire,
                 unsigned char *plain, int seal, int n)
{
    int rc;
    if (!valid(ref) || !wire || !plain || n < 0) return -1;
    if (seal) {
        if (CCRandomGenerateBytes(wire + 16, 12)) return -1;
        rc = wc_AesGcmEncrypt(&bench_cipher, wire + 48, plain, (word32)n,
                             wire + 16, 12, wire + 32, 16, wire, 32);
        if (rc != 0) {
            bench_wipe(wire + 32, 16);
            bench_wipe(wire + 48, (size_t)n);
        }
    } else {
        rc = wc_AesGcmDecrypt(&bench_cipher, plain, wire + 48, (word32)n,
                             wire + 16, 12, wire + 32, 16, wire, 32);
        if (rc != 0) {
            bench_wipe(plain, (size_t)n);
            if (rc == AES_GCM_AUTH_E) return 1;
        }
    }
    return rc == 0 ? 0 : -1;
}
