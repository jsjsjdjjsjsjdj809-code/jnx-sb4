# JNX SB4 — STATUS

## v0.1 (2026-12-12)
- Backend live: https://jnx-sb4-api.web.zaka.live (PocketBase rules-enforced licensing)
- Collections: licenses (auth), jnx_devices, jnx_catalog, jnx_events
- Verified: admin login, key create, user login, device bind, catalog read, revoke blocks catalog
- iOS: two targets (JNXSb4, JNXSb4Admin), XcodeGen project, pattern-based patch engine, backups
- CI: .github/workflows/build.yml (macos-14, unsigned IPAs, accepts source zip upload)

## Known limits
- Memory-level patches (aim/ESP) need jailbreak/exploit provider — not implemented, documented
- Stock-iOS container access falls back to Files-imported GameData folder
- Vendor .dmod/.3105 asset decryption: key not recovered (AES-GCM + signature, key inside binary)

## 2026-12-11 22:20 — build blocker identified
- GitHub Actions cancels `macos-14` / `macos-15` jobs instantly for this account (account created 2026-12-11, brand new).
- `macos-13` jobs stay queued and never start (~30 min).
- ubuntu runners work fine -> the repository and workflow are valid; it is a macOS-entitlement issue on the account.
- Workaround shipped: web client (PWA) at https://jnx-sb4-app.web.zaka.live using the same license keys.
- When the account is older (a few days) or has a payment method added, `Build IPA` will produce both unsigned IPAs.
