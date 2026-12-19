class_name OralAnatomy
extends RefCounted

## Visual oral/laryngeal passage inside the ENTRY segment. Real bronchoscopy
## starts between the teeth, crosses the tongue and palate, sees the uvula and
## epiglottis in the pharynx, then passes between the pale vestibular/vocal
## folds into the trachea. These nodes are teaching visuals only: the collision
## lumen stays the capsule tree, and the glottic opening is kept wider than the
## 4.9 mm scope so a centred insertion still passes through.
##
## Coordinates are millimetres in the airway tree's frame (scope enters at the
## incisors, depth 0, advancing along -Y). The parent adds this node with the
## same 0.001 scale and scene offset as the airway wall.

## Total width between the true vocal folds; the scope diameter is 4.9 mm.
const GLOTTIC_OPENING_MM := 6.0


static func build() -> Node3D:
	var root := Node3D.new()
	root.name = "OralAnatomy"

	var teeth_mat := StandardMaterial3D.new()
	teeth_mat.albedo_color = Color(0.58, 0.52, 0.42)
	teeth_mat.roughness = 0.60
	teeth_mat.metallic = 0.0
	teeth_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var tongue_mat := _oral_material(Color(0.65, 0.27, 0.28),
		Color(0.34, 0.09, 0.11), Color(0.42, 0.08, 0.10), 0.38, 0.52)
	var tongue_bump_mat := _oral_material(Color(0.56, 0.22, 0.23),
		Color(0.30, 0.08, 0.10), Color(0.40, 0.07, 0.09), 0.55, 0.25)
	var palate_mat := _oral_material(Color(0.62, 0.34, 0.32),
		Color(0.38, 0.14, 0.16), Color(0.45, 0.11, 0.13), 0.42, 0.42)
	var epiglottis_mat := _oral_material(Color(0.66, 0.46, 0.38),
		Color(0.42, 0.28, 0.24), Color(0.46, 0.14, 0.14), 0.38, 0.45)
	var vocal_mat := _oral_material(Color(0.68, 0.58, 0.48),
		Color(0.44, 0.32, 0.28), Color(0.48, 0.20, 0.18), 0.38, 0.45)
	var vestibular_mat := _oral_material(Color(0.56, 0.30, 0.28),
		Color(0.36, 0.14, 0.15), Color(0.42, 0.11, 0.12), 0.40, 0.40)
	var arytenoid_mat := _oral_material(Color(0.56, 0.32, 0.30),
		Color(0.38, 0.16, 0.16), Color(0.42, 0.12, 0.13), 0.40, 0.40)

	# Upper (screen top, -X) and lower (+X) incisor/canine rows frame the mouth
	# entrance; they sit ahead of the lens with the central opening clear.
	var tooth_z := PackedFloat32Array([-6.6, -4.0, -1.3, 1.3, 4.0, 6.6])
	for i in tooth_z.size():
		_add_ellipsoid(root, "UpperTooth%d" % i,
			Vector3(-6.6, -10.0, tooth_z[i]), Vector3(0.85, 1.4, 1.15),
			teeth_mat, Quaternion.IDENTITY, 12, 8)
		_add_ellipsoid(root, "LowerTooth%d" % i,
			Vector3(6.6, -10.0, tooth_z[i]), Vector3(0.85, 1.4, 1.15),
			teeth_mat, Quaternion.IDENTITY, 12, 8)

	# Tongue fills the floor (+X) from the oral cavity to the tongue base.
	_add_ellipsoid(root, "Tongue", Vector3(6.4, -36.0, 0.0),
		Vector3(3.0, 34.0, 7.2), tongue_mat, Quaternion.IDENTITY, 24, 12)
	var bump_z := PackedFloat32Array([-3.0, -1.0, 1.0, 3.0])
	for i in 8:
		var depth := 10.0 + float(i) * 7.0
		var rel := (depth - 36.0) / 34.0
		var top_x := 6.4 - 3.0 * sqrt(maxf(0.0, 1.0 - rel * rel))
		var z: float = bump_z[i % 4]
		# Put the bump centre just outside the tongue surface so it only makes
		# a small taste-bud bump and never intrudes on the scope's centre path.
		_add_ellipsoid(root, "TongueBump%d" % i,
			Vector3(top_x + 0.22, -depth, z), Vector3(0.35, 0.6, 0.45),
			tongue_bump_mat, Quaternion.IDENTITY, 12, 8)

	# Hard palate and soft palate roof (-X); the uvula hangs at the back.
	_add_ellipsoid(root, "Palate", Vector3(-6.4, -34.0, 0.0),
		Vector3(2.9, 40.0, 7.2), palate_mat, Quaternion.IDENTITY, 24, 12)
	_add_ellipsoid(root, "SoftPalate", Vector3(-6.0, -64.0, 0.0),
		Vector3(2.4, 12.0, 6.8), palate_mat, Quaternion.IDENTITY, 20, 10)
	_add_ellipsoid(root, "Uvula", Vector3(-5.1, -80.0, 0.0),
		Vector3(1.3, 4.2, 1.5), palate_mat, Quaternion.IDENTITY, 16, 10)

	# Epiglottis: pale leaf-like ridge above the laryngeal inlet.
	_add_ellipsoid(root, "Epiglottis", Vector3(-5.7, -101.0, 0.0),
		Vector3(1.3, 1.8, 6.2), epiglottis_mat, Quaternion.IDENTITY, 20, 10)

	# Vestibular (false) folds are pinker and wider; true vocal folds are the
	# pearly pale V bands just above the trachea. Their opening is 6 mm wide.
	_add_band(root, "VestibularFoldRight", Vector3(-4.0, -124.0, 0.0),
		Vector3(3.0, -124.0, 7.5), 0.65, 0.85, vestibular_mat)
	_add_band(root, "VestibularFoldLeft", Vector3(-4.0, -124.0, 0.0),
		Vector3(3.0, -124.0, -7.5), 0.65, 0.85, vestibular_mat)
	_add_band(root, "VocalFoldRight", Vector3(-3.5, -130.0, 0.0),
		Vector3(3.5, -130.0, 7.5), 0.70, 0.70, vocal_mat)
	_add_band(root, "VocalFoldLeft", Vector3(-3.5, -130.0, 0.0),
		Vector3(3.5, -130.0, -7.5), 0.70, 0.70, vocal_mat)
	_add_ellipsoid(root, "ArytenoidRight", Vector3(3.2, -130.0, 6.0),
		Vector3(0.9, 0.75, 1.0), arytenoid_mat, Quaternion.IDENTITY, 14, 8)
	_add_ellipsoid(root, "ArytenoidLeft", Vector3(3.2, -130.0, -6.0),
		Vector3(0.9, 0.75, 1.0), arytenoid_mat, Quaternion.IDENTITY, 14, 8)

	return root


static func _oral_material(base: Color, deep: Color, vessel: Color,
		roughness: float, specular: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://src/anatomy/oral_tissue.gdshader")
	mat.set_shader_parameter("base_colour", base)
	mat.set_shader_parameter("deep_colour", deep)
	mat.set_shader_parameter("vessel_colour", vessel)
	mat.set_shader_parameter("roughness_base", roughness)
	mat.set_shader_parameter("specular_amount", specular)
	return mat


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


## A flattened ellipsoid running from `apex` to `end` in the axial plane,
## used for the V-shaped vocal/vestibular folds.
static func _add_band(parent: Node3D, node_name: String, apex: Vector3, end: Vector3,
		thickness: float, width: float, material: Material) -> MeshInstance3D:
	var span := end - apex
	var center := (apex + end) * 0.5
	var rotation := Quaternion(Vector3.RIGHT, span.normalized())
	return _add_ellipsoid(parent, node_name, center,
		Vector3(span.length() * 0.5, thickness, width), material, rotation, 20, 10)
