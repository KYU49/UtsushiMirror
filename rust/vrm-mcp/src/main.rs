#![recursion_limit = "512"]
use anyhow::{anyhow, Context, Result};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::io::{self, BufRead, Write};
use std::time::Duration;
use tungstenite::stream::MaybeTlsStream;
use tungstenite::{connect, Message};
use vrm_protocol::{RpcRequest, RpcResponse};

#[derive(Debug, Deserialize)]
struct McpRequest {
    #[allow(dead_code)]
    jsonrpc: String,
    #[serde(default)]
    id: Option<Value>,
    method: String,
    #[serde(default)]
    params: Value,
}

#[derive(Debug, Serialize)]
struct McpResponse {
    jsonrpc: &'static str,
    id: Value,
    #[serde(skip_serializing_if = "Option::is_none")]
    result: Option<Value>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<McpError>,
}

#[derive(Debug, Serialize)]
struct McpError {
    code: i32,
    message: String,
}

impl McpResponse {
    fn ok(id: Value, result: Value) -> Self {
        Self {
            jsonrpc: "2.0",
            id,
            result: Some(result),
            error: None,
        }
    }

    fn err(id: Value, code: i32, message: impl Into<String>) -> Self {
        Self {
            jsonrpc: "2.0",
            id,
            result: None,
            error: Some(McpError {
                code,
                message: message.into(),
            }),
        }
    }
}

fn ws_url() -> String {
    std::env::var("VRMVIEWER_WS_URL").unwrap_or_else(|_| "ws://127.0.0.1:19100".to_string())
}

fn timeout_secs_for(method: &str, default_secs: u64) -> u64 {
    if let Ok(raw) = std::env::var("VRMVIEWER_TIMEOUT_SEC") {
        if let Ok(v) = raw.trim().parse::<u64>() {
            return v.max(1);
        }
    }
    if method == "render_sequence" {
        default_secs.max(600)
    } else {
        default_secs.max(1)
    }
}

fn call_viewer(ws: &str, method: &str, params: Value) -> Result<Value> {
    let mut secs = timeout_secs_for(method, 30);
    if method == "render_sequence" && std::env::var("VRMVIEWER_TIMEOUT_SEC").is_err() {
        secs = secs.max(render_sequence_timeout_secs(&params));
    }
    call_viewer_with_timeout(ws, method, params, secs)
}

/// 時間割の書き出しを待つ長さ。GPU の無い遅い PC では動画の長さの何倍もかかるので、長さに合わせて延ばす
/// (動画 1 秒につき 30 秒 + 10 分)。
fn render_sequence_timeout_secs(params: &Value) -> u64 {
    let dur = params.get("duration_sec").and_then(|v| v.as_f64()).unwrap_or(0.0).max(0.0);
    (dur * 30.0 + 600.0).ceil() as u64
}

fn call_viewer_with_timeout(ws: &str, method: &str, params: Value, timeout_secs: u64) -> Result<Value> {
    let (mut socket, _) =
        connect(ws).with_context(|| format!("Cannot connect to UtsushiMirror WebSocket at {ws}"))?;
    let timeout = Some(Duration::from_secs(timeout_secs));
    if let MaybeTlsStream::Plain(tcp) = socket.get_ref() {
        let _ = tcp.set_read_timeout(timeout);
        let _ = tcp.set_write_timeout(timeout);
    }
    let req = RpcRequest::new(1, method, params);
    socket.send(Message::Text(serde_json::to_string(&req)?.into()))?;
    loop {
        match socket.read()? {
            Message::Text(txt) => {
                let resp: RpcResponse = serde_json::from_str(&txt)?;
                if resp.id != json!(1) {
                    continue;
                }
                let _ = socket.close(None);
                if let Some(err) = resp.error {
                    return Err(anyhow!("UtsushiMirror RPC error ({}): {}", err.code, err.message));
                }
                return Ok(resp.result.unwrap_or(Value::Null));
            }
            Message::Ping(p) => socket.send(Message::Pong(p))?,
            Message::Close(_) => return Err(anyhow!("WebSocket closed prematurely")),
            _ => {}
        }
    }
}

fn tool_definitions() -> Value {
    json!([
        {
            "name": "vrm_get_state",
            "description": "Get full live state of UtsushiMirror (loaded model, camera, lighting, animations, expressions, background, outputs, virtual camera status).",
            "inputSchema": { "type": "object", "properties": {} }
        },
        {
            "name": "vrm_get_model_info",
            "description": "Get detailed VRM 1.0 specification metadata (meta, humanBones, expressions, lookAt, nodeConstraints, springBone stats).",
            "inputSchema": { "type": "object", "properties": {} }
        },
        {
            "name": "vrm_load_model",
            "description": "Load a .vrm character file into the viewer.",
            "inputSchema": {
                "type": "object",
                "properties": { "path": { "type": "string", "description": "Path to .vrm file" } },
                "required": ["path"]
            }
        },
        {
            "name": "vrm_unload_model",
            "description": "Unload the current VRM model.",
            "inputSchema": { "type": "object", "properties": {} }
        },
        {
            "name": "vrm_set_camera",
            "description": "Set camera angle, distance, target, FOV, orthographic mode, or framing preset (full_body, bust, face, back, left, right, top_down).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "preset": { "type": "string" },
                    "yaw_deg": { "type": "number" },
                    "pitch_deg": { "type": "number" },
                    "distance": { "type": "number" },
                    "target": { "type": "array", "items": { "type": "number" }, "minItems": 3, "maxItems": 3 },
                    "fov_deg": { "type": "number" },
                    "orthographic": { "type": "boolean" }
                }
            }
        },
        {
            "name": "vrm_set_lighting",
            "description": "Adjust lighting preset (studio, daylight, sunset, dramatic, flat_toon) or key/fill/rim/ambient lights, bloom, exposure, and springBone wind.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "preset": { "type": "string" },
                    "key_azimuth_deg": { "type": "number" },
                    "key_elevation_deg": { "type": "number" },
                    "key_energy": { "type": "number" },
                    "key_color": { "type": "string" },
                    "fill_energy": { "type": "number" },
                    "rim_energy": { "type": "number" },
                    "ambient_energy": { "type": "number" },
                    "shadows_enabled": { "type": "boolean" },
                    "bloom_enabled": { "type": "boolean" },
                    "exposure": { "type": "number" },
                    "wind": { "type": "array", "items": { "type": "number" }, "minItems": 3, "maxItems": 3 }
                }
            }
        },
        {
            "name": "vrm_play_animation",
            "description": "Play a loaded animation by name. Includes bundled .vrma clips (Idle_Loop, Walk_Loop, Dance_Loop, female_greeting_bow_01, male_walk_normal_01, ...) and every .vrma / .npz (SMPL motion) placed in the presets folder. Call vrm_get_state and read available_animations for the full list, or animation_categories for the list grouped by category.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "name": { "type": "string" },
                    "looping": { "type": "boolean", "default": true },
                    "speed": { "type": "number", "default": 1.0 },
                    "blend_sec": { "type": "number", "default": 0.25 }
                },
                "required": ["name"]
            }
        },
        {
            "name": "vrm_stop_animation",
            "description": "Stop the current .vrma animation.",
            "inputSchema": { "type": "object", "properties": {} }
        },
        {
            "name": "vrm_set_idle",
            "description": "Configure layered procedural natural idle behaviors (breathing, blink, saccade, sway, intensity).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "enabled": { "type": "boolean" },
                    "breathing": { "type": "boolean" },
                    "blink": { "type": "boolean" },
                    "saccade": { "type": "boolean" },
                    "sway": { "type": "boolean" },
                    "intensity": { "type": "number" }
                }
            }
        },
        {
            "name": "vrm_set_expressions",
            "description": "Set VRM 1.0 expression weights (happy, angry, sad, relaxed, surprised, aa, ih, ou, ee, oh, blink, neutral, or custom expressions).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "weights": { "type": "object", "additionalProperties": { "type": "number" } },
                    "transition_sec": { "type": "number", "default": 0.1 },
                    "reset_others": { "type": "boolean", "default": false }
                },
                "required": ["weights"]
            }
        },
        {
            "name": "vrm_set_lookat",
            "description": "Set eye LookAt mode (camera, manual, off) and optional 3D world target.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "mode": { "type": "string", "enum": ["camera", "manual", "off"] },
                    "target": { "type": "array", "items": { "type": "number" }, "minItems": 3, "maxItems": 3 }
                }
            }
        },
        {
            "name": "vrm_set_bones",
            "description": "Directly pose individual VRM humanoid bones in normalized canonical Euler degrees or quaternions.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "bones": {
                        "type": "object",
                        "description": "Map of boneName -> { euler_deg: [x,y,z] } or { quat_xyzw: [x,y,z,w] }"
                    },
                    "hips_position": { "type": "array", "items": { "type": "number" }, "minItems": 3, "maxItems": 3 },
                    "clear_others": { "type": "boolean", "default": false },
                    "transition_sec": { "type": "number", "default": 0, "description": "Seconds to blend smoothly from the current pose (0 = snap). Blending keeps the playing animation underneath." }
                },
                "required": ["bones"]
            }
        },
        {
            "name": "vrm_reset_pose",
            "description": "Reset all direct bone overrides and expressions back to neutral. With transition_sec, the bones blend smoothly back to the playing animation.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "transition_sec": { "type": "number", "default": 0 }
                }
            }
        },
        {
            "name": "vrm_apply_pose_preset",
            "description": "Apply a built-in pose (a_pose, attention, wave, peace, sit, hands_on_hips, reset). With keep_animation the pose is layered on top of the playing animation (e.g. a peace sign while idling).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "preset": { "type": "string", "enum": ["a_pose", "attention", "wave", "peace", "sit", "hands_on_hips", "reset"] },
                    "transition_sec": { "type": "number", "default": 0, "description": "Seconds to blend smoothly into the pose (0 = snap)." },
                    "keep_animation": { "type": "boolean", "default": false }
                },
                "required": ["preset"]
            }
        },
        {
            "name": "vrm_set_model_transform",
            "description": "Place the character in the world: position [x, y, z] in meters (the camera looks from +z toward the origin by default, so +x is screen-right and -x is screen-left), rotation_y_deg (0 = facing +z / the default camera), scale.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "position": { "type": "array", "items": { "type": "number" }, "minItems": 3, "maxItems": 3 },
                    "rotation_y_deg": { "type": "number" },
                    "scale": { "type": "number" }
                }
            }
        },
        {
            "name": "vrm_turn",
            "description": "Turn the whole character in place with a smooth ease in/out. angle_deg 360 = one full spin (positive = counter-clockwise seen from above). to: \"camera\" turns to face the camera (angle_deg then adds extra spin). Returns the duration.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "angle_deg": { "type": "number", "default": 360 },
                    "to": { "type": "string", "enum": ["camera"] },
                    "duration_sec": { "type": "number", "description": "Default: about 0.9 s per full turn." }
                }
            }
        },
        {
            "name": "vrm_set_background",
            "description": "Set main display background (solid, chroma_green, chroma_blue, gradient, image, transparent_window).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "mode": { "type": "string" },
                    "color": { "type": "string" },
                    "gradient_bottom": { "type": "string" },
                    "image_path": { "type": "string" }
                }
            }
        },
        {
            "name": "vrm_set_window",
            "description": "Control OS window transparency, borderless, always_on_top, click_through, and settings_visible.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "transparent": { "type": "boolean" },
                    "borderless": { "type": "boolean" },
                    "always_on_top": { "type": "boolean" },
                    "click_through": { "type": "boolean" },
                    "settings_visible": { "type": "boolean" }
                }
            }
        },
        {
            "name": "vrm_capture_screenshot",
            "description": "Capture a PNG screenshot of the character and return BOTH the saved path AND the PNG image visually so you can inspect framing, lighting, and pose.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "output_path": { "type": "string" },
                    "transparent": { "type": "boolean", "default": true },
                    "width": { "type": "integer" },
                    "height": { "type": "integer" }
                }
            }
        },
        {
            "name": "vrm_start_recording",
            "description": "Start real-time video recording to MP4 or transparent WebM VP9. The recording uses the output viewport, whose background is transparent by default (black in MP4): call vrm_set_output_viewport with background_mode \"match_main\" first to record the main screen's background. Audio from vrm_lipsync files played while recording is added to the file when recording stops (lipsync_audio).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "output_path": { "type": "string" },
                    "format": { "type": "string", "enum": ["mp4", "webm_alpha"], "default": "mp4" },
                    "fps": { "type": "integer", "default": 60 },
                    "width": { "type": "integer" },
                    "height": { "type": "integer" },
                    "lipsync_audio": { "type": "boolean", "description": "Mix the audio of files played by vrm_lipsync during the recording into the video after it stops (default: the app setting, on)." }
                }
            }
        },
        {
            "name": "vrm_set_output_viewport",
            "description": "Configure the output viewport used for recording, Spout and the virtual camera: size and background. background_mode: match_main (same as the main screen), transparent (default), solid (with color), chroma_green, image (with image_path).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "width": { "type": "integer" },
                    "height": { "type": "integer" },
                    "background_mode": { "type": "string", "enum": ["match_main", "transparent", "solid", "chroma_green", "image"] },
                    "color": { "type": "string" },
                    "image_path": { "type": "string" }
                }
            }
        },
        {
            "name": "vrm_stop_recording",
            "description": "Stop active real-time video recording and finalize the output file.",
            "inputSchema": { "type": "object", "properties": {} }
        },
        {
            "name": "vrm_render_sequence",
            "description": "Render a deterministic zero-drop frame-by-frame video sequence (MP4 or transparent WebM) from a JSON timeline. Best way to make videos on a slow PC without a GPU: every motion advances exactly one frame per frame, so the mouth never drifts from the audio. tracks: animations [{time_sec, name, looping, speed, blend_sec}], camera / expressions / bones / lookat / lighting keyframes (easing: linear | ease_in | ease_out | ease_in_out | smooth | step; applies to the move that ends at that keyframe; default linear, but bones default to smooth in UtsushiMirrorMin), posture [{time_sec, posture: sit|stand, instant, speed}], lipsync [{time_sec, path, offset_sec, intensity, emotion}] (the audio is mixed into the video unless audio_path is given or lipsync_audio is false), talk [{time_sec, text, duration_sec, speed, intensity}], commands [{time_sec, method, params}] (call any viewer method at that time, e.g. set_background, effects.set, set_lighting, apply_camera_preset, play_animation, set_expressions, load_bundled_vrm). Cues at the same time run in the order written. The result lists command_errors if any cue failed.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "output_path": { "type": "string" },
                    "fps": { "type": "integer", "default": 60 },
                    "width": { "type": "integer", "description": "Default: 1280 (UtsushiMirrorMin: 1920)." },
                    "height": { "type": "integer", "description": "Default: 720 (UtsushiMirrorMin: 1080)." },
                    "transparent": { "type": "boolean", "default": false },
                    "format": { "type": "string", "enum": ["mp4", "webm_alpha"], "default": "mp4" },
                    "audio_path": { "type": "string" },
                    "duration_sec": { "type": "number" },
                    "reset_before_start": { "type": "boolean", "default": false },
                    "lipsync_audio": { "type": "boolean", "default": true },
                    "render_fps": { "type": "integer", "description": "Distinct frames drawn per second (the rest repeat). Lower is faster. Default: fps (UtsushiMirrorMin: at most 30)." },
                    "render_scale": { "type": "number", "description": "Draw at this fraction of width x height (0.25-1) and upscale. Lower is faster. Default: 1. Keep 1 for videos you publish." },
                    "encoder_preset": { "type": "string", "enum": ["ultrafast", "superfast", "veryfast", "faster", "fast", "medium"], "description": "x264 speed preset for mp4. Faster presets make larger files. Default: fast (UtsushiMirrorMin: veryfast)." },
                    "crf": { "type": "integer", "description": "x264 quality for mp4 (lower is better and larger). Default 18." },
                    "cast_shadows": { "type": "boolean", "description": "UtsushiMirrorMin only. Draw cast shadows (e.g. hair shadow on the face). Default false: a lighter renderer without cast shadows (about 1.4x faster)." },
                    "body_cache": { "type": "boolean", "description": "UtsushiMirrorMin only. Default false. While the body state (motion, pose/bones, posture, non-mouth expressions, gaze, camera, lights) stays the same, draw one loop of the body once (about 15 s) and reuse it, overlaying only the mouth shapes and blinks. Works for looping motions and for held/static poses; changes at any time (e.g. a head tilt with a smile) are drawn normally and reused if held for a loop. Learned frames are saved on disk and reused by later renders with the same model and settings. The result's timing.body_cache shows reused, built and normally drawn frames." },
                    "tracks": { "type": "object" }
                },
                "required": ["output_path", "duration_sec"]
            }
        },
        {
            "name": "vrm_set_spout",
            "description": "Enable or disable Spout2 GPU texture sharing for OBS Studio.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "enabled": { "type": "boolean" },
                    "sender_name": { "type": "string", "default": "UtsushiMirror" }
                },
                "required": ["enabled"]
            }
        },
        {
            "name": "vrm_set_vcam",
            "description": "Enable or disable Virtual Camera output (Discord/Zoom) or inspect availability.",
            "inputSchema": {
                "type": "object",
                "properties": { "enabled": { "type": "boolean" } },
                "required": ["enabled"]
            }
        },
        {
            "name": "vrm_talk",
            "description": "Move the mouth naturally as if speaking. Give the sentence in `text` (Japanese kana are mapped to the matching mouth shapes; kanji and English get plausible shapes) and/or a length in `duration_sec`. Returns the duration in seconds. Does not play audio. Works only when the lip sync mode is `text` (see vrm_set_lipsync_mode); while it runs, the mouth ignores tracking and animation.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "text": { "type": "string", "description": "Sentence to speak." },
                    "duration_sec": { "type": "number", "description": "Length in seconds. With text, the speech is stretched to fit; without text, random natural mouth movement." },
                    "speed": { "type": "number", "default": 7.5, "description": "Morae (syllables) per second." },
                    "intensity": { "type": "number", "default": 0.8, "description": "How wide the mouth opens, 0-1." }
                }
            }
        },
        {
            "name": "vrm_stop_talk",
            "description": "Stop the mouth movement started by vrm_talk and close the mouth.",
            "inputSchema": { "type": "object", "properties": {} }
        },
        {
            "name": "vrm_lipsync",
            "description": "Lip-sync the mouth to an audio or video file (mp3, wav, ogg, flac, m4a, mp4, mov, mkv, webm...). The file is analyzed once (lightweight, no AI model) and the mouth shapes (aa/ih/ou/ee/oh) follow the voice; optionally light emotions (happy/surprised/sad) from pitch and loudness. By default the app does NOT play the sound (start your own playback at the same moment); set `play_audio` to play it in the app, and the mouth then follows the actual playback position. Only the mouth is driven, so tracking and animations keep working. Works only when the lip sync mode is `audio` (the default; see vrm_set_lipsync_mode). Returns the duration in seconds.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "path": { "type": "string", "description": "Absolute path of the audio or video file." },
                    "offset_sec": { "type": "number", "default": 0, "description": "Start from this position in the file (seconds)." },
                    "intensity": { "type": "number", "default": 0.5, "description": "Mouth opening multiplier, 0-1.5." },
                    "emotion": { "type": "boolean", "description": "Also add light emotions estimated from the voice. Defaults to the app setting." },
                    "play_audio": { "type": "boolean", "description": "Also play the sound in the app. Defaults to the app setting (off unless changed)." },
                    "volume": { "type": "number", "description": "Playback volume 0-1 when play_audio is on. Defaults to the app setting." }
                },
                "required": ["path"]
            }
        },
        {
            "name": "vrm_stop_lipsync",
            "description": "Stop the lip sync started by vrm_lipsync and close the mouth.",
            "inputSchema": { "type": "object", "properties": {} }
        },
        {
            "name": "vrm_set_lipsync_mode",
            "description": "Choose what drives the mouth: `off` (only tracking / animation), `audio` (vrm_lipsync from an audio or video file) or `text` (vrm_talk from a sentence). Only the chosen kind of command is accepted. Changing the mode stops the running one.",
            "inputSchema": {
                "type": "object",
                "properties": { "mode": { "type": "string", "enum": ["off", "audio", "text"] } },
                "required": ["mode"]
            }
        },
        {
            "name": "vrm_walk",
            "description": "Walk naturally: turn toward the direction, play a walk animation while moving the whole character, then stop (and by default turn to face the camera). Returns the distance and the expected duration in seconds.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "direction": { "type": "string", "enum": ["forward", "backward", "left", "right"], "default": "forward" },
                    "angle_deg": { "type": "number", "description": "Instead of direction: 0 = forward, 90 = right, -90 = left, 180 = backward." },
                    "relative_to": { "type": "string", "enum": ["character", "screen"], "default": "character", "description": "character: directions as seen by the character. screen: as seen on screen (forward = toward the camera)." },
                    "distance": { "type": "number", "default": 1.0, "description": "Meters." },
                    "target": { "type": "array", "items": { "type": "number" }, "minItems": 2, "maxItems": 2, "description": "[x, z] world position to walk to (overrides direction and distance)." },
                    "speed": { "type": "number", "default": 0.8, "description": "Meters per second." },
                    "animation": { "type": "string", "description": "Walk animation name (default: Walk_Loop or walk). Use e.g. Jog_Fwd_Loop or run to jog." },
                    "face_camera_after": { "type": "boolean", "default": true }
                }
            }
        },
        {
            "name": "vrm_stop_walk",
            "description": "Stop walking where the character is now.",
            "inputSchema": { "type": "object", "properties": {} }
        },
        {
            "name": "vrm_apply_shader_preset",
            "description": "Apply a shader preset (.umshader file in the presets folder) by name. vrm_get_state lists them in shader_presets.",
            "inputSchema": {
                "type": "object",
                "properties": { "name": { "type": "string" } },
                "required": ["name"]
            }
        },
        {
            "name": "vrm_set_prop",
            "description": "Put a hand-held prop in the character's hands (or remove it), and change its look (size, drink / controller color, phone screen image, stand mic height). Omit prop to keep the current one. Props: mic (handheld microphone), stand_mic (microphone on a stand, base on the floor), boom_mic (condenser microphone with shock mount and pop filter on a desk boom arm, placed just in front of and below the mouth; hands stay free), phone (smartphone, one hand), phone2 (smartphone held sideways in both hands), controller (game controller, both hands), coffee, can, glass (drinks; the opening stays upward except near the mouth). Hands follow the prop when not tracked; tracked hands drive the prop. vrm_list_props lists them.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "prop": { "type": "string", "description": "Prop id, or empty string to remove." },
                    "hand": { "type": "string", "enum": ["right", "left"], "description": "Hand for one-hand props, or the side the arm comes from for boom_mic." },
                    "scale": { "type": "number", "description": "Size multiplier of the prop (0.3-3, default 1). Remembered per prop." },
                    "drink_color": { "type": "string", "description": "Color of the drink in coffee / glass, e.g. \"#a85a12\". Add an alpha byte (#rrggbbaa) for a translucent or clear drink, e.g. \"#cfe8ff40\"." },
                    "pad_color": { "type": "string", "description": "Color of the game controller body, e.g. \"#2b2e35\"." },
                    "phone_image": { "type": "string", "description": "Absolute path of an image (png/jpg/webp/bmp) shown on the phone screen. Empty string restores the built-in screen. Cropped to fit; for phone2 the image's top is the screen's top when held sideways." },
                    "stand_auto": { "type": "boolean", "description": "stand_mic: put the microphone at the model's mouth height automatically (default true)." },
                    "stand_height": { "type": "number", "description": "stand_mic: microphone height from the floor in meters, used when stand_auto is false." }
                }
            }
        },
        {
            "name": "vrm_prop_action",
            "description": "Do an action with the held prop. 'drink': bring a drink (coffee / can / glass) to the mouth and drink.",
            "inputSchema": {
                "type": "object",
                "properties": { "action": { "type": "string", "enum": ["drink"] } },
                "required": ["action"]
            }
        },
        {
            "name": "vrm_list_props",
            "description": "List the hand-held props that vrm_set_prop accepts.",
            "inputSchema": { "type": "object", "properties": {} }
        },
        {
            "name": "vrm_set_dynamic_lighting",
            "description": "Start, change or stop animated (dynamic) lighting. Use a preset id from vrm_list_dynamic_lighting (built-in: band, stage, idol_live, club_dj, campfire, horror, underwater, neon_city, komorebi, mirror_ball, orbit, train_window, sunset), or pass your own YAML in 'definition'. preset \"\" stops it and restores the previous lights. YAML: top-level name, description, bpm, base (key/fill/rim/ambient/bloom params like vrm_set_lighting), ambient {color, energy, animate}, lights: list of {type: spot|omni|directional, color, energy (1 = a normal key light at the target), position [x,y,z], target [x,y,z] (meters, model space: x screen right, y up, z toward camera, feet at y=0), angle, range, softness, shadow, count, spread, animate {energy|color|position|target|angle: {mode: sine|pulse|strobe|flicker|keys|cycle|rainbow|sweep|pass|circle|wander, beats or seconds, phase, min, max, values/colors, from, to, center, radius, axis, reverse, amount}}}. To move a light around the model, animate position (e.g. {mode: circle, seconds: 12, center: [0, 2, 0], radius: 2, axis: y}); pass moves one way from -> to and repeats.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "preset": { "type": "string", "description": "Preset id, or empty string to stop." },
                    "definition": { "type": "string", "description": "YAML text of a lighting definition (instead of preset)." },
                    "intensity": { "type": "number", "description": "Overall brightness multiplier (0-3, default 1)." },
                    "speed": { "type": "number", "description": "Animation speed multiplier (0-4, default 1)." },
                    "bpm": { "type": "number", "description": "Tempo for beat-based animation." }
                }
            }
        },
        {
            "name": "vrm_list_dynamic_lighting",
            "description": "List the dynamic lighting presets (built-in and the user's own YAML files) and the current state.",
            "inputSchema": { "type": "object", "properties": {} }
        },
        {
            "name": "vrm_save_config",
            "description": "Save current viewer configuration to persistent JSON config.",
            "inputSchema": {
                "type": "object",
                "properties": { "path": { "type": "string" } }
            }
        }
    ])
}

/// 本体と UtsushiMirrorMin で共通に足した道具 (設定画面のタブにある操作を、外からも行えるようにする)
fn extra_tool_definitions() -> Value {
    let empty = json!({ "type": "object", "properties": {} });
    let path_only = |desc: &str| json!({
        "type": "object",
        "properties": { "path": { "type": "string", "description": desc } },
        "required": ["path"]
    });
    json!([
        {
            "name": "vrm_set_posture",
            "description": "Switch the lower body between standing and sitting. Sitting plays Sitting_Enter then loops Sitting_Idle_Loop; standing plays Sitting_Exit. While seated (and during the transitions) only the hips and legs come from the posture clip: the upper body, face and hands keep following vrm_play_animation (e.g. a peace sign or a head tilt), expressions, vrm_lipsync and vrm_talk. While seated, vrm_walk is refused. Use instant to switch without the transition (e.g. at the start of a video).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "posture": { "type": "string", "enum": ["sit", "stand"] },
                    "instant": { "type": "boolean", "default": false },
                    "speed": { "type": "number", "description": "Speed of the sit-down / stand-up motion (0.1-4, default 1)." },
                    "legs_closed": { "type": "boolean", "description": "Sit with the knees and ankles together (a more feminine sitting pose). Kept until changed; send it without posture to switch it while staying seated or standing." },
                    "sit_down_clip": { "type": "string", "description": "Animation used to sit down (default Sitting_Enter)." },
                    "sit_idle_clip": { "type": "string", "description": "Looping animation while seated (default Sitting_Idle_Loop)." },
                    "stand_up_clip": { "type": "string", "description": "Animation used to stand up (default Sitting_Exit)." }
                }
            }
        },
        { "name": "vrm_get_posture", "description": "Get the current posture (stand / sit and the transition state).", "inputSchema": empty },
        { "name": "vrm_list_bundled_models", "description": "List the VRM models bundled with the app (id, name, vrm_path).", "inputSchema": empty },
        {
            "name": "vrm_load_bundled_model",
            "description": "Load a bundled VRM model by id or name (see vrm_list_bundled_models). Its bundled look (shader, lights, spring bones) is applied too.",
            "inputSchema": { "type": "object", "properties": { "id": { "type": "string" } }, "required": ["id"] }
        },
        { "name": "vrm_reset_model_transform", "description": "Reset the model position, rotation and scale.", "inputSchema": empty },
        {
            "name": "vrm_set_first_person",
            "description": "Hide or show the parts of the head that VRM firstPerson marks for first-person view.",
            "inputSchema": { "type": "object", "properties": { "enabled": { "type": "boolean" } }, "required": ["enabled"] }
        },
        {
            "name": "vrm_set_spring_bone",
            "description": "Configure spring bones (hair, clothes): enabled, preset (default, silky, heavy, fluffy) or individual scales.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "enabled": { "type": "boolean" },
                    "preset": { "type": "string", "enum": ["default", "silky", "heavy", "fluffy"] },
                    "gravity_scale": { "type": "number" },
                    "stiffness_scale": { "type": "number" },
                    "drag_scale": { "type": "number" },
                    "inertia_scale": { "type": "number" },
                    "tip_flexibility": { "type": "number" },
                    "wind_turbulence": { "type": "number" },
                    "floor_collision": { "type": "boolean" }
                }
            }
        },
        {
            "name": "vrm_set_expr_block",
            "description": "Strength (0-1) of the model's expression blocking (VRM overrideMouth / overrideBlink / overrideLookAt). 1 follows the spec; lower lets the mouth and eyes move during strong expressions.",
            "inputSchema": { "type": "object", "properties": { "strength": { "type": "number" } }, "required": ["strength"] }
        },
        {
            "name": "vrm_set_lipsync_options",
            "description": "Lip sync settings: mouth_open (0-1.5), emotion (add light emotions from the voice), play_audio, volume (0-1).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "mouth_open": { "type": "number" },
                    "emotion": { "type": "boolean" },
                    "play_audio": { "type": "boolean" },
                    "volume": { "type": "number" }
                }
            }
        },
        {
            "name": "vrm_load_animation",
            "description": "Load a .vrma (or .npz SMPL motion) file and register it as an animation (optionally play it).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "path": { "type": "string" },
                    "name": { "type": "string", "description": "Name to register (default: the file name)." },
                    "auto_play": { "type": "boolean", "default": false }
                },
                "required": ["path"]
            }
        },
        { "name": "vrm_list_animations", "description": "List the animation names, grouped by category, and the presets folder where .vrma / .npz files can be added.", "inputSchema": empty },
        {
            "name": "vrm_delete_animation",
            "description": "Move an animation file in the presets folder to the trash (bundled animations cannot be deleted).",
            "inputSchema": { "type": "object", "properties": { "name": { "type": "string" } }, "required": ["name"] }
        },
        {
            "name": "vrm_set_animation_params",
            "description": "Change the playing animation: speed (0-5), looping, paused, seek_sec, hand_fix (keep hands from sinking into the body).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "speed": { "type": "number" },
                    "looping": { "type": "boolean" },
                    "paused": { "type": "boolean" },
                    "seek_sec": { "type": "number" },
                    "hand_fix": { "type": "boolean" }
                }
            }
        },
        {
            "name": "vrm_mirror_pose",
            "description": "Copy the directly set bone pose from one side to the other.",
            "inputSchema": { "type": "object", "properties": { "left_to_right": { "type": "boolean", "default": true } } }
        },
        { "name": "vrm_camera_auto_frame", "description": "Frame the whole model with the camera.", "inputSchema": empty },
        {
            "name": "vrm_set_effects",
            "description": "Look & effects: screen effect style (see vrm_list_effect_presets, e.g. none, anime) with strength 0-1, and any individual value returned by vrm_get_effects (color grading, outline, model shading ...).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "style": { "type": "string" },
                    "strength": { "type": "number" }
                },
                "additionalProperties": true
            }
        },
        { "name": "vrm_get_effects", "description": "Get all current look & effects values.", "inputSchema": empty },
        { "name": "vrm_list_effect_presets", "description": "List the screen effect styles for vrm_set_effects.", "inputSchema": empty },
        { "name": "vrm_list_shader_presets", "description": "List the saved look presets (.umshader).", "inputSchema": empty },
        {
            "name": "vrm_save_shader_preset",
            "description": "Save the current look & effects as a named preset (.umshader).",
            "inputSchema": { "type": "object", "properties": { "name": { "type": "string" } }, "required": ["name"] }
        },
        { "name": "vrm_export_effects", "description": "Write the look & effects settings to a file (.umshader).", "inputSchema": path_only("Output file path.") },
        { "name": "vrm_import_effects", "description": "Read look & effects settings from a file (.umshader).", "inputSchema": path_only("File path.") },
        { "name": "vrm_export_settings", "description": "Write all settings to a settings file (.umset).", "inputSchema": path_only("Output file path.") },
        { "name": "vrm_import_settings", "description": "Apply a settings file (.umset): model, camera, lights, look, background and more.", "inputSchema": path_only("File path.") },
        {
            "name": "vrm_set_capture_options",
            "description": "Recording options: record_lipsync_audio (mix lip sync audio into recordings), screenshots_dir, recordings_dir.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "record_lipsync_audio": { "type": "boolean" },
                    "screenshots_dir": { "type": "string" },
                    "recordings_dir": { "type": "string" }
                }
            }
        },
        { "name": "vrm_shutdown", "description": "Save the settings and quit the viewer.", "inputSchema": empty },
        {
            "name": "vrm_rpc",
            "description": "Call any viewer WebSocket method directly (advanced). Example: method \"apply_camera_preset\" with params {\"preset\": \"bust\"}.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "method": { "type": "string" },
                    "params": { "type": "object" }
                },
                "required": ["method"]
            }
        }
    ])
}

/// UtsushiMirrorMin で使えない道具 (ウィンドウの見た目・OBS 連携・仮想カメラ・小物)
const MIN_HIDDEN_TOOLS: &[&str] = &[
    "vrm_set_window",
    "vrm_set_spout",
    "vrm_set_vcam",
    "vrm_set_prop",
    "vrm_prop_action",
    "vrm_list_props",
    // Min には同梱モデルを入れていない
    "vrm_list_bundled_models",
    "vrm_load_bundled_model",
];

/// UtsushiMirrorMin 用か (起動の引数 `--min`、または環境変数 VRMVIEWER_EDITION=min)
fn is_min_edition() -> bool {
    std::env::args().any(|a| a == "--min")
        || std::env::var("VRMVIEWER_EDITION").map(|v| v.trim().eq_ignore_ascii_case("min")).unwrap_or(false)
}

fn all_tool_definitions(min: bool) -> Value {
    let mut tools: Vec<Value> = tool_definitions().as_array().cloned().unwrap_or_default();
    tools.extend(extra_tool_definitions().as_array().cloned().unwrap_or_default());
    if min {
        tools.retain(|t| !MIN_HIDDEN_TOOLS.contains(&t["name"].as_str().unwrap_or("")));
    }
    Value::Array(tools)
}

fn text_result(v: &Value) -> Result<Value> {
    Ok(json!({ "content": [{ "type": "text", "text": serde_json::to_string_pretty(v)? }] }))
}

fn rpc_method_for_tool(name: &str) -> Option<(&'static str, bool)> {
    // (viewer_rpc_method, takes_empty_params)
    Some(match name {
        "vrm_get_state" => ("get_state", true),
        "vrm_get_model_info" => ("get_model_info", true),
        "vrm_load_model" => ("load_vrm", false),
        "vrm_unload_model" => ("unload_vrm", true),
        "vrm_set_camera" => ("set_camera", false),
        "vrm_set_lighting" => ("set_lighting", false),
        "vrm_play_animation" => ("play_animation", false),
        "vrm_stop_animation" => ("stop_animation", true),
        "vrm_set_idle" => ("set_idle_params", false),
        "vrm_set_expressions" => ("set_expressions", false),
        "vrm_set_lookat" => ("set_lookat", false),
        "vrm_set_bones" => ("set_bones", false),
        "vrm_apply_pose_preset" => ("apply_pose_preset", false),
        "vrm_set_model_transform" => ("set_model_transform", false),
        "vrm_set_output_viewport" => ("set_output_viewport", false),
        "vrm_turn" => ("turn", false),
        "vrm_set_background" => ("set_background", false),
        "vrm_set_window" => ("set_window", false),
        "vrm_start_recording" => ("start_recording", false),
        "vrm_stop_recording" => ("stop_recording", true),
        "vrm_render_sequence" => ("render_sequence", false),
        "vrm_set_spout" => ("set_spout", false),
        "vrm_set_vcam" => ("set_vcam", false),
        "vrm_talk" => ("talk", false),
        "vrm_stop_talk" => ("stop_talk", true),
        "vrm_lipsync" => ("lipsync", false),
        "vrm_stop_lipsync" => ("stop_lipsync", true),
        "vrm_set_lipsync_mode" => ("set_lipsync_mode", false),
        "vrm_walk" => ("walk", false),
        "vrm_stop_walk" => ("stop_walk", true),
        "vrm_apply_shader_preset" => ("apply_shader_preset", false),
        "vrm_set_prop" => ("set_prop", false),
        "vrm_prop_action" => ("prop_action", false),
        "vrm_list_props" => ("list_props", true),
        "vrm_set_dynamic_lighting" => ("set_dynamic_lighting", false),
        "vrm_list_dynamic_lighting" => ("list_dynamic_lighting", true),
        "vrm_save_config" => ("save_config", false),
        "vrm_set_posture" => ("set_posture", false),
        "vrm_get_posture" => ("get_posture", true),
        "vrm_list_bundled_models" => ("list_bundled_models", true),
        "vrm_load_bundled_model" => ("load_bundled_vrm", false),
        "vrm_reset_model_transform" => ("reset_model_transform", true),
        "vrm_set_first_person" => ("set_first_person", false),
        "vrm_set_spring_bone" => ("set_spring_bone", false),
        "vrm_set_expr_block" => ("set_expr_block", false),
        "vrm_set_lipsync_options" => ("set_lipsync_options", false),
        "vrm_load_animation" => ("load_vrma", false),
        "vrm_list_animations" => ("list_animations", true),
        "vrm_delete_animation" => ("delete_animation", false),
        "vrm_set_animation_params" => ("set_animation_params", false),
        "vrm_mirror_pose" => ("mirror_pose", false),
        "vrm_camera_auto_frame" => ("camera_auto_frame", true),
        "vrm_set_effects" => ("effects.set", false),
        "vrm_get_effects" => ("effects.get", true),
        "vrm_list_effect_presets" => ("effects.presets", true),
        "vrm_list_shader_presets" => ("list_shader_presets", true),
        "vrm_save_shader_preset" => ("save_shader_preset", false),
        "vrm_export_effects" => ("export_effects", false),
        "vrm_import_effects" => ("import_effects", false),
        "vrm_export_settings" => ("export_settings", false),
        "vrm_import_settings" => ("import_settings", false),
        "vrm_set_capture_options" => ("set_capture_options", false),
        "vrm_shutdown" => ("shutdown", true),
        _ => return None,
    })
}

fn handle_tool_call(ws: &str, name: &str, args: Value, min: bool) -> Result<Value> {
    if min && MIN_HIDDEN_TOOLS.contains(&name) {
        return Err(anyhow!("UtsushiMirrorMin does not support {name}"));
    }
    if let Some((method, empty_params)) = rpc_method_for_tool(name) {
        let p = if empty_params { json!({}) } else { args };
        let v = call_viewer(ws, method, p)?;
        return text_result(&v);
    }
    match name {
        "vrm_rpc" => {
            let method = args
                .get("method")
                .and_then(|x| x.as_str())
                .ok_or_else(|| anyhow!("method is required"))?
                .to_string();
            let params = args.get("params").cloned().unwrap_or_else(|| json!({}));
            let v = call_viewer(ws, &method, params)?;
            text_result(&v)
        }
        "vrm_reset_pose" => {
            let t = args.get("transition_sec").and_then(|x| x.as_f64()).unwrap_or(0.0);
            let _ = call_viewer(ws, "reset_bones", json!({ "transition_sec": t }))?;
            let v = call_viewer(ws, "reset_expressions", json!({ "transition_sec": t }))?;
            text_result(&v)
        }
        "vrm_capture_screenshot" => {
            let mut obj = args.as_object().cloned().unwrap_or_default();
            obj.insert("return_base64".into(), json!(true));
            let v = call_viewer(ws, "capture_screenshot", Value::Object(obj))?;
            let mut meta = v.clone();
            let b64_opt = meta
                .as_object_mut()
                .and_then(|m| m.remove("base64_png"))
                .and_then(|x| x.as_str().map(|s| s.to_string()));
            let mut content = vec![json!({
                "type": "text",
                "text": serde_json::to_string_pretty(&meta)?
            })];
            if let Some(b64) = b64_opt {
                content.push(json!({
                    "type": "image",
                    "data": b64,
                    "mimeType": "image/png"
                }));
            }
            Ok(json!({ "content": content }))
        }
        _ => Err(anyhow!("Unknown MCP tool: {name}")),
    }
}

fn process_mcp_line(line: &str, ws: &str, min: bool) -> Option<McpResponse> {
    let req: McpRequest = match serde_json::from_str(line) {
        Ok(r) => r,
        Err(e) => return Some(McpResponse::err(Value::Null, -32700, format!("Parse error: {e}"))),
    };
    let id = match req.id {
        Some(id) => id,
        None => return None, // JSON-RPC notification (e.g. notifications/initialized)
    };

    let resp = match req.method.as_str() {
        "initialize" => McpResponse::ok(
            id,
            json!({
                "protocolVersion": "2024-11-05",
                "capabilities": {
                    "tools": {},
                    "resources": {}
                },
                "serverInfo": {
                    "name": if min { "utsushimirror-min-mcp" } else { "vrmviewer-mcp" },
                    "version": env!("CARGO_PKG_VERSION")
                }
            }),
        ),
        "ping" => McpResponse::ok(id, json!({})),
        "tools/list" => McpResponse::ok(id, json!({ "tools": all_tool_definitions(min) })),
        "tools/call" => {
            let tool_name = req
                .params
                .get("name")
                .and_then(|v| v.as_str())
                .unwrap_or("");
            let args = req
                .params
                .get("arguments")
                .cloned()
                .unwrap_or_else(|| json!({}));
            match handle_tool_call(ws, tool_name, args, min) {
                Ok(res) => McpResponse::ok(id, res),
                Err(e) => McpResponse::ok(
                    id,
                    json!({
                        "isError": true,
                        "content": [{ "type": "text", "text": format!("{e:#}") }]
                    }),
                ),
            }
        }
        "resources/list" => McpResponse::ok(
            id,
            json!({
                "resources": [{
                    "uri": "vrmviewer://state",
                    "name": "UtsushiMirror Live State",
                    "mimeType": "application/json"
                }]
            }),
        ),
        "resources/read" => {
            let uri = req
                .params
                .get("uri")
                .and_then(|v| v.as_str())
                .unwrap_or("");
            if uri == "vrmviewer://state" {
                match call_viewer(ws, "get_state", json!({})) {
                    Ok(st) => McpResponse::ok(
                        id,
                        json!({
                            "contents": [{
                                "uri": uri,
                                "mimeType": "application/json",
                                "text": serde_json::to_string_pretty(&st).unwrap_or_default()
                            }]
                        }),
                    ),
                    Err(e) => McpResponse::err(id, -32000, format!("{e:#}")),
                }
            } else {
                McpResponse::err(id, -32602, format!("Unknown resource URI: {uri}"))
            }
        }
        other => McpResponse::err(id, -32601, format!("Method not found: {other}")),
    };
    Some(resp)
}

fn main() -> Result<()> {
    let ws = ws_url();
    let min = is_min_edition();
    let stdin = io::stdin();
    let mut stdout = io::stdout().lock();
    for line_res in stdin.lock().lines() {
        let line = line_res?;
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        if let Some(resp) = process_mcp_line(trimmed, &ws, min) {
            let serialized = serde_json::to_string(&resp)?;
            writeln!(stdout, "{serialized}")?;
            stdout.flush()?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mcp_initialize_and_tools_list() {
        let init_req = r#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#;
        let resp = process_mcp_line(init_req, "ws://127.0.0.1:19100", false).unwrap();
        let res = resp.result.unwrap();
        assert_eq!(res["protocolVersion"], "2024-11-05");
        assert_eq!(res["serverInfo"]["name"], "vrmviewer-mcp");

        let notif = r#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#;
        assert!(process_mcp_line(notif, "ws://127.0.0.1:19100", false).is_none());

        let tools_req = r#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#;
        let tools_resp = process_mcp_line(tools_req, "ws://127.0.0.1:19100", false)
            .unwrap()
            .result
            .unwrap();
        let arr = tools_resp["tools"].as_array().unwrap();
        assert!(arr.iter().any(|t| t["name"] == "vrm_capture_screenshot"));
        assert!(arr.iter().any(|t| t["name"] == "vrm_render_sequence"));
        assert!(arr.iter().any(|t| t["name"] == "vrm_set_posture"));
        assert!(arr.iter().any(|t| t["name"] == "vrm_set_window"));
    }

    #[test]
    fn render_sequence_waits_longer_for_long_videos() {
        assert_eq!(render_sequence_timeout_secs(&json!({})), 600);
        // 30 分の動画は 15 時間 10 分まで待つ
        assert_eq!(render_sequence_timeout_secs(&json!({ "duration_sec": 1800.0 })), 54_600);
    }

    #[test]
    fn min_edition_hides_unsupported_tools() {
        let tools_req = r#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#;
        let res = process_mcp_line(tools_req, "ws://127.0.0.1:19100", true).unwrap().result.unwrap();
        let arr = res["tools"].as_array().unwrap();
        for hidden in MIN_HIDDEN_TOOLS {
            assert!(!arr.iter().any(|t| t["name"] == *hidden), "{hidden} should be hidden");
        }
        assert!(arr.iter().any(|t| t["name"] == "vrm_set_posture"));
        assert!(arr.iter().any(|t| t["name"] == "vrm_set_effects"));
        // 道具の名前は重ならない
        let mut names: Vec<&str> = arr.iter().map(|t| t["name"].as_str().unwrap()).collect();
        let n = names.len();
        names.sort();
        names.dedup();
        assert_eq!(n, names.len());
    }
}
