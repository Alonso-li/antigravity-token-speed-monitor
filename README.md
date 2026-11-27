# Antigravity Token Speed Monitor

Real-time token generation speed (`tok/s`), live context window meter, prompt cache hit rate, and daily token burn monitor for **Google Antigravity** — built 100% on official Antigravity Plugin APIs (`hooks.json` + `sidecar_sdk` + `transcript.jsonl`) with **zero `app.asar` patching, zero CDP DOM injection, and zero `npm` dependencies**.

![Token Speed Monitor HUD Preview](assets/preview.png)

---

## Highlights / 核心特性

- **Native macOS Retina 2x Composer HUD (`TokenSpeedHUD.app`)**
  - Docks cleanly onto the top edge of the Antigravity chat input box (light & dark themes auto-synced).
  - **Adaptive Input-Box Snapping & Auto-Fit Width**: Tracks the live bounding box of Antigravity's chat input box (`AXUIElement` 1px precision once granted macOS Accessibility via 1-click prompt) so opening/closing the Left Sidebar, opening/closing/resizing any Right Pane (Browser, Terminal, Files, Sidecar), or typing multi-line prompts keeps the HUD centered and flush on the input box's top border. Automatically steps down `Pro → Standard → Minimal` when narrow split panes shrink available width.
  - **Live Pro Telemetry**: Real-time elapsed stopwatch, active step & tool name (`run_command`, `edit_file`, etc.), current turn `tok/s`, peak `tok/s`, 10-step sparkline, color-coded **Context Window Progress Bar** (`Green < 55%`, `Amber 55–79%`, `Red >= 80%`), Prompt Cache Hit `%`, Turn & Today's total output tokens, and active model tier.
  - **Multi-Session & Multi-Window Aware**: Switches metrics automatically within `0.3s` when clicking between conversations or focusing different Antigravity windows; ignores noisy background steps from unfocused windows.
  - **Free Drag & Right-Click Customization**: Drag anywhere to fine-tune alignment, double-click to reset, or right-click to switch between **Pro / Standard / Minimal** layouts and **3 font sizes (`12pt` / `13.5pt` / `15.5pt`)**.
- **Auxiliary Side-Pane Dashboard (`Token Speed` Sidecar)**
  - Interactive semicircular speedometer gauge, per-step `tok/s` trend chart with hover tooltips, per-model breakdown, and toggle controls.
- **Per-Turn Chat Summary Hook**
  - Optional collapsible `System Message` summary appended after each completed turn.
- **Zero `npm` Dependencies & Auto-Build**
  - Uses Antigravity's bundled Node.js runtime (`sidecar_sdk`). On macOS, automatically compiles the native Cocoa HUD (`x86_64` or `arm64` Apple Silicon) on first launch via `/usr/bin/clang`.

---

## Installation / 安裝方式

Clone directly into your global Antigravity plugins directory:

```bash
mkdir -p ~/.gemini/config/plugins
git clone https://github.com/Alonso-li/antigravity-token-speed-monitor.git ~/.gemini/config/plugins/token-speed-monitor
```

Antigravity discovers plugins in `~/.gemini/config/plugins/` automatically:
1. On **macOS**, ensure Xcode Command Line Tools are available (`xcode-select --install` if not already installed). The Sidecar compiles and launches `TokenSpeedHUD.app` automatically on startup.
2. You can also run `./build.sh` manually at any time to verify syntax and pre-build the HUD binary.
3. On **Windows / Linux**, the Sidecar dashboard (`Token Speed`) and per-turn chat hooks work out of the box with zero compilation.

---

## Project Structure / 目錄結構

```text
token-speed-monitor/
├── plugin.json                  # Antigravity plugin manifest
├── hooks.json                   # PreInvocation, PostToolUse, PostInvocation, Stop hooks
├── hooks/
│   └── hook.mjs                 # Pure-LLM step duration & token speed tracker
├── hud/
│   └── hud.m                    # Native macOS AppKit / CoreGraphics Retina 2x HUD
├── sidecars/
│   └── speed_panel/             # Auxiliary Side-Pane Web UI & local telemetry API
│       ├── sidecar.json
│       ├── main.mjs
│       ├── index.html
│       ├── styles.css
│       └── app.js
├── assets/
│   ├── logo.svg
│   └── preview.png
└── build.sh                     # Optional manual syntax check & native HUD builder
```

---

## License

[MIT](LICENSE)
