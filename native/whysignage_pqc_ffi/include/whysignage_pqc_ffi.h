#ifndef WHYSIGNAGE_PQC_FFI_H
#define WHYSIGNAGE_PQC_FFI_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define WS_ED25519_PK_LEN 32
#define WS_ED25519_SEED_LEN 32
#define WS_ED25519_SIG_LEN 64
#define WS_MLDSA65_PK_LEN 1952
#define WS_MLDSA65_SEED_LEN 32
#define WS_MLDSA65_SIG_LEN 3309

#define WS_HYBRID_PK_LEN (WS_ED25519_PK_LEN + WS_MLDSA65_PK_LEN)
#define WS_HYBRID_SK_LEN (WS_ED25519_SEED_LEN + WS_MLDSA65_SEED_LEN)
#define WS_HYBRID_SIG_LEN (WS_ED25519_SIG_LEN + WS_MLDSA65_SIG_LEN)

int32_t ws_pqc_keygen(uint8_t* out_pk, size_t out_pk_len, uint8_t* out_sk, size_t out_sk_len);

int32_t ws_pqc_keygen_from_seeds(
    const uint8_t* sk_seed64,
    size_t sk_seed_len,
    uint8_t* out_pk,
    size_t out_pk_len);

int32_t ws_pqc_sign_hybrid(
    const uint8_t* sk,
    size_t sk_len,
    const uint8_t* ctx,
    size_t ctx_len,
    const uint8_t* msg,
    size_t msg_len,
    uint8_t** out_sig,
    size_t* out_sig_len);

int32_t ws_pqc_verify_hybrid(
    const uint8_t* pk,
    size_t pk_len,
    const uint8_t* ctx,
    size_t ctx_len,
    const uint8_t* msg,
    size_t msg_len,
    const uint8_t* sig,
    size_t sig_len);

void ws_pqc_free(uint8_t* ptr, size_t len);

#ifdef __cplusplus
}
#endif

#endif
