class_name AirwayMeshBuilder
extends RefCounted

## Builds the visible airway wall as a true union of the collision capsules.
##
## Each segment's solid is a tapered frustum plus hemispherical end caps, which
## is exactly the solid implied by AirwayTree.radius_of()/radius_end_of() and
## the clamped centreline distance the collision model uses. The segment solids
## are unioned with Godot CSG, so at every bifurcation the wall is the boundary
## of the union: there are no internal tube walls, no discard seams and no
## holes. The resulting mesh is flipped to be inward-facing (normals into the
## lumen, front faces toward the operator), matching the mucosa shader and the
## old mesh convention.
##
## Building at runtime keeps the repository free of large binary meshes and
## lets CT-derived trees use exactly the same renderer. The union is generated
## synchronously in the current SceneTree and immediately freed after baking.

const RADIAL_SEGMENTS := 20
const SPHERE_RADIAL_SEGMENTS := 16
const SPHERE_RINGS := 8
const OWNER_GRID_CELL_MM := 16.0


static func build(tree: AirwayTree, material: Material = null,
		host: Node = null, exclude_labels: PackedStringArray = PackedStringArray(),
		include_labels: PackedStringArray = PackedStringArray()) -> ArrayMesh:
	var scene := Engine.get_main_loop() as SceneTree
	var host_node: Node = host if host != null and host.is_inside_tree() else null
	if host_node == null and scene != null:
		host_node = scene.root
	if host_node == null:
		push_error("AirwayMeshBuilder: no SceneTree node available for CSG union")
		return ArrayMesh.new()

	var combiner := CSGCombiner3D.new()
	combiner.name = "AirwayUnion"
	combiner.operation = CSGShape3D.OPERATION_UNION
	# CSG bakes flat per-face normals by default, which shows as radial seam
	# wedges on a tube. Smooth across tube/sphere facets but keep the sharp
	# carinal ridges.
	combiner.autosmooth = true
	combiner.smoothing_angle = 60.0
	# Joints share their endcap sphere centre. Keep only the largest sphere per
	# centre: the smaller spheres lie entirely inside it, and unioning duplicate
	# coincident spheres leaves CSG seam artifacts around the junction.
	var joint_spheres := {}
	for node in tree.nodes:
		var label := str(node.get("label", ""))
		if not tree.has_label(label):
			continue
		var a: Vector3 = tree.start_of(label)
		var b: Vector3 = tree.end_of(label)
		var r0: float = tree.radius_of(label)
		var r1: float = tree.radius_end_of(label)
		if a.distance_to(b) < 0.01:
			continue

		var body := CSGMesh3D.new()
		body.mesh = _closed_frustum_mesh(a, b, r0, r1)
		combiner.add_child(body)
		for cap in [[a, r0], [b, r1]]:
			var center: Vector3 = cap[0]
			var radius: float = cap[1]
			var key := Vector3i(roundi(center.x * 10.0), roundi(center.y * 10.0),
				roundi(center.z * 10.0))
			if not joint_spheres.has(key) or radius > float(joint_spheres[key][1]):
				joint_spheres[key] = [center, radius]
	for entry in joint_spheres.values():
		var sphere := CSGSphere3D.new()
		sphere.radius = float(entry[1])
		sphere.position = entry[0]
		sphere.radial_segments = SPHERE_RADIAL_SEGMENTS
		sphere.rings = SPHERE_RINGS
		sphere.smooth_faces = true
		combiner.add_child(sphere)

	host_node.add_child(combiner)
	combiner._update_shape()
	var baked: ArrayMesh = combiner.bake_static_mesh()
	combiner.free()
	if baked == null:
		push_error("AirwayMeshBuilder: CSG union produced no mesh")
		return ArrayMesh.new()
	return _interior_facing_mesh(tree, baked, material, exclude_labels, include_labels)


## One closed, indexed frustum solid with outward normals in tree millimetres.
## CSG requires a consistently outward-wound closed mesh; the triangle order
## below was validated against Godot's union (inside-out winding fails to clip).
static func _closed_frustum_mesh(a: Vector3, b: Vector3,
		r_start: float, r_end: float) -> ArrayMesh:
	var axis := (b - a).normalized()
	var u := axis.cross(Vector3.UP)
	if u.length_squared() < 0.001:
		u = axis.cross(Vector3.RIGHT)
	u = u.normalized()
	var v := axis.cross(u).normalized()

	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	for k in RADIAL_SEGMENTS:
		var angle := TAU * float(k) / float(RADIAL_SEGMENTS)
		var radial := u * cos(angle) + v * sin(angle)
		verts.append(a + radial * r_start)
		normals.append(radial)
		verts.append(b + radial * r_end)
		normals.append(radial)
	var start_center := verts.size()
	verts.append(a)
	normals.append(-axis)
	var end_center := verts.size()
	verts.append(b)
	normals.append(axis)

	for k in RADIAL_SEGMENTS:
		var next := (k + 1) % RADIAL_SEGMENTS
		var sk := k * 2
		var ek := k * 2 + 1
		var sn := next * 2
		var en := next * 2 + 1
		for tri in [[sk, ek, en], [sk, en, sn],
				[start_center, sk, sn], [end_center, en, ek]]:
			indices.append(tri[0])
			indices.append(tri[1])
			indices.append(tri[2])

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## The CSG result faces outward (it is the boundary of a solid). The operator's
## camera is inside the lumen, so reverse every triangle and give each triangle
## normals from the capsule that owns its surface. That keeps tubes/spheres
## smoothly shaded and leaves real carinal creases sharp, without the per-vertex
## capsule-switching streaks.
static func _interior_facing_mesh(tree: AirwayTree, baked: ArrayMesh,
		material: Material, exclude_labels: PackedStringArray = PackedStringArray(),
		include_labels: PackedStringArray = PackedStringArray()) -> ArrayMesh:
	var seg_a := PackedVector3Array()
	var seg_ab := PackedVector3Array()
	var seg_len2 := PackedFloat32Array()
	var seg_r0 := PackedFloat32Array()
	var seg_r1 := PackedFloat32Array()
	var seg_mid := PackedVector3Array()
	var seg_bound2 := PackedFloat32Array()
	var seg_axis := PackedVector3Array()
	var seg_length := PackedFloat32Array()
	var seg_ant := PackedVector3Array()
	var seg_ring_w := PackedFloat32Array()
	var seg_ring_s := PackedFloat32Array()
	var seg_label := PackedStringArray()
	for node in tree.nodes:
		var label := str(node.get("label", ""))
		if not tree.has_label(label):
			continue
		var a: Vector3 = tree.start_of(label)
		var b: Vector3 = tree.end_of(label)
		var r0: float = tree.radius_of(label)
		var r1: float = tree.radius_end_of(label)
		var length := a.distance_to(b)
		var axis := Vector3.UP
		if length > 0.001:
			axis = (b - a) / length
		# Anatomical anterior is +Z; project it onto the plane across the axis so
		# the shader can tell the cartilaginous anterior/lateral wall from the
		# smooth posterior membranous wall.
		var anterior := Vector3(0.0, 0.0, 1.0)
		var ant := anterior - axis * anterior.dot(axis)
		if ant.length_squared() < 0.01:
			ant = Vector3(0.0, 1.0, 0.0) - axis * axis.y
		if ant.length_squared() > 0.0001:
			ant = ant.normalized()
		var ring_params := _ring_params(label, str(node.get("level", "")))
		seg_a.append(a)
		seg_ab.append(b - a)
		seg_len2.append((b - a).length_squared())
		seg_r0.append(r0)
		seg_r1.append(r1)
		seg_mid.append((a + b) * 0.5)
		var bound := length * 0.5 + maxf(r0, r1) + 1.0
		seg_bound2.append(bound * bound)
		seg_axis.append(axis)
		seg_length.append(length)
		seg_ant.append(ant)
		seg_ring_w.append(ring_params.x)
		seg_ring_s.append(ring_params.y)
		seg_label.append(label)

	# Spatial grid of segment indices; a triangle centroid only has to test the
	# few capsules whose bounding boxes overlap its cell.
	var owner_grid := {}
	for k in seg_a.size():
		var a := seg_a[k]
		var b := a + seg_ab[k]
		var max_r := maxf(seg_r0[k], seg_r1[k]) + 0.5
		var lo := Vector3(minf(a.x, b.x) - max_r, minf(a.y, b.y) - max_r,
			minf(a.z, b.z) - max_r)
		var hi := Vector3(maxf(a.x, b.x) + max_r, maxf(a.y, b.y) + max_r,
			maxf(a.z, b.z) + max_r)
		var lo_cell := Vector3i(floori(lo.x / OWNER_GRID_CELL_MM),
			floori(lo.y / OWNER_GRID_CELL_MM), floori(lo.z / OWNER_GRID_CELL_MM))
		var hi_cell := Vector3i(floori(hi.x / OWNER_GRID_CELL_MM),
			floori(hi.y / OWNER_GRID_CELL_MM), floori(hi.z / OWNER_GRID_CELL_MM))
		for ix in range(lo_cell.x, hi_cell.x + 1):
			for iy in range(lo_cell.y, hi_cell.y + 1):
				for iz in range(lo_cell.z, hi_cell.z + 1):
					var cell := Vector3i(ix, iy, iz)
					var bucket: Array = owner_grid.get(cell, [])
					bucket.append(k)
					owner_grid[cell] = bucket

	var out := ArrayMesh.new()
	for s in baked.get_surface_count():
		var arrays := baked.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var src_indices: PackedInt32Array
		if arrays[Mesh.ARRAY_INDEX] != null:
			src_indices = arrays[Mesh.ARRAY_INDEX]
		else:
			src_indices = PackedInt32Array()
			src_indices.resize(verts.size())
			for i in verts.size():
				src_indices[i] = i

		var out_verts := PackedVector3Array()
		out_verts.resize(src_indices.size())
		var out_normals := PackedVector3Array()
		out_normals.resize(src_indices.size())
		var out_uv := PackedVector2Array()
		out_uv.resize(src_indices.size())
		var out_uv2 := PackedVector2Array()
		out_uv2.resize(src_indices.size())
		var out_tangents := PackedFloat32Array()
		out_tangents.resize(src_indices.size() * 4)
		var accepted := PackedInt32Array()
		for t in src_indices.size() / 3:
			var i0 := src_indices[t * 3]
			var i1 := src_indices[t * 3 + 1]
			var i2 := src_indices[t * 3 + 2]
			var v0 := verts[i0]
			var v1 := verts[i1]
			var v2 := verts[i2]
			var centroid := (v0 + v1 + v2) / 3.0

			# Pick the capsule whose surface this triangle belongs to (the one
			# with the smallest signed distance at the centroid).
			var owner := 0
			var best := INF
			var cell := Vector3i(floori(centroid.x / OWNER_GRID_CELL_MM),
				floori(centroid.y / OWNER_GRID_CELL_MM),
				floori(centroid.z / OWNER_GRID_CELL_MM))
			var candidates: Array = owner_grid.get(cell, [])
			if candidates.is_empty():
				for k in seg_a.size():
					candidates.append(k)
			for k in candidates:
				if centroid.distance_squared_to(seg_mid[k]) > seg_bound2[k]:
					continue
				var ab := seg_ab[k]
				var len2 := seg_len2[k]
				var t_axis := 0.0
				if len2 > 0.0001:
					t_axis = clampf((centroid - seg_a[k]).dot(ab) / len2, 0.0, 1.0)
				var proj := seg_a[k] + ab * t_axis
				var radius := lerpf(seg_r0[k], seg_r1[k], t_axis)
				var sdf := centroid.distance_to(proj) - radius
				if sdf < best:
					best = sdf
					owner = k

			if exclude_labels.has(seg_label[owner]):
				continue
			if not include_labels.is_empty() and not include_labels.has(seg_label[owner]):
				continue
			var n0 := _capsule_inward_normal(seg_a[owner], seg_ab[owner],
				seg_len2[owner], seg_r0[owner], seg_r1[owner], v0)
			var n1 := _capsule_inward_normal(seg_a[owner], seg_ab[owner],
				seg_len2[owner], seg_r0[owner], seg_r1[owner], v1)
			var n2 := _capsule_inward_normal(seg_a[owner], seg_ab[owner],
				seg_len2[owner], seg_r0[owner], seg_r1[owner], v2)

			var axis: Vector3 = seg_axis[owner]
			var length: float = seg_length[owner]
			var ant: Vector3 = seg_ant[owner]
			var ring_w: float = seg_ring_w[owner]
			var ring_s: float = seg_ring_s[owner]
			var c0 := _ring_coords(seg_a[owner], axis, length, ant, v0)
			var c1 := _ring_coords(seg_a[owner], axis, length, ant, v1)
			var c2 := _ring_coords(seg_a[owner], axis, length, ant, v2)

			# Reverse winding for the interior camera: v0, v2, v1.
			var base := t * 3
			out_verts[base] = v0
			out_normals[base] = n0
			out_uv[base] = Vector2(c0.x, ring_w)
			out_uv2[base] = Vector2(c0.y, ring_s)
			out_verts[base + 1] = v2
			out_normals[base + 1] = n2
			out_uv[base + 1] = Vector2(c2.x, ring_w)
			out_uv2[base + 1] = Vector2(c2.y, ring_s)
			out_verts[base + 2] = v1
			out_normals[base + 2] = n1
			out_uv[base + 2] = Vector2(c1.x, ring_w)
			out_uv2[base + 2] = Vector2(c1.y, ring_s)
			for corner in 3:
				var tb := (base + corner) * 4
				out_tangents[tb] = axis.x
				out_tangents[tb + 1] = axis.y
				out_tangents[tb + 2] = axis.z
				out_tangents[tb + 3] = 1.0
			accepted.append(t)

		# Compact accepted triangles; skipped ENTRY wall triangles would
		# otherwise leave degenerate zero-area tris at the origin.
		if accepted.size() < src_indices.size() / 3:
			var cv := PackedVector3Array()
			var cn := PackedVector3Array()
			var cuv := PackedVector2Array()
			var cuv2 := PackedVector2Array()
			var ct := PackedFloat32Array()
			for t in accepted:
				var base := t * 3
				for corner in 3:
					cv.append(out_verts[base + corner])
					cn.append(out_normals[base + corner])
					cuv.append(out_uv[base + corner])
					cuv2.append(out_uv2[base + corner])
					var tb := (base + corner) * 4
					for comp in 4:
						ct.append(out_tangents[tb + comp])
			out_verts = cv
			out_normals = cn
			out_uv = cuv
			out_uv2 = cuv2
			out_tangents = ct
		if out_verts.is_empty():
			continue
		var out_arrays := []
		out_arrays.resize(Mesh.ARRAY_MAX)
		out_arrays[Mesh.ARRAY_VERTEX] = out_verts
		out_arrays[Mesh.ARRAY_NORMAL] = out_normals
		out_arrays[Mesh.ARRAY_TANGENT] = out_tangents
		out_arrays[Mesh.ARRAY_TEX_UV] = out_uv
		out_arrays[Mesh.ARRAY_TEX_UV2] = out_uv2
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out_arrays)
		if material != null:
			out.surface_set_material(out.get_surface_count() - 1, material)
	return out


static func _capsule_inward_normal(a: Vector3, ab: Vector3, len2: float,
		r0: float, r1: float, p: Vector3) -> Vector3:
	var t := 0.0
	if len2 > 0.0001:
		t = clampf((p - a).dot(ab) / len2, 0.0, 1.0)
	var proj := a + ab * t
	var off := p - proj
	var dist := off.length()
	if dist > 0.0001:
		return -off / dist
	return -Vector3.UP


## Ring strength and spacing by airway level. The trachea has full C-shaped
## cartilage rings; main bronchi are weaker, lobar/trunk segments subtler, and
## distal bronchi have none. `Vector2(weight, spacing_mm)`.
static func _ring_params(label: String, level: String) -> Vector2:
	if label == "TRACH":
		return Vector2(1.0, 5.5)
	if label == "RMB" or label == "LMB":
		return Vector2(0.75, 4.5)
	if level == "lobar" or label == "BI" or label.ends_with("_TRUNK"):
		return Vector2(0.35, 4.0)
	if level == "segmental":
		return Vector2(0.12, 3.2)
	return Vector2(0.0, 4.0)


## Axial position (mm) and anterior-facing cosine for one vertex on a segment.
static func _ring_coords(a: Vector3, axis: Vector3, length: float,
		ant: Vector3, p: Vector3) -> Vector2:
	var off := p - a
	var axial := clampf(off.dot(axis), 0.0, length)
	var radial := off - axis * axial
	var cos_ant := 1.0
	if radial.length_squared() > 0.0001:
		cos_ant = clampf(radial.normalized().dot(ant), -1.0, 1.0)
	return Vector2(axial, cos_ant)


static func default_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.80, 0.42, 0.42)
	mat.roughness = 0.75
	mat.metallic = 0.0
	# The camera lives inside the tube, so both sides are visible.
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	return mat
