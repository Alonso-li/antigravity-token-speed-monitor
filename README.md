# Antigravity Token Speed Monitor

Real-time token generation speed (`tok/s`), live context window meter, prompt cache hit rate, and daily token burn monitor for **Google Antigravity** — built 100% on official Antigravity Plugin APIs (`hooks.json` + `sidecar_sdk` + `transcript.jsonl`) with **zero `app.asar` patching, zero CDP DOM injection, and zero `npm` dependencies**.

![Token Speed Monitor HUD Preview](assets/preview.png)

---

## Highlights / 核心特性

- **Cross-Platform Native HiDPI Composer HUD (`macOS` + `Windows 10/11`)**
  - **macOS (`TokenSpeedHUD.app`)**: Native AppKit + CoreGraphics Retina 2x HUD, auto-compiled via `/usr/bin/clang`.
  - **Windows (`token-speed-hud.exe`)**: Native Per-Monitor DPI V2 32-bit layered window (`UpdateLayeredWindow` + `UIAutomationClient`), auto-compiled out of the box via Windows' built-in `.NET Framework` `csc.exe` (zero Visual Studio or SDK required).
  - **Adaptive Input-Box Snapping, Split-Screen Z-Order & Magnetic Alignment**:
    - Tracks the live 4-sided bounding box of Antigravity's chat input box (`CGWindowListCreateImage` window-strip perimeter detector + `AXUIElement` on macOS; `UIAutomation` + `PrintWindow` GDI edge detector on Windows) so opening/closing the Left Sidebar, opening/closing/resizing any Right Pane, resizing windows, or typing multi-line prompts keeps the HUD 1px flush on the input box's top border — even when Electron disables renderer DOM accessibility.
    - **Window-Relative Z-Order**: Stays live when Antigravity is side-by-side with other apps (`Split View` / `Win + Left/Right` / dual monitors), while naturally tucking behind overlapping windows so it never bleeds over Chrome, Terminal, or dialogs.
    - **Magnetic Snap-Back**: Magnetically snaps onto the input box top edge when dragged nearby, automatically pulls back stale offsets when resizing/splitting windows, and steps down `Pro → Standard → Minimal` on narrow columns.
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

Antigravity discovers plugins in `~/.gemini/config/plugins/` (or `%USERPROFILE%\.gemini\config\plugins\` on Windows) automatically:
1. On **macOS**, ensure Xcode Command Line Tools are available (`xcode-select --install` if not already installed). The Sidecar compiles and launches `TokenSpeedHUD.app` automatically on startup (`./build.sh` for manual verification).
2. On **Windows 10 / 11**, the Sidecar automatically compiles `hud/hud.cs` into `bin/token-speed-hud.exe` using Windows' built-in `.NET Framework` compiler (`csc.exe`) with zero external dependencies (`.\build.ps1` for manual verification), and tracks the input box immediately via native Windows UI Automation.
3. On **Linux**, the Sidecar dashboard (`Token Speed`) and per-turn chat hooks work out of the box with zero compilation.

---

## Project Structure / 目錄結構

```text
token-speed-monitor/
├── plugin.json                  # Antigravity plugin manifest
├── hooks.json                   # PreInvocation, PostToolUse, PostInvocation, Stop hooks
├── hooks/
│   └── hook.mjs                 # Pure-LLM step duration & token speed tracker
├── hud/
│   ├── hud.m                    # Native macOS AppKit / CoreGraphics / AXUIElement HUD
│   └── hud.cs                   # Native Windows HiDPI Layered Window / UIAutomation HUD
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
├── build.sh                     # Manual syntax check & macOS HUD builder
└── build.ps1                    # Manual syntax check & Windows HUD builder
```

---

## License

[MIT](LICENSE)
