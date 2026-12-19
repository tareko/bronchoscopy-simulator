class_name OralAnatomy
extends RefCounted

## Visual oral/laryngeal passage inside the ENTRY segment. Real bronchoscopy
## starts between the teeth, crosses the tongue and palate, sees the uvula and
## epiglottis in the pharynx, then passes between the pale vestibular/vocal
## folds into the trachea. These nodes are teaching visuals only: the collision
## lumen stays the capsule tree, and the glottic opening is kept wider than the
## 4.9 mm scope so a centred insertion still passes through.
##
## Meshes are sculpted parametrically in millimetres in the airway tree's frame
## (scope enters at the incisors, depth 0, advancing along -Y): lofted tongue
## with a median sulcus and papillae, vaulted palate with rugae, teardrop uvula,
## curved leaf epiglottis, U-shaped dental arches with shaped teeth/gums and
## curved tapered vocal/vestibular fold bands. The parent adds this node with
## the same 0.001 scale and scene offset as the airway wall.

## Total width between the true vocal folds; the scope diameter is 4.9 mm.
const GLOTTIC_OPENING_MM := 6.0


static func build() -> Node3D:
	var root := Node3D.new()
	root.name = "OralAnatomy"

	var teeth_mat := _enamel_material()
	var gum_mat := _oral_material(Color(0.56, 0.23, 0.23),
		Color(0.30, 0.08, 0.10), Color(0.36, 0.06, 0.08), 0.36, 0.45, 0.0,
		Color(0.68, 0.36, 0.34))
	var tongue_mat := _oral_material(Color(0.56, 0.21, 0.22),
		Color(0.29, 0.055, 0.07), Color(0.36, 0.05, 0.07), 0.38, 0.42, 0.24,
		Color(0.60, 0.32, 0.29))
	var palate_mat := _oral_material(Color(0.58, 0.31, 0.29),
		Color(0.36, 0.13, 0.15), Color(0.42, 0.09, 0.11), 0.42, 0.36, 0.06,
		Color(0.68, 0.42, 0.38))
	var epiglottis_mat := _oral_material(Color(0.64, 0.46, 0.37),
		Color(0.42, 0.27, 0.22), Color(0.42, 0.13, 0.13), 0.38, 0.40, 0.08,
		Color(0.72, 0.54, 0.46))
	var vocal_mat := _oral_material(Color(0.64, 0.55, 0.46),
		Color(0.42, 0.31, 0.27), Color(0.42, 0.16, 0.14), 0.36, 0.46, 0.0,
		Color(0.78, 0.68, 0.58))
	var vestibular_mat := _oral_material(Color(0.56, 0.28, 0.26),
		Color(0.34, 0.12, 0.13), Color(0.40, 0.09, 0.10), 0.40, 0.38, 0.0,
		Color(0.70, 0.40, 0.37))
	var arytenoid_mat := _oral_material(Color(0.58, 0.32, 0.29),
		Color(0.38, 0.15, 0.15), Color(0.42, 0.11, 0.12), 0.38, 0.40, 0.0,
		Color(0.72, 0.44, 0.40))
	var lining_mat := _oral_material(Color(0.56, 0.29, 0.27),
		Color(0.33, 0.11, 0.13), Color(0.40, 0.09, 0.10), 0.40, 0.40, 0.04,
		Color(0.66, 0.40, 0.36))
	var lip_mat := _oral_material(Color(0.58, 0.29, 0.26),
		Color(0.38, 0.14, 0.14), Color(0.42, 0.09, 0.10), 0.40, 0.40, 0.0,
		Color(0.66, 0.40, 0.36))

	# Vermilion lip ring around the mouth aperture (external face landmark;
	# sits just outside the incisors and meets the internal lining).
	_add_mesh(root, "Lips", _lips_mesh(), lip_mat)

	# Sculpted mouth/pharynx/larynx lining replaces the old straight ENTRY
	# tube wall. It opens at the lips and narrows to the glottis, joining the
	# tracheal wall at the vocal cords (the visual ENTRY wall is excluded).
	_add_mesh(root, "OralLining", _lining_mesh(), lining_mat)

	# U-shaped upper (-X, screen top) and lower (+X) dental arches. The base of
	# each tooth sits on the arch curve at depth 12 mm; the crown points toward
	# the lumen centre. Incisors, canines, premolars and molars have different
	# profiles so the teeth read as a row rather than identical blobs.
	var tooth_z := PackedFloat32Array(
		[-6.8, -5.2, -3.6, -2.0, -0.8, 0.8, 2.0, 3.6, 5.2, 6.8])
	var tooth_kind := ["Molar", "Premolar", "Canine", "LateralIncisor",
		"CentralIncisor", "CentralIncisor", "LateralIncisor", "Canine",
		"Premolar", "Molar"]
	for side in [-1.0, 1.0]:
		for i in tooth_z.size():
			var z: float = tooth_z[i]
			var arch_x := sqrt(maxf(0.5, 8.7 * 8.7 - z * z))
			var base := Vector3(side * arch_x, -12.0, z)
			var tip_dir := Vector3(-side, 0.0, side * z * 0.15).normalized()
			var basis := _tooth_basis(tip_dir)
			var kind: String = tooth_kind[i]
			var dims := _tooth_dimensions(kind)
			var mesh := _tooth_mesh(kind, dims.x, dims.y, dims.z)
			var node := MeshInstance3D.new()
			node.name = ("UpperTooth%d" if side < 0.0 else "LowerTooth%d") % i
			node.mesh = mesh
			node.material_override = teeth_mat
			node.transform = Transform3D(basis, base)
			root.add_child(node)

	# Gingiva ridges follow the dental arch and cover the tooth roots.
	for side in [-1.0, 1.0]:
		var path := PackedVector3Array()
		var widths := PackedFloat32Array()
		var thicks := PackedFloat32Array()
		for k in 17:
			var zz := -7.4 + float(k) * (14.8 / 16.0)
			var xx := sqrt(maxf(0.5, 8.55 * 8.55 - zz * zz))
			path.append(Vector3(side * (xx - 0.35), -12.3, zz))
			widths.append(0.85 + 0.15 * sin(float(k) * 0.9))
			thicks.append(0.95)
		var gum := MeshInstance3D.new()
		gum.name = "UpperGum" if side < 0.0 else "LowerGum"
		gum.mesh = _tube_along_path(path, widths, thicks, 10)
		gum.material_override = gum_mat
		root.add_child(gum)

	# Tongue: a lofted dorsal surface with a rounded tip, median sulcus and
	# papillae, fading into the floor and tongue base.
	_add_mesh(root, "Tongue", _tongue_mesh(), tongue_mat)

	# Vaulted palate with transverse rugae on the hard palate; soft palate
	# continues posteriorly.
	_add_mesh(root, "Palate", _palate_mesh(), palate_mat)

	# Teardrop uvula hanging from the soft palate into the lumen.
	var uvula_path := PackedVector3Array([
		Vector3(-6.5, -72.0, 0.0), Vector3(-6.1, -72.3, 0.0),
		Vector3(-5.6, -72.7, 0.0), Vector3(-5.0, -73.1, 0.0),
		Vector3(-4.4, -73.4, 0.0), Vector3(-3.8, -73.6, 0.0),
	])
	var uvula_w := PackedFloat32Array([1.5, 1.8, 1.9, 1.7, 1.3, 0.65])
	var uvula_t := PackedFloat32Array([1.2, 1.4, 1.5, 1.2, 0.9, 0.45])
	_add_mesh(root, "Uvula",
		_tube_along_path(uvula_path, uvula_w, uvula_t, 12), palate_mat)

	# Epiglottis: a curved leaf-shaped sheet over the laryngeal inlet.
	_add_mesh(root, "Epiglottis", _epiglottis_mesh(), epiglottis_mat)

	# Vestibular (false) folds: pinker broad curved bands above the true folds.
	for side in [-1.0, 1.0]:
		var label := "Right" if side > 0.0 else "Left"
		_add_mesh(root, "VestibularFold" + label,
			_band_mesh(Vector3(-4.3, -124.0, 0.0),
				Vector3(-0.6, -124.0, side * 5.0),
				Vector3(3.0, -124.0, side * 7.6), 1.2, 0.55), vestibular_mat)
	# True vocal folds: pale pearly curved bands forming the V-shaped glottis.
	for side in [-1.0, 1.0]:
		var label := "Right" if side > 0.0 else "Left"
		_add_mesh(root, "VocalFold" + label,
			_band_mesh(Vector3(-3.8, -130.0, 0.0),
				Vector3(-0.2, -130.0, side * 4.7),
				Vector3(3.8, -130.0, side * 7.4), 0.9, 0.45), vocal_mat)

	# Arytenoid mounds and small corniculate tubercles at the posterior ends.
	var arytenoid_mesh := _mound_mesh(Vector3(0.9, 0.75, 1.25))
	for side in [-1.0, 1.0]:
		var label := "Right" if side > 0.0 else "Left"
		var ary := _add_mesh(root, "Arytenoid" + label, arytenoid_mesh, arytenoid_mat)
		ary.position = Vector3(3.3, -130.0, side * 6.2)
		var cor := _add_mesh(root, "Corniculate" + label, arytenoid_mesh, arytenoid_mat)
		cor.position = Vector3(4.0, -129.6, side * 6.6)
		cor.scale = Vector3(0.55, 0.5, 0.7)

	return root


## Transform from the anatomical oral frame (local x = lateral, local -Y =
## depth along ENTRY, local z = transverse/anterior) into the tilted tree
## frame. The local origin is the incisors; depth 130 lands on the vocal cords.
static func entry_transform(tree: AirwayTree) -> Transform3D:
	var start := tree.start_of("ENTRY")
	var into := tree.direction_of("ENTRY").normalized()
	var x_axis := Vector3.RIGHT
	x_axis = (x_axis - into * x_axis.dot(into)).normalized()
	var y_axis := -into
	var z_axis := x_axis.cross(y_axis).normalized()
	y_axis = z_axis.cross(x_axis).normalized()
	return Transform3D(Basis(x_axis, y_axis, z_axis), start)


static func _lips_mesh() -> ArrayMesh:
	var around := 28
	var sides := 12
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for i in around:
		var a := TAU * float(i) / float(around)
		var cx := 10.8 * cos(a)
		var cz := 13.2 * sin(a)
		var center := Vector3(cx, 4.2, cz)
		var radial := Vector3(cos(a), 0.0, sin(a)).normalized()
		# Lips are thicker at the centre and slightly everted at the opening.
		var lip_w := 1.8 + 0.5 * absf(sin(a))
		var lip_t := 2.3 + 0.4 * absf(cos(a))
		for j in sides:
			var ang := TAU * float(j) / float(sides)
			var off := radial * cos(ang) * lip_w + Vector3.UP * sin(ang) * lip_t
			verts.append(center + off)
			uvs.append(Vector2(float(i) / float(around), float(j) / float(sides)))
	for i in around:
		var inx := (i + 1) % around
		for j in sides:
			var jn := (j + 1) % sides
			var a := i * sides + j
			var b := inx * sides + j
			var c := i * sides + jn
			var d := inx * sides + jn
			indices.append(a); indices.append(b); indices.append(c)
			indices.append(b); indices.append(d); indices.append(c)
	return _finish_mesh(verts, uvs, indices, Vector3.ZERO, true)


static func _lining_mesh() -> ArrayMesh:
	# An organic inner wall placed just inside the collision tube radius at each
	# depth (base radius = 0.93 * collision radius, folds stay below 0.995 R).
	# Because it is closer to the lens than the CSG ENTRY tube, it hides that
	# tube completely; the full CSG still keeps the glottis open into TRACH.
	var rows := 30
	var cols := 36
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for r in rows:
		var t := float(r) / float(rows - 1)
		# Stop before the larynx: the last 18 mm use the open CSG wall and the
		# folds, avoiding a jagged close-range end rim around the glottis.
		var depth := -2.0 + 114.0 * t
		var tube_radius := lerpf(10.0, 8.5, clampf(depth / 130.0, 0.0, 1.0))
		var base_radius := tube_radius * 0.88
		for c in cols:
			var ang := TAU * float(c) / float(cols)
			var fold := 1.0 + 0.045 * sin(ang * 5.0 + depth * 0.10)
			fold += 0.025 * sin(ang * 9.0 - depth * 0.17)
			# Slight asymmetric bulge gives cheek/posterior-wall character
			# while staying inside the circular collision radius.
			fold += 0.020 * sin(ang * 3.0 + depth * 0.06)
			var x := base_radius * cos(ang) * fold
			var z := base_radius * sin(ang) * fold
			verts.append(Vector3(x, -depth, z))
			uvs.append(Vector2(float(c) / float(cols), t))
	for r in rows - 1:
		for c in cols:
			var cn := (c + 1) % cols
			var a := r * cols + c
			var b := r * cols + cn
			var d := (r + 1) * cols + c
			var e := (r + 1) * cols + cn
			# Consistent winding for every quad; alternating diagonals would flip
			# half the triangles and leave a checkerboard of unlit patches.
			indices.append(a); indices.append(d); indices.append(b)
			indices.append(b); indices.append(d); indices.append(e)

	# Smooth normals and orient them toward the cavity axis, then reverse the
	# final triangle winding for Godot's front faces (same convention as
	# _finish_mesh so the scope-tip light shades the liner correctly).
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
	var inward_score := 0.0
	for i in range(0, indices.size(), 3):
		var v0 := verts[indices[i]]
		var v1 := verts[indices[i + 1]]
		var v2 := verts[indices[i + 2]]
		var fn := (v1 - v0).cross(v2 - v0)
		var centroid := (v0 + v1 + v2) / 3.0
		var axis_point := Vector3(0.0, centroid.y, 0.0)
		inward_score += fn.dot(axis_point - centroid)
	if inward_score < 0.0:
		var flipped := PackedInt32Array()
		flipped.resize(indices.size())
		for i in range(0, indices.size(), 3):
			flipped[i] = indices[i]
			flipped[i + 1] = indices[i + 2]
			flipped[i + 2] = indices[i + 1]
		for i in normals.size():
			normals[i] = -normals[i]
		indices = flipped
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


static func _enamel_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://src/anatomy/enamel.gdshader")
	return mat


static func _oral_material(base: Color, deep: Color, vessel: Color,
		roughness: float, specular: float, papilla_amount: float,
		papilla_colour: Color) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://src/anatomy/oral_tissue.gdshader")
	mat.set_shader_parameter("base_colour", base)
	mat.set_shader_parameter("deep_colour", deep)
	mat.set_shader_parameter("vessel_colour", vessel)
	mat.set_shader_parameter("roughness_base", roughness)
	mat.set_shader_parameter("specular_amount", specular)
	mat.set_shader_parameter("papilla_amount", papilla_amount)
	mat.set_shader_parameter("papilla_colour", papilla_colour)
	return mat


static func _tooth_basis(tip_dir: Vector3) -> Basis:
	var x_axis := tip_dir.normalized()
	var y_axis := Vector3.UP
	var z_axis := x_axis.cross(y_axis)
	if z_axis.length_squared() < 0.0001:
		z_axis = x_axis.cross(Vector3.RIGHT)
	z_axis = z_axis.normalized()
	y_axis = z_axis.cross(x_axis).normalized()
	return Basis(x_axis, y_axis, z_axis)


static func _tooth_dimensions(kind: String) -> Vector3:
	# Vector3(crown height, half thickness along depth, half width along arch).
	match kind:
		"CentralIncisor":
			return Vector3(2.2, 0.48, 0.68)
		"LateralIncisor":
			return Vector3(2.0, 0.46, 0.58)
		"Canine":
			return Vector3(2.45, 0.52, 0.55)
		"Premolar":
			return Vector3(1.85, 0.62, 0.72)
		"Molar":
			return Vector3(1.75, 0.70, 0.86)
	return Vector3(1.8, 0.55, 0.65)


static func _tooth_mesh(kind: String, height: float, thick: float,
		half_width: float) -> ArrayMesh:
	# Crown profile along local +X: base at the gum (0) to the incisal/occlusal
	# tip (height). Rings use an elliptical cross-section whose width/thickness
	# change with the type, with cusp modulation for molars/premolars.
	var stations := PackedFloat32Array([0.0, 0.15, 0.35, 0.62, 0.84, 1.0])
	var widths := PackedFloat32Array([0.82, 1.0, 1.0, 0.94, 0.86, 0.80])
	var thicks := PackedFloat32Array([0.78, 0.96, 0.96, 0.82, 0.56, 0.30])
	var sides := 18
	if kind == "Canine":
		widths = PackedFloat32Array([0.78, 0.92, 0.94, 0.82, 0.58, 0.20])
		thicks = PackedFloat32Array([0.74, 0.90, 0.92, 0.78, 0.52, 0.18])
	elif kind == "Premolar" or kind == "Molar":
		widths = PackedFloat32Array([0.82, 0.98, 1.04, 1.0, 0.96, 0.90])
		thicks = PackedFloat32Array([0.76, 0.92, 1.0, 0.98, 0.92, 0.86])

	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for r in stations.size():
		var t := stations[r]
		for s in sides:
			var ang := TAU * float(s) / float(sides)
			var rz := half_width * widths[r]
			var ry := thick * thicks[r]
			# Two-cusp modulation near the occlusal surface of back teeth.
			if (kind == "Molar" or kind == "Premolar") and r >= 4:
				var cup := 1.0 + 0.14 * cos(ang * 2.0)
				rz *= cup
				ry *= cup
			verts.append(Vector3(height * t, cos(ang) * ry, sin(ang) * rz))
			uvs.append(Vector2(float(s) / float(sides), t))
	var base_center := verts.size()
	verts.append(Vector3(0.0, 0.0, 0.0))
	uvs.append(Vector2(0.5, 0.0))
	var tip_center := verts.size()
	verts.append(Vector3(height, 0.0, 0.0))
	uvs.append(Vector2(0.5, 1.0))
	for r in stations.size() - 1:
		for s in sides:
			var sn := (s + 1) % sides
			var a := r * sides + s
			var b := r * sides + sn
			var c := (r + 1) * sides + s
			var d := (r + 1) * sides + sn
			indices.append(a)
			indices.append(b)
			indices.append(c)
			indices.append(b)
			indices.append(d)
			indices.append(c)
	for s in sides:
		var sn := (s + 1) % sides
		indices.append(base_center)
		indices.append(sn)
		indices.append(s)
		var last := (stations.size() - 1) * sides
		indices.append(tip_center)
		indices.append(last + s)
		indices.append(last + sn)
	return _finish_mesh(verts, uvs, indices, Vector3.ZERO, true)


static func _tongue_mesh() -> ArrayMesh:
	var rows := 32
	var cols := 28
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for r in rows:
		var t := float(r) / float(rows - 1)
		var depth := 4.0 + 70.0 * t
		var width := 6.8 * (0.16 + 0.84 * pow(sin(PI * t), 0.42))
		for c in cols:
			var s := (float(c) / float(cols - 1)) * 2.0 - 1.0
			var z := s * width
			var arch := sqrt(maxf(0.0, 1.0 - s * s))
			var height := (1.2 + 3.7 * pow(sin(PI * t), 0.65)) * arch
			# Median sulcus runs along the dorsum; papillae make small bumps.
			var sulcus := 0.55 * exp(-pow(z / 1.7, 2.0)) * (0.45 + 0.55 * sin(PI * t))
			var pap := 0.16 * (0.5 * sin(z * 2.5 + depth * 1.2)
				+ 0.3 * sin(z * 4.2 - depth * 2.1)
				+ 0.2 * sin(depth * 1.4 + z * 0.7)) * arch
			var x := 8.95 - height - pap + sulcus
			verts.append(Vector3(x, -depth, z))
			uvs.append(Vector2(s * 0.5 + 0.5, t))
	for r in rows - 1:
		for c in cols - 1:
			var a := r * cols + c
			var b := a + 1
			var d := a + cols
			var e := d + 1
			indices.append(a)
			indices.append(d)
			indices.append(b)
			indices.append(b)
			indices.append(d)
			indices.append(e)
	return _finish_mesh(verts, uvs, indices, Vector3(-1.0, 0.0, 0.0), false)


static func _palate_mesh() -> ArrayMesh:
	var rows := 28
	var cols := 26
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for r in rows:
		var t := float(r) / float(rows - 1)
		var depth := 70.0 * t
		var width := 6.6 * (0.48 + 0.52 * pow(sin(PI * clampf(t * 1.05, 0.0, 1.0)), 0.35))
		for c in cols:
			var s := (float(c) / float(cols - 1)) * 2.0 - 1.0
			var z := s * width
			var arch := sqrt(maxf(0.0, 1.0 - s * s))
			var vault := 4.5 * (0.5 + 0.5 * sin(PI * t)) * arch
			# Transverse palatal rugae on the hard palate, midline raphe groove.
			var rugae_mask := 1.0 - smoothstep(42.0, 52.0, depth)
			var rugae := 0.32 * pow(0.5 + 0.5 * cos(TAU * depth / 3.1), 2.0) \
				* rugae_mask * arch
			var raphe := 0.22 * exp(-pow(z / 1.5, 2.0)) * arch
			var x := -8.75 + vault + rugae - raphe
			verts.append(Vector3(x, -depth, z))
			uvs.append(Vector2(s * 0.5 + 0.5, t))
	for r in rows - 1:
		for c in cols - 1:
			var a := r * cols + c
			var b := a + 1
			var d := a + cols
			var e := d + 1
			indices.append(a)
			indices.append(b)
			indices.append(d)
			indices.append(b)
			indices.append(e)
			indices.append(d)
	return _finish_mesh(verts, uvs, indices, Vector3(1.0, 0.0, 0.0), false)


static func _epiglottis_mesh() -> ArrayMesh:
	# A curved crescent leaf: base at the tongue/pharynx top, free edge rounded
	# and shorter at the sides, cupped over the laryngeal inlet.
	var rows := 20
	var cols := 26
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for r in rows:
		var t := float(r) / float(rows - 1)
		for c in cols:
			var s := (float(c) / float(cols - 1)) * 2.0 - 1.0
			var side_fade := sqrt(maxf(0.0, 1.0 - s * s))
			var tt := t * (0.50 + 0.50 * side_fade)
			var z := s * 6.1 * (0.70 + 0.30 * sin(PI * tt))
			var x := -6.3 + 2.9 * tt + 0.8 * s * s * tt
			var y := -101.0 - 0.8 * tt + 0.35 * (1.0 - s * s) * tt
			verts.append(Vector3(x, y, z))
			uvs.append(Vector2(s * 0.5 + 0.5, t))
	for r in rows - 1:
		for c in cols - 1:
			var a := r * cols + c
			var b := a + 1
			var d := a + cols
			var e := d + 1
			indices.append(a)
			indices.append(b)
			indices.append(d)
			indices.append(b)
			indices.append(e)
			indices.append(d)
	return _finish_mesh(verts, uvs, indices, Vector3(1.0, 0.0, 0.0), false)


static func _band_mesh(apex: Vector3, control: Vector3, end: Vector3,
		max_width: float, max_thick: float) -> ArrayMesh:
	var path := PackedVector3Array()
	var widths := PackedFloat32Array()
	var thicks := PackedFloat32Array()
	var stations := 14
	for i in stations:
		var t := float(i) / float(stations - 1)
		var p := _quadratic(apex, control, end, t)
		var profile := 0.22 + 0.78 * pow(sin(PI * t), 0.55)
		path.append(p)
		widths.append(max_width * profile)
		thicks.append(max_thick * profile)
	return _tube_along_path(path, widths, thicks, 12)


static func _mound_mesh(radii: Vector3) -> ArrayMesh:
	var sides := 16
	var rings := 10
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for r in rings + 1:
		var lat := -PI * 0.5 + PI * float(r) / float(rings)
		for s in sides:
			var lon := TAU * float(s) / float(sides)
			verts.append(Vector3(
				radii.x * cos(lat),
				radii.y * sin(lat),
				radii.z * cos(lon) * cos(lat)))
			uvs.append(Vector2(float(s) / float(sides),
				float(r) / float(rings)))
	for r in rings:
		for s in sides:
			var sn := (s + 1) % sides
			var a := r * sides + s
			var b := r * sides + sn
			var c := (r + 1) * sides + s
			var d := (r + 1) * sides + sn
			indices.append(a)
			indices.append(b)
			indices.append(c)
			indices.append(b)
			indices.append(d)
			indices.append(c)
	return _finish_mesh(verts, uvs, indices, Vector3.ZERO, true)


static func _tube_along_path(path: PackedVector3Array, widths: PackedFloat32Array,
		thicks: PackedFloat32Array, sides: int) -> ArrayMesh:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	var ring_count := path.size()
	for i in ring_count:
		var tangent: Vector3
		if i == 0:
			tangent = path[1] - path[0]
		elif i == ring_count - 1:
			tangent = path[i] - path[i - 1]
		else:
			tangent = path[i + 1] - path[i - 1]
		tangent = tangent.normalized()
		var side := tangent.cross(Vector3.UP)
		if side.length_squared() < 0.0001:
			side = tangent.cross(Vector3.RIGHT)
		side = side.normalized()
		var other := tangent.cross(side)
		other = other.normalized()
		for s in sides:
			var ang := TAU * float(s) / float(sides)
			var offset := side * cos(ang) * widths[i] + other * sin(ang) * thicks[i]
			verts.append(path[i] + offset)
			uvs.append(Vector2(float(s) / float(sides), float(i) / float(ring_count - 1)))
	var start_center := verts.size()
	verts.append(path[0])
	uvs.append(Vector2(0.5, 0.0))
	var end_center := verts.size()
	verts.append(path[ring_count - 1])
	uvs.append(Vector2(0.5, 1.0))
	for r in ring_count - 1:
		for s in sides:
			var sn := (s + 1) % sides
			var a := r * sides + s
			var b := r * sides + sn
			var c := (r + 1) * sides + s
			var d := (r + 1) * sides + sn
			indices.append(a)
			indices.append(b)
			indices.append(c)
			indices.append(b)
			indices.append(d)
			indices.append(c)
	for s in sides:
		var sn := (s + 1) % sides
		indices.append(start_center)
		indices.append(sn)
		indices.append(s)
		var last := (ring_count - 1) * sides
		indices.append(end_center)
		indices.append(last + s)
		indices.append(last + sn)
	return _finish_mesh(verts, uvs, indices, Vector3.ZERO, true)


static func _quadratic(a: Vector3, b: Vector3, c: Vector3, t: float) -> Vector3:
	var u := 1.0 - t
	return a * (u * u) + b * (2.0 * u * t) + c * (t * t)


static func _add_mesh(parent: Node3D, node_name: String, mesh: ArrayMesh,
		material: Material) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = node_name
	node.mesh = mesh
	node.material_override = material
	parent.add_child(node)
	return node


## Finish an indexed mesh: smooth normals, UVs, and consistent winding. Closed
## meshes are oriented by signed volume; open sheets by a hint normal.
static func _finish_mesh(verts: PackedVector3Array, uvs: PackedVector2Array,
		indices: PackedInt32Array, hint: Vector3, closed: bool) -> ArrayMesh:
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

	var flip := false
	if closed:
		var volume := 0.0
		for i in range(0, indices.size(), 3):
			var a := verts[indices[i]]
			var b := verts[indices[i + 1]]
			var c := verts[indices[i + 2]]
			volume += a.dot(b.cross(c))
		flip = volume < 0.0
	elif hint.length_squared() > 0.0001:
		var avg := Vector3.ZERO
		for n in normals:
			avg += n
		flip = avg.dot(hint) < 0.0
	if flip:
		var flipped := PackedInt32Array()
		flipped.resize(indices.size())
		for i in range(0, indices.size(), 3):
			flipped[i] = indices[i]
			flipped[i + 1] = indices[i + 2]
			flipped[i + 2] = indices[i + 1]
		for i in normals.size():
			normals[i] = -normals[i]
		indices = flipped

	# Normals above are oriented toward the lumen / outward. Godot uses the
	# opposite triangle winding for front faces, so reverse each triangle here
	# while keeping the normals: otherwise cull-disabled meshes render unlit.
	var front_indices := PackedInt32Array()
	front_indices.resize(indices.size())
	for i in range(0, indices.size(), 3):
		front_indices[i] = indices[i]
		front_indices[i + 1] = indices[i + 2]
		front_indices[i + 2] = indices[i + 1]

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = front_indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
