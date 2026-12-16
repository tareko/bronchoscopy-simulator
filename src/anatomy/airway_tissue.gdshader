shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_opaque, specular_schlick_ggx;

// Procedural mucosa: warm tissue with mottling and a soft rim, so the airway
// reads as flesh rather than a painted pipe. Shared by the desktop simulator
// and the demo renderer; the fragment work is small and costs little next to the
// scope simulation. The scope's own spot light (main.gd) supplies the depth cue
// that makes the lumen read from inside.
uniform vec3 base_colour : source_color = vec3(0.58, 0.26, 0.24);
uniform vec3 deep_colour : source_color = vec3(0.19, 0.06, 0.07);
uniform float mottle_scale = 2200.0;

// Lumen-union discard: overlapping tube meshes leave internal wall patches at
// junctions (the collision model treats the lumen as a capsule union). Drop any
// fragment that lies inside one of the larger capsules, so the visible wall is
// the boundary of the union and the camera cannot pass through hidden flaps.
uniform vec3 mesh_origin = vec3(0.0);
uniform int lumen_count = 0;
uniform vec4 lumen_a[32];
uniform vec4 lumen_b[32];

float hash(vec3 p) {
	return fract(sin(dot(p, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
}

void fragment() {
	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 p_mm = (world_pos - mesh_origin) * 1000.0;
	for (int i = 0; i < lumen_count; i++) {
		vec4 sa = lumen_a[i];
		vec4 sb = lumen_b[i];
		vec3 a = sa.xyz;
		vec3 b = sb.xyz;
		vec3 ab = b - a;
		float len2 = dot(ab, ab);
		float t = 0.0;
		if (len2 > 0.0001) {
			t = clamp(dot(p_mm - a, ab) / len2, 0.0, 1.0);
		}
		float radius = mix(sa.w, sb.w, t);
		// The mesh tube's taper is interpolated over the joint overlap, so its
		// radius can sit a fraction of a mm inside the nominal capsule radius at
		// the ends of a segment. Use a margin large enough not to discard the
		// outer wall itself while still removing clearly internal flaps.
		if (distance(p_mm, a + ab * t) < radius - 0.15) {
			discard;
		}
	}
	float n = hash(floor(world_pos * mottle_scale));
	float n2 = hash(floor(world_pos * mottle_scale * 0.31));
	vec3 colour = mix(deep_colour, base_colour, 0.55 + 0.30 * n + 0.15 * n2);

	ALBEDO = colour;
	ROUGHNESS = 0.82;
	SPECULAR = 0.22;

	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	EMISSION = vec3(0.30, 0.10, 0.09) * rim * 0.55;
}
