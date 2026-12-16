class_name AirwayTree
extends RefCounted

## Bronchial tree graph: geometry queries, nomenclature and navigation helpers.
##
## The tree is a set of straight centreline segments (parent -> child). Every
## segment carries a clinically recognisable label, an inner lumen radius and a
## cumulative insertion depth from the incisors. Collision, guidance and
## scoring are all answered analytically from these segments, so the simulator
## needs no mesh colliders to know where the airway wall is.
##
## Units: millimetres, matching the anatomy JSON.
##
## Radius model: `radius_mm` is the lumen radius at the segment MOUTH (proximal
## end). The distal radius is derived from the widest child's mouth radius, or
## tapered by 8% for a terminal branch. Mesh rendering and collision both use
## `radius_at()`, so the visible wall and the collision wall can never drift
## apart.

const SCHEMA := "bronchsim.airway_tree/1"

## Extra clearance the scope needs beyond its own radius to physically enter a
## segment mouth. Matches Endoscope.wall_margin_mm so passability and insertion
## agree exactly.
const DISTAL_TAPER := 0.92
const DEFAULT_WALL_MARGIN_MM := 0.10

var source_path := ""
var name := ""
var display_name := ""
var units := "mm"

## Raw node dictionaries, in file order (parents precede children).
var nodes: Array[Dictionary] = []
var by_label: Dictionary = {}          # label -> Dictionary node
var child_labels: Dictionary = {}      # label -> Array[String]
var _scored: Array[String] = []
var _radius_end: Dictionary = {}       # label -> distal radius (mm)

# Precomputed geometry for nearest_on_centerline(). Dictionary lookups in the
# hot collision loop were the main per-frame cost; packed arrays keep it cheap.
var _geom_start := PackedVector3Array()
var _geom_end := PackedVector3Array()
var _geom_r0 := PackedFloat32Array()
var _geom_r1 := PackedFloat32Array()
var _geom_d0 := PackedFloat32Array()
var _geom_d1 := PackedFloat32Array()
var _geom_labels := PackedStringArray()


func load_from_file(path: String) -> Error:
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		push_error("AirwayTree: cannot read %s" % path)
		return ERR_FILE_CANT_READ
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("AirwayTree: %s is not a JSON object" % path)
		return ERR_PARSE_ERROR
	var err := load_from_dict(parsed)
	if err == OK:
		source_path = path
	return err


func load_from_dict(data: Dictionary) -> Error:
	if str(data.get("schema", "")) != SCHEMA:
		push_error("AirwayTree: unsupported schema '%s'" % data.get("schema", ""))
		return ERR_INVALID_DATA
	if str(data.get("units", "mm")) != "mm":
		push_error("AirwayTree: units must be mm, got '%s'" % data.get("units", ""))
		return ERR_INVALID_DATA

	source_path = ""
	nodes.clear()
	by_label.clear()
	child_labels.clear()
	_scored.clear()
	_radius_end.clear()
	_geom_start.clear()
	_geom_end.clear()
	_geom_r0.clear()
	_geom_r1.clear()
	_geom_d0.clear()
	_geom_d1.clear()
	_geom_labels.clear()

	var raw: Variant = data.get("tree", [])
	if typeof(raw) != TYPE_ARRAY:
		push_error("AirwayTree: 'tree' must be an array")
		return ERR_INVALID_DATA

	# First pass: structural and value validation.
	for entry in raw:
		if typeof(entry) != TYPE_DICTIONARY:
			push_error("AirwayTree: tree entry is not an object")
			return ERR_INVALID_DATA
		var node: Dictionary = entry.duplicate(true)
		var label := str(node.get("label", ""))
		if label.is_empty():
			push_error("AirwayTree: node has no label")
			return ERR_INVALID_DATA
		if by_label.has(label):
			push_error("AirwayTree: duplicate label '%s'" % label)
			return ERR_INVALID_DATA
		if not _is_vec3(node.get("start_mm")):
			push_error("AirwayTree: node %s has invalid start_mm" % label)
			return ERR_INVALID_DATA
		if not _is_vec3(node.get("position_mm")):
			push_error("AirwayTree: node %s has invalid position_mm" % label)
			return ERR_INVALID_DATA
		var radius := _finite_or(node.get("radius_mm"), -1.0)
		if radius <= 0.0:
			push_error("AirwayTree: node %s has no positive radius" % label)
			return ERR_INVALID_DATA
		var depth := _finite_or(node.get("depth_mm"), -1.0)
		if depth < 0.0:
			push_error("AirwayTree: node %s has invalid depth_mm" % label)
			return ERR_INVALID_DATA
		if node.has("length_mm") and _finite_or(node.get("length_mm"), -1.0) < 0.0:
			push_error("AirwayTree: node %s has invalid length_mm" % label)
			return ERR_INVALID_DATA
		if node.has("direction") and typeof(node["direction"]) != TYPE_ARRAY \
				and typeof(node["direction"]) != TYPE_VECTOR3:
			push_error("AirwayTree: node %s has invalid direction" % label)
			return ERR_INVALID_DATA
		nodes.append(node)
		by_label[label] = node
		if bool(node.get("scored", false)):
			_scored.append(label)

	if nodes.is_empty():
		push_error("AirwayTree: tree is empty")
		return ERR_INVALID_DATA

	# Second pass: parent links, single root, and depth monotonicity.
	var roots := 0
	for node in nodes:
		var label := str(node["label"])
		var parent := _as_string(node.get("parent"))
		if parent.is_empty():
			roots += 1
			continue
		if parent == label:
			push_error("AirwayTree: node %s is its own parent" % label)
			return ERR_INVALID_DATA
		if not by_label.has(parent):
			push_error("AirwayTree: node %s references unknown parent %s" % [label, parent])
			return ERR_INVALID_DATA
		if not child_labels.has(parent):
			child_labels[parent] = []
		child_labels[parent].append(label)
		var parent_depth := float(by_label[parent].get("depth_mm", 0.0))
		if float(node.get("depth_mm", 0.0)) + 0.5 < parent_depth:
			push_error("AirwayTree: node %s depth precedes its parent %s" % [label, parent])
			return ERR_INVALID_DATA

	if roots != 1:
		push_error("AirwayTree: expected exactly one root (entry), found %d" % roots)
		return ERR_INVALID_DATA

	# Third pass: reject parent cycles. The guards below prevent a hang even if
	# an input somehow slips past validation.
	for node in nodes:
		var cursor := _as_string(node.get("parent"))
		var seen := {}
		while not cursor.is_empty():
			if seen.has(cursor):
				push_error("AirwayTree: parent cycle involving %s" % cursor)
				return ERR_INVALID_DATA
			seen[cursor] = true
			cursor = _as_string(by_label.get(cursor, {}).get("parent"))

	name = str(data.get("name", name))
	display_name = str(data.get("display_name", display_name))
	units = str(data.get("units", "mm"))
	_rebuild_derived()
	return OK


## Recompute distal radii, start depths and the packed collision arrays.
func _rebuild_derived() -> void:
	_radius_end.clear()
	for label in by_label.keys():
		var children: Array = child_labels.get(label, [])
		var best := -1.0
		for child in children:
			var child_label := str(child)
			if by_label.has(child_label):
				best = maxf(best, radius_of(child_label))
		if best > 0.0:
			_radius_end[label] = best
		else:
			_radius_end[label] = radius_of(str(label)) * DISTAL_TAPER

	_geom_start.clear()
	_geom_end.clear()
	_geom_r0.clear()
	_geom_r1.clear()
	_geom_d0.clear()
	_geom_d1.clear()
	_geom_labels.clear()
	for node in nodes:
		var label := str(node["label"])
		_geom_start.append(_vec3(node.get("start_mm", [0, 0, 0])))
		_geom_end.append(_vec3(node.get("position_mm", [0, 0, 0])))
		_geom_r0.append(radius_of(label))
		_geom_r1.append(radius_end_of(label))
		_geom_d0.append(start_depth_of(label))
		_geom_d1.append(depth_of(label))
		_geom_labels.append(label)


# --------------------------------------------------------------------------
# Basic geometry
# --------------------------------------------------------------------------

func has_label(label: String) -> bool:
	return by_label.has(label)


func get_node_for(label: String) -> Dictionary:
	return by_label.get(label, {})


func start_of(label: String) -> Vector3:
	return _vec3(by_label.get(label, {}).get("start_mm", [0, 0, 0]))


func end_of(label: String) -> Vector3:
	return _vec3(by_label.get(label, {}).get("position_mm", [0, 0, 0]))


## Direction is taken from the explicit field when present and usable, else
## derived from the centreline geometry. This keeps schema-minimal CT trees
## working without a separate `direction` field.
func direction_of(label: String) -> Vector3:
	var node: Dictionary = by_label.get(label, {})
	if node.is_empty():
		return Vector3.DOWN
	if node.has("direction"):
		var explicit := _vec3(node.get("direction"))
		if explicit.length_squared() > 0.000001:
			return explicit.normalized()
	var geometry := end_of(label) - start_of(label)
	if geometry.length_squared() > 0.000001:
		return geometry.normalized()
	return Vector3.DOWN


func radius_of(label: String) -> float:
	return float(by_label.get(label, {}).get("radius_mm", 5.0))


## Distal lumen radius at the end of `label`, derived from its widest child
## (or an 8% taper for a terminal branch).
func radius_end_of(label: String) -> float:
	if _radius_end.has(label):
		return float(_radius_end[label])
	return radius_of(label) * DISTAL_TAPER


## Interpolated lumen radius along `label` at normalised position `t` (0 = mouth).
func radius_at(label: String, t: float) -> float:
	return lerpf(radius_of(label), radius_end_of(label), clampf(t, 0.0, 1.0))


func depth_of(label: String) -> float:
	return float(by_label.get(label, {}).get("depth_mm", 0.0))


## Depth at the proximal end (mouth) of `label`. Derived from the parent's
## depth rather than the optional `length_mm` metadata.
func start_depth_of(label: String) -> float:
	var node: Dictionary = by_label.get(label, {})
	if node.is_empty():
		return 0.0
	var parent := _as_string(node.get("parent"))
	if not parent.is_empty() and by_label.has(parent):
		return depth_of(parent)
	# The entry/root starts at the incisors, depth 0.
	return 0.0


func level_of(label: String) -> String:
	return str(by_label.get(label, {}).get("level", ""))


func label_for_point(point: Vector3) -> String:
	return str(nearest_on_centerline(point).get("label", ""))


func entry_label() -> String:
	for node in nodes:
		if _as_string(node.get("parent")).is_empty():
			return str(node["label"])
	return ""


func scored_labels() -> Array[String]:
	return _scored.duplicate()


## The 18 numbered bronchopulmonary segments in the canonical inspection order
## (right 1-10, then left). Left B1+2 is apicoposterior and left B8 is
## anteromedial-basal (the left side fuses B1/B2 and B7/B8), which is why there
## are 10 right and 8 left, not 20.
func bronchopulmonary_segments() -> Array[String]:
	const ORDER := [
		"RB1", "RB2", "RB3", "RB4", "RB5", "RB6", "RB7", "RB8", "RB9", "RB10",
		"LB1+2", "LB3", "LB4", "LB5", "LB6", "LB8", "LB9", "LB10",
	]
	var out: Array[String] = []
	for label in ORDER:
		if by_label.has(label):
			out.append(label)
	return out


## Position of `label` in the canonical inspection order, or -1.
func segment_index(label: String) -> int:
	return bronchopulmonary_segments().find(label)


## Labels of all segments strictly below `label` (children, grandchildren, ...).
## A visited set makes this safe even if malformed data contains a cycle.
func descendants_of(label: String) -> Array[String]:
	var out: Array[String] = []
	var stack: Array[String] = []
	var seen := {}
	for child in child_labels.get(label, []):
		stack.append(str(child))
	while not stack.is_empty():
		var current: String = stack.pop_back()
		if seen.has(current):
			continue
		seen[current] = true
		out.append(current)
		for child in child_labels.get(current, []):
			stack.append(str(child))
	return out


func is_descendant_of(label: String, ancestor: String) -> bool:
	var cursor := label
	var guard := 0
	while not cursor.is_empty() and guard < 256:
		if cursor == ancestor:
			return true
		cursor = _as_string(by_label.get(cursor, {}).get("parent"))
		guard += 1
	return false


## Labels from the root down to `label` (inclusive).
func route_to(label: String) -> Array[String]:
	var out: Array[String] = []
	var cursor := label
	var guard := 0
	while not cursor.is_empty() and guard < 256:
		out.push_front(cursor)
		cursor = _as_string(by_label.get(cursor, {}).get("parent"))
		guard += 1
	return out


# --------------------------------------------------------------------------
# Nearest-point queries
# --------------------------------------------------------------------------

## Closest point on the centreline to `point`.
##
## Returns a dictionary with:
##   label        segment id the projection falls on
##   t            normalised position along that segment (0..1)
##   on_axis      the projected centreline point
##   axis_dir     unit direction of the segment
##   radial_mm    distance from the axis
##   radius_mm    lumen radius at that projection
##   depth_mm     insertion depth at that projection
##   inside       0..1 clearance remaining (1 = on axis, 0 = touching wall)
func nearest_on_centerline(point: Vector3) -> Dictionary:
	var best_dist := INF
	var best: Dictionary = {}
	for i in _geom_start.size():
		var a := _geom_start[i]
		var b := _geom_end[i]
		var ab := b - a
		var len_sq := ab.length_squared()
		var t := 0.0
		if len_sq > 0.0001:
			t = clampf((point - a).dot(ab) / len_sq, 0.0, 1.0)
		var proj := a + ab * t
		var dist := point.distance_to(proj)
		if dist < best_dist:
			var radius := lerpf(_geom_r0[i], _geom_r1[i], t)
			best_dist = dist
			best = {
				"label": _geom_labels[i],
				"t": t,
				"on_axis": proj,
				"axis_dir": ab.normalized() if len_sq > 0.0001 else Vector3.DOWN,
				"radial_mm": dist,
				"radius_mm": radius,
				"depth_mm": lerpf(_geom_d0[i], _geom_d1[i], t),
				"inside": clampf(1.0 - dist / maxf(radius, 0.001), 0.0, 1.0),
			}
	return best


## Push `point` back inside the lumen, keeping its axial position.
## `margin_mm` is added to the effective wall so the scope never visually
## intersects the wall.
func clamp_to_lumen(point: Vector3, margin_mm := 0.0, scope_radius_mm := 0.0) -> Vector3:
	var current := point
	# Up to four iterations: clamping can move the point close enough to a
	# different segment (bifurcation) that the previous projection's radius no
	# longer applies.
	for _iteration in 4:
		var hit := nearest_on_centerline(current)
		if hit.is_empty():
			return current
		var allowed: float = maxf(float(hit["radius_mm"]) - margin_mm - scope_radius_mm, 0.05)
		var offset: Vector3 = current - Vector3(hit["on_axis"])
		var dist := offset.length()
		if dist <= allowed:
			return current
		if dist < 0.0001:
			current = Vector3(hit["on_axis"])
			continue
		current = Vector3(hit["on_axis"]) + offset / dist * allowed
	return current


## True when the scope can physically enter the segment mouth. Uses the same
## clearance rule as Endoscope._insert (radius > scope + margin).
func is_passable(label: String, scope_radius_mm: float,
		wall_margin_mm := DEFAULT_WALL_MARGIN_MM) -> bool:
	if not by_label.has(label):
		return false
	return radius_of(label) > scope_radius_mm + wall_margin_mm


## Segments reachable from the entry, following passable children. This is a
## real graph traversal (not just a list of segments whose mouth happens to fit).
func reachable_labels(scope_radius_mm: float,
		wall_margin_mm := DEFAULT_WALL_MARGIN_MM) -> Array[String]:
	var out: Array[String] = []
	var root := entry_label()
	if root.is_empty() or not by_label.has(root):
		return out
	var stack: Array[String] = [root]
	var seen := {}
	while not stack.is_empty():
		var label: String = stack.pop_back()
		if seen.has(label):
			continue
		seen[label] = true
		if not is_passable(label, scope_radius_mm, wall_margin_mm):
			continue
		out.append(label)
		for child in child_labels.get(label, []):
			stack.append(str(child))
	return out


## Segment label whose insertion-depth bracket contains `depth_mm` along the
## route to `target`; useful for the "you are here" panel.
##
## Uses each segment's [mouth depth, end depth) bracket, not just the end depth.
func guidance_label(depth_mm: float, target: String) -> String:
	if not by_label.has(target):
		return entry_label()
	var route := route_to(target)
	var last := entry_label()
	for label in route:
		if depth_mm >= start_depth_of(label) - 0.5:
			last = label
		else:
			break
	return last


func _finite_or(value: Variant, fallback: float) -> float:
	if value == null:
		return fallback
	var number := float(value)
	if not is_finite(number):
		return fallback
	return number


## JSON nulls arrive as `null`; treat them as empty strings.
static func _as_string(value: Variant) -> String:
	if value == null:
		return ""
	return str(value)


static func _is_vec3(value: Variant) -> bool:
	if typeof(value) == TYPE_VECTOR3:
		var vec: Vector3 = value
		return is_finite(vec.x) and is_finite(vec.y) and is_finite(vec.z)
	if typeof(value) == TYPE_ARRAY and value.size() >= 3:
		for i in 3:
			if not is_finite(float(value[i])):
				return false
		return true
	return false


func _vec3(value: Variant) -> Vector3:
	if typeof(value) == TYPE_ARRAY and value.size() >= 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	if typeof(value) == TYPE_VECTOR3:
		return value
	return Vector3.ZERO


func max_depth_mm() -> float:
	var deepest := 0.0
	for node in nodes:
		deepest = maxf(deepest, float(node.get("depth_mm", 0.0)))
	return deepest


func summary() -> String:
	return "%s: %d segments, %d scored, max depth %.0f mm" % [
		display_name if not display_name.is_empty() else name,
		nodes.size(), _scored.size(), max_depth_mm(),
	]
