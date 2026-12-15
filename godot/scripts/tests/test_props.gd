extends SceneTree
## 手に持つ小物の確認。サンプルのモデルに 1 つずつ持たせて撮り、手と小物が離れていないか・決まりが効くかを見る。
## 実行: VRMVIEWER_CONFIG=<一時ファイル> godot --path godot -s res://scripts/tests/test_props.gd
## 画像: out/props/*.png (一覧は sheet.png)
var _m: Node
var _f := 0
var _ok := true
var _out := ""
var _jobs: Array = []
var _i := -1
var _wait := 0
var _shots: Array = []
var _twist := {}   # 手首をひねる場面で、手から見た小物の置き場所の、最初のものと最大のずれ


func _check(name: String, cond: bool) -> void:
	print(("PASS " if cond else "FAIL ") + name)
	_ok = _ok and cond


func _initialize() -> void:
	_m = load("res://scenes/main.tscn").instantiate()
	get_root().add_child(_m)
	_out = ProjectSettings.globalize_path("res://../out/props").simplify_path()
	DirAccess.make_dir_recursive_absolute(_out)
	# [名前, 小物, 手, トラッキングの腕 (正規化した回転の度数) or {}, 動き]
	var raised := {
		"rightUpperArm": Vector3(0, 0, 62), "rightLowerArm": Vector3(0, 75, 0), "rightHand": Vector3(40, 0, 25),
	}
	_jobs = [
		["mic", "mic", "right", {}, ""],
		["stand_mic", "stand_mic", "right", {}, ""],
		["boom_mic", "boom_mic", "right", {}, ""],
		["boom_mic_left", "boom_mic", "left", {}, ""],
		["phone", "phone", "right", {}, ""],
		["phone2", "phone2", "right", {}, ""],
		["controller", "controller", "right", {}, ""],
		["coffee", "coffee", "right", {}, ""],
		["can_left", "can", "left", {}, ""],
		["glass", "glass", "right", {}, ""],
		["coffee_drink", "coffee", "right", {}, "drink"],
		["can_tracked", "can", "right", raised, ""],
		["mic_tracked", "mic", "right", raised, ""],
		# トラッキングの手でコップを口の近くへ: 口の方へ傾く
		# トラッキングで腕を下ろしても、飲み物は腰より、コントローラーは膝より下へ行かない
		["glass_low", "glass", "right", {"rightUpperArm": Vector3(0, 0, 80), "rightLowerArm": Vector3(0, 10, 0)}, "low"],
		["glass_side", "glass", "right", {"rightUpperArm": Vector3(0, 0, 80), "rightLowerArm": Vector3(0, -15, 0), "rightHand": Vector3(0, 0, 0)}, "low"],
		["controller_low", "controller", "right", {"rightUpperArm": Vector3(0, 0, 75), "rightLowerArm": Vector3(0, 50, 0),
			"leftUpperArm": Vector3(0, 0, -75), "leftLowerArm": Vector3(0, -50, 0)}, "low"],
		# トラッキングで手首をひねったり腕を動かしたりしても、手の中で小物がずれない・指が動き回らない
		["glass_twist", "glass", "right", raised, "twist"],
		["mic_twist", "mic", "right", raised, "twist"],
		["controller_twist", "controller", "right", {"rightUpperArm": Vector3(0, 0, 70), "rightLowerArm": Vector3(0, 60, 0),
			"leftUpperArm": Vector3(0, 0, -70), "leftLowerArm": Vector3(0, -60, 0)}, "twist"],
		["phone2_twist", "phone2", "right", {"rightUpperArm": Vector3(0, 0, 70), "rightLowerArm": Vector3(0, 60, 0),
			"leftUpperArm": Vector3(0, 0, -70), "leftLowerArm": Vector3(0, -60, 0)}, "twist"],
		["glass_to_mouth", "glass", "right", {"rightUpperArm": Vector3(-35, 25, 55), "rightLowerArm": Vector3(0, 135, 0), "rightHand": Vector3.ZERO}, "near"],
		["can_drink_offcenter", "can", "right", {"rightUpperArm": Vector3(-35, 16, 52), "rightLowerArm": Vector3(0, 134, 0), "rightHand": Vector3.ZERO}, "near"],
		# 見た目の設定: [.., 設定]
		["controller_red", "controller", "right", {}, "", {"pad_color": "#c8323c", "scale": 1.25}],
		["controller_small", "controller", "right", {}, "", {"scale": 0.6}],
		["controller_large", "controller", "right", {}, "", {"scale": 1.5}],
		["glass_green", "glass", "right", {}, "", {"drink_color": "#3fae4a", "scale": 1.2}],
		["glass_clear", "glass", "right", {}, "", {"drink_color": "#cfe8ff40"}],
		["phone_image", "phone", "right", {}, "", {"phone_image": _test_image()}],
		["phone2_image", "phone2", "right", {}, "", {"phone_image": _test_image()}],
		# 胸や服が大きいモデル (体の前の面を 8cm 前へ): アーム付きマイクが体に刺さらない
		["boom_big_chest", "boom_mic", "right", {}, "big_chest"],
		["stand_manual", "stand_mic", "right", {}, "", {"stand_auto": false, "stand_height": 1.0, "scale": 1.3}],
		["can_scale_08", "can", "right", {}, "", {"scale": 0.8}],
		["can_scale_10", "can", "right", {}, "", {"scale": 1.0}],
		["can_scale_12", "can", "right", {}, "", {"scale": 1.2}],
		["stand_snap", "stand_mic", "right", {}, "stand_snap"],
	]


func _process(_d: float) -> bool:
	_f += 1
	if _f == 5:
		var r: Dictionary = _m.load_vrm(ProjectSettings.globalize_path("res://../assets/samples/AsorGekki/麻生_月季.vrm"))
		_check("モデルを読み込める", r.get("ok", false))
		_m.camera_rig.apply_params({"distance": 1.25, "target": [0.0, 1.15, 0.0], "yaw_deg": 22.0, "pitch_deg": 4.0})
		return false
	if _f < 20:
		return false
	if _wait > 0:
		_wait -= 1
		if str(_jobs[_i][4]) == "twist":
			_twist_step(120 - _wait)
		elif str(_jobs[_i][4]) == "stand_snap":
			_stand_snap_step(130 - _wait)
		if _wait == 0:
			_finish_job()
		return false
	_i += 1
	if _i >= _jobs.size():
		_m.set_prop("")
		_make_sheet()
		print("TEST_PROPS_RESULT=", "PASS" if _ok else "FAIL")
		return true
	var job: Array = _jobs[_i]
	var vrm = _m.current_vrm
	vrm.vmc_bone_overrides.clear()
	for b in (job[3] as Dictionary).keys():
		var e: Vector3 = job[3][b]
		vrm.vmc_bone_overrides[b] = Quaternion.from_euler(Vector3(deg_to_rad(e.x), deg_to_rad(e.y), deg_to_rad(e.z)))
	# 見た目の設定を初期に戻してから、その場面の設定を当てる
	_m.set_prop_options({"scales": {}, "drink_color": "#a85a12", "pad_color": "#2b2e35", "phone_image": "", "stand_auto": true})
	vrm.props._front_key = -1
	if str(job[4]) == "big_chest":
		vrm.props._ensure_front(vrm, vrm.humanoid)
		for i in vrm.props._front.size():
			if vrm.props._front[i] > -999.0:
				vrm.props._front[i] += 0.08
	_m.set_prop(str(job[1]), str(job[2]))
	if job.size() > 5:
		_m.set_prop_options(job[5])
	_wait = 50
	_twist = {}
	if str(job[4]) == "twist":
		_wait = 120
	elif str(job[4]) == "stand_snap":
		_wait = 130
	if str(job[4]) == "drink":
		_wait = 140
		_m.prop_action("drink")
	return false


## 手首をひねり、腕を少しずつ動かす。持ち終わったあとは、手から見た小物の置き場所と指の曲げを記録する
func _twist_step(t: int) -> void:
	var job: Array = _jobs[_i]
	var vrm = _m.current_vrm
	var base: Dictionary = job[3]
	for b in base:
		var e: Vector3 = base[b]
		if str(b).ends_with("LowerArm"):
			e.y += sin(t * 0.21) * 20.0 * signf(e.y)
		vrm.vmc_bone_overrides[b] = Quaternion.from_euler(e * (PI / 180.0))
	for s in ["left", "right"]:
		if base.has(s + "UpperArm"):
			vrm.vmc_bone_overrides[s + "Hand"] = Quaternion.from_euler(Vector3(sin(t * 0.3) * 0.6, sin(t * 0.17) * 0.3, cos(t * 0.23) * 0.5))
	if t < 60:
		return
	var node: Node3D = vrm.props._node
	for s in ["left", "right"]:
		if not base.has(s + "UpperArm") and not (s == str(job[2])):
			continue
		var rel: Transform3D = vrm.humanoid.get_bone_world_transform(s + "Hand").affine_inverse() * node.global_transform
		var fq: Quaternion = vrm.humanoid.skeleton.get_bone_pose_rotation(vrm.humanoid.get_bone_idx(s + "ThumbDistal"))
		if not _twist.has(s):
			_twist[s] = {"rel": rel, "fq": fq, "dp": 0.0, "da": 0.0, "df": 0.0}
			continue
		var e0: Dictionary = _twist[s]
		var r0: Transform3D = e0.rel
		e0.dp = maxf(float(e0.dp), r0.origin.distance_to(rel.origin))
		e0.da = maxf(float(e0.da), rad_to_deg(r0.basis.get_rotation_quaternion().angle_to(rel.basis.get_rotation_quaternion())))
		e0.df = maxf(float(e0.df), rad_to_deg((e0.fq as Quaternion).angle_to(fq)))


func _finish_job() -> void:
	var job: Array = _jobs[_i]
	var vrm = _m.current_vrm
	var props = vrm.props
	var node: Node3D = props._node
	_check("%s: 小物が出る" % job[0], node != null and node.visible)
	if node != null:
		var h := str(job[2])
		var kind := str(props.PROPS[str(job[1])].kind)
		var hands := ["left", "right"] if kind == "two" else ([h] if kind == "single" else [])
		for s in hands:
			var root_inv: Transform3D = vrm.global_transform.affine_inverse()
			var wr: Vector3 = root_inv * vrm.humanoid.get_bone_world_transform(s + "Hand").origin
			var d := wr.distance_to(node.position)
			print("  %s %s hand-prop %.3f" % [job[0], s, d])
			_check("%s: %s の手と小物が近い" % [job[0], s], d < 0.16 * maxf(props.get_scale(), 1.0))
		if str(job[1]) in ["can", "coffee", "glass"] and str(job[4]) in ["", "low"]:
			var upd: float = node.basis.y.normalized().dot(Vector3.UP)
			print("  up dot %.3f" % upd)
			_check("%s: 飲み口が上を向く" % job[0], upd > 0.97)
		if str(job[1]) in ["can", "coffee", "glass"]:
			# 親指の先の関節が、筒の外にある (筒の中へ沈まない)
			var ginv: Transform3D = node.global_transform.affine_inverse()
			var tl: Vector3 = ginv * vrm.humanoid.get_bone_world_transform(h + "ThumbDistal").origin
			var rr := Vector2(tl.x, tl.z).length() * node.global_transform.basis.get_scale().x
			var r0: float = float(props.PROPS[str(job[1])].r) * props.get_scale()
			print("  thumb r %.4f / %.4f" % [rr, r0])
			_check("%s: 親指が筒に沈まない" % job[0], rr > r0)
		if kind in ["single", "two"]:
			# 指の関節と指先が、小物の面の外にある (めり込まない) ＋ 親指・中指・薬指が面から浮きすぎていない
			var sdf: Callable = props._node_sdf()
			var worst := INF
			var worst_at := ""
			var thumb_dists := {}
			var thumb_local_ys := {}
			var max_grip_d := 0.0
			var max_thumb_cost := 0.0
			var root_inv_g: Transform3D = vrm.global_transform.affine_inverse()
			var node_inv: Transform3D = node.global_transform.affine_inverse()
			var sc_g := maxf(props.get_scale(), 1.0)
			for s2 in hands:
				var sol2: Dictionary = props._grip_for(vrm, vrm.humanoid, props.PROPS[str(job[1])], s2)
				max_thumb_cost = maxf(max_thumb_cost, float(sol2.get("thumb_cost", 1.0)))
				for fn in ["Thumb", "Index", "Middle", "Ring", "Little"]:
					var names := [s2 + "ThumbMetacarpal", s2 + "ThumbProximal", s2 + "ThumbDistal"] if fn == "Thumb" else [s2 + fn + "Proximal", s2 + fn + "Intermediate", s2 + fn + "Distal"]
					var pts := []
					for n in names:
						pts.append(root_inv_g * vrm.humanoid.get_bone_world_transform(n).origin)
					var tip_k := 0.9 if fn == "Thumb" else 0.8
					pts.append(pts[2] + (pts[2] - pts[1]) * tip_k)
					for i in range(1, 4):
						for t in [0.5, 1.0]:
							var dd := float(sdf.call((pts[i - 1] as Vector3).lerp(pts[i], t)))
							if dd < worst:
								worst = dd
								worst_at = "%s%s%d" % [s2, fn, i]
					var tip_d := float(sdf.call(pts[3]))
					if fn == "Thumb":
						thumb_dists[s2] = tip_d
						thumb_local_ys[s2] = (node_inv * (vrm.global_transform * (pts[3] as Vector3))).y
					elif fn in ["Middle", "Ring"]:
						max_grip_d = maxf(max_grip_d, tip_d)
			print("  finger-surface min %.4f (%s), thumb_d=%s, grip_tip_max=%.4f, thumb_cost=%.4f" % [worst, worst_at, str(thumb_dists), max_grip_d, max_thumb_cost])
			_check("%s: 指が小物にめり込まない" % job[0], worst > 0.002)
			for s2 in thumb_dists:
				_check("%s: %s の親指が小物から浮かない" % [job[0], s2], float(thumb_dists[s2]) < 0.026 * sc_g)
			_check("%s: 中指・薬指が小物から浮かない" % job[0], max_grip_d < 0.035 * sc_g)
			_check("%s: 親指の探索が収束している" % job[0], max_thumb_cost < 0.25)
			if kind == "two" and thumb_local_ys.has("left") and thumb_local_ys.has("right"):
				var y_diff := absf(float(thumb_local_ys.left) - float(thumb_local_ys.right)) * node.global_transform.basis.get_scale().y
				print("  two-hand thumb y diff %.4f" % y_diff)
				_check("%s: 左右の親指の高さが大きくズレない" % job[0], y_diff < 0.035 * sc_g)
			if str(job[1]) == "can":
				_check("%s: 缶の親指が面に添う" % job[0], float(thumb_dists.get(h, 1.0)) < 0.022 * sc_g and max_thumb_cost < 0.15)
			if str(job[1]) == "controller":
				for s2 in hands:
					var sol2_c: Dictionary = props._grip_for(vrm, vrm.humanoid, props.PROPS["controller"], s2)
					var tv: Vector3 = sol2_c.get("thumb_v", Vector3.ZERO)
					_check("%s: %s の親指角度が人間の可動域内" % [job[0], s2],
						tv.x >= -0.66 and tv.x <= 0.71 and tv.y >= -0.21 and tv.y <= 1.21 and tv.z >= -1.41 and tv.z <= 0.61)
				if str(job[0]) == "controller_small":
					_check("controller_small: 小型コントローラーに中指・薬指が追従して沿う", max_grip_d < 0.025)
		if str(job[0]) == "controller":
			var mid_p: Vector3 = node.global_transform.affine_inverse() * vrm.humanoid.get_bone_world_transform("rightMiddleIntermediate").origin
			var rng_p: Vector3 = node.global_transform.affine_inverse() * vrm.humanoid.get_bone_world_transform("rightRingIntermediate").origin
			print("  controller lower grip y mid=%.4f ring=%.4f" % [mid_p.y, rng_p.y])
			_check("controller: 中指・薬指がグリップ下寄りを握る", mid_p.y < -0.015 and rng_p.y < -0.015)
		if str(job[4]) == "twist":
			for s3 in _twist:
				var e3: Dictionary = _twist[s3]
				print("  %s twist: pos %.4f m, rot %.2f deg, thumb %.2f deg" % [s3, e3.dp, e3.da, e3.df])
				_check("%s: %s の手の中で小物がずれない" % [job[0], s3], float(e3.dp) < 0.002 and float(e3.da) < 1.0)
				_check("%s: %s の指が動き回らない" % [job[0], s3], float(e3.df) < 0.5)
			_check("%s: ずれを測れた" % job[0], not _twist.is_empty())
		if str(job[4]) == "low":
			var ri: Transform3D = vrm.global_transform.affine_inverse()
			var k_c: float = props._context(vrm, vrm.humanoid, vrm.last_composed_bones).k
			if str(job[1]) == "glass":
				var hy: float = (ri * vrm.humanoid.get_bone_world_transform("hips").origin).y
				print("  glass y %.3f hips %.3f" % [node.position.y, hy])
				_check("%s: 飲み物は腰より下へ行かない" % job[0], node.position.y > hy + props.DRINK_MIN_ABOVE_HIPS * k_c - 0.01)
			else:
				var hy2: float = (ri * vrm.humanoid.get_bone_world_transform("hips").origin).y
				var cy: float = node.position.y
				print("  pad y %.3f hips %.3f" % [cy, hy2])
				_check("%s: コントローラーは腰より下へ行かない" % job[0], cy > hy2 + props.PAD_MIN_ABOVE_HIPS * k_c - 0.05)
			# 体の前にあり、肘は前へ曲がる (手が体の後ろへ行かない)
			var ctx_l: Dictionary = props._context(vrm, vrm.humanoid, vrm.last_composed_bones)
			var rel_l: Vector3 = (ctx_l.q_chest as Quaternion).inverse() * (node.position - (ctx_l.chest as Vector3))
			print("  low rel z %.3f" % rel_l.z)
			_check("%s: 小物が体の前にある" % job[0], rel_l.z > 0.08)
			var sd := str(job[2])
			var sh: Vector3 = ri * vrm.humanoid.get_bone_world_transform(sd + "UpperArm").origin
			var el: Vector3 = ri * vrm.humanoid.get_bone_world_transform(sd + "LowerArm").origin
			var wr2: Vector3 = ri * vrm.humanoid.get_bone_world_transform(sd + "Hand").origin
			var fwd_l: Vector3 = ctx_l.fwd
			print("  elbow fwd %.3f wrist fwd %.3f" % [(el - sh).dot(fwd_l), (wr2 - el).dot(fwd_l)])
			_check("%s: 前腕が体の前へ向く (肘が逆に曲がらない)" % job[0], (wr2 - el).dot(fwd_l) > 0.05)
		if str(job[4]) == "near":
			var ax_y := node.basis.y.normalized()
			var ax_z := node.basis.z.normalized()
			var tilt := rad_to_deg(ax_y.angle_to(Vector3.UP))
			print("  tilt %.1f y=%s z=%s" % [tilt, str(ax_y), str(ax_z)])
			_check("%s: 口に近づけると横倒しにならず口正面へ傾く" % job[0], tilt > 30.0 and ax_y.dot(Vector3(0, 0, -1)) > 0.45 and absf(ax_y.x) < 0.15)
			if str(job[0]) == "can_drink_offcenter":
				_check("%s: 手が缶の上へ裏返らず外側から握る" % job[0], ax_z.x > 0.4)
		if str(job[0]) == "coffee_drink":
			pass
		if str(job[1]) == "stand_mic":
			_check("スタンドの底が床にある", absf(node.position.y) < 0.03)
			if str(job[0]) == "stand_mic":
				var mouth: Vector3 = props._context(vrm, vrm.humanoid, vrm.last_composed_bones).mouth
				var head_n: Node3D = node.get_node("Prop/Head")
				var tip: Vector3 = vrm.global_transform.affine_inverse() * head_n.global_transform * Vector3(0, props.MIC_TIP, 0)
				print("  mouth-tip %.3f" % mouth.distance_to(tip))
				_check("スタンドのマイクが口に埋まらない", mouth.distance_to(tip) > 0.06)
		if str(job[1]) == "boom_mic":
			var ctx_b: Dictionary = props._context(vrm, vrm.humanoid, vrm.last_composed_bones)
			# マイクの胴と受けが、体の前の面より前にある
			var mic_c: Node3D = node.get_node("Prop/Mic")
			var qi: Quaternion = (ctx_b.q_chest as Quaternion).inverse()
			var clear := INF
			for pl in props._boom_points():
				var rel: Vector3 = qi * ((mic_c.transform * (pl as Vector3)) - (ctx_b.chest as Vector3))
				var fz: float = props._front_at(rel, 0.01)
				if fz > -999.0:
					clear = minf(clear, rel.z - fz)
			print("  boom body clearance %.3f" % clear)
			_check("%s: マイク (受け・ケーブルを含む) が体に刺さらない" % job[0], clear > 0.012)
			var mic_n: Node3D = node.get_node("Prop/Mic")
			var pop_p: Vector3 = mic_n.transform * Vector3(0, 0, props.BOOM_POP)
			var d_pop: float = pop_p.distance_to(ctx_b.mouth)
			var d_mic: float = mic_n.position.distance_to(ctx_b.mouth)
			print("  boom mouth-pop %.3f mouth-mic %.3f" % [d_pop, d_mic])
			_check("%s: ポップガードが顔に当たらない" % job[0], d_pop > 0.09)
			print("  boom pop-mouth height %.4f" % (pop_p.y - (ctx_b.mouth as Vector3).y))
			_check("%s: ポップガードの真ん中が口の高さ" % job[0], absf(pop_p.y - (ctx_b.mouth as Vector3).y) < 0.01)
			_check("%s: マイクが口の近くにある" % job[0], d_mic < 0.25)
			# 腕がつながっている: 腕 1 → 関節 → 腕 2 → マイクの受け (机に留める金具は出さない)
			var a1: Node3D = node.get_node("Prop/Arm1")
			var a2: Node3D = node.get_node("Prop/Arm2")
			var mount: Vector3 = mic_n.transform * props.BOOM_MOUNT
			var gap1: float = (a1.transform * Vector3(0, 1, 0)).distance_to(a2.position)
			var gap2: float = (a2.transform * Vector3(0, 1, 0)).distance_to(mount)
			print("  boom gaps %.4f %.4f" % [gap1, gap2])
			_check("%s: アームがつながっている" % job[0], gap1 < 0.002 and gap2 < 0.002)
			_check("%s: 留める金具は出さない" % job[0], not (node.get_node("Prop/Clamp") as Node3D).visible)
			# 付け根は顔より手前 (アームが体の前を横切って顔や胸を隠さない)
			_check("%s: アームの付け根が手前にある" % job[0], a1.position.z > (ctx_b.mouth as Vector3).z + 0.1)
			# アームは「アームの側」から出る
			var side_x: float = a1.position.x - (ctx_b.mouth as Vector3).x
			_check("%s: アームが選んだ側から出る" % job[0], side_x < -0.1 if str(job[2]) == "right" else side_x > 0.1)
			# 手は引っ張らない (腕の骨は小物の処理で上書きされない)
			_check("%s: 手を使わない" % job[0], float(props._pole_w.right) == 0.0 and float(props._pole_w.left) == 0.0)
	if node != null and job.size() > 5:
		_check_look(job, props, node)
	var img: Image = get_root().get_texture().get_image()
	img.save_png(_out.path_join(str(job[0]) + ".png"))
	_shots.append([str(job[0]), img])


var _stand_snap := {}


func _aim_arm(vrm, side: String, goal_local: Vector3) -> void:
	var hum = vrm.humanoid
	var skel: Skeleton3D = hum.skeleton
	var xf: Transform3D = vrm.global_transform.affine_inverse() * skel.global_transform
	var sh: Vector3 = xf * skel.get_bone_global_rest(hum.get_bone_idx(side + "UpperArm")).origin
	var el: Vector3 = xf * skel.get_bone_global_rest(hum.get_bone_idx(side + "LowerArm")).origin
	var wr: Vector3 = xf * skel.get_bone_global_rest(hum.get_bone_idx(side + "Hand")).origin
	var lu := sh.distance_to(el)
	var ll := el.distance_to(wr)
	var dv := goal_local - sh
	var dist := clampf(dv.length(), absf(lu - ll) + 0.02, (lu + ll) * 0.98)
	var n := dv.normalized()
	var sgn := 1.0 if side == "left" else -1.0
	var pole := Vector3(sgn * 0.35, -0.85, -0.35).normalized()
	var b := (pole - n * pole.dot(n)).normalized()
	var cos_a := clampf((lu * lu + dist * dist - ll * ll) / (2.0 * lu * dist), -1.0, 1.0)
	var sin_a := sqrt(maxf(0.0, 1.0 - cos_a * cos_a))
	var new_el := sh + n * (cos_a * lu) + b * (sin_a * lu)
	var new_wr := sh + n * dist
	var dq_u: Quaternion = vrm.props._arc(el - sh, new_el - sh)
	var dq_l: Quaternion = vrm.props._arc(wr - el, new_wr - new_el)
	vrm.vmc_bone_overrides[side + "UpperArm"] = dq_u
	vrm.vmc_bone_overrides[side + "LowerArm"] = (dq_u.inverse() * dq_l).normalized()
	vrm.vmc_bone_overrides[side + "Hand"] = Quaternion.IDENTITY


func _stand_snap_step(t: int) -> void:
	var vrm = _m.current_vrm
	var props = vrm.props
	if props._node == null:
		return
	var head_n: Node3D = props._node.get_node_or_null("Prop/Head")
	if head_n == null:
		return
	var ri: Transform3D = vrm.global_transform.affine_inverse()
	var pivot: Vector3 = ri * head_n.global_transform.origin
	var base: Vector3 = props._stand_base
	var palm := func() -> Vector3:
		var pl: Vector3 = props._palm_local(vrm.humanoid, ri, "right")
		var wr: Vector3 = ri * vrm.humanoid.get_bone_world_transform("rightHand").origin
		var q: Quaternion = props._chain_rot(vrm.humanoid, vrm.last_composed_bones, "rightHand")
		return wr + Basis(q) * pl
	if t == 25:
		_stand_snap.clear()
		_aim_arm(vrm, "right", Vector3(base.x - 0.08, pivot.y - 0.14, base.z - 0.06))
	elif t == 60:
		var p_hi: Vector3 = palm.call()
		var h_hi := Vector2(p_hi.x - pivot.x, p_hi.z - pivot.z).length()
		print("  stand_snap high mode=%s w=%.3f h_dist=%.4f y=%.3f" % [props._pole_mode.right, props._pole_w.right, h_hi, p_hi.y])
		_check("stand_snap: 棒の上側にスナップする", str(props._pole_mode.right) == "pole" and float(props._pole_w.right) > 0.95 and h_hi < 0.04)
		_stand_snap["hi_y"] = p_hi.y
		_aim_arm(vrm, "right", Vector3(base.x - 0.08, pivot.y - 0.34, base.z - 0.06))
	elif t == 95:
		var p_lo: Vector3 = palm.call()
		var h_lo := Vector2(p_lo.x - pivot.x, p_lo.z - pivot.z).length()
		var dy := float(_stand_snap.get("hi_y", 0.0)) - p_lo.y
		print("  stand_snap low mode=%s w=%.3f h_dist=%.4f y=%.3f dy=%.3f" % [props._pole_mode.right, props._pole_w.right, h_lo, p_lo.y, dy])
		_check("stand_snap: 棒に横スナップしたまま上下に動く", str(props._pole_mode.right) == "pole" and float(props._pole_w.right) > 0.95 and h_lo < 0.04 and dy > 0.08)
		var head_w: Vector3 = ri * (head_n.global_transform * Vector3(0, props.STAND_MIC_GRIP_Y, 0))
		_aim_arm(vrm, "right", head_w + Vector3(-0.07, 0.0, -0.05))
	elif t == 130:
		var head_w2: Vector3 = ri * (head_n.global_transform * Vector3(0, props.STAND_MIC_GRIP_Y, 0))
		var p_mic: Vector3 = palm.call()
		var dm := p_mic.distance_to(head_w2)
		var mic_dir: Vector3 = (ri.basis * head_n.global_transform.basis.y).normalized()
		var mp: Vector3 = ri * vrm.humanoid.get_bone_world_transform("rightMiddleProximal").origin
		var mp_perp := mp.distance_to(head_w2 + mic_dir * (mp - head_w2).dot(mic_dir))
		print("  stand_snap mic mode=%s w=%.3f mic_dist=%.4f mid_perp=%.4f" % [props._pole_mode.right, props._pole_w.right, dm, mp_perp])
		_check("stand_snap: マイクにスナップする", str(props._pole_mode.right) == "mic" and float(props._pole_w.right) > 0.95 and dm < 0.04 and mp_perp < 0.045)


## 試し用の画像 (上が赤、下が青の縦長。上下・向きを見分けられる)
func _test_image() -> String:
	var path := OS.get_cache_dir().path_join("utsushimirror_test_phone.png")
	var img := Image.create(360, 640, false, Image.FORMAT_RGB8)
	for y in 640:
		for x in 360:
			img.set_pixel(x, y, Color(1, 0.2, 0.2) if y < 200 else (Color(0.2, 0.3, 1) if y > 440 else Color(1, 1, 1)))
	img.save_png(path)
	return path


func _check_look(job: Array, props, node: Node3D) -> void:
	var opt: Dictionary = job[5]
	var inst: Node3D = node.get_node_or_null("Prop")
	if opt.has("scale"):
		var want: float = opt.scale
		var got: float = inst.scale.x if str(job[1]) != "stand_mic" else (inst.get_node("Head") as Node3D).basis.get_scale().x
		_check("%s: 大きさが %.2f 倍" % [job[0], want], absf(got - want) < 0.02)
	var want_mats := {}
	if opt.has("pad_color"):
		want_mats["pad_shell"] = Color(str(opt.pad_color))
	if opt.has("drink_color"):
		want_mats["glass_drink"] = Color(str(opt.drink_color))
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		for i in m.mesh.get_surface_count():
			var src := m.mesh.surface_get_material(i)
			if src == null:
				continue
			var ov := m.get_surface_override_material(i) as BaseMaterial3D
			if want_mats.has(src.resource_name):
				_check("%s: %s の色" % [job[0], src.resource_name], ov != null and ov.albedo_color.is_equal_approx(want_mats[src.resource_name]))
				var want_clear: bool = (want_mats[src.resource_name] as Color).a < 0.999
				_check("%s: %s の透け方" % [job[0], src.resource_name], ov != null and (ov.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA) == want_clear)
			if opt.has("phone_image") and src.resource_name == "phone_screen":
				_check("%s: 画面に画像が映る" % job[0], ov != null and ov.emission_texture != null)
	if opt.has("stand_auto"):
		var head: Node3D = inst.get_node("Head")
		var hy: float = (node.transform * head.position).y
		print("  stand head y %.3f" % hy)
		_check("スタンドのマイクの高さを自分で決められる", absf(hy - (float(opt.stand_height) - 0.07 * float(opt.get("scale", 1.0)))) < 0.05)


func _make_sheet() -> void:
	if _shots.is_empty():
		return
	var w := 380
	var h := 420
	var cols := 4
	var rows := int(ceil(_shots.size() / float(cols)))
	var sheet := Image.create(w * cols, h * rows, false, Image.FORMAT_RGBA8)
	for i in _shots.size():
		var src: Image = _shots[i][1]
		src.convert(Image.FORMAT_RGBA8)
		var sw := src.get_width()
		var sh := src.get_height()
		var crop_w := mini(sw, int(sh * w / float(h)))
		var piece := src.get_region(Rect2i((sw - crop_w) / 2, 0, crop_w, sh))
		piece.resize(w, h)
		sheet.blit_rect(piece, Rect2i(0, 0, w, h), Vector2i((i % cols) * w, (i / cols) * h))
	sheet.save_png(_out.path_join("sheet.png"))
