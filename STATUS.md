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
