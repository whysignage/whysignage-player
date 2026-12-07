use core::slice;
use ed25519_dalek::{Signature as EdSig, Signer as _, SigningKey, Verifier as _, VerifyingKey};
use fips204::ml_dsa_65;
use fips204::traits::{KeyGen as _, SerDes as _, Signer as _, Verifier as _};
use rand_core::{OsRng, RngCore as _};
use zeroize::{Zeroize as _, Zeroizing};

pub const ED25519_PK_LEN: usize = 32;
pub const ED25519_SEED_LEN: usize = 32;
pub const ED25519_SIG_LEN: usize = 64;
pub const MLDSA65_PK_LEN: usize = 1952;
pub const MLDSA65_SEED_LEN: usize = 32;
pub const MLDSA65_SIG_LEN: usize = 3309;

pub const HYBRID_PK_LEN: usize = ED25519_PK_LEN + MLDSA65_PK_LEN; // 1984
pub const HYBRID_SK_LEN: usize = ED25519_SEED_LEN + MLDSA65_SEED_LEN; // 64
pub const HYBRID_SIG_LEN: usize = ED25519_SIG_LEN + MLDSA65_SIG_LEN; // 3373

fn build_ed25519_domain_msg(ctx: &[u8], msg: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(ctx.len() + 1 + msg.len());
    out.extend_from_slice(ctx);
    out.push(0x00);
    out.extend_from_slice(msg);
    out
}

/// Generates a hybrid Ed25519 + ML-DSA-65 keypair.
/// `out_pk` must be at least 1984 bytes; `out_sk` stores the 64-byte hybrid seed (32B ed_seed || 32B mldsa_seed).
#[no_mangle]
pub unsafe extern "C" fn ws_pqc_keygen(
    out_pk: *mut u8,
    out_pk_len: usize,
    out_sk: *mut u8,
    out_sk_len: usize,
) -> i32 {
    if out_pk.is_null()
        || out_sk.is_null()
        || out_pk_len < HYBRID_PK_LEN
        || out_sk_len < HYBRID_SK_LEN
    {
        return -1;
    }
    let mut seed = Zeroizing::new([0u8; HYBRID_SK_LEN]);
    OsRng.fill_bytes(&mut seed[..]);

    let rc = ws_pqc_keygen_from_seeds(seed.as_ptr(), seed.len(), out_pk, out_pk_len);
    if rc != 0 {
        return rc;
    }
    let sk_slice = unsafe { slice::from_raw_parts_mut(out_sk, HYBRID_SK_LEN) };
    sk_slice.copy_from_slice(&seed[..]);
    0
}

/// Deterministically derives the 1984-byte hybrid public key from a 64-byte hybrid seed.
#[no_mangle]
pub unsafe extern "C" fn ws_pqc_keygen_from_seeds(
    sk_seed64: *const u8,
    sk_seed_len: usize,
    out_pk: *mut u8,
    out_pk_len: usize,
) -> i32 {
    if sk_seed64.is_null()
        || out_pk.is_null()
        || sk_seed_len != HYBRID_SK_LEN
        || out_pk_len < HYBRID_PK_LEN
    {
        return -1;
    }
    let seed = unsafe { slice::from_raw_parts(sk_seed64, HYBRID_SK_LEN) };
    let mut ed_seed = Zeroizing::new([0u8; 32]);
    let mut ml_seed = Zeroizing::new([0u8; 32]);
    ed_seed.copy_from_slice(&seed[..32]);
    ml_seed.copy_from_slice(&seed[32..64]);

    let ed_sk = SigningKey::from_bytes(&ed_seed);
    let ed_pk = ed_sk.verifying_key();
    let (ml_pk, _ml_sk) = ml_dsa_65::KG::keygen_from_seed(&ml_seed);

    let pk_slice = unsafe { slice::from_raw_parts_mut(out_pk, HYBRID_PK_LEN) };
    pk_slice[..ED25519_PK_LEN].copy_from_slice(ed_pk.as_bytes());
    pk_slice[ED25519_PK_LEN..].copy_from_slice(&ml_pk.into_bytes());
    0
}

/// Signs `msg` with context separation `ctx` under both Ed25519 and FIPS 204 ML-DSA-65.
/// Caller must release `*out_sig` via `ws_pqc_free(*out_sig, *out_sig_len)`.
#[no_mangle]
pub unsafe extern "C" fn ws_pqc_sign_hybrid(
    sk: *const u8,
    sk_len: usize,
    ctx: *const u8,
    ctx_len: usize,
    msg: *const u8,
    msg_len: usize,
    out_sig: *mut *mut u8,
    out_sig_len: *mut usize,
) -> i32 {
    if sk.is_null()
        || ctx.is_null()
        || msg.is_null()
        || out_sig.is_null()
        || out_sig_len.is_null()
        || sk_len != HYBRID_SK_LEN
        || ctx_len > 255
    {
        return -1;
    }
    let seed = unsafe { slice::from_raw_parts(sk, HYBRID_SK_LEN) };
    let ctx_bytes = unsafe { slice::from_raw_parts(ctx, ctx_len) };
    let msg_bytes = unsafe { slice::from_raw_parts(msg, msg_len) };

    let mut ed_seed = Zeroizing::new([0u8; 32]);
    let mut ml_seed = Zeroizing::new([0u8; 32]);
    ed_seed.copy_from_slice(&seed[..32]);
    ml_seed.copy_from_slice(&seed[32..64]);

    let ed_sk = SigningKey::from_bytes(&ed_seed);
    let ed_msg = build_ed25519_domain_msg(ctx_bytes, msg_bytes);
    let ed_sig = ed_sk.sign(&ed_msg);

    let (_ml_pk, ml_sk) = ml_dsa_65::KG::keygen_from_seed(&ml_seed);
    let ml_sig = match ml_sk.try_sign(msg_bytes, ctx_bytes) {
        Ok(s) => s,
        Err(_) => return -2,
    };

    let mut combined = Vec::with_capacity(HYBRID_SIG_LEN);
    combined.extend_from_slice(&ed_sig.to_bytes());
    combined.extend_from_slice(&ml_sig);

    let mut boxed = combined.into_boxed_slice();
    let ptr = boxed.as_mut_ptr();
    let len = boxed.len();
    core::mem::forget(boxed);

    unsafe {
        *out_sig = ptr;
        *out_sig_len = len;
    }
    0
}

/// Verifies BOTH Ed25519 AND FIPS 204 ML-DSA-65 signatures over `msg` with `ctx`.
/// Returns `1` if and only if BOTH algorithms succeed, `0` if invalid, or `< 0` on malformed pointer/length inputs.
#[no_mangle]
pub unsafe extern "C" fn ws_pqc_verify_hybrid(
    pk: *const u8,
    pk_len: usize,
    ctx: *const u8,
    ctx_len: usize,
    msg: *const u8,
    msg_len: usize,
    sig: *const u8,
    sig_len: usize,
) -> i32 {
    if pk.is_null()
        || ctx.is_null()
        || msg.is_null()
        || sig.is_null()
        || pk_len != HYBRID_PK_LEN
        || sig_len != HYBRID_SIG_LEN
        || ctx_len > 255
    {
        return -1;
    }
    let pk_bytes = unsafe { slice::from_raw_parts(pk, HYBRID_PK_LEN) };
    let ctx_bytes = unsafe { slice::from_raw_parts(ctx, ctx_len) };
    let msg_bytes = unsafe { slice::from_raw_parts(msg, msg_len) };
    let sig_bytes = unsafe { slice::from_raw_parts(sig, HYBRID_SIG_LEN) };

    let Ok(ed_pk_arr): Result<[u8; 32], _> = pk_bytes[..ED25519_PK_LEN].try_into() else {
        return 0;
    };
    let Ok(ed_pk) = VerifyingKey::from_bytes(&ed_pk_arr) else {
        return 0;
    };
    let Ok(ml_pk_arr): Result<[u8; MLDSA65_PK_LEN], _> = pk_bytes[ED25519_PK_LEN..].try_into() else {
        return 0;
    };
    let Ok(ml_pk) = ml_dsa_65::PublicKey::try_from_bytes(ml_pk_arr) else {
        return 0;
    };

    let Ok(ed_sig_arr): Result<[u8; 64], _> = sig_bytes[..ED25519_SIG_LEN].try_into() else {
        return 0;
    };
    let ed_sig = EdSig::from_bytes(&ed_sig_arr);
    let Ok(ml_sig_arr): Result<[u8; MLDSA65_SIG_LEN], _> = sig_bytes[ED25519_SIG_LEN..].try_into() else {
        return 0;
    };

    let ed_msg = build_ed25519_domain_msg(ctx_bytes, msg_bytes);
    let ed_ok = ed_pk.verify(&ed_msg, &ed_sig).is_ok();
    let ml_ok = ml_pk.verify(msg_bytes, &ml_sig_arr, ctx_bytes);
    if ed_ok && ml_ok {
        1
    } else {
        0
    }
}

/// Zeroes and frees memory allocated by `ws_pqc_sign_hybrid`.
#[no_mangle]
pub unsafe extern "C" fn ws_pqc_free(ptr: *mut u8, len: usize) {
    if ptr.is_null() || len == 0 {
        return;
    }
    let slice_mut = unsafe { slice::from_raw_parts_mut(ptr, len) };
    slice_mut.zeroize();
    let _ = unsafe { Box::from_raw(core::ptr::slice_from_raw_parts_mut(ptr, len)) };
}

#[cfg(test)]
mod tests {
    use super::*;
    use base64ct::{Base64UrlUnpadded, Encoding};
    use serde::Deserialize;
    use sha2::{Digest, Sha384};

    #[derive(Deserialize)]
    struct VectorsDoc {
        server_public_bundle: Bundle,
        server_ed25519_seed_b64u: String,
        server_mldsa65_seed_b64u: String,
        valid_envelopes: Vec<ValidVec>,
        negative_cases: Vec<NegVec>,
    }

    #[derive(Deserialize)]
    struct Bundle {
        ed25519_pub_b64u: String,
        mldsa65_pub_b64u: String,
    }

    #[derive(Deserialize)]
    struct ValidVec {
        domain_ctx: String,
        payload_utf8: String,
        signing_input_utf8: String,
        envelope: EnvelopeVec,
    }

    #[derive(Deserialize)]
    struct NegVec {
        name: String,
        envelope: Option<EnvelopeVec>,
    }

    #[derive(Deserialize)]
    struct EnvelopeVec {
        crypto_profile: String,
        domain_ctx: String,
        key_id: String,
        sequence_number: u64,
        issued_at_utc: String,
        expires_at_utc: String,
        payload_b64u: String,
        signatures: SigsVec,
    }

    #[derive(Deserialize)]
    struct SigsVec {
        ed25519_b64u: String,
        mldsa65_b64u: String,
    }

    #[test]
    fn golden_vectors_cross_language_rust_ffi() {
        let raw = std::fs::read_to_string("../../test/fixtures/crypto-test-vectors-v2.json")
            .expect("missing golden vectors json");
        let doc: VectorsDoc = serde_json::from_str(&raw).expect("parse golden json");

        let srv_ed_pk = Base64UrlUnpadded::decode_vec(&doc.server_public_bundle.ed25519_pub_b64u).unwrap();
        let srv_ml_pk = Base64UrlUnpadded::decode_vec(&doc.server_public_bundle.mldsa65_pub_b64u).unwrap();
        let mut combined_pk = Vec::with_capacity(HYBRID_PK_LEN);
        combined_pk.extend_from_slice(&srv_ed_pk);
        combined_pk.extend_from_slice(&srv_ml_pk);
        assert_eq!(combined_pk.len(), HYBRID_PK_LEN);

        // Verify seed -> public key matches Go byte-for-byte
        let ed_seed = Base64UrlUnpadded::decode_vec(&doc.server_ed25519_seed_b64u).unwrap();
        let ml_seed = Base64UrlUnpadded::decode_vec(&doc.server_mldsa65_seed_b64u).unwrap();
        let mut sk_seed64 = [0u8; HYBRID_SK_LEN];
        sk_seed64[..32].copy_from_slice(&ed_seed);
        sk_seed64[32..64].copy_from_slice(&ml_seed);
        let mut derived_pk = [0u8; HYBRID_PK_LEN];
        let krc = unsafe {
            ws_pqc_keygen_from_seeds(
                sk_seed64.as_ptr(),
                sk_seed64.len(),
                derived_pk.as_mut_ptr(),
                derived_pk.len(),
            )
        };
        assert_eq!(krc, 0);
        assert_eq!(derived_pk.as_slice(), combined_pk.as_slice());

        for v in &doc.valid_envelopes {
            let payload_raw = Base64UrlUnpadded::decode_vec(&v.envelope.payload_b64u).unwrap();
            assert_eq!(String::from_utf8(payload_raw.clone()).unwrap(), v.payload_utf8);
            let h = hex::encode(Sha384::digest(&payload_raw));
            let sin = format!(
                "v2|{}|{}|{}|{}|{}|{}|{}",
                v.envelope.crypto_profile,
                v.envelope.domain_ctx,
                v.envelope.key_id,
                v.envelope.sequence_number,
                v.envelope.issued_at_utc,
                v.envelope.expires_at_utc,
                h
            );
            assert_eq!(sin, v.signing_input_utf8);

            let sig_ed = Base64UrlUnpadded::decode_vec(&v.envelope.signatures.ed25519_b64u).unwrap();
            let sig_ml = Base64UrlUnpadded::decode_vec(&v.envelope.signatures.mldsa65_b64u).unwrap();
            let mut combined_sig = Vec::with_capacity(HYBRID_SIG_LEN);
            combined_sig.extend_from_slice(&sig_ed);
            combined_sig.extend_from_slice(&sig_ml);

            let rc = unsafe {
                ws_pqc_verify_hybrid(
                    combined_pk.as_ptr(),
                    combined_pk.len(),
                    v.domain_ctx.as_ptr(),
                    v.domain_ctx.len(),
                    sin.as_ptr(),
                    sin.len(),
                    combined_sig.as_ptr(),
                    combined_sig.len(),
                )
            };
            assert_eq!(rc, 1, "valid vector {} failed Rust FFI verification", v.domain_ctx);

            // Also roundtrip sign & verify from seed
            let mut out_sig: *mut u8 = core::ptr::null_mut();
            let mut out_len: usize = 0;
            let s_rc = unsafe {
                ws_pqc_sign_hybrid(
                    sk_seed64.as_ptr(),
                    sk_seed64.len(),
                    v.domain_ctx.as_ptr(),
                    v.domain_ctx.len(),
                    sin.as_ptr(),
                    sin.len(),
                    &mut out_sig,
                    &mut out_len,
                )
            };
            assert_eq!(s_rc, 0);
            assert_eq!(out_len, HYBRID_SIG_LEN);
            let v_rc = unsafe {
                ws_pqc_verify_hybrid(
                    combined_pk.as_ptr(),
                    combined_pk.len(),
                    v.domain_ctx.as_ptr(),
                    v.domain_ctx.len(),
                    sin.as_ptr(),
                    sin.len(),
                    out_sig,
                    out_len,
                )
            };
            assert_eq!(v_rc, 1);
            unsafe { ws_pqc_free(out_sig, out_len) };
        }

        // Negative signature/context checks (cases 1 & 2)
        for nc in &doc.negative_cases {
            if nc.name == "1_corrupt_ed25519_sig" || nc.name == "2_corrupt_mldsa65_sig" {
                let env = nc.envelope.as_ref().unwrap();
                let payload_raw = Base64UrlUnpadded::decode_vec(&env.payload_b64u).unwrap();
                let h = hex::encode(Sha384::digest(&payload_raw));
                let sin = format!(
                    "v2|{}|{}|{}|{}|{}|{}|{}",
                    env.crypto_profile, env.domain_ctx, env.key_id, env.sequence_number, env.issued_at_utc, env.expires_at_utc, h
                );
                let mut combined_sig = Vec::new();
                combined_sig.extend_from_slice(&Base64UrlUnpadded::decode_vec(&env.signatures.ed25519_b64u).unwrap());
                combined_sig.extend_from_slice(&Base64UrlUnpadded::decode_vec(&env.signatures.mldsa65_b64u).unwrap());
                let rc = unsafe {
                    ws_pqc_verify_hybrid(
                        combined_pk.as_ptr(),
                        combined_pk.len(),
                        env.domain_ctx.as_ptr(),
                        env.domain_ctx.len(),
                        sin.as_ptr(),
                        sin.len(),
                        combined_sig.as_ptr(),
                        combined_sig.len(),
                    )
                };
                assert_ne!(rc, 1, "negative case {} must fail verification", nc.name);
            }
        }
    }
}
