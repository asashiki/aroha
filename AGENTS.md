# Aroha (`aroha.win`) — AI Agent Context & Handoff Entry

Read in this order before proposing architecture or writing code:

1. **[docs/VISION_AND_BOUNDARIES.md](docs/VISION_AND_BOUNDARIES.md)** — product vision, the 5 core capabilities, built-in modules, anti-goals.
2. **[docs/handoff/PHASE2_M1_STATUS.md](docs/handoff/PHASE2_M1_STATUS.md)** — what is built (SwiftPM app + `aroha` CLI), how to build/run, verified results, pitfalls.
3. **[docs/APPLE_NATIVE_CHECK.md](docs/APPLE_NATIVE_CHECK.md)** — Apple's own frame interpolation / super-resolution / denoise APIs and what Aroha should use. **Frame interpolation goes through Apple's VideoToolbox frame processors, not RIFE.**
4. Background only: `docs/surveys/` (phase-1 survey: library/cache/identity hub/subtitles, shader encyclopedia).

Rules (2026-12-05):
- Do **not** study, copy, or reference Tigerest Theater (its UI or internals). Shaders currently borrowed from its local install are to be re-downloaded from their own open-source repos.
- Before choosing any media technique, first check what Apple ships (SDK headers + developer docs), then third-party options.
- Every step must end with something the owner can open and see; performance investigation is time-boxed.
- Credentials only in Keychain; perf tests only on AC power (`pmset -g batt`); never start playback while the screen is locked; work on branches + PRs, never push to main.
