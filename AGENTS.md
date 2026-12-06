# Aroha (`aroha.win`) — AI Agent Context & Handoff Entry

Aroha is a macOS-only player: `apple/` (SwiftUI/AppKit app, target `Aroha`) over the Kotlin core in `shared/`, built as described in [README.md](README.md#build). There is no Android, iOS, tvOS, Windows or Linux build — don't add one.

Read before proposing architecture:

1. **[docs/VISION_AND_BOUNDARIES.md](docs/VISION_AND_BOUNDARIES.md)** — product vision, core capabilities, built-in modules, anti-goals.
2. **[docs/APPLE_NATIVE_CHECK.md](docs/APPLE_NATIVE_CHECK.md)** — Apple's frame interpolation / super-resolution / denoise APIs. **Frame interpolation goes through Apple's VideoToolbox frame processors, not RIFE.**
3. Background only: `docs/handoff/` (pre-rebuild SwiftPM prototype, kept on `archive/pre-plezy-main`) and `docs/surveys/`.

Rules:
- Credentials only in a per-user 0600 file (`~/Library/Application Support/Aroha/credentials`) or the Keychain — never in the repo or output.
- No outside service registrations from upstream (tracker IDs, relays, Discord, update feeds, crash reporting): Aroha's own or none.
- Keep replies short.
