#ifndef LP_WOLFCRYPT_BENCHMARK_SETTINGS_H
#define LP_WOLFCRYPT_BENCHMARK_SETTINGS_H

/* Software AES-GCM only. Retain the NuttX recipe's small-stack setting. */
#define WOLFCRYPT_ONLY
#define SINGLE_THREADED
#define WOLFSSL_SMALL_STACK
#define HAVE_AESGCM
#define WC_NO_RNG
#define NO_FILESYSTEM
#define NO_RSA
#define NO_DH
#define NO_DSA
#define NO_DES3
#define NO_MD4
#define NO_MD5
#define NO_SHA
#define NO_SHA256
#define NO_HMAC
#define NO_PWDBASED

#endif
