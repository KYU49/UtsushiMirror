extends RefCounted

## English help tooltip translations corresponding 1:1 to keys in UiHelp.HELP.

const HELP := {
	# ---- Lighting
	"ライティングプリセット": "Switches light direction, energy, colors, shadows, and tonemap together.\nIf unsure, start with Studio and tweak individual sliders below.",
	"ライト方向・プレビュー (ドラッグで直感操作)": "Top-down diagram: bottom is front (camera), top is back. Closer to the center aims from higher overhead.\n\n• Large dot (red ring): Key Light (main light). Drag to move.\n• Small blue dot: Fill Light. Automatically follows ~110° around to soften shadows.\n• Small white dot: Rim Light. Automatically follows ~165° behind for edge highlights.\n\nCenter sphere previews current shading.",
	"3D ライト方向矢印を表示 (撮影・OBSには写りません)": "Displays a 3D arrow showing Key Light direction around the model. Hidden from screenshots, recordings, and OBS.",
	"Key 方位角": "Horizontal angle of the Key Light. 0° is front, positive is viewer's right, negative is viewer's left, ±180° is directly behind.",
	"Key 仰角": "Vertical elevation of the Key Light. 0° is eye-level, positive shines from above, negative shines from below.",
	"Key 強さ": "Brightness of the primary Key Light on the lit side of the character.",
	"Key 色": "Color of the Key Light. Slightly warm tints give natural skin tones.",
	"Fill 強さ": "Brightness of the Fill Light on the shadow side. Higher values soften contrast; lower values create deeper drama.",
	"Fill 色": "Color tint of the Fill Light. Cool blue tints add depth to shadows.",
	"Rim 強さ": "Brightness of the backlight highlighting hair and shoulder silhouettes against the background.",
	"Rim 色": "Color tint of the Rim Light edge highlights.",
	"環境光強さ": "Omnidirectional ambient fill brightness. Higher values flatten contrast; lower values deepen dark areas.",
	"環境光色": "Overall ambient tint affecting the whole scene.",

	# ---- Lighting: Shadows
	"落ち影 (キーライトの影)": "Controls self-shadows cast onto the model by the Key Light (e.g. hair on face, arms on torso).",
	"影を出す": "Toggle Key Light shadow casting.",
	"落ち影の濃さ": "Strength of cast shadows. Lower for softer shadows; values above 1.0 further darken shadowed areas (max 2.0).",
	"影のぼけ (光源の大きさ)": "Angular light size for distance-based soft shadow penumbras. 0 gives sharp edges; higher values cost more GPU performance.",
	"影の縁のなめらかさ": "Filter softness applied to smooth out jagged shadow edges.",
	"影の品質": "Shadow map resolution and filter sample count. Higher quality looks cleaner but uses more GPU.",
	"影を描く距離 (m)": "Maximum shadow range from the camera. Shorter distances give sharper close-up character shadows.",
	"影のずれ": "Depth bias offset along light direction. Too low causes shadow acne striping; too high makes shadows detach.",
	"法線方向のずれ": "Offset along surface normals. Helps eliminate self-shadowing artifacts on curved skin surfaces.",

	# ---- Effects: Post-Processing
	"画面効果のスタイル": "Screen-wide post-processing presets affecting main view, screenshots, recordings, Spout2, and Virtual Camera.\nSelecting a style sets its parameters, which you can fine-tune below (switching to Custom).\nWindow transparency is preserved (except opaque letterbox bars).",
	"効果の強さ": "Master blend amount for the selected screen effect (0 = off, 1 = full strength).",
	"明るさ (段)": "Exposure adjustment in stops (+1 doubles brightness, -1 halves brightness).",
	"コントラスト": "Contrast between darks and highlights.",
	"彩度": "Overall color intensity (0 = grayscale, 1 = neutral).",
	"自然な彩度": "Boosts muted colors while protecting already vivid areas like skin tones.",
	"色温度": "Shifts color balance warmer (+ orange) or cooler (- blue).",
	"色かぶり": "Shifts green/magenta tint balance (+ magenta, - green).",
	"黒の浮き": "Lifts pure blacks slightly toward dark gray for a soft cinematic/film matte look.",
	"白の柔らかさ": "Gently compresses bright highlights to soften harsh clipping.",
	"暗部の色": "Color tint added to shadows (split toning). Teal is commonly paired with warm highlights.",
	"暗部の色の量": "Blend strength of the shadow split-tone tint.",
	"明部の色": "Color tint added to highlights. Pairs well with teal shadows for a classic cinema look.",
	"明部の色の量": "Blend strength of the highlight split-tone tint.",
	"セピア": "Warm brownish vintage photo toning.",
	"モノクロ": "Desaturates toward black-and-white.",
	"明るさの段数 (セル画風)": "Quantizes luminance into stepped cel-shaded bands (0 = off; 4–7 looks classic anime).",
	"輪郭線": "Draws dark outlines along luminance edges for an illustrated anime/manga look.",
	"輪郭線の感度": "Edge detection sensitivity. Larger values draw finer detail lines (too high looks noisy).",
	"輪郭線の色": "Outline stroke color. Deep purple or brown blends more naturally than pure black.",
	"絵画風の筆の大きさ": "Applies Kuwahara oil/watercolor brush filtering (0 = off). Larger brush radii cost more GPU.",
	"拡散 (Pro-Mist)": "Soft highlight halation mimicking a Black Pro-Mist camera filter for glowing skin.",
	"にじみやすさ": "How dark an area can still diffuse. Larger values spread the glow over a wider area.",
	"ハレーション": "Warm red-orange glow bleeding around bright film highlights.",
	"ふんわり": "Full-screen soft-focus glow overlay.",
	"ぼかし": "Overall lens softness / blur.",
	"シャープ": "Crisp detail sharpening. Excessive values may create bright halos.",
	"周辺減光": "Darkens screen corners (vignette) to draw focus to the center.",
	"色収差": "Simulates lens color fringing near screen edges.",
	"粒子": "Adds analog film grain noise to reduce digital flatness.",
	"粒子のコマ数": "Update rate (FPS) of film grain and scratches (24 for cinema, 16–18 for vintage film).",
	"傷": "Vertical film scratches.",
	"ほこり": "Film dust specks and blemishes.",
	"ちらつき": "Vintage projector brightness flicker.",
	"揺れ": "Subtle frame-by-frame gate weave jitter.",
	"走査線": "CRT television horizontal scanlines.",
	"ビデオの乱れ": "VHS tape horizontal tracking wobble, color smear, and glitches.",
	"黒帯 (縦横比)": "Adds cinema aspect-ratio bars (top/bottom or sides). 2.39:1 gives classic CinemaScope framing.",

	# ---- Effects: Exposure, Tonemap & Bloom
	"露出・トーンマップ・Bloom": "Base rendering exposure, tonemapping, and bloom applied independently of Effect Style.",
	"Bloom 有効": "Enables soft HDR glow around bright highlights, white clothing, and emissive accessories.",
	"Bloom 強度": "Intensity of the bloom light bleed.",
	"露出 Exposure": "Base camera exposure multiplier (1.0 = neutral), independent of post-effect exposure.",
	"トーンマップ": "Controls how bright HDR values map to screen:\n• Filmic — Soft highlight roll-off (Default)\n• ACES — Punchy cinema contrast\n• Reinhard — Gentle, muted highlights\n• Linear — Unclamped raw colors",

	# ---- Effects: Model Shading
	"モデルの陰影 (トゥーン)": "Global MToon shading offsets layered onto all materials of the loaded VRM model.",
	"影の範囲": "Positive expands shadows; negative shrinks them (wider lit region).",
	"影の境界のくっきりさ": "Positive creates crisp cel boundaries; negative produces smoother shading gradients.",
	"影の濃さ": "Blends MToon shade color depth (0 = unshaded, 1 = model default, >1 = darker shadows).",
	"影の色味": "Tint multiplier applied to shaded areas (white = unchanged).",

	# ---- Model: SpringBone & Wind
	"揺れもの (SpringBone) と風": "Controls physical simulation of hair, skirts, ribbons, sleeves, and global wind.",
	"質感プリセット": "Applies curated SpringBone physics presets:\n• Default — Uses the model author's original parameters\n• Silky & Natural — Lower drag with higher inertia and tip flex for flowing motion\n• Smooth & Heavy — Weighty, supple drape that settles calmly\n• Fluffy & Light — Reduced gravity for airy, floating motion",
	"重力の倍率": "Downward gravity multiplier. Higher pulls hair down heavier; lower feels airy.",
	"硬さ・張り具合": "Spring stiffness returning bones toward rest pose.",
	"空気抵抗・収まり": "Damping/air drag multiplier. Lower values allow longer follow-through and swing.",
	"動きへの追従・慣性": "How strongly chains lag behind head and body movement before catching up.",
	"毛先のしなり": "Softens tips relative to roots so motion ripples in a natural S-curve wave.",
	"表情のブロックの強さ": "When the model's expressions are set to block blinking, gaze or the mouth (override: block), those stop while such an expression (happy, surprised, etc.) is even slightly active. Tracking adds a little emotion from your face, so they tend to freeze.\n• 1 … Block (as the VRM spec says)\n• 0 … Do not block\n• In between … This value caps how much they are held back; a stronger expression reaches the cap sooner\nRemembered per model.",
	"床との当たり判定": "Prevents long hair and skirts from clipping below the floor (y = 0) when crouching or sitting.",
	"風のゆらぎ": "Adds per-strand turbulence and gusts when Wind X/Y/Z is non-zero.",

	# ---- Tracking: Depth / Forward Lean
	"前後の動きの反映度": "Controls how strongly leaning toward or away from the camera moves the avatar (0 = off, 1.0 = natural scale). Use Calibrate to reset your neutral depth.",
	"上半身・顔モードでは腰を固定して前傾する": "When enabled, Upper Body and Face modes keep the hips fixed and lean the torso forward/back; when disabled, the whole body translates forward/back.",

	# ---- Tracking: Motion Capture from Video / Motion Recording
	"動画から動きを取り込む (実写)": "Extracts the body, finger, face and gaze movement of a person in a video and saves the whole clip as a VRMA (.vrma). It plays automatically when done.\n• Works best with one person, filmed large and unobstructed\n• Works best with a fixed camera\n• Every frame is analyzed, so it takes longer than the video itself\n• The video is processed only on this PC and never sent anywhere\nSaved in the presets animations folder and listed on the Pose & Motion tab.",
	"手の位置を補正": "During playback, moves hands and fingers out of the body and clothes. Turn it on when hands sink in, for example with hands on the hips, because of differences in body shape or clothing. Hands that are not sinking in are left alone.",
	"アニメーション一覧": "Click to play. Motions you added (captured from video, recorded, or placed in the presets folder) can be deleted by right-clicking.",
	"左右を反転して取り込む": "Off: the model moves the same way as the video (right hand up in the video = model's right hand up). On: mirrored.",
	"動きを記録して VRMA にする": "Records the model's body, fingers, expressions and gaze, driven by tracking or anything else, from start to stop and saves it as a VRMA (.vrma), exactly as you see it.\nSaved in the presets animations folder and listed on the Pose & Motion tab.",
}
