# Security Policy — WhySignage Player

## Supported Versions

| Version | Supported |
| :--- | :--- |
| `v2.x` (`main`) | Yes |
| `< v2.0` | No |

## Reporting a Vulnerability

**Do NOT open a public GitHub issue for security vulnerabilities.**

Report vulnerabilities privately via:

1. **GitHub Private Vulnerability Reporting** (**Security → Advisories → Report a vulnerability**)
2. **Email:** **[security@whysignage.com](mailto:security@whysignage.com)**

### Scope of Particular Interest

- Bypass of Pre-Playback SHA-256 Integrity Gate or quarantine logic
- Spoofing or allowlist bypass on `whysignage://` deeplinks or WebView JS bridge
- Ed25519 manifest signature or Zero-Trust Relay (`X25519` + `ChaCha20-Poly1305`) verification flaws
- SSRF bridge bypass or local supervisor helper token exposure
- Privacy/GDPR leaks in local Edge AI or HID sensor pipelines

We acknowledge reports within **48 hours** and coordinate disclosure up to **90 days**.
