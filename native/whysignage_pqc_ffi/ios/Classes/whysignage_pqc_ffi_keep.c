#include <stddef.h>
#include <stdint.h>

extern int32_t ws_pqc_keygen(uint8_t* out_pk, size_t out_pk_len, uint8_t* out_sk, size_t out_sk_len);
extern int32_t ws_pqc_keygen_from_seeds(const uint8_t* sk_seed64, size_t sk_seed_len, uint8_t* out_pk, size_t out_pk_len);
extern int32_t ws_pqc_sign_hybrid(const uint8_t* sk, size_t sk_len, const uint8_t* ctx, size_t ctx_len, const uint8_t* msg, size_t msg_len, uint8_t** out_sig, size_t* out_sig_len);
extern int32_t ws_pqc_verify_hybrid(const uint8_t* pk, size_t pk_len, const uint8_t* ctx, size_t ctx_len, const uint8_t* msg, size_t msg_len, const uint8_t* sig, size_t sig_len);
extern void ws_pqc_free(uint8_t* ptr, size_t len);

// Forces the Apple linker to retain all 5 Rust PQC FFI C-ABI symbols for dart:ffi DynamicLibrary.process().
__attribute__((used, visibility("default")))
const void* ws_pqc_ffi_force_keep(void) {
  static const void* const symbols[] = {
      (const void*)&ws_pqc_keygen,
      (const void*)&ws_pqc_keygen_from_seeds,
      (const void*)&ws_pqc_sign_hybrid,
      (const void*)&ws_pqc_verify_hybrid,
      (const void*)&ws_pqc_free,
  };
  return (const void*)symbols;
}
