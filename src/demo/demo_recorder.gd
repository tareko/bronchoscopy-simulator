extends Node3D

## Deterministic demo renderer: runs the simulator, draws a scripted sequence,
## and saves every frame as a PNG for ffmpeg. No real-time capture, so nothing
## is dropped or torn.
##
##   godot --path . res://src/demo/demo.tscn
##
## Env overrides (for quick tests): DEMO_FRAMES, DEMO_W, DEMO_H, DEMO_OUT.

const AirwayTreeScript := preload("res://src/anatomy/airway_tree.gd")
const EndoscopeScript := preload("res://src/scope/endoscope.gd")
const VhpAnatomyScript := preload("res://src/anatomy/vhp_anatomy.gd")
const TREE_PATH := "res://assets/anatomy/generic_adult.json"
const MM := 0.001

var width := 1920
var height := 1080
var fps := 30
var total_frames := 1020
var out_dir := "res://video/frames"

var tree: AirwayTree
var scope: Endoscope

var sub: SubViewport
var world: Node3D
var external_cam: Camera3D
var scope_cam: Camera3D
var path_lines: MeshInstance3D
var tip_marker: MeshInstance3D
var torch: SpotLight3D
var preview_light: OmniLight3D
var airway: MeshInstance3D
var vhp: VhpAnatomy
var skeleton: MeshInstance3D
var _centre := Vector3.ZERO
var _extent := 0.3
var hud_title: Label
var hud_segment: Label
var hud_caption: Label

var _caption := ""
var _caption_since := 0.0
var _fly_route := PackedVector3Array()
var _fly_path := PackedVector3Array()


func _ready() -> void:
	var env := OS.get_environment
	width = int(env.call("DEMO_W")) if env.call("DEMO_W") != "" else width
	height = int(env.call("DEMO_H")) if env.call("DEMO_H") != "" else height
	total_frames = int(env.call("DEMO_FRAMES")) if env.call("DEMO_FRAMES") != "" else total_frames
	out_dir = env.call("DEMO_OUT") if env.call("DEMO_OUT") != "" else out_dir
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))

	tree = AirwayTreeScript.new()
	if tree.load_from_file(TREE_PATH) != OK:
		push_error("demo: could not load the airway tree")
		get_tree().quit(1)
		return
	scope = EndoscopeScript.new()
	scope.tree = tree
	scope.scope_radius_mm = 2.45
	scope.reset()

	_build_stage()
	_fly_route = _route_polyline("RB6")
	_run()


func _build_stage() -> void:
	sub = SubViewport.new()
	sub.size = Vector2i(width, height)
	sub.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	sub.own_world_3d = false
	add_child(sub)

	world = Node3D.new()
	sub.add_child(world)

	var tissue := ShaderMaterial.new()
	tissue.shader = load("res://src/anatomy/airway_tissue.gdshader")
	airway = MeshInstance3D.new()
	airway.mesh = AirwayMeshBuilder.build(tree, AirwayMeshBuilder.default_material(),
		world, PackedStringArray(["ENTRY"]))
	airway.material_override = tissue
	airway.scale = Vector3.ONE * MM
	world.add_child(airway)
	vhp = VhpAnatomyScript.build()
	vhp.scale = Vector3.ONE * MM
	world.add_child(vhp)
	_bounds()

	var skeleton_mat := StandardMaterial3D.new()
	skeleton_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	skeleton_mat.albedo_color = Color(0.36, 0.94, 0.86)
	skeleton_mat.emission_enabled = true
	skeleton_mat.emission = Color(0.2, 0.9, 0.8)
	skeleton_mat.emission_energy_multiplier = 1.6
	skeleton = MeshInstance3D.new()
	skeleton.mesh = _skeleton_mesh()
	skeleton.material_override = skeleton_mat
	skeleton.scale = Vector3.ONE * MM
	skeleton.visible = false
	world.add_child(skeleton)

	tip_marker = MeshInstance3D.new()
	var marker_mat := StandardMaterial3D.new()
	marker_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	marker_mat.albedo_color = Color(1.0, 0.72, 0.30)
	marker_mat.emission_enabled = true
	marker_mat.emission = Color(1.0, 0.55, 0.15)
	marker_mat.emission_energy_multiplier = 3.0
	var sphere := SphereMesh.new()
	sphere.radius = 0.0032
	sphere.height = 0.0064
	tip_marker.mesh = sphere
	tip_marker.material_override = marker_mat
	tip_marker.visible = false
	world.add_child(tip_marker)

	path_lines = MeshInstance3D.new()
	path_lines.top_level = true
	var path_mat := StandardMaterial3D.new()
	path_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	path_mat.albedo_color = Color(1.0, 0.55, 0.25)
	path_mat.no_depth_test = true
	path_lines.material_override = path_mat
	world.add_child(path_lines)

	# No directional/sky fill inside the lungs: the scope tip is the only light.
	# The external camera is a desk-model teaching view outside the patient, so
	# it gets its own small preview light, enabled only in the external shots.
	var we := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.005, 0.005, 0.006)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.0, 0.0, 0.0)
	environment.ambient_light_energy = 0.0
	environment.glow_enabled = true
	environment.glow_intensity = 0.10
	we.environment = environment
	world.add_child(we)

	external_cam = Camera3D.new()
	external_cam.fov = 42.0
	external_cam.near = 0.001
	external_cam.far = 5.0
	world.add_child(external_cam)
	preview_light = OmniLight3D.new()
	preview_light.light_color = Color(0.95, 0.97, 1.0)
	preview_light.light_energy = 2.0
	preview_light.omni_range = 2.0
	preview_light.omni_attenuation = 1.0
	preview_light.shadow_enabled = false
	preview_light.visible = false
	external_cam.add_child(preview_light)

	scope_cam = Camera3D.new()
	scope_cam.fov = 92.0
	scope_cam.near = 0.0002
	scope_cam.far = 1.0
	world.add_child(scope_cam)

	# The bronchoscope's own light at the tip is the sole internal illumination:
	# past the lens everything falls off into darkness toward the carina.
	torch = SpotLight3D.new()
	torch.position = Vector3.ZERO
	torch.light_color = Color(1.0, 0.97, 0.93)
	torch.light_energy = 0.10
	torch.spot_range = 0.42
	torch.spot_angle = 74.0
	torch.spot_attenuation = 1.0
	torch.shadow_enabled = false
	scope_cam.add_child(torch)

	var layer := CanvasLayer.new()
	sub.add_child(layer)

	hud_title = _label(layer, 58, Color(0.96, 0.98, 1.0), Vector2(120, height * 0.40), width - 240)
	hud_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud_caption = _label(layer, 26, Color(0.85, 0.93, 0.95), Vector2(120, height - 64), width - 240)
	hud_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud_segment = _label(layer, 26, Color(0.62, 0.92, 0.86), Vector2(48, height - 132), 760)


func _label(parent: Node, size: int, colour: Color, pos: Vector2, wide: int) -> Label:
	var label := Label.new()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", colour)
	label.position = pos
	label.size = Vector2(wide, size * 3)
	label.visible = false
	parent.add_child(label)
	return label


## Camera framing: centroid and radius of the whole tree, in metres.
func _bounds() -> void:
	var lo := Vector3(INF, INF, INF)
	var hi := Vector3(-INF, -INF, -INF)
	for node in tree.nodes:
		for key in ["start_mm", "position_mm"]:
			var v: Variant = node.get(key, null)
			if typeof(v) != TYPE_ARRAY:
				continue
			var p := Vector3(float(v[0]), float(v[1]), float(v[2]))
			lo = lo.min(p)
			hi = hi.max(p)
	# Include the VHP head/neck so the external camera frames the whole
	# head → neck → airway model, not just the bronchial tree.
	lo = lo.min(Vector3(-85.0, -140.0, -130.0))
	hi = hi.max(Vector3(85.0, 108.0, 130.0))
	_centre = (lo + hi) * 0.5 * MM
	_extent = maxf((hi - lo).x, maxf((hi - lo).y, (hi - lo).z)) * MM


func _skeleton_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_LINES)
	for node in tree.nodes:
		var label := str(node["label"])
		st.add_vertex(tree.start_of(label))
		st.add_vertex(tree.end_of(label))
	return st.commit()


func _run() -> void:
	var dt := 1.0 / float(fps)
	for frame in total_frames:
		var t := float(frame) / float(fps)
		_direct(t, dt)
		await RenderingServer.frame_post_draw
		var image := sub.get_texture().get_image()
		image.save_png("%s/%05d.png" % [out_dir, frame])
		if frame % 120 == 0:
			print("demo: frame %d/%d" % [frame, total_frames])
	print("demo: done -> ", out_dir)
	get_tree().quit(0)


func _direct(t: float, dt: float) -> void:
	const ENDOSCOPIC_FROM := 8.0
	var endoscopic_from := ENDOSCOPIC_FROM
	var closing_from := maxf(float(total_frames) / float(fps) - 4.0, ENDOSCOPIC_FROM + 6.0)

	# ---- pre-roll: advance to the carina while the title plays -------------
	if t < endoscopic_from and scope.get_insertion_depth_mm() < 238.0:
		scope.advance(6.0, 0.0, 0.0, dt)
		scope_cam.global_position = scope.get_tip() * MM
		path_lines.visible = false

	# ---- camera and text state -------------------------------------------
	if t < endoscopic_from:
		_shot_title(t)
	elif t < closing_from:
		_shot_scope(t, dt)
	else:
		_shot_closing(t)

	# ---- captions ---------------------------------------------------------
	var caption := ""
	if t < 3.6:
		caption = "Open-source VR bronchoscopy training  ·  Godot 4 + OpenXR  ·  Linux"
	elif t < 6.2:
		caption = "18 bronchopulmonary segments, by name and depth"
	elif t < endoscopic_from:
		caption = "Print the handle, or play with two Vive wands"
	elif t < 14.0:
		caption = "Virtual bronchoscopy: descending the trachea toward the carina"
	elif t < 22.0:
		caption = "Hold grip to insert  ·  trackpad to deflect  ·  wrist to torque"
	elif t < 30.0:
		caption = "Eight clinical cases: anatomy, lesion, bleeding, foreign body…"
	# Single source of truth for what is on screen: the shot functions below
	# set cameras and HUD, but visibility is decided here and nowhere else.
	var outside := t >= 22.0
	# The textured tree is the product; the skeleton is only a title graphic.
	airway.visible = not (t < 8.0)
	if vhp != null:
		vhp.visible = t >= 8.0
		# Internal fly-through is deep tracheal, so head/hair and laryngeal
		# surfaces are hidden; external shots show the whole head/airway.
		vhp.set_scope_state(not outside and t >= 8.0, 132.0)
	skeleton.visible = t < 8.0
	path_lines.visible = outside
	tip_marker.visible = outside
	torch.visible = not outside and t > 8.0
	if preview_light != null:
		preview_light.visible = outside

	# the closing card owns its own caption
	if t < closing_from:
		_set_caption(caption, t)


func _shot_title(t: float) -> void:
	if tip_marker != null:
		tip_marker.visible = false
	airway.visible = false
	skeleton.visible = true
	external_cam.current = true
	var angle := t * 0.30
	var radius := _extent * 1.55 + 0.06 - minf(t, 6.0) * 0.004
	external_cam.global_position = _centre + Vector3(cos(angle) * radius, 0.02, sin(angle) * radius)
	external_cam.look_at(_centre, Vector3.UP)
	hud_title.position = Vector2(120, height * 0.40)
	hud_title.text = "BRONCHOSCOPY SIMULATOR" if t < 3.6 else ""
	hud_title.visible = t < 3.6


func _shot_scope(t: float, _dt: float) -> void:
	# Virtual bronchoscopy: the camera is driven along the anatomical
	# centreline, which is exactly how a virtual fly-through is defined. The
	# physics-driven autopilot presses the tip into walls, so it is the wrong
	# tool for a legible view.
	skeleton.visible = false
	airway.visible = true
	path_lines.visible = false
	external_cam.current = t >= 22.0
	scope_cam.current = t < 22.0

	var span := 22.0 - 9.0
	var k := clampf((t - 9.0) / span, 0.0, 1.0)
	k = k * k * (3.0 - 2.0 * k)                     # smoothstep
	var depth := lerpf(150.0, 233.0, k)
	var spot := _at_depth(_fly_route, depth)
	var point_mm: Vector3 = spot["point"]          # anatomy is in millimetres
	var point := point_mm * MM                     # the scene is in metres
	var dir: Vector3 = spot["direction"]

	scope_cam.global_position = point - dir * 0.0004
	var up := Vector3.UP
	if absf(dir.dot(Vector3.UP)) > 0.98:
		up = Vector3.FORWARD
	scope_cam.look_at(point + dir * 0.05, up)

	hud_segment.visible = true
	var label := tree.label_for_point(point_mm)
	hud_segment.text = "%s   %s\n%.0f mm from incisors" % [
		label, _tree_name(label), depth]

	# draw the travelled route for the closing shot
	if _fly_path.is_empty() or _fly_path[_fly_path.size() - 1].distance_to(point) > 0.5:
		_fly_path.append(point)
	_update_fly_lines()

	var orbit := t * 0.45
	if t >= 22.0:
		# closing: slow orbit of the whole textured airway
		var radius := _extent * 1.55 + 0.07
		external_cam.global_position = _centre + Vector3(cos(orbit) * radius, 0.03, sin(orbit) * radius)
		external_cam.look_at(_centre, Vector3.UP)
	else:
		external_cam.global_position = point + Vector3(cos(orbit) * 0.06, 0.03, sin(orbit) * 0.06)
		external_cam.look_at(point, Vector3.UP)


func _route_polyline(target: String) -> PackedVector3Array:
	var poly := PackedVector3Array()
	for label in tree.route_to(target):
		poly.append(tree.start_of(label))
	poly.append(tree.end_of(target))
	return poly


## Point and tangent at `depth_mm` of arc along a polyline.
func _at_depth(poly: PackedVector3Array, depth_mm: float) -> Dictionary:
	var travelled := 0.0
	for i in range(1, poly.size()):
		var a := poly[i - 1]
		var b := poly[i]
		var seg := a.distance_to(b)
		if seg < 0.0001:
			continue
		if travelled + seg >= depth_mm:
			var t := (depth_mm - travelled) / seg
			return {"point": a.lerp(b, t), "direction": (b - a).normalized()}
		travelled += seg
	return {"point": poly[poly.size() - 1],
		"direction": (poly[poly.size() - 1] - poly[poly.size() - 2]).normalized()}


func _update_fly_lines() -> void:
	# A line strip needs at least two vertices; on the first frame of the
	# fly-through only one point exists, and Godot rightly complains if that is
	# submitted for drawing.
	if _fly_path.size() >= 2:
		var im := ImmediateMesh.new()
		im.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		for point in _fly_path:
			im.surface_add_vertex(point * MM)
		im.surface_end()
		path_lines.mesh = im
		path_lines.visible = true
	tip_marker.visible = true
	if not _fly_path.is_empty():
		tip_marker.global_position = _fly_path[_fly_path.size() - 1] * MM


func _shot_closing(t: float) -> void:
	external_cam.current = true
	var angle := 1.4 + t * 0.22
	var radius := _extent * 1.5 + 0.06
	external_cam.global_position = _centre + Vector3(cos(angle) * radius, 0.03, sin(angle) * radius)
	external_cam.look_at(_centre, Vector3.UP)
	hud_title.position = Vector2(120, height * 0.07)
	hud_title.text = "github.com/tareko/bronchoscopy-simulator"
	hud_title.visible = true
	hud_segment.visible = false
	hud_caption.text = "MIT licensed  ·  runs offline on Linux  ·  wands or printed prop"
	hud_caption.modulate.a = 1.0
	hud_caption.visible = true
	_update_fly_lines()
	tip_marker.visible = true
	tip_marker.global_position = scope.get_tip() * MM


func _set_caption(text: String, t: float) -> void:
	if text != _caption:
		_caption = text
		_caption_since = t
		hud_caption.text = text
	hud_caption.visible = not text.is_empty()
	# fade in over 0.4 s
	var age := t - _caption_since
	hud_caption.modulate.a = clampf(age / 0.4, 0.0, 1.0)


func _tree_name(label: String) -> String:
	var node := tree.get_node_for(label)
	return str(node.get("name", "")) if not node.is_empty() else ""
