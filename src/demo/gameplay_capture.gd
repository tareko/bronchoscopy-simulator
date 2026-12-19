extends SceneTree

## Deterministic desktop-gameplay capture for `tools/render_gameplay.sh`.
##
## Instantiates the real `src/main.tscn` scene, drives the real Endoscope and
## ProcedureLog through a pure-pursuit autopilot to RB6, switches between the
## external preview and the endoscopic view, and saves frames for ffmpeg. This is
## a capture of the shipping desktop scene, not a separate staged crowd-pleaser.
##
## Run through the shell wrapper:
##   ./tools/render_gameplay.sh
##
## Env overrides: CAP_OUT, CAP_INTRO, CAP_NAV, CAP_END, CAP_SPEED.
## CAP_SPEED is millimetres of insertion per 90 Hz simulation tick.

const FPS := 30
const PHYS_STEPS := 3
const DT := 1.0 / 90.0

var main
var tree
var scope
var log
var title_label: Label
var subtitle_label: Label
var caption_label: Label
var out_dir := "res://video/gameplay"
var intro_frames := 45
var nav_frames := 190
var end_frames := 75
var captured := 0
var insert_speed := 0.6


func _initialize() -> void:
	var env := OS.get_environment
	out_dir = env.call("CAP_OUT") if env.call("CAP_OUT") != "" else out_dir
	intro_frames = int(env.call("CAP_INTRO")) if env.call("CAP_INTRO") != "" else intro_frames
	nav_frames = int(env.call("CAP_NAV")) if env.call("CAP_NAV") != "" else nav_frames
	end_frames = int(env.call("CAP_END")) if env.call("CAP_END") != "" else end_frames
	insert_speed = float(env.call("CAP_SPEED")) if env.call("CAP_SPEED") != "" else insert_speed
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))
	var scene = load("res://src/main.tscn")
	main = scene.instantiate()
	root.add_child(main)
	_run()


func _build_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 2
	main.add_child(layer)
	title_label = _make_label(layer, 52)
	_anchor_band(title_label, 0.0, 0.0, 56.0, 116.0)
	subtitle_label = _make_label(layer, 24)
	_anchor_band(subtitle_label, 0.0, 0.0, 112.0, 156.0)
	caption_label = _make_label(layer, 30)
	_anchor_band(caption_label, 1.0, 1.0, -96.0, -48.0)
	title_label.text = "Bronchoscopy Simulator — Desktop Mode"
	subtitle_label.text = "No headset required  ·  W/S insert-retract  ·  A/D deflect  ·  Q/E torque  ·  Tab view"
	title_label.modulate.a = 1.0
	subtitle_label.modulate.a = 1.0
	caption_label.visible = false


func _make_label(layer: CanvasLayer, font_size: int) -> Label:
	var label := Label.new()
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.92))
	label.add_theme_constant_override("outline_size", 8)
	label.add_theme_color_override("font_color", Color(0.93, 0.97, 1.0, 0.97))
	layer.add_child(label)
	return label


## Anchor an overlay label across the full width. Using anchors (rather than
## pixel positions from root.size) keeps captions on-screen under the project's
## canvas_items stretch scaling.
func _anchor_band(label: Control, anchor_top: float, anchor_bottom: float,
		offset_top: float, offset_bottom: float) -> void:
	label.anchor_left = 0.0
	label.anchor_right = 1.0
	label.anchor_top = anchor_top
	label.anchor_bottom = anchor_bottom
	label.offset_left = 0.0
	label.offset_right = 0.0
	label.offset_top = offset_top
	label.offset_bottom = offset_bottom


func _run() -> void:
	for i in 3:
		await process_frame
	# We drive the simulation ourselves for deterministic frame stepping.
	main.set_process(false)
	main.set_physics_process(false)
	tree = main.tree
	scope = main.scope
	log = main.log
	_build_overlay()
	var total := intro_frames + nav_frames + end_frames
	for frame in total:
		var phase := "intro"
		var advance := false
		if frame >= intro_frames and frame < intro_frames + nav_frames:
			phase = "nav"
			advance = true
			main._scope_view = true
		elif frame >= intro_frames + nav_frames:
			phase = "end"
			advance = true
			main._scope_view = false
		else:
			main._scope_view = false
		_update_overlay(phase, frame)
		if advance:
			for step in PHYS_STEPS:
				var command := _autopilot_command(tree, scope, "RB6")
				var report: Dictionary = scope.advance(
					float(command["insert"]), float(command["lever"]),
					float(command["roll"]), DT)
				log.track_frame(DT, report)
		main._update_visuals()
		# The external head is preview-only; never let it cover the endoscopic
		# capture near the tight laryngeal bend.
		if phase == "nav" and main._head_anatomy != null:
			main._head_anatomy.visible = false
		await RenderingServer.frame_post_draw
		var image: Image = root.get_texture().get_image()
		image.save_png("%s/frame_%05d.png" % [out_dir, frame])
		captured += 1
		if frame % 30 == 0:
			print("capture: frame %d/%d phase=%s segment=%s depth=%.0f mm" % [
				frame, total, phase, scope.get_current_label(), scope.get_insertion_depth_mm()])
	print("captured %d frames to %s (segment %s, depth %.0f mm)" % [
		captured, out_dir, scope.get_current_label(), scope.get_insertion_depth_mm()])
	quit(0)


func _update_overlay(phase: String, frame: int) -> void:
	if phase == "intro":
		title_label.visible = true
		subtitle_label.visible = true
		caption_label.visible = false
		var fade := clampf(float(intro_frames - frame) / 12.0, 0.0, 1.0)
		title_label.modulate.a = fade
		subtitle_label.modulate.a = fade
	elif phase == "nav":
		title_label.visible = false
		subtitle_label.visible = false
		caption_label.visible = true
		caption_label.text = "Endoscopic view — navigating to RB6 (superior segment, right lower lobe)"
		caption_label.modulate.a = minf(1.0, float(frame - intro_frames) / 12.0)
	else:
		title_label.visible = false
		subtitle_label.visible = false
		caption_label.visible = true
		caption_label.text = "External preview — travelled scope path and tip, with session HUD"
		caption_label.modulate.a = 1.0


func _autopilot_command(p_tree, p_scope, target: String) -> Dictionary:
	var poly := PackedVector3Array()
	for label in p_tree.route_to(target):
		poly.append(p_tree.start_of(label))
	poly.append(p_tree.end_of(target))
	var look := _lookahead_point(poly, p_scope.get_tip(), 20.0)
	var forward: Vector3 = p_scope.get_tip_direction()
	var to_look: Vector3 = (look - p_scope.get_tip()).normalized()
	if to_look.dot(forward) > 0.9995:
		return {"insert": insert_speed, "lever": 0.0, "roll": 0.0}
	var desired_axis: Vector3 = forward.cross(to_look).normalized()
	var signer := 1.0
	if desired_axis.dot(p_scope.bend_axis) < 0.0:
		signer = -1.0
	var target_axis: Vector3 = desired_axis * signer
	var roll_err: float = rad_to_deg(p_scope.bend_axis.signed_angle_to(target_axis, forward))
	var lever: float = signer * clampf(
		forward.angle_to(to_look) / deg_to_rad(p_scope.max_deflection_deg), -1.0, 1.0)
	return {"insert": insert_speed, "lever": lever, "roll": clampf(roll_err, -25.0, 25.0)}


func _lookahead_point(poly: PackedVector3Array, tip: Vector3, lookahead_mm: float) -> Vector3:
	if poly.size() < 2:
		return tip
	var best_s := 0.0
	var best_dist := INF
	var arc := 0.0
	var total := 0.0
	for i in range(1, poly.size()):
		var a := poly[i - 1]
		var b := poly[i]
		var seg := a.distance_to(b)
		if seg < 0.0001:
			continue
		var t := clampf((tip - a).dot(b - a) / (seg * seg), 0.0, 1.0)
		var dist := tip.distance_to(a.lerp(b, t))
		if dist < best_dist:
			best_dist = dist
			best_s = arc + seg * t
		arc += seg
		total = arc
	var want := minf(best_s + lookahead_mm, total)
	arc = 0.0
	for i in range(1, poly.size()):
		var a := poly[i - 1]
		var b := poly[i]
		var seg := a.distance_to(b)
		if seg < 0.0001:
			continue
		if arc + seg >= want:
			return a.lerp(b, (want - arc) / seg)
		arc += seg
	return poly[poly.size() - 1]
