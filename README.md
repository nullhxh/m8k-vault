# m8k Vault

iPhone app that opens and makes gocryptfs vaults, with the keys staying on your phone.

## Features

- **Three places**: inside the app, any Files provider folder (iCloud Drive, On My iPhone, ...), or a WebDAV server.
- **Make or add**: create a new vault, or add an existing folder made with `gocryptfs -init`.
- **Browse**: open, share / save, rename, delete; import files or up to 50 photos and videos at once.
- **Lock**: one tap drops the keys. Server passwords live in the Keychain.

## Vault format

- gocryptfs config version 2, scrypt key derivation
- AES-GCM file content, EME encrypted names, per-directory IV
- supported flags: HKDF, GCMIV128, DirIV, EMENames, LongNames, Raw64
- not supported: PlaintextNames, AESSIV, FIDO2, XChaCha20Poly1305

Vaults made here open with desktop `gocryptfs` and the other way round.

## Build

GitHub Actions builds an unsigned `m8k-vault.ipa` on every push (`build.sh`, no Xcode project).

    gh workflow run build.yml -f runner=macos-26
    gh run watch
    gh run download -n m8k-vault-ipa

Locally on macOS with Xcode: `sh build.sh`, output in `build/`.

## Install

Sideload with iloader (Import IPA) or SideStore. Free Apple ID: 3 apps, 7 day signing.

## Layout

    Sources/            Swift app (main.swift model, views.swift UI, vault.swift,
                        crypto.swift gocryptfs crypto, stores.swift app / files / WebDAV)
    Assets.xcassets/    app icon (light, dark, tinted)
    Fonts/              bundled fonts + OFL.txt
    Info.plist          app manifest
    build.sh            swiftc + actool -> build/m8k-vault.ipa
    .github/workflows/  CI build

## Credits

- Vault format: gocryptfs (Jakob Unterwurzacher, MIT).
- Fonts: Space Mono (SIL OFL 1.1), Font Awesome 6 Free Solid (SIL OFL 1.1).

## License

MIT, see [LICENSE](LICENSE). Bundled fonts keep their own license (SIL OFL 1.1, see [Fonts/OFL.txt](Fonts/OFL.txt)).
