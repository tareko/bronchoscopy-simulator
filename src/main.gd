extends Node3D

## Desktop entry point and VR bootstrap.
##
## Runs headless-friendly: with no headset the scene is driven from the
## keyboard so the scope model, anatomy and metrics can be developed and
## tested on a laptop. Launch with `scripts/run.sh --vr` to bring up OpenXR.
##
## Simulation runs in `_physics_process` at the fixed 90 Hz project tick so
## metrics and the insertion ratchet do not depend on display frame rate.
## Visuals follow in `_process`.

const AirwayTreeScript := preload("res://src/anatomy/airway_tree.gd")
const EndoscopeScript := preload("res://src/scope/endoscope.gd")
const ProcedureLogScript := preload("res://src/metrics/procedure_log.gd")
const TrackingSanityScript := preload("res://src/xr/tracking_sanity.gd")
const VRScopeInputScript := preload("res://src/xr/vr_scope_input.gd")
const VhpAnatomyScript := preload("res://src/anatomy/vhp_anatomy.gd")
const TREE_PATH := "res://assets/anatomy/generic_adult.json"
const MM_TO_M := 0.001

## World placement of the airway relative to the XR play-space origin (floor).
## The entry (incisors) sits at chest height, 40 cm in front of the player, so
## the airway is not rooted at the floor below their feet. Also applied to the
## desktop cameras so both modes frame the same scene.
@export var scene_offset := Vector3(0.0, 1.25, -0.40)

var tree: AirwayTree
var scope: Endoscope
var log: ProcedureLog

var _airway_mesh: MeshInstance3D
var _trach_mesh: MeshInstance3D
var _vhp_anatomy: VhpAnatomy
var _vhp_route := PackedVector3Array()
var _vhp_route_cum := PackedFloat32Array()
var _scope_lines: MeshInstance3D
var _tip_marker: MeshInstance3D
var _camera: Camera3D
var _scope_camera: Camera3D
var _scope_torch: SpotLight3D
var _preview_light: OmniLight3D
var _hud: Label
var _origin: XROrigin3D
var _xr_camera: XRCamera3D
var _scope_view := false
var _vr_input: RefCounted = null
var _left_hand: XRController3D = null
var _right_hand: XRController3D = null
var _session_archived := false

# head-tracking sanity sampling (see src/xr/tracking_sanity.gd)
var _track_elapsed := 0.0
var _track_started := false
var _track_first_pos := Vector3.ZERO
var _track_first_quat := Quaternion.IDENTITY
var _track_pos_span := 0.0
var _track_rot_span := 0.0
var _track_verdict := ""
var _track_retry_noted := false


func _ready() -> void:
	_register_desktop_actions()

	tree = AirwayTreeScript.new()
	if tree.load_from_file(TREE_PATH) != OK:
		push_error("Failed to load airway tree; see console for details")
		return
	print(tree.summary())

	scope = EndoscopeScript.new()
	scope.tree = tree
	scope.reset()

	log = ProcedureLogScript.new()
	_start_log()

	_build_scene()
	_setup_xr_if_available()
	_update_visuals()


func _register_desktop_actions() -> void:
	var bindings := {
		"sim_insert": KEY_W,
		"sim_withdraw": KEY_S,
		"sim_deflect_left": KEY_A,
		"sim_deflect_right": KEY_D,
		"sim_roll_left": KEY_Q,
		"sim_roll_right": KEY_E,
	}
	for action in bindings:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		var event := InputEventKey.new()
		event.physical_keycode = bindings[action]
		InputMap.action_add_event(action, event)
	if not InputMap.has_action("sim_reset"):
		InputMap.add_action("sim_reset")
		var reset_key := InputEventKey.new()
		reset_key.physical_keycode = KEY_R
		InputMap.action_add_event("sim_reset", reset_key)
	if not InputMap.has_action("sim_toggle_view"):
		InputMap.add_action("sim_toggle_view")
		var tab_key := InputEventKey.new()
		tab_key.physical_keycode = KEY_TAB
		InputMap.action_add_event("sim_toggle_view", tab_key)


func _new_log() -> ProcedureLog:
	var fresh := ProcedureLogScript.new()
	fresh.start("free_flight", tree.name, "", tree.bronchopulmonary_segments())
	fresh.scope_radius_mm = scope.scope_radius_mm
	return fresh


func _start_log() -> void:
	log = _new_log()
	_session_archived = false


func _build_scene() -> void:
	_airway_mesh = MeshInstance3D.new()
	_airway_mesh.name = "Airway"
	# Full CSG union keeps the glottis physically open into TRACH. The VHP
	# cavity covers the oral/pharyngeal/laryngeal/upper-tracheal lumen, so the
	# ENTRY and TRACH CSG wall triangles are excluded from the main mesh; a
	# separate TRACH mesh switches in at the 150 mm hand-off.
	_airway_mesh.mesh = AirwayMeshBuilder.build(tree,
		AirwayMeshBuilder.default_material(), self,
		PackedStringArray(["ENTRY", "TRACH"]))
	# Procedural mucosa, shared with the demo renderer: without it the inside of
	# a wide tube reads as flat lit/unlit planes rather than a lumen.
	var tissue := ShaderMaterial.new()
	tissue.shader = load("res://src/anatomy/airway_tissue.gdshader")
	_airway_mesh.material_override = tissue
	_airway_mesh.scale = Vector3.ONE * MM_TO_M
	_airway_mesh.position = scene_offset
	add_child(_airway_mesh)
	_trach_mesh = MeshInstance3D.new()
	_trach_mesh.name = "TracheaCSG"
	_trach_mesh.mesh = AirwayMeshBuilder.build(tree,
		AirwayMeshBuilder.default_material(), self,
		PackedStringArray(["ENTRY"]), PackedStringArray(["TRACH"]))
	_trach_mesh.material_override = tissue
	_trach_mesh.scale = Vector3.ONE * MM_TO_M
	_trach_mesh.position = scene_offset
	_trach_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_trach_mesh)

	# Route A anatomy: head/neck, tongue, epiglottis and vocal folds derived
	# from the Visible Human Additional Head dataset (NLM public domain).
	_vhp_anatomy = VhpAnatomyScript.build()
	_vhp_anatomy.name = "VhpAnatomy"
	_vhp_anatomy.position = scene_offset
	_vhp_anatomy.scale = Vector3.ONE * MM_TO_M
	add_child(_vhp_anatomy)
	_load_vhp_route()

	# Visible scope path and tip marker for the external preview / VR view.
	_scope_lines = MeshInstance3D.new()
	_scope_lines.name = "ScopePath"
	_scope_lines.position = scene_offset
	var line_material := StandardMaterial3D.new()
	line_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	line_material.albedo_color = Color(1.0, 0.55, 0.25)
	line_material.no_depth_test = true
	_scope_lines.material_override = line_material
	add_child(_scope_lines)

	_tip_marker = MeshInstance3D.new()
	_tip_marker.name = "ScopeTip"
	var marker_material := StandardMaterial3D.new()
	marker_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	marker_material.albedo_color = Color(1.0, 0.72, 0.30)
	marker_material.emission_enabled = true
	marker_material.emission = Color(1.0, 0.55, 0.15)
	marker_material.emission_energy_multiplier = 2.5
	var sphere := SphereMesh.new()
	sphere.radius = 0.0028
	sphere.height = 0.0056
	_tip_marker.mesh = sphere
	_tip_marker.material_override = marker_material
	_tip_marker.position = scene_offset
	add_child(_tip_marker)

	# There is no key/sky light inside the patient: the only illumination in the
	# airway is the scope's own tip light. The world is black so the lumen falls
	# off into darkness with distance, as in real bronchoscopy.
	var ambient := WorldEnvironment.new()
	ambient.name = "DarkEnvironment"
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.005, 0.005, 0.006)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.0, 0.0, 0.0)
	env.ambient_light_energy = 0.0
	ambient.environment = env
	add_child(ambient)

	_camera = Camera3D.new()
	_camera.name = "PreviewCamera"
	_camera.fov = 60.0
	_camera.near = 0.001
	_camera.far = 4.0
	add_child(_camera)
	_camera.current = true

	# The external teaching view is outside the patient, so it can be lit like a
	# model on a desk. This light is hidden in endoscopic/VR view and the lungs
	# themselves remain lit only by the scope tip.
	var preview_light := OmniLight3D.new()
	preview_light.name = "PreviewLight"
	preview_light.light_color = Color(0.95, 0.97, 1.0)
	preview_light.light_energy = 0.45
	preview_light.omni_range = 4.0
	preview_light.omni_attenuation = 1.0
	preview_light.shadow_enabled = false
	_camera.add_child(preview_light)
	_preview_light = preview_light

	_scope_camera = Camera3D.new()
	_scope_camera.name = "ScopeCamera"
	_scope_camera.fov = 92.0
	_scope_camera.near = 0.0002
	_scope_camera.far = 1.0
	add_child(_scope_camera)

	# The bronchoscope's tip is the only light source inside the lumen: a warm
	# spot that falls off with distance, giving the wall a bright near ring and
	# darkening toward the carina. Keep it at the lens, not a few mm ahead, so
	# close walls are lit evenly rather than clipped by a light in the mucosa.
	var torch := SpotLight3D.new()
	torch.name = "ScopeLight"
	torch.position = Vector3.ZERO
	torch.light_color = Color(1.0, 0.97, 0.93)
	torch.light_energy = 0.10
	torch.spot_range = 0.42
	_scope_torch = torch
	torch.spot_angle = 74.0
	torch.spot_attenuation = 1.0
	torch.shadow_enabled = false
	_scope_camera.add_child(torch)

	var hud_layer := CanvasLayer.new()
	add_child(hud_layer)
	_hud = Label.new()
	_hud.position = Vector2(16, 12)
	_hud.add_theme_font_size_override("font_size", 16)
	hud_layer.add_child(_hud)


func _setup_xr_if_available() -> void:
	var interface := XRServer.find_interface("OpenXR")
	if interface == null or not interface.is_initialized():
		print("XR: no OpenXR interface (desktop mode)")
		return
	get_viewport().use_xr = true
	_origin = XROrigin3D.new()
	_origin.name = "XROrigin"
	add_child(_origin)
	_xr_camera = XRCamera3D.new()
	_xr_camera.name = "XRCamera"
	# The airway is millimetre-sized; the default 50 mm near plane would clip
	# the walls the operator is looking at.
	_xr_camera.near = 0.001
	_xr_camera.far = 4.0
	_origin.add_child(_xr_camera)
	# XRCamera3D must be the viewport's current camera in XR. The desktop
	# preview cameras must not take over afterwards.
	_xr_camera.current = true
	_camera.current = false
	for hand in ["left_hand", "right_hand"]:
		var controller := XRController3D.new()
		controller.name = hand.to_pascal_case()
		controller.tracker = hand
		_origin.add_child(controller)
		if hand.begins_with("left"):
			_left_hand = controller
		else:
			_right_hand = controller

	# Wands are enough to play; the printed prop is an optional lever upgrade.
	_vr_input = VRScopeInputScript.new()
	_vr_input.setup(_right_hand, _left_hand)
	print("XR: OpenXR active")


func _process(_delta: float) -> void:
	if tree == null:
		return
	if Input.is_action_just_pressed("sim_reset"):
		scope.reset()
		_reset_log()
		_update_visuals()
		return
	if Input.is_action_just_pressed("sim_toggle_view") and _xr_camera == null:
		_scope_view = not _scope_view
	_update_visuals()


## Fixed-rate simulation step. The project's physics tick is 90 Hz, matching
## the Vive refresh; input is sampled per tick so the ratchet clamp and contact
## episodes are independent of display frame rate.
func _physics_process(delta: float) -> void:
	if tree == null:
		return

	# VR takes over when a runtime is live; otherwise the keyboard drives it.
	if _vr_input != null:
		var command: Dictionary = _vr_input.update(delta)
		var vr_report := scope.advance(
			float(command["insert_mm"]), float(command["lever"]), float(command["roll_deg"]), delta)
		log.track_frame(delta, vr_report)
		_sample_tracking(delta)
		return

	var insert := 0.0
	if Input.is_action_pressed("sim_insert"):
		insert += 22.0 * delta   # realistic hand speed, mm/s
	if Input.is_action_pressed("sim_withdraw"):
		insert -= 30.0 * delta

	var lever := 0.0
	if Input.is_action_pressed("sim_deflect_left"):
		lever -= 1.0
	if Input.is_action_pressed("sim_deflect_right"):
		lever += 1.0

	var roll := 0.0
	if Input.is_action_pressed("sim_roll_left"):
		roll -= 90.0 * delta
	if Input.is_action_pressed("sim_roll_right"):
		roll += 90.0 * delta

	var report := scope.advance(insert, lever, roll, delta)
	log.track_frame(delta, report)
	_sample_tracking(delta)


func _load_vhp_route() -> void:
	_vhp_route = PackedVector3Array()
	_vhp_route_cum = PackedFloat32Array()
	if _vhp_anatomy == null:
		return
	var raw: Array = _vhp_anatomy.get_manifest().get("route_points_mm", [])
	for i in range(raw.size() - 1, -1, -1):
		var p: Array = raw[i]
		_vhp_route.append(Vector3(float(p[0]), float(p[1]), float(p[2])))
	var total := 0.0
	for i in _vhp_route.size():
		if i > 0:
			total += _vhp_route[i].distance_to(_vhp_route[i - 1])
		_vhp_route_cum.append(total)


## Sample the VHP mouth->glottis visual route at a given insertion depth.
func _vhp_route_sample(depth_mm: float, advance_mm: float = 0.0) -> Vector3:
	if _vhp_route.size() < 2:
		return Vector3.ZERO
	var total := _vhp_route_cum[_vhp_route_cum.size() - 1]
	var s := clampf((depth_mm + advance_mm) / 130.0, 0.0, 1.0) * total
	var idx := 0
	while idx < _vhp_route_cum.size() - 2 and _vhp_route_cum[idx + 1] < s:
		idx += 1
	var a := _vhp_route_cum[idx]
	var b := _vhp_route_cum[idx + 1]
	var t := 0.0 if b <= a else clampf((s - a) / (b - a), 0.0, 1.0)
	return _vhp_route[idx].lerp(_vhp_route[idx + 1], t)


func _update_visuals() -> void:
	if tree == null:
		return
	var tip := scope.get_tip() * MM_TO_M
	var forward := scope.tip_dir.normalized()
	var world_tip := tip + scene_offset

	if _xr_camera != null:
		# XRCamera3D is the active camera; do not switch to a desktop camera.
		pass
	elif _scope_view:
		_scope_camera.current = true
		var depth_mm := scope.get_insertion_depth_mm()
		if depth_mm < 130.0 and _vhp_route.size() >= 2:
			# Follow the true curved VHP mouth -> pharynx -> larynx centreline;
			# the collision capsule keeps its simpler straight ENTRY segment.
			var cam_point := _vhp_route_sample(depth_mm)
			var ahead := _vhp_route_sample(depth_mm, 2.0)
			var cam_forward := (ahead - cam_point).normalized()
			if cam_forward.length_squared() < 0.25:
				cam_forward = forward
			var world_cam := scene_offset + cam_point * MM_TO_M
			_scope_camera.global_position = world_cam - cam_forward * 0.0004
			_aim_scope(_scope_camera, scene_offset + (cam_point + cam_forward * 50.0) * MM_TO_M, cam_forward)
		else:
			_scope_camera.global_position = world_tip - forward * 0.0004
			_aim_scope(_scope_camera, world_tip + forward * 0.05, forward)
	else:
		_camera.current = true
		# Fixed 3/4 teaching view framing the whole head → neck → trachea →
		# bronchi model. Following the tip at the mouth cropped the head off.
		var focus := scene_offset + Vector3(0.0, -0.12, 0.0)
		_camera.global_position = focus + Vector3(0.32, 0.14, 0.36)
		_camera.look_at(focus, Vector3.UP)

	_update_scope_visuals()
	if _scope_torch != null:
		var torch_energy := _scope_light_energy(scope.get_wall_clearance_mm())
		# The visual camera follows the VHP cavity centreline (which can run a few
		# mm from a wall even while the capsule clearance is larger); dim the
		# torch in the oral phase to keep close mucosa tissue-coloured.
		if scope.get_insertion_depth_mm() < 130.0:
			torch_energy *= 0.15
		_scope_torch.light_energy = torch_energy

	var label := scope.get_current_label()
	var depth := scope.get_insertion_depth_mm()
	var clearance := scope.get_wall_clearance_mm()
	_hud.text = "segment %s   depth %.0f mm   clearance %.1f mm\nW/S insert-retract  A/D steer  Q/E torque  R reset+export  Tab view" % [
		label if not label.is_empty() else "-", depth, clearance,
	]
	if _track_verdict == "3dof_suspected":
		_hud.text += "\n3-DoF TRACKING: rebuild Monado with the Lighthouse driver"


func _update_scope_visuals() -> void:
	# Hide the line overlay in the endoscopic camera view; show it in the
	# external preview and in VR, where the player's head is outside the airway.
	if _preview_light != null:
		_preview_light.visible = not _scope_view and _xr_camera == null
	var show_visual := _xr_camera != null or not _scope_view
	var in_scope := _scope_view and _xr_camera == null
	var depth_now := scope.get_insertion_depth_mm() if scope != null else 0.0
	if _vhp_anatomy != null and scope != null:
		_vhp_anatomy.set_scope_state(in_scope, depth_now)
	if _trach_mesh != null:
		_trach_mesh.visible = show_visual or (in_scope and depth_now >= 130.0)
	if _airway_mesh != null:
		_airway_mesh.visible = show_visual or (in_scope and depth_now >= 130.0)
	_scope_lines.visible = show_visual
	_tip_marker.visible = show_visual
	if not show_visual:
		return
	if _scope_lines.mesh == null:
		_scope_lines.mesh = ImmediateMesh.new()
	var mesh := _scope_lines.mesh as ImmediateMesh
	mesh.clear_surfaces()
	if scope.get_body().size() >= 2:
		mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		for point in scope.get_body():
			mesh.surface_add_vertex(point * MM_TO_M)
		mesh.surface_end()
	_tip_marker.position = scope.get_tip() * MM_TO_M + scene_offset


## Sample head motion for a few seconds and warn if the headset is running in
## 3-DoF (rotation without translation). Silently continuing would make every
## airway feel flat and wreck the trainee's depth judgement. An inconclusive
## window (the user sat still) is retried rather than being treated as final.
func _sample_tracking(delta: float) -> void:
	if _xr_camera == null:
		return
	if _track_verdict == "3dof_suspected" or _track_verdict == "6dof_ok":
		return
	_track_elapsed += delta
	if not _track_started:
		if _track_elapsed < 0.3:
			return
		_track_started = true
		_track_first_pos = _xr_camera.global_position
		_track_first_quat = _xr_camera.global_basis.get_rotation_quaternion()
		_track_pos_span = 0.0
		_track_rot_span = 0.0
		return
	_track_pos_span = maxf(_track_pos_span,
		_xr_camera.global_position.distance_to(_track_first_pos) * 1000.0)
	var quat := _xr_camera.global_basis.get_rotation_quaternion()
	_track_rot_span = maxf(_track_rot_span, rad_to_deg(quat.angle_to(_track_first_quat)))
	if _track_elapsed > 6.0:
		var verdict: String = TrackingSanityScript.classify(_track_pos_span, _track_rot_span)
		if verdict == "insufficient_motion":
			if not _track_retry_noted:
				_track_retry_noted = true
				print("XR tracking check: insufficient motion; will retry. Move and look around.")
			_track_elapsed = 0.0
			_track_started = false
			_track_pos_span = 0.0
			_track_rot_span = 0.0
			return
		_track_verdict = verdict
		print("XR tracking check: %s (pos span %.0f mm, rot span %.0f deg)" % [
			verdict, _track_pos_span, _track_rot_span])
		if verdict == "3dof_suspected":
			push_warning(TrackingSanityScript.advice(verdict))


## Look at `target` without degenerating when the view direction is vertical
## (the trachea is straight down, which is exactly colinear with UP).
func _aim(camera: Camera3D, target: Vector3, forward: Vector3) -> void:
	var up := Vector3.UP
	if absf(forward.normalized().dot(Vector3.UP)) > 0.98:
		up = Vector3.FORWARD
	camera.look_at(target, up)


## Roll reference for the tip camera: the shaft's bend axis is the camera's
## horizontal reference, so A/D deflect the tip left/right on screen and torque
## (Q/E) visibly rolls the image. Using world-up here snapped 90° as soon as the
## tip tilted and made opposite deflections (A vs D) look like the same
## mirror-symmetric view.
## The tip light is the only illumination inside the airway. Its intensity is
## scaled with the square of lens-to-wall distance: a spot pulling back from a
## wall gets brighter, so the wall stays readable without white blowout, while
## the far carina falls off into darkness as it does in real scope video.
func _scope_light_energy(clearance_mm: float) -> float:
	const TIP_RADIUS_MM := 2.45
	const CENTER_ENERGY := 0.10
	const CENTER_DISTANCE_MM := 8.0
	var lamp_to_wall := maxf(clearance_mm, 0.0) + TIP_RADIUS_MM
	var ratio := lamp_to_wall / CENTER_DISTANCE_MM
	return CENTER_ENERGY * ratio * ratio


func _scope_up(forward: Vector3) -> Vector3:
	var f := forward.normalized()
	var up := -(scope.get_bend_axis() - f * scope.get_bend_axis().dot(f))
	if up.length_squared() < 0.0001:
		up = Vector3.FORWARD if absf(f.dot(Vector3.UP)) > 0.98 else Vector3.UP
	return up.normalized()


func _aim_scope(camera: Camera3D, target: Vector3, forward: Vector3) -> void:
	camera.look_at(target, _scope_up(forward))


## Reset starts a fresh session; the previous log is finished and exported
## (JSON + CSV) before anything is discarded.
func _reset_log() -> void:
	_finish_and_save_session()
	_start_log()


func _finish_and_save_session() -> void:
	if log == null or _session_archived:
		return
	log.finish()
	_session_archived = true
	var reports_dir := ProjectSettings.globalize_path("user://sessions")
	var dir_error := DirAccess.make_dir_recursive_absolute(reports_dir)
	if dir_error != OK and dir_error != ERR_ALREADY_EXISTS:
		push_error("Could not create %s (error %d)" % [reports_dir, dir_error])
		return
	var now := Time.get_unix_time_from_system()
	var stamp := "%s_%03d" % [
		Time.get_datetime_string_from_system().replace(":", "-"),
		int(fmod(now, 1.0) * 1000.0),
	]
	var base := "%s/session_%s" % [reports_dir, stamp]
	var json_error := log.save_json(base + ".json")
	var csv_error := log.save_events_csv(base + "_events.csv")
	if json_error != OK:
		push_error("Could not save session JSON to %s (error %d)" % [base + ".json", json_error])
	if csv_error != OK:
		push_error("Could not save session CSV to %s (error %d)" % [base + "_events.csv", csv_error])
	if json_error == OK and csv_error == OK:
		print("session saved: %s.json and %s_events.csv" % [base, base])


func _notification(what: int) -> void:
	# Save on window close; _exit_tree catches other quit paths (e.g. --quit-after).
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_finish_and_save_session()


func _exit_tree() -> void:
	_finish_and_save_session()
