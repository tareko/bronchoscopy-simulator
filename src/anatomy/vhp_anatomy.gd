class_name VhpAnatomy
extends Node3D

## VHP-derived head/oral/laryngeal anatomy (Route A).
##
## Loads the compact binary pack in assets/anatomy/vhp/ (meshes derived from
## the NLM Visible Human Project Additional Head cryosections and CT) and
## builds Godot ArrayMeshes with vertex colours. Names and roles match the
## manifest; no raw patient data is shipped, only derived meshes + provenance.

const PACK_DIR := "res://assets/anatomy/vhp"
const MANIFEST_PATH := PACK_DIR + "/manifest.json"

const MATERIAL_SHADERS := {
	"mucosa": "res://src/anatomy/vhp_mucosa.gdshader",
	"tongue": "res://src/anatomy/vhp_mucosa.gdshader",
	"epiglottis": "res://src/anatomy/vhp_organ.gdshader",
	"vocal_fold": "res://src/anatomy/vhp_organ.gdshader",
	"skin": "res://src/anatomy/vhp_skin.gdshader",
	"hair": "res://src/anatomy/vhp_hair.gdshader",
}

const MATERIAL_PARAMS := {
	"mucosa": {"tint": Color(1.0, 0.98, 0.98), "roughness_base": 0.38,
		"specular_amount": 0.60, "papilla_amount": 0.0, "bump_strength": 0.45,
		"lens_rolloff": 0.05},
	"tongue": {"tint": Color(1.0, 0.95, 0.95), "roughness_base": 0.33,
		"specular_amount": 0.64, "papilla_amount": 0.55, "bump_strength": 0.58,
		"lens_rolloff": 0.06},
	"epiglottis": {"tint": Color(1.12, 1.04, 0.94), "roughness_base": 0.34,
		"specular_amount": 0.66, "papilla_amount": 0.0, "bump_strength": 0.32,
		"lens_rolloff": 0.45},
	"vocal_fold": {"tint": Color(1.14, 1.06, 0.97), "roughness_base": 0.27,
		"specular_amount": 0.78, "papilla_amount": 0.0, "bump_strength": 0.26,
		"lens_rolloff": 0.45},
	"skin": {"deep_mul": Color(0.72, 0.56, 0.50), "specular_amount": 0.38},
	"hair": {"specular_amount": 0.32},
}

const LARYNX_NODES := ["Epiglottis", "VocalFoldLeft", "VocalFoldRight"]
const HEAD_NODES := ["HeadSkin", "Hair"]

var _nodes := {}
var _manifest := {}
var _pack_loaded := false
var _scope_view := false
var _depth_mm := 0.0


static func build() -> VhpAnatomy:
	var root := VhpAnatomy.new()
	root.name = "VhpAnatomy"
	root._load_pack()
	return root


func _load_pack() -> void:
	var manifest_text := FileAccess.get_file_as_string(MANIFEST_PATH)
	if manifest_text.is_empty():
		push_error("VhpAnatomy: cannot read %s" % MANIFEST_PATH)
		return
	var parsed = JSON.parse_string(manifest_text)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("VhpAnatomy: invalid manifest JSON")
		return
	_manifest = parsed
	for entry in _manifest.get("meshes", []):
		var mesh_name := str(entry.get("name", ""))
		var file_name := str(entry.get("file", ""))
		var material_key := str(entry.get("material", "mucosa"))
		var mesh := _load_vhpbin(PACK_DIR + "/" + file_name)
		if mesh == null:
			push_error("VhpAnatomy: missing mesh %s" % file_name)
			continue
		var instance := MeshInstance3D.new()
		instance.name = mesh_name
		instance.mesh = mesh
		instance.material_override = _make_material(material_key)
		add_child(instance)
		_nodes[mesh_name] = instance
	_pack_loaded = true


func _load_vhpbin(path: String) -> ArrayMesh:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return null
	var magic := file.get_buffer(4).get_string_from_ascii()
	if magic != "VHP1":
		push_error("VhpAnatomy: bad magic in %s" % path)
		return null
	var vertex_count := file.get_32()
	var face_count := file.get_32()
	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var colours := PackedColorArray()
	positions.resize(vertex_count)
	normals.resize(vertex_count)
	colours.resize(vertex_count)
	for i in vertex_count:
		positions[i] = Vector3(file.get_float(), file.get_float(), file.get_float())
	for i in vertex_count:
		normals[i] = Vector3(file.get_float(), file.get_float(), file.get_float())
	for i in vertex_count:
		var r := file.get_float()
		var g := file.get_float()
		var b := file.get_float()
		colours[i] = Color(clampf(r, 0.0, 1.0), clampf(g, 0.0, 1.0), clampf(b, 0.0, 1.0))
	var indices := PackedInt32Array()
	indices.resize(face_count * 3)
	for i in indices.size():
		indices[i] = int(file.get_32())
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = positions
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colours
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _make_material(material_key: String) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	var shader_path: String = MATERIAL_SHADERS.get(material_key, "")
	if shader_path.is_empty():
		push_error("VhpAnatomy: unknown material %s" % material_key)
		return material
	material.shader = load(shader_path)
	for key in MATERIAL_PARAMS.get(material_key, {}):
		material.set_shader_parameter(key, MATERIAL_PARAMS[material_key][key])
	return material


func get_anatomy_node(node_name: String) -> Node3D:
	return _nodes.get(node_name, null)


func get_manifest() -> Dictionary:
	return _manifest


func pack_loaded() -> bool:
	return _pack_loaded


## Head/hair are external preview only; epiglottis and folds sit behind the
## tip once it has passed the glottis (depth >= 131 mm) and are hidden so a
## slightly off-centre tip cannot clip a fold at close range.
func set_scope_state(scope_view: bool, depth_mm: float) -> void:
	_scope_view = scope_view
	_depth_mm = depth_mm
	for head_name in HEAD_NODES:
		var head_node: Node3D = _nodes.get(head_name, null)
		if head_node != null:
			head_node.visible = not scope_view and head_name != "Hair"
	var hide_larynx := true
	for larynx_name in LARYNX_NODES:
		var larynx_node: Node3D = _nodes.get(larynx_name, null)
		if larynx_node != null:
			larynx_node.visible = scope_view and not hide_larynx
	var tongue_node: Node3D = _nodes.get("Tongue", null)
	if tongue_node != null:
		tongue_node.visible = false
	var cavity_node: Node3D = _nodes.get("Cavity", null)
	if cavity_node != null:
		cavity_node.visible = scope_view and depth_mm < 130.0
