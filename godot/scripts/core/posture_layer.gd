extends RefCounted
## 下半身の姿勢 (立つ / 座る)。
## 座るときは「座る → 座って待つ」、立つときは「立ち上がる」の動きでつなぐ。
## 座っている間とつないでいる間は、腰と脚をこの動きで上書きする。上半身・顔・手は、
## 普段のモーション (ピース・首をかしげる など)・表情・リップシンクのまま動かせる。
## vrm_runtime.gd の step() が、普段のモーションを取り出した後に sample_layer() を呼ぶ。

const VrmaLoaderScript := preload("res://scripts/vrm/vrma_loader.gd")
const I18n := preload("res://scripts/core/i18n.gd")

const DEFAULT_SIT_DOWN := "Sitting_Enter"
const DEFAULT_SIT_IDLE := "Sitting_Idle_Loop"
const DEFAULT_STAND_UP := "Sitting_Exit"

## 腰から下 (座っている間、いつもこの動きで上書きする骨)
const LOWER_BONES := {
	"hips": true,
	"leftUpperLeg": true, "leftLowerLeg": true, "leftFoot": true, "leftToes": true,
	"rightUpperLeg": true, "rightLowerLeg": true, "rightFoot": true, "rightToes": true,
}
## 座る・立ち上がるの途中だけ、この動きに寄せる骨 (体の前かがみ)
const TORSO_BONES := {"spine": true, "chest": true, "upperChest": true}

## 立ち → 座る動きの始まりへ、腰と脚を寄せる時間 (秒)
const FADE_IN_SEC := 0.25
## 立ち上がった後、普段のモーションの脚へ戻す時間 (秒)
const FADE_OUT_SEC := 0.3
## 座り終えた後、体の前かがみを普段のモーションへ戻す時間 (秒)
const TORSO_RELEASE_SEC := 0.5

signal changed

var ctl  # app_controller
var player = VrmaLoaderScript.VrmaPlayer.new()
## stand (立っている) / sitting_down (座っている途中) / sit (座っている) / standing_up (立ち上がる途中)
var state := "stand"
var clip_sit_down := DEFAULT_SIT_DOWN
var clip_sit_idle := DEFAULT_SIT_IDLE
var clip_stand_up := DEFAULT_STAND_UP
## 座る・立ち上がるの速さ (1 = そのまま)
var speed := 1.0
## 腰と脚の効き (0 = 普段のモーション、1 = この動き)
var weight := 0.0
## 体 (背骨・胸) の効き
var torso_weight := 0.0


func _init(controller) -> void:
	ctl = controller
	player.strip_root_xz = true


## 動きの名前から、普段のモーションの一覧にある動きを借りる
func _ensure_clip(clip_name: String) -> bool:
	if player.has_clip(clip_name):
		return true
	if ctl == null or ctl.vrma_player == null or not ctl.vrma_player.has_clip(clip_name):
		return false
	var src = ctl.vrma_player
	player.register_lazy_clip(clip_name, func(): return src.get_clip(clip_name))
	return true


func is_seated() -> bool:
	return state != "stand"


## params: posture ("sit" / "stand"), instant (つなぐ動きを使わずにすぐ切り替える。既定 false),
##         speed (座る・立ち上がるの速さ。既定は今の値),
##         sit_down_clip / sit_idle_clip / stand_up_clip (使う動きの名前。省くと今のまま)
func apply(params: Dictionary) -> Dictionary:
	for key in ["sit_down_clip", "sit_idle_clip", "stand_up_clip"]:
		if params.has(key) and str(params[key]) != "":
			var nm := str(params[key])
			if not _ensure_clip(nm):
				return {"ok": false, "error": I18n.t("その名前の動きがありません: ") + nm}
			match key:
				"sit_down_clip": clip_sit_down = nm
				"sit_idle_clip": clip_sit_idle = nm
				"stand_up_clip": clip_stand_up = nm
	if params.has("speed"):
		speed = clampf(float(params["speed"]), 0.1, 4.0)
	var want := str(params.get("posture", "sit" if is_seated() else "stand"))
	var instant := bool(params.get("instant", false))
	var r: Dictionary
	match want:
		"sit":
			r = sit(instant)
		"stand":
			r = stand(instant)
		_:
			return {"ok": false, "error": I18n.t("posture は sit か stand です")}
	if not r.get("ok", false):
		return r
	return {"ok": true, "posture": to_dict()}


func sit(instant: bool = false) -> Dictionary:
	if not _ensure_clip(clip_sit_idle) or not _ensure_clip(clip_sit_down):
		return {"ok": false, "error": I18n.t("座る動きが見つかりません: ") + clip_sit_down + " / " + clip_sit_idle}
	if instant:
		player.play(clip_sit_idle, true, 1.0, 0.0)
		state = "sit"
		weight = 1.0
		torso_weight = 0.0
	elif state == "stand" or state == "standing_up":
		# 立ち上がる途中なら、その姿勢からなめらかに座り直す
		player.play(clip_sit_down, false, speed, 0.0 if state == "stand" else 0.3)
		state = "sitting_down"
	changed.emit()
	return {"ok": true}


func stand(instant: bool = false) -> Dictionary:
	if instant:
		player.stop()
		state = "stand"
		weight = 0.0
		torso_weight = 0.0
	elif state == "sit" or state == "sitting_down":
		if not _ensure_clip(clip_stand_up):
			return {"ok": false, "error": I18n.t("立ち上がる動きが見つかりません: ") + clip_stand_up}
		player.play(clip_stand_up, false, speed, 0.3)
		state = "standing_up"
	changed.emit()
	return {"ok": true}


func _clip_done() -> bool:
	return player.current_clip == null or (player.paused and player.time_sec >= player.current_clip.duration - 1e-4)


## vrm_runtime の step() から 1 フレームに 1 回呼ぶ。返す: {bones, hips_delta, weight, torso_weight}。立っているときは {}
func sample_layer(dt: float, humanoid) -> Dictionary:
	match state:
		"stand":
			if weight <= 0.0:
				return {}
			weight = maxf(0.0, weight - dt / FADE_OUT_SEC)
			torso_weight = minf(torso_weight, weight)
		"sitting_down":
			weight = minf(1.0, weight + dt / FADE_IN_SEC)
			torso_weight = weight
		"sit":
			weight = 1.0
			torso_weight = maxf(0.0, torso_weight - dt / TORSO_RELEASE_SEC)
		"standing_up":
			weight = 1.0
			torso_weight = minf(1.0, torso_weight + dt / FADE_IN_SEC)

	var pose: Dictionary = player.sample_pose(dt, humanoid)
	if state == "sitting_down" and _clip_done():
		player.play(clip_sit_idle, true, 1.0, 0.3)
		state = "sit"
		changed.emit()
	elif state == "standing_up" and _clip_done():
		state = "stand"  # 立ち上がった姿勢のまま、普段のモーションの脚へ戻していく
		changed.emit()
	if pose.is_empty():
		pose = player._last_pose
	if pose.is_empty():
		return {}
	return {"bones": pose.get("bones", {}), "hips_delta": pose.get("hips_delta", Vector3.ZERO),
		"weight": weight, "torso_weight": torso_weight}


## 普段のモーション (composed) に、この姿勢を重ねる
static func merge_into(composed: Dictionary, hips_delta: Vector3, layer: Dictionary, base_playing: bool) -> Vector3:
	var bones: Dictionary = layer.get("bones", {})
	var lw: float = float(layer.get("weight", 0.0))
	var tw: float = float(layer.get("torso_weight", 0.0))
	for b in bones.keys():
		var w := 0.0
		if LOWER_BONES.has(b):
			w = lw
		elif TORSO_BONES.has(b):
			w = tw
		elif not base_playing:
			w = lw  # 普段のモーションが止まっているときは、上半身もこの動きにする
		if w <= 0.0:
			continue
		var base_q: Quaternion = composed.get(b, Quaternion.IDENTITY)
		composed[b] = base_q.slerp(bones[b], clampf(w, 0.0, 1.0)) if w < 0.999 else bones[b]
	return hips_delta.lerp(layer.get("hips_delta", Vector3.ZERO), clampf(lw, 0.0, 1.0))


func to_dict() -> Dictionary:
	return {"posture": "sit" if is_seated() else "stand", "state": state, "speed": speed,
		"sit_down_clip": clip_sit_down, "sit_idle_clip": clip_sit_idle, "stand_up_clip": clip_stand_up}


## 設定ファイルへ書く値
func config_dict() -> Dictionary:
	return {"posture": "sit" if state == "sit" or state == "sitting_down" else "stand", "speed": speed,
		"sit_down_clip": clip_sit_down, "sit_idle_clip": clip_sit_idle, "stand_up_clip": clip_stand_up}
