# Contributing to WhySignage Player

Thank you for contributing to **WhySignage Player**!

## 1. Mandatory Contributor License Agreement (CLA)

Before any Pull Request can be merged, **every external contributor must sign the WhySignage [Contributor License Agreement (`CLA.md`)](https://github.com/whysignage/whysignage-core/blob/main/CLA.md)** via **CLA Assistant** directly on the Pull Request.

## 2. Guidelines & Verification

1. Create a descriptive branch from `main` (`feat/...`, `fix/...`).
2. Ensure static analysis and tests pass cleanly:
   ```bash
   flutter pub get
   flutter analyze
   flutter test
   ```
3. Maintain **Store-Safe sandbox compliance** (never download or execute native binary code at runtime).
4. Keep cryptographic verification (Ed25519 / X25519 / SHA-256) and deterministic epoch sync vectors aligned with [`whysignage-core/pkg`](https://github.com/whysignage/whysignage-core).
5. Use **Conventional Commits** (`feat:`, `fix:`, `docs:`, `refactor:`, `test:`, `chore:`) and respect [`CODE_OF_CONDUCT.md`](./CODE_OF_CONDUCT.md) and [`TRADEMARK.md`](./TRADEMARK.md).
6. For security issues, **do not** open a public issue — follow [`SECURITY.md`](./SECURITY.md).
