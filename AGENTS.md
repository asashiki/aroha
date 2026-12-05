# Aroha (`aroha.win`) — AI Agent Context & Handoff Entry

> **Status (2026-11-30):** Phase 1 (Deep Survey) is complete — results in `docs/surveys/` (start at `docs/surveys/README.md`).
> **Phase 2 starts here:** [docs/handoff/PHASE2_KICKOFF.md](docs/handoff/PHASE2_KICKOFF.md) — decided tech route, M1 scope, acceptance checks, and a ready-to-paste session prompt.
> **Phase 2 · M1 status (latest):** [docs/handoff/PHASE2_M1_STATUS.md](docs/handoff/PHASE2_M1_STATUS.md) — what is built (SwiftPM app + `aroha` CLI), what was verified, what still needs an unlocked screen (`scripts/acceptance.sh`), and the pitfalls found.
> **Phase 2 · M2 plan (next to execute):** [docs/handoff/PHASE2_M2_PLAN.md](docs/handoff/PHASE2_M2_PLAN.md) — quality-first auto recipes (A), real-time interpolation with device capability probe + auto fallback (C), offline interpolation pre-render queue (B).

Welcome! If you are a local coding/research Agent on macOS (e.g., Claude Code, Codex, Antigravity, Cursor) taking over this repository for `asashiki`, **read these 4 documents in order before proposing architectures or writing code**:

1. **[docs/LOCAL_AGENT_HANDOFF.md](docs/LOCAL_AGENT_HANDOFF.md)** — **START HERE**: Your exact mission brief for **Phase 1 (Deep Survey & Visual Shader Encyclopedia)** and **Phase 2 (First macOS Demo Prototype)**.
2. **[docs/VISION_AND_BOUNDARIES.md](docs/VISION_AND_BOUNDARIES.md)** — Product philosophy ("Late-Night Indie Screening Room"), the **5 Core Capabilities** (Hills/Infuse-style multi-Emby with instant SQLite cache, One-Match Anime Identity Hub with L0/L1/L2 zero-latency tiers, Apple Silicon M5 Air full-pipeline playback + Headroom/Thermal Advisor + Visual Tinker A/B split, GPU texture-cached Danmaku + silent Bangumi sync, CLI/MCP control plane), the **5 Built-in Hot-Swappable Modules** (including `kitsunekko.net` Japanese subtitle hunter), and explicit **Anti-Goals**.
3. **[docs/MAC_PLAYBACK_BASELINE.md](docs/MAC_PLAYBACK_BASELINE.md)** — Verified playback baseline on `MacBook Air M5 (16GB, 60Hz, fanless)` (`Anime4K M + RIFE 4.25-lite + Danmaku`), the 4 diagnosed performance bottlenecks to eliminate, and critical warnings on integrating `libmpv` with `gpu-next / macvk (Metal)` on macOS.
4. **[docs/REFERENCE_TIGEREST_67.md](docs/REFERENCE_TIGEREST_67.md)** — Curated technical index of mpv shaders, scaling/deband/dither pipelines, frame interpolation test clips, and open-source references.
