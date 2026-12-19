use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "snake_case")]
pub enum EasingType {
    #[default]
    Linear,
    EaseIn,
    EaseOut,
    EaseInOut,
    /// 出だしと止まり際がとてもゆっくり (人の首や手の動きに近い、躍度が最小の曲線)
    Smooth,
    Step,
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "snake_case")]
pub enum VideoFormat {
    #[default]
    Mp4,
    WebmAlpha,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct CameraKeyframe {
    pub time_sec: f32,
    #[serde(default)]
    pub easing: EasingType,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub yaw_deg: Option<f32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pitch_deg: Option<f32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub distance: Option<f32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub target: Option<[f32; 3]>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub fov_deg: Option<f32>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct ExpressionKeyframe {
    pub time_sec: f32,
    #[serde(default)]
    pub easing: EasingType,
    pub weights: BTreeMap<String, f32>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct BonePoseKeyframe {
    pub time_sec: f32,
    /// 書かないときは、アプリが決める (UtsushiMirrorMin は smooth、本体は linear)
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub easing: Option<EasingType>,
    /// Humanoid bone name -> Euler XYZ in degrees.
    #[serde(default)]
    pub bones_euler_deg: BTreeMap<String, [f32; 3]>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub hips_position: Option<[f32; 3]>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct LookAtKeyframe {
    pub time_sec: f32,
    #[serde(default)]
    pub easing: EasingType,
    pub mode: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub target: Option<[f32; 3]>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct LightingKeyframe {
    pub time_sec: f32,
    #[serde(default)]
    pub easing: EasingType,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub key_azimuth_deg: Option<f32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub key_elevation_deg: Option<f32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub key_energy: Option<f32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub ambient_energy: Option<f32>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct AnimationCue {
    pub time_sec: f32,
    pub name: String,
    #[serde(default = "default_true")]
    pub looping: bool,
    #[serde(default = "default_one")]
    pub speed: f32,
    #[serde(default = "default_blend")]
    pub blend_sec: f32,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default, PartialEq)]
pub struct TimelineTracks {
    #[serde(default)]
    pub animations: Vec<AnimationCue>,
    #[serde(default)]
    pub camera: Vec<CameraKeyframe>,
    #[serde(default)]
    pub expressions: Vec<ExpressionKeyframe>,
    #[serde(default)]
    pub bones: Vec<BonePoseKeyframe>,
    #[serde(default)]
    pub lookat: Vec<LookAtKeyframe>,
    #[serde(default)]
    pub lighting: Vec<LightingKeyframe>,
    /// 下半身の姿勢 {time_sec, posture: "sit" / "stand", instant, speed}
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub posture: Vec<serde_json::Value>,
    /// 音声・動画ファイルに口を合わせる {time_sec, path, offset_sec, intensity, emotion}
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub lipsync: Vec<serde_json::Value>,
    /// 文から口を動かす {time_sec, text, duration_sec, speed, intensity}
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub talk: Vec<serde_json::Value>,
    /// 決まった時刻に呼ぶ外部命令 {time_sec, method, params}
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub commands: Vec<serde_json::Value>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct TimelineSequence {
    pub output_path: String,
    #[serde(default = "default_fps")]
    pub fps: u32,
    /// 書かないときは、アプリが決める (UtsushiMirrorMin は 1920x1080、本体は 1280x720)
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub width: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub height: Option<u32>,
    #[serde(default)]
    pub transparent: bool,
    #[serde(default)]
    pub format: VideoFormat,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub audio_path: Option<String>,
    pub duration_sec: f32,
    #[serde(default)]
    pub reset_before_start: bool,
    #[serde(default)]
    pub tracks: TimelineTracks,
    /// 時間割の lipsync で流した音を、動画に重ねる (既定はアプリの設定)
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub lipsync_audio: Option<bool>,
    /// 違う絵を描くのは 1 秒に何コマか (残りは同じ絵を繰り返す。既定は fps)
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub render_fps: Option<u32>,
    /// 描く大きさの倍率 (0.25〜1)。小さく描いて width x height へ拡大する
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub render_scale: Option<f32>,
    /// mp4 の圧縮の速さ (ultrafast〜veryslow。既定 fast)
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub encoder_preset: Option<String>,
    /// mp4 の画質 (小さいほど良い。既定 18)
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub crf: Option<u32>,
    /// 圧縮に使うスレッド数
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub encoder_threads: Option<u32>,
    /// 落ち影を描くか (UtsushiMirrorMin だけ。既定 false = 軽い描き方)
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cast_shadows: Option<bool>,
    /// 重ねる方式 (UtsushiMirrorMin だけ): ループのモーションの間は 1 周分だけ描いて使い回し、口と目を重ねる
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub body_cache: Option<bool>,
}

fn default_true() -> bool {
    true
}
fn default_one() -> f32 {
    1.0
}
fn default_blend() -> f32 {
    0.2
}
fn default_fps() -> u32 {
    60
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn timeline_deserializes_with_defaults() {
        let json = r#"{
            "output_path": "out.mp4",
            "duration_sec": 2.5,
            "tracks": {
                "animations": [{"time_sec": 0.0, "name": "walk"}],
                "camera": [{"time_sec": 0.0, "yaw_deg": 0.0, "distance": 2.2}, {"time_sec": 2.5, "yaw_deg": 35.0, "easing": "ease_in_out"}],
                "expressions": [{"time_sec": 0.5, "weights": {"happy": 0.9}}]
            }
        }"#;
        let seq: TimelineSequence = serde_json::from_str(json).unwrap();
        assert_eq!(seq.fps, 60);
        assert_eq!(seq.width, None);
        assert!(!serde_json::to_string(&seq).unwrap().contains("\"width\""));
        assert_eq!(seq.format, VideoFormat::Mp4);
        assert_eq!(seq.tracks.camera.len(), 2);
        assert_eq!(seq.tracks.camera[1].easing, EasingType::EaseInOut);
        assert_eq!(seq.tracks.expressions[0].weights.get("happy"), Some(&0.9));
    }
}
