class_name AirwayMeshBuilder
extends RefCounted

## Builds the visible airway wall from the tree's centreline graph.
##
## Each centreline segment becomes a tapered tube whose radius profile comes
## from AirwayTree.radius_of() / radius_end_of(), the same function the
## collision model uses. That guarantees the rendered wall and the collision
## wall agree along the segment.
##
## At a bifurcation the child's proximal end is briefly as wide as the parent's
## distal bore (a carinal flare) so the parent opening is never left as a black
## hole. The flare is limited to a few millimetres; beyond it the lumen is the
## true segment mouth radius. Normals point inward because the operator's camera
## is inside the airway. Building this at runtime keeps the repository free of
## large binary meshes and lets CT-derived trees use exactly the same renderer.
##
## Overlapping tubes would leave internal wall patches at junctions, which the
## capsule-union collision model does not block. `lumen_union_params()` supplies
## the larger segments to the mucosa shader, which discards fragments inside
## another segment's capsule; the visible surface then matches the union volume
## without removing geometry or opening holes.

const RADIAL_SEGMENTS := 24
const SLICES_PER_SEGMENT := 4
const JOINT_OVERLAP := 0.35   ## fraction of the radius added at each end
const JOINT_FLARE_MM := 2.0   ## max length of the parent-width carinal flare
const JOINT_FLARE_FRACTION := 0.35
const MAX_JOINT_WIDE_FRACTION := 0.5

## Shader union-discard list: larger segments cover the junctions that matter
## for the tip camera; small subsegmental branches keep all their overlap.
const LUMEN_UNION_MAX := 32
const LUMEN_UNION_MIN_RADIUS_MM := 3.25


static func build(tree: AirwayTree, material: Material = null) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if material != null:
		st.set_material(material)

	for node in tree.nodes:
		var label := str(node.get("label", ""))
		var start := tree.start_of(label)
		var end := tree.end_of(label)
		var dir := end - start
		if dir.length() < 0.01:
			continue
		dir = dir.normalized()
		var radius_mouth := tree.radius_of(label)
		var radius_end := tree.radius_end_of(label)
		var parent := str(node.get("parent", "")) if node.get("parent") != null else ""

		# At a joint, start as wide as the parent's distal bore so the child
		# tube covers the parent opening. Narrower children then flare down to
		# their own mouth radius over JOINT_FLARE_MM.
		var mesh_start_radius := radius_mouth
		var joint_wide := 0.0
		if not parent.is_empty() and tree.has_label(parent):
			var parent_distal := tree.radius_end_of(parent)
			if parent_distal > radius_mouth + 0.01:
				mesh_start_radius = parent_distal
				var parent_dir := tree.direction_of(parent)
				var cos_angle := clampf(dir.dot(parent_dir), 0.2, 1.0)
				var parent_overlap := minf(tree.radius_of(parent), parent_distal) * JOINT_OVERLAP
				# Remain wide until past the parent's overlapping end plane.
				joint_wide = parent_overlap / cos_angle + 0.5

		var overlap_start := minf(mesh_start_radius, radius_mouth) * JOINT_OVERLAP
		var overlap_end := minf(radius_mouth, radius_end) * JOINT_OVERLAP
		var a := start - dir * overlap_start
		var b := end + dir * overlap_end
		var total_len := a.distance_to(b)

		if mesh_start_radius > radius_mouth + 0.01 and joint_wide > 0.0:
			var wide_len := minf(overlap_start + joint_wide, total_len * MAX_JOINT_WIDE_FRACTION)
			wide_len = maxf(wide_len, minf(overlap_start, total_len))
			var wide_end := a + dir * wide_len
			_add_tapered_tube(st, a, wide_end, mesh_start_radius, mesh_start_radius)

			var remaining := total_len - wide_len
			var flare_len := minf(JOINT_FLARE_MM, remaining * JOINT_FLARE_FRACTION)
			var flare_end := wide_end
			if flare_len > 0.001:
				flare_end = wide_end + dir * flare_len
				_add_tapered_tube(st, wide_end, flare_end, mesh_start_radius, radius_mouth)
			var main_len := total_len - wide_len - flare_len
			if main_len > 0.001:
				_add_tapered_tube(st, flare_end, b, radius_mouth, radius_end)
		else:
			_add_tapered_tube(st, a, b, radius_mouth, radius_end)

	var mesh := st.commit()
	return mesh


## Parameters for the mucosa shader's lumen-union discard. `origin_m` is the
## mesh node's world position in metres; the capsule coordinates stay in the
## tree's millimetre space.
static func lumen_union_params(tree: AirwayTree, origin_m: Vector3 = Vector3.ZERO) -> Dictionary:
	var entries: Array = []
	for node in tree.nodes:
		var label := str(node.get("label", ""))
		if not tree.has_label(label):
			continue
		var r0 := tree.radius_of(label)
		var r1 := tree.radius_end_of(label)
		var max_radius := maxf(r0, r1)
		if max_radius < LUMEN_UNION_MIN_RADIUS_MM:
			continue
		var a := tree.start_of(label)
		var b := tree.end_of(label)
		entries.append([
			max_radius,
			Vector4(a.x, a.y, a.z, r0),
			Vector4(b.x, b.y, b.z, r1),
		])
	entries.sort_custom(func(x, y): return x[0] > y[0])
	if entries.size() > LUMEN_UNION_MAX:
		entries.resize(LUMEN_UNION_MAX)
	var starts := PackedVector4Array()
	var ends := PackedVector4Array()
	for entry in entries:
		starts.append(entry[1])
		ends.append(entry[2])
	return {
		"lumen_count": entries.size(),
		"lumen_a": starts,
		"lumen_b": ends,
		"mesh_origin": origin_m,
	}


static func default_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.80, 0.42, 0.42)
	mat.roughness = 0.75
	mat.metallic = 0.0
	# The camera lives inside the tube, so both sides are visible.
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	return mat


static func _add_tapered_tube(st: SurfaceTool, a: Vector3, b: Vector3,
		radius_a: float, radius_b: float) -> void:
	var axis := (b - a).normalized()
	if axis.length_squared() < 0.000001:
		return
	var u := axis.cross(Vector3.UP)
	if u.length_squared() < 0.001:
		u = axis.cross(Vector3.RIGHT)
	u = u.normalized()
	var v := axis.cross(u).normalized()

	var rings: Array[PackedVector3Array] = []
	var ring_normals: Array[PackedVector3Array] = []
	for slice in SLICES_PER_SEGMENT + 1:
		var t := float(slice) / float(SLICES_PER_SEGMENT)
		var center := a.lerp(b, t)
		# Slight sinusoidal bulge keeps the wall from looking machined.
		var radius := lerpf(radius_a, radius_b, t) * (1.0 + 0.04 * sin(t * PI))
		var ring := PackedVector3Array()
		var normals := PackedVector3Array()
		for k in RADIAL_SEGMENTS:
			var angle := TAU * float(k) / float(RADIAL_SEGMENTS)
			var offset := u * cos(angle) * radius + v * sin(angle) * radius
			ring.append(center + offset)
			normals.append(-offset.normalized())
		rings.append(ring)
		ring_normals.append(normals)

	for slice in SLICES_PER_SEGMENT:
		var ring_a := rings[slice]
		var ring_b := rings[slice + 1]
		var normals_a := ring_normals[slice]
		var normals_b := ring_normals[slice + 1]
		for k in RADIAL_SEGMENTS:
			var next := (k + 1) % RADIAL_SEGMENTS
			_quad(st,
				ring_a[k], ring_b[k], ring_b[next], ring_a[next],
				normals_a[k], normals_b[k], normals_b[next], normals_a[next])


static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3,
		na: Vector3, nb: Vector3, nc: Vector3, nd: Vector3) -> void:
	# Godot treats clockwise winding as front-facing. Wind a,c,b / a,d,c so the
	# camera inside the lumen is on the front side of the wall; otherwise the
	# renderer flips the inward normals for back faces and the scope light does
	# not illuminate the mucosa.
	_vertex(st, a, na)
	_vertex(st, c, nc)
	_vertex(st, b, nb)
	_vertex(st, a, na)
	_vertex(st, d, nd)
	_vertex(st, c, nc)


static func _vertex(st: SurfaceTool, position: Vector3, normal: Vector3) -> void:
	st.set_normal(normal)
	st.add_vertex(position)
