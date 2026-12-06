# Aroha (`aroha.win`)

> **Aroha** — An anime & media player for macOS (Apple Silicon): SwiftUI/AppKit over a Kotlin core, playing through libmpv. macOS only; licensed under **GPL-3.0**.

- **Website**: [https://aroha.win](https://aroha.win)
- **Repository**: [https://github.com/asashiki/aroha](https://github.com/asashiki/aroha)
- **License**: [GNU General Public License v3.0](LICENSE)

---

## Key Capabilities (macOS Apple Silicon)

- **Emby Multi-Server & Bounded Smart Cache**: Fast multi-server library browsing with disk-cached watching & series indexes (`~/Library/Application Support/Aroha/`) and tuned Nuke thumbnail decompression for smooth poster scrolling.
- **Anime4K / ArtCNN Quality Chain**: Simplified per-anime quality presets (`自动` / `原画` / `老片柔化` / `动漫修复` / `纯净放大`) running on `mpv` (`gpu-next` / Metal + VideoToolbox), plus a guard that disables real-time interpolation on `>1080p` / HDR streams.
- **Apple VideoToolbox 48fps & Offline Pre-Interpolation**:
  - Custom `vf_vtinterp` mpv filter (`aroha/mpv/9001-aroha-vf-vtinterp.patch`) using Apple `VTFrameProcessor` with Y+CbCr scene-cut detection to prevent transition flashes.
  - Offline pre-interpolation (`ArohaPreInterp`, 48/60fps hardware HEVC + audio/subtitle remux) with a bounded LRU cache under `~/Library/Caches/Aroha/PreInterp/`.
- **dandanplay Danmaku & Bangumi Sync**: Native danmaku overlay (`弹弹play`), Bangumi watching sync, and a Magpie-inspired modular sidebar (`Modules`).
- **Player & Screenshot UX**: Non-blocking async A/V sync, unified dark frosted popovers, full subtitle styling (`大小` / `位置` / `描边` / `颜色` / `字体`), OP/ED skip prompt cancel (`×`) & auto-skip toggle, and native screenshot capture (`⌘⇧S`) with preview HUD and optional CoreGraphics watermark (`~/Pictures/Aroha/`).

---

## Repository Layout & Docs

- `apple/` — the macOS app, SwiftUI + AppKit (`apple/Plezy/AppKit/Aroha/` for Aroha modules & player integrations; `apple/Resources/` subtitle fonts and shaders)
- `shared/` — Kotlin core the app links as `PlezyKit` (Emby/Jellyfin/Plex networking, database, stores); `dev/` adds the Debug-only development session
- `aroha/mpv/` — Custom `libmpv` patches (`9001-aroha-vf-vtinterp.patch`)
- `docs/` — Architecture notes, survey reports, and Apple VideoToolbox capability checks ([`VISION_AND_BOUNDARIES.md`](docs/VISION_AND_BOUNDARIES.md), [`APPLE_NATIVE_CHECK.md`](docs/APPLE_NATIVE_CHECK.md))

---

## Build

```sh
export JAVA_HOME=/opt/homebrew/opt/openjdk@27/libexec/openjdk.jdk/Contents/Home
cd apple && "$(../tools/install_xcodegen.sh ~/.cache)" generate
xcodebuild -project Aroha.xcodeproj -scheme Aroha -configuration Debug -destination platform=macOS,arch=arm64 CODE_SIGNING_ALLOWED=NO build
```

The Xcode build runs Gradle for the Kotlin core; MPVKit is Aroha's own mpv-build checked out next to this repository (`../aroha-mpv-build`).

---

## License

GPL-3.0 ([LICENSE](LICENSE)). Aroha started from Plezy 3.0.0-beta.4 (GPL-3.0, by edde746); internal identifiers such as `PlezyKit` and the `com.edde746.plezy` packages still carry that name.
