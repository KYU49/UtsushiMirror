# UtsushiMirror (うつしみらー)

> **Language:** [日本語 (README.md)](README.md) | **English**

UtsushiMirror displays VRM characters on your desktop and mirrors your face, hands, and body motion using just a standard webcam.
Visual styling, transparent desktop mascot mode, live streaming outputs, and video recording can all be controlled from the unified Settings window.

- **VRM 1.0 / 0.x Support**: Load `.vrm` models directly by dragging and dropping onto the window.
- **Webcam Motion Tracking**: Track head pose, facial expressions, blinks, gaze, hands/fingers, upper body, and (when visible) full legs—without ever showing your webcam feed in the app.
- **Motion Capture from Video**: Turn the body, finger, face and gaze movement of a real person in a video into a `.vrma`, start to finish. Processed entirely on your PC.
- **Motion Recording**: Save whatever the model is doing (webcam tracking, VMC, ...) to a `.vrma` from start to stop.
- **Transparent Desktop Mode**: Remove the window frame and background so the character sits right on your desktop (with optional click-through).
- **Rich Visual Controls**: Adjust camera presets, directional lighting, dynamic YAML light rigs, cast shadows, post-processing styles (Anime, Cinema, Drama, Vintage Film, VHS, Painterly, Noir), and MToon shading sliders.
- **Streaming & Capture**: PNG screenshots, MP4 / alpha-transparent WebM recording, OBS **Spout2** output, and Virtual Camera for Discord / Zoom.
- **Animations & Physics**: Play `.vrma` animations and SMPL `.npz` motion files (e.g. AMASS), complete with curated SpringBone physics presets and built-in categorized clips (`male_*` / `female_*` variants).
- **Preset Folders**: Drop `.vrma` / `.npz` motions, `.umshader` looks, or `.yaml` dynamic lighting rigs into your user presets folder for instant access.
- **Portable Configs**: Export and share full setups (`.umset`) or visual looks (`.umshader`).
- **English / Japanese UI**: Automatically uses Japanese on Japanese OS locales and English on all non-Japanese locales, with an instant live language switcher in the Settings header and **System & Integrations** tab.

---

## System Requirements

| Component | Minimum | Recommended |
|---|---|---|
| OS | Windows 10 / 11 (64-bit) | Windows 11 |
| CPU | 4+ core x64 CPU | 6+ cores (when using webcam tracking) |
| RAM | 4 GB | 8 GB or more |
| GPU | DirectX 12 or Vulkan 1.0 compatible | Works on integrated GPUs; discrete GPU recommended for heavy shadows/effects |
| Disk Space | ~200 MB | +500 MB if installing the Python webcam tracker |
| Webcam | Required only for webcam tracking | 720p @ 30fps or higher |

Optional components for specific features:

| Feature | Requirement |
|---|---|
| Webcam Tracking | Internet connection on first setup (click **Install Tracking** in the app to automatically set up `uv` and Python—see [Tracking Setup](#tracking-setup) below). |
| Video Recording | [FFmpeg](https://ffmpeg.org/). Uses system `PATH` if available, or click **Install FFmpeg** in **Output & Recording** to download into `tools\ffmpeg` (~114 MB, without touching `PATH` or Registry). |
| OBS Spout2 Output | [OBS Studio](https://obsproject.com/) and [obs-spout2-plugin](https://github.com/Off-World-Live/obs-spout2-plugin). |
| Virtual Camera (Discord / Zoom) | [OBS Studio](https://obsproject.com/) (uses its Virtual Camera driver) + Administrator registration once. |

---

## Installation

1. Download the latest `UtsushiMirror-vX.Y.Z-windows.zip` from [Releases](https://github.com/KYU49/UtsushiMirror/releases).
2. Extract the archive to a writable folder (e.g. `C:\Tools\UtsushiMirror`).
   - Avoid `Program Files`, as Windows restricts write access there.
3. Launch `UtsushiMirror.exe`.
   - If Windows SmartScreen appears ("Windows protected your PC"), click **More info** -> **Run anyway** (the binary is unsigned).
4. When a new release is available, an update button appears in the bottom-right footer of the Settings window linking directly to GitHub Releases.
   - Update checking runs once per startup via a single read-only query to GitHub Releases (no telemetry is sent). You can disable it in **System & Integrations** -> **Update Check**.

---

## Linux Version (UtsushiMirrorMin) — Limited Edition

> **The Linux version is a reduced edition.** It is meant for rendering videos inside a Linux machine without a GPU (e.g. a VM), controlled from MCP / CLI. It cannot do everything the Windows version does.

- **No on-screen controls**: there is no Settings window, right-click menu, hotkeys or tray icon. Control it only through WebSocket commands (the bundled `vrmviewer-cli` and `vrmviewer-mcp --min`).
- **Not available**: webcam tracking, motion capture from video and motion recording, hand-held props, Spout2 output for OBS, virtual camera, VMC send/receive, hotkeys, transparent / always-on-top / click-through window.
- **Available**: models, expressions and lip sync (from audio or text), poses and animations, camera, lighting, look & effects, background, screenshots, recording and timeline video rendering.
- **Sitting / standing** (`set_posture`): while seated, the upper body, face and mouth still follow animations, expressions and lip sync (also available in the Windows version through MCP / CLI).
- Rendering runs on the CPU (Mesa software rendering) and is slow. Make videos with frame-by-frame timeline rendering (`render_sequence`).

**Install**: download `UtsushiMirrorMin-vX.Y.Z-linux-x86_64.tar.gz` from [Releases](https://github.com/KYU49/UtsushiMirror/releases), extract it, install the packages listed in its `README.md` (Xvfb, Mesa, FFmpeg, ...) and start it with `./run_min.sh`. Runs on x86_64 Linux with glibc 2.30 or later (Ubuntu 20.04 / Debian 11 or newer).

---

## Uninstallation

UtsushiMirror has no installer and writes no registry keys (except if you explicitly register the OBS Virtual Camera driver).

### App & Data Folders

| Location | Contents | How to Remove |
|---|---|---|
| Extracted folder (e.g. `C:\Tools\UtsushiMirror`) | Main application, plus optional generated subfolders:<br>• `tracker\.venv` — Python tracking environment (~400 MB)<br>• `tracker\models` — Downloaded MediaPipe face/pose models<br>• `tools\ffmpeg` — Downloaded FFmpeg binary<br>• `screenshots`, `recordings` — Default capture outputs | Back up any desired screenshots/recordings, then delete the folder. |
| `%APPDATA%\UtsushiMirror` | Settings (`vrmviewer_config.json`), user `presets`, tracking calibration (`tracker_settings.json`, `tracker_calibration.json`), install logs, runtime logs (`logs`), shader caches | Delete the folder (keep it if you wish to preserve settings across updates). |

### If You Installed Webcam Tracking

Clicking **Install Tracking** in the UI uses `uv` to manage the Python environment. If you only installed `uv` for UtsushiMirror and want to remove it cleanly (matching the [official uv uninstall guide](https://docs.astral.sh/uv/getting-started/installation/#uninstallation)):

```powershell
uv cache clean
Remove-Item -Recurse -Force "$(uv python dir)", "$(uv tool dir)"
Remove-Item "$env:USERPROFILE\.local\bin\uv.exe", "$env:USERPROFILE\.local\bin\uvx.exe", "$env:USERPROFILE\.local\bin\uvw.exe"
```

Remove `%USERPROFILE%\.local\bin` from your user `Path` environment variable if nothing else uses it. To keep `uv` and only reclaim disk space, running `uv cache clean` is sufficient.

### If You Registered Virtual Camera

`scripts\register_vcam.ps1` only registers OBS Studio's `obs-virtualcam-module64.dll` with Windows. Leave it in place if you use OBS Virtual Camera; uninstalling OBS removes it.

---

## Usage

### Loading a Model
- Bundled VRM models (`assets/samples/`) can be loaded directly from the thumbnails on the initial screen.
- Drag and drop any `.vrm` file onto the main window, or choose **Open VRM...** in the **Model** tab.
- Click the line showing the author on the **Model** tab to see the terms of use, polygon count and other figures, and whether the model fits the limits of VRChat, cluster and Vket Cloud.
- Your last loaded model and settings are automatically restored on next launch.

### Viewport Controls

| Input | Action |
|---|---|
| Left-drag / Right-drag | Orbit camera |
| `Shift` + Left-drag / Middle-drag | Pan camera |
| Mouse wheel | Zoom |
| `Alt` + Left-drag | Move borderless/transparent window |
| Right-click | Context menu (Settings, Tracking, Camera, Expressions, Props, Motion, Background) |

### Settings Window & Language Switching
Switch pages via the left sidebar: **Model**, **Tracking**, **Face & Lipsync**, **Pose & Motion**, **Props**, **Camera**, **Lighting**, **Look & Effects**, **Background & Window**, **Output & Recording**, and **System & Integrations**.

- **Language Switcher**: Use the selector in the Settings header (`🌐 Auto` / `日本語` / `English`) or **System & Integrations** -> **Language** to switch languages live at any time. **Auto** displays Japanese on Japanese OS locales and English on all others.
- Double-click any slider's label to reset it to its default value.
- Hover over `?` badges for detailed explanations of parameters.
- If you close Settings, right-click the character viewport or press `Ctrl+Shift+S` to reopen it.
- Click **Save Config** in the footer to persist changes, or use **Config File ▾** to export/import `.umset` files.

### User Presets Folder
Files placed inside `%APPDATA%\UtsushiMirror\presets` stay safe across app updates:

| Subfolder | File Types | Where It Appears |
|---|---|---|
| `presets\animations` | `.vrma`, `.npz` | **Pose & Motion** -> Animation Library |
| `presets\shaders` | `.umshader` | **Look & Effects** -> Saved Shader Presets |
| `presets\lighting` | `.yaml` | **Lighting** -> Dynamic Lighting |

Click **Open Presets Folder** and **Rescan Folder** / **Reload** after adding files.

### Handheld Props
Equip props from the **Props** tab or right-click menu:

| Prop | Behavior |
|---|---|
| Handheld Mic | Single hand; tilts toward mouth when close and points upward when lowered. |
| Floor Stand Mic | Places a stand on the floor aligned to mouth height; moving a hand nearby grabs the stand or mic. |
| Boom Arm Mic | Condenser mic on a desk boom arm positioned naturally in front of the mouth without clipping hair or chest; choose Left/Right arm side. |
| Smartphone (One Hand / Two Hands) | Displays screen (customizable with your own image) angled toward the eyes. |
| Game Controller | Held with both hands; customizable controller color. |
| Coffee Cup / Can / Glass | Single hand; stays upright and tilts smoothly toward the mouth with a **Drink** action (customizable liquid color & alpha). |

When webcam tracking is active, handheld props follow your tracked hand with natural IK finger wrapping and collision-aware grip poses.

### Dynamic Lighting (YAML)
Under **Lighting** -> **Dynamic Lighting**, enable one of 13 built-in animated light rigs (`Live Band`, `Stage Spotlight`, `Idol Live`, `Club / DJ`, `Campfire`, `Horror`, `Underwater`, `Neon City`, `Sunlit Foliage (Komorebi)`, `Disco Mirror Ball`, `Orbiting Lights`, `Train Window`, `Sunset Cycle`), or click **Duplicate & Edit** to customize a `.yaml` preset in `%APPDATA%\UtsushiMirror\presets\lighting` with live hot-reload on save.

Example YAML:

```yaml
name: Red & Blue
description: Custom beat-synced spotlights
bpm: 120
base:
  key_energy: 0.4
  bloom_enabled: true
ambient:
  color: "#202040"
  energy: 0.25
lights:
  - name: left
    type: spot          # spot | omni | directional
    color: "#ff3050"
    energy: 1.0
    position: [-1.5, 3.0, 1.0]
    target: [0, 1.3, 0]
    angle: 25
    animate:
      energy: {mode: pulse, beats: 1, min: 0.2, max: 1.5}
      color: {mode: cycle, beats: 8, colors: ["#ff3050", "#3050ff"]}
```

Supported animation properties: `energy`, `color`, `position`, `target`, `angle`. Supported modes: `sine`, `pulse`, `strobe`, `flicker`, `keys`, `cycle`, `rainbow`, `sweep`, `pass`, `circle`, `wander` (using `beats` or `seconds`, plus `count`/`spread`/`stagger`).

### `.npz` SMPL Motions
Play `.npz` motion files (SMPL / SMPL-H / SMPL-X format such as AMASS containing `poses` or `root_orient` + `pose_body`, and optional `trans`). Note that many academic datasets (including AMASS) have non-commercial licenses—check dataset terms before publishing.

### Lip-Sync (Audio & Text)
Configure lip-sync in **Face & Lipsync** -> **Lip-Sync (Audio & Text)**:
- **From Audio** (default): Sync mouth movements (and optional voice-tone emotion) to any audio/video file (`mp3`, `wav`, `ogg`, `flac`, `m4a`, `mp4`, `mov`, `mkv`, `webm`). Drop media files directly onto the window to start, toggle **Play Audio** if you want UtsushiMirror to output the sound, or leave it muted while playing in another app. Audio played during recording can automatically be muxed into the recorded video.
- **From Text**: Animates mouth visemes from text silently.
- **None**: Leaves mouth control solely to webcam tracking and animation clips.

### Default Shortcuts

| Key | Action |
|---|---|
| `F1` – `F10` | Expression shortcuts (customizable in **System & Integrations**) |
| `F11` | Capture screenshot (`screenshots/`) |
| `F12` | Start / Stop recording (`recordings/`) |
| `Ctrl+Shift+S` | Show / Hide Settings window |

### Recovering From Click-Through Mode
When **Click-Through** is enabled in **Background & Window**, mouse clicks pass through the main window. Right-click the UtsushiMirror icon in the **Windows System Tray** to disable click-through or restore normal window borders. Whenever no VRM model is loaded, transparent/borderless/click-through/always-on-top flags are automatically cleared for safety.

---

## Turning Motion into VRMA

The **Tracking** page can save motion as VRM Animation (`.vrma`) files. They go to `presets\animations` and show up on the **Pose & Motion** page.

- **Motion Capture from Video (Real People)**: Click **Choose Video...**. Every frame is analyzed first, then the result plays automatically. Requires [Tracking Setup](#tracking-setup).
  - Works best with a single person, filmed large and unobstructed with a fixed camera.
  - **High** body detection quality downloads a detection model (about 30 MB) from Google's servers on first use.
  - Not suited to anime or illustrated footage.
  - If hands sink into the hips or clothes during playback, turn on **Correct Hand Position** under **Playback Controls** on the **Pose & Motion** page.
- **Record Motion to VRMA**: Saves exactly what you see between **Start Recording** and **Stop and Save**. You can set a start delay and a fixed length. Works for any motion source, not just the webcam.

## Tracking Setup

Webcam tracking runs via the bundled Python tracker (`tracker/`) using MediaPipe and communicates over local VMC/OSC. No webcam frames are ever sent into or displayed by the viewer.

1. Open **Tracking** in Settings and click **Install Tracking...**.
2. Review disk space requirements (~400 MB in app folder + ~500 MB in user `uv` cache) and click **Start Install**.
   - Downloads `uv` if missing and runs `uv sync` inside `tracker/`.
3. Once finished, select your camera and tracking mode (**Face Only**, **Face & Hands**, **Full Body**, or **Custom**), then click **Start Tracking**.
4. Face forward comfortably with arms relaxed and click **Calibrate Center**.

<details>
<summary>Manual installation (without the in-app installer)</summary>

```powershell
winget install --id=astral-sh.uv -e
cd C:\Tools\UtsushiMirror\tracker
uv sync
```

</details>

---

## Streaming & Recording

### OBS Studio (Spout2)
1. Install [obs-spout2-plugin](https://github.com/Off-World-Live/obs-spout2-plugin) for OBS Studio.
2. In UtsushiMirror, go to **Output & Recording** and enable **Spout2 Output**.
3. Add a **Spout2 Capture** source in OBS and select `UtsushiMirror` (alpha transparency is preserved).

### Discord / Zoom (Virtual Camera)
With OBS Studio installed, run once from an elevated PowerShell:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\register_vcam.ps1 -Elevate
```

Then toggle **Virtual Camera** in **Output & Recording** and select `UtsushiMirror` / `OBS Virtual Camera` in Discord or Zoom.

### Recording & Output Backdrop
Press `F12` or click **Start Recording** in **Output & Recording** to record MP4 (H.264) or alpha-transparent WebM (VP9). Output resolution and backdrop (Transparent, Match Main Window, Solid Color, Chroma Key, Image) are configured independently from the main preview window.

---

## External Control (CLI, WebSocket & MCP)

While running, UtsushiMirror exposes automation interfaces:

- **WebSocket JSON-RPC** (`ws://127.0.0.1:19100`): Full control of models, expressions, bones, camera, lighting, effects, props, capture, and language.
- **OSC / VMC** (UDP `39539` receive / `39540` send): Interoperate with VSeeFace, VirtualMotionCapture, Waidayo, mocopi, etc.
- **`vrmviewer-cli.exe`**: Command-line control (`vrmviewer-cli.exe --help`).
- **`vrmviewer-mcp.exe`**: Model Context Protocol (MCP) server for AI assistants.

Example CLI command:

```powershell
.\vrmviewer-cli.exe expr set happy 0.9 --transition 0.2
```

Example MCP client config:

```json
{
  "mcpServers": {
    "utsushimirror": {
      "command": "C:\\Tools\\UtsushiMirror\\vrmviewer-mcp.exe",
      "env": { "VRMVIEWER_WS_URL": "ws://127.0.0.1:19100" }
    }
  }
}
```

Useful MCP tools include `vrm_set_posture` (sit / stand with sit-down and stand-up motions; upper-body animations, expressions and lip sync keep working while seated) and `vrm_render_sequence` (frame-by-frame video rendering from a timeline, with `posture` / `talk` / `lipsync` / `commands` tracks).

---

## License

- UtsushiMirror application: [GNU Affero General Public License v3.0](LICENSE)
- Bundled VRM models (`assets/samples/`: Mikagami Ei, Mikagami Sho, Uzuki Mira, Asor Gekki) are **NOT** licensed under AGPL-3.0; they are governed exclusively by [`VRM-model_license.md`](VRM-model_license.md) (also embedded inside each `.vrm` file).
- Third-party libraries and bundled animations are governed by their respective licenses. See **System & Integrations** -> **Licenses & Open-Source Credits** or [`assets/licenses/THIRD_PARTY_NOTICES.txt`](assets/licenses/THIRD_PARTY_NOTICES.txt).
  - Capitalized bundled animation clips are by Quaternius (CC0). `male_*` / `female_*` clips were generated and refined for this project using NVIDIA motion models (NVIDIA Open Model License).

---

## Building From Source

Prerequisites: Windows 11, [Godot 4.7.2](https://godotengine.org/) + Windows export templates, Rust (stable), and [uv](https://docs.astral.sh/uv/) (`uv sync` inside `tracker/`).

```powershell
# Build and launch
powershell -ExecutionPolicy Bypass -File scripts/run.ps1 -GodotPath <path-to-godot.exe>
```

```powershell
# Export release bundle to out/
powershell -ExecutionPolicy Bypass -File scripts/export_win.ps1 -GodotPath <path-to-godot.exe> -NoTrackerVenv
```

Repository layout:
- `godot/`: Application UI, VRM 1.0 runtime, MToon 1.0 shaders, SpringBone physics
- `rust/`: GDExtension (`vrm_gdext`: VRM/audio analysis/Spout2/VCam), CLI (`vrmviewer-cli`), MCP server (`vrmviewer-mcp`)
- `tracker/`: Python MediaPipe webcam tracker (`vrm_tracker.py`)
- `xr/`: Android XR prototype
- Details: [docs/TRACKING_XR.md](docs/TRACKING_XR.md)
