class_name HeadAnatomy
extends RefCounted

## A proper external human head and neck attached to the airway. The head is
## sculpted as a CSG union of cranium/face/jaw/chin/cheeks/nose/ears/neck
## solids, then the oral cavity, larynx and a neck channel are subtracted so
## the scope enters a real mouth opening and the trachea passes through the
## neck. Eyes, eyelids, brows, nostrils, hair and lips (in OralAnatomy) add
## surface landmarks. Coordinates are millimetres in the airway tree frame;
## the mouth is at the tilted ENTRY incisors and the vocal-cord/trachea point
## remains (0,-130,0). The caller adds this node with 0.001 scale + scene offset.

const AirwayMeshBuilderScript := preload("res://src/anatomy/airway_mesh_builder.gd")


static func build(tree: AirwayTree, host: Node = null) -> Node3D:
	var root := Node3D.new()
	root.name = "HeadAnatomy"
	var skin_mat := _skin_material()
	var hair_mat := _hair_material()
	var skin_mesh := _csg_head_mesh(tree, host)
	var skin := MeshInstance3D.new()
	skin.name = "HeadSkin"
	skin.mesh = skin_mesh
	skin.material_override = skin_mat
	root.add_child(skin)

	var eye_white := StandardMaterial3D.new()
	eye_white.albedo_color = Color(0.82, 0.80, 0.74)
	eye_white.roughness = 0.10
	eye_white.cull_mode = BaseMaterial3D.CULL_DISABLED
	var iris_mat := StandardMaterial3D.new()
	iris_mat.albedo_color = Color(0.24, 0.13, 0.07)
	iris_mat.roughness = 0.18
	iris_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var pupil_mat := StandardMaterial3D.new()
	pupil_mat.albedo_color = Color(0.006, 0.006, 0.006)
	pupil_mat.roughness = 0.10
	pupil_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var dark_mat := StandardMaterial3D.new()
	dark_mat.albedo_color = Color(0.30, 0.16, 0.13)
	dark_mat.roughness = 0.55
	dark_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	for side in [-1.0, 1.0]:
		var label := "Right" if side > 0.0 else "Left"
		_add_ellipsoid(root, "Eye" + label,
			Vector3(side * 29.0, 24.0, 86.0), Vector3(8.5, 8.0, 8.0),
			eye_white, Quaternion.IDENTITY, 24, 12)
		_add_ellipsoid(root, "Iris" + label,
			Vector3(side * 29.0, 24.0, 93.4), Vector3(3.8, 3.8, 1.2),
			iris_mat, Quaternion.IDENTITY, 20, 10)
		_add_ellipsoid(root, "Pupil" + label,
			Vector3(side * 29.0, 24.0, 94.45), Vector3(1.7, 1.7, 0.55),
			pupil_mat, Quaternion.IDENTITY, 16, 8)
		# Skin eyelids partly hood the eyeball (upper and lower lids).
		_add_ellipsoid(root, "UpperLid" + label,
			Vector3(side * 29.0, 28.2, 90.0), Vector3(11.0, 3.0, 5.6),
			skin_mat, Quaternion.IDENTITY, 20, 10)
		_add_ellipsoid(root, "LowerLid" + label,
			Vector3(side * 29.0, 20.4, 91.0), Vector3(10.4, 1.8, 4.6),
			skin_mat, Quaternion.IDENTITY, 20, 10)
		# Eyebrow: four overlapping hair ellipsoids forming an arch.
		var brow_offsets := [17.0, 25.0, 33.0, 41.0]
		var brow_y := [38.5, 40.0, 39.4, 37.6]
		for i in brow_offsets.size():
			_add_ellipsoid(root, "Eyebrow%s%d" % [label, i],
				Vector3(side * brow_offsets[i], brow_y[i], 91.0),
				Vector3(5.4, 1.5, 2.0), hair_mat, Quaternion.IDENTITY, 14, 8)
		# Ear concha shadow.
		_add_ellipsoid(root, "EarInner" + label,
			Vector3(side * 72.0, 2.0, 18.0), Vector3(4.0, 17.0, 10.0),
			dark_mat, Quaternion.IDENTITY, 16, 8)
		# Nostrils.
		_add_ellipsoid(root, "Nostril" + label,
			Vector3(side * 6.0, -11.0, 108.5), Vector3(2.6, 1.8, 1.8),
			dark_mat, Quaternion.IDENTITY, 12, 8)

	var hair := MeshInstance3D.new()
	hair.name = "Hair"
	hair.mesh = _hair_mesh()
	hair.material_override = hair_mat
	root.add_child(hair)
	return root


static func _skin_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://src/anatomy/head_skin.gdshader")
	return mat


static func _hair_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://src/anatomy/head_hair.gdshader")
	return mat


static func _add_csg_sphere(parent: Node3D, center: Vector3, radii: Vector3,
		radial := 32, rings := 16, operation := CSGShape3D.OPERATION_UNION) -> CSGSphere3D:
	var sphere := CSGSphere3D.new()
	sphere.radius = 1.0
	sphere.radial_segments = radial
	sphere.rings = rings
	sphere.smooth_faces = true
	sphere.position = center
	sphere.scale = radii
	sphere.operation = operation
	parent.add_child(sphere)
	return sphere


## CSG head union + mouth/pharynx/trachea subtraction, baked to one skin mesh.
static func _csg_head_mesh(tree: AirwayTree, host: Node = null) -> ArrayMesh:
	var scene := Engine.get_main_loop() as SceneTree
	var host_node: Node = host if host != null and host.is_inside_tree() else null
	if host_node == null and scene != null:
		host_node = scene.root
	if host_node == null:
		push_error("HeadAnatomy: no SceneTree node for the CSG head")
		return ArrayMesh.new()

	var combiner := CSGCombiner3D.new()
	combiner.name = "HeadUnion"
	combiner.operation = CSGShape3D.OPERATION_UNION
	combiner.autosmooth = true
	combiner.smoothing_angle = 50.0

	# Head masses: cranium, face/jaw, lower jaw, chin, cheeks, forehead/brow,
	# neck, ears, nose bridge/tip/wings.
	var parts := [
		[Vector3(0, 28, 10), Vector3(72, 74, 84)],     # cranium
		[Vector3(0, -8, 48), Vector3(58, 58, 42)],     # face / midface
		[Vector3(0, -42, 55), Vector3(46, 26, 30)],    # lower jaw
		[Vector3(0, -52, 70), Vector3(30, 26, 28)],    # chin
		[Vector3(0, 20, 58), Vector3(55, 35, 38)],     # forehead / brow ridge
		[Vector3(0, -95, -8), Vector3(42, 62, 38)],    # neck
		[Vector3(70, 2, 18), Vector3(9, 21, 14)],      # right ear
		[Vector3(-70, 2, 18), Vector3(9, 21, 14)],     # left ear
		[Vector3(0, 10, 94), Vector3(6, 18, 9)],       # nose bridge
		[Vector3(0, -5, 107), Vector3(10, 9, 14)],     # nose tip
	]
	for part in parts:
		_add_csg_sphere(combiner, part[0], part[1])

	# Mouth opening: a sphere at the incisors opens the face aperture.
	var start := tree.start_of("ENTRY")
	var end := tree.end_of("ENTRY")
	_add_csg_sphere(combiner, start, Vector3(15.5, 15.5, 15.5),
		32, 16, CSGShape3D.OPERATION_SUBTRACTION)

	# Oral/pharynx/larynx channel from the mouth to the vocal cords.
	var mouth_cut := CSGMesh3D.new()
	mouth_cut.mesh = AirwayMeshBuilderScript._closed_frustum_mesh(
		start, end, 14.0, 8.5)
	mouth_cut.operation = CSGShape3D.OPERATION_SUBTRACTION
	combiner.add_child(mouth_cut)

	# Vertical neck channel surrounding the trachea so the neck skin never
	# sits inside the tracheal lumen.
	var neck_cut := CSGCylinder3D.new()
	neck_cut.radius = 11.0
	neck_cut.height = 70.0
	neck_cut.sides = 24
	neck_cut.smooth_faces = true
	neck_cut.position = Vector3(0, -165, 0)
	neck_cut.operation = CSGShape3D.OPERATION_SUBTRACTION
	combiner.add_child(neck_cut)

	host_node.add_child(combiner)
	combiner._update_shape()
	var baked: ArrayMesh = combiner.bake_static_mesh()
	combiner.free()
	if baked == null:
		push_error("HeadAnatomy: CSG head produced no mesh")
		return ArrayMesh.new()
	return baked


static func _hair_mesh() -> ArrayMesh:
	# Scalp cap slightly outside the cranium: front hairline high on the
	# forehead, sides descending, and hair covering the occiput in back.
	var center := Vector3(0.0, 30.0, 12.0)
	var radii := Vector3(73.6, 76.5, 87.5)
	var rows := 18
	var cols := 40
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for r in rows:
		var t := float(r) / float(rows - 1)
		for c in cols:
			var lon := TAU * float(c) / float(cols)
			var front := maxf(0.0, sin(lon))
			var back := maxf(0.0, -sin(lon))
			var theta_max := deg_to_rad(80.0 - 18.0 * front + 20.0 * back)
			var theta := t * theta_max
			var x := radii.x * cos(lon) * sin(theta)
			var y := radii.y * cos(theta)
			var z := radii.z * sin(lon) * sin(theta)
			verts.append(center + Vector3(x, y, z))
			uvs.append(Vector2(float(c) / float(cols), t))
	for r in rows - 1:
		for c in cols:
			var cn := (c + 1) % cols
			var a := r * cols + c
			var b := r * cols + cn
			var d := (r + 1) * cols + c
			var e := (r + 1) * cols + cn
			indices.append(a)
			indices.append(d)
			indices.append(b)
			indices.append(b)
			indices.append(d)
			indices.append(e)
	return _finish_radial_mesh(verts, uvs, indices, center)


static func _finish_radial_mesh(verts: PackedVector3Array, uvs: PackedVector2Array,
		indices: PackedInt32Array, center: Vector3) -> ArrayMesh:
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	for i in range(0, indices.size(), 3):
		var i0 := indices[i]
		var i1 := indices[i + 1]
		var i2 := indices[i + 2]
		var n := (verts[i1] - verts[i0]).cross(verts[i2] - verts[i0])
		normals[i0] += n
		normals[i1] += n
		normals[i2] += n
	for i in normals.size():
		if normals[i].length_squared() > 0.0001:
			normals[i] = normals[i].normalized()
	# Make normals point away from the head centre (outward scalp surface).
	var outward := 0.0
	for i in verts.size():
		outward += normals[i].dot((verts[i] - center).normalized())
	if outward < 0.0:
		for i in normals.size():
			normals[i] = -normals[i]
		# Flip winding with the normals so they stay paired (otherwise the
		# hair renders as an unlit black silhouette).
		var inward_flipped := PackedInt32Array()
		inward_flipped.resize(indices.size())
		for i in range(0, indices.size(), 3):
			inward_flipped[i] = indices[i]
			inward_flipped[i + 1] = indices[i + 2]
			inward_flipped[i + 2] = indices[i + 1]
		indices = inward_flipped
	# Reverse triangle winding for Godot's front faces while keeping normals.
	var front := PackedInt32Array()
	front.resize(indices.size())
	for i in range(0, indices.size(), 3):
		front[i] = indices[i]
		front[i + 1] = indices[i + 2]
		front[i + 2] = indices[i + 1]
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = front
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


static func _add_ellipsoid(parent: Node3D, node_name: String, center: Vector3,
		radii: Vector3, material: Material, rotation := Quaternion.IDENTITY,
		radial := 24, rings := 12) -> MeshInstance3D:
	var mesh := SphereMesh.new()
	mesh.radius = 1.0
	mesh.height = 2.0
	mesh.radial_segments = radial
	mesh.rings = rings
	var node := MeshInstance3D.new()
	node.name = node_name
	node.mesh = mesh
	node.material_override = material
	node.position = center
	node.scale = radii
	node.quaternion = rotation
	parent.add_child(node)
	return node
