shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_opaque, specular_schlick_ggx;

// Procedural respiratory mucosa. Pale pink, moist, with smooth organic
// mottling, fine branching vessels and visible cartilage rings on the trachea
// and proximal airways. The mesh supplies:
//   UV.x  axial position along the owning segment (mm)
//   UV.y  cartilage-ring weight for that airway level
//   UV2.x cosine of the angle from the anatomical anterior (+Z) direction
//   UV2.y ring spacing (mm)
//   TANGENT the segment axis, used to tilt the normal over a ring ridge.
// The wall is the true capsule union (AirwayMeshBuilder), inward-facing.
uniform vec3 base_colour : source_color = vec3(0.78, 0.54, 0.50);
uniform vec3 deep_colour : source_color = vec3(0.42, 0.16, 0.19);
uniform vec3 cartilage_colour : source_color = vec3(0.90, 0.75, 0.67);
uniform vec3 vessel_colour : source_color = vec3(0.45, 0.10, 0.13);
uniform float ring_amplitude = 0.23;   // mm of inward ridge, as normal tilt
uniform float roughness_base = 0.30;
uniform float specular_amount = 0.75;

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float value_noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(hash13(i), hash13(i + vec3(1, 0, 0)), f.x);
	float b = mix(hash13(i + vec3(0, 1, 0)), hash13(i + vec3(1, 1, 0)), f.x);
	float c = mix(hash13(i + vec3(0, 0, 1)), hash13(i + vec3(1, 0, 1)), f.x);
	float d = mix(hash13(i + vec3(0, 1, 1)), hash13(i + vec3(1, 1, 1)), f.x);
	return mix(mix(a, b, f.y), mix(c, d, f.y), f.z);
}

float fbm(vec3 p) {
	float v = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 3; i++) {
		v += amp * value_noise(p);
		p = p * 2.03 + vec3(7.1, 3.7, 5.3);
		amp *= 0.5;
	}
	return v;
}

float ridged(vec3 p) {
	return 1.0 - abs(2.0 * value_noise(p) - 1.0);
}

void fragment() {
	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 p_mm = world_pos * 1000.0;

	// Organic colour variation across three scales (no blocky hash patches).
	float low = fbm(p_mm * 0.055 + vec3(11.0, 3.0, 7.0));
	float mid = fbm(p_mm * 0.18 + vec3(2.0, 9.0, 4.0));
	float grain = fbm(p_mm * 0.85 + vec3(5.0, 1.0, 8.0));
	float mott = clamp(0.50 + (low - 0.5) * 0.65 + (mid - 0.5) * 0.32
		+ (grain - 0.5) * 0.20, 0.0, 1.0);
	vec3 colour = mix(deep_colour, base_colour, mott);
	// Subtle warm/cool blush keeps the tissue from reading as one flat pink.
	colour *= mix(vec3(1.04, 0.98, 0.94), vec3(0.96, 0.94, 1.02), mid);

	// Thin, branching red vessels: ridged noise gives contour-like networks.
	// Stretch the vessel field along the airway axis so the networks run
	// longitudinally instead of forming round contour loops.
	float axial = dot(p_mm, normalize(TANGENT));
	vec3 vessel_pos = normalize(TANGENT) * axial * 0.62
		+ (p_mm - normalize(TANGENT) * axial);
	float vessel_a = ridged(vessel_pos * 0.085 + vec3(13.0, 7.0, 23.0));
	float vessel_b = ridged(vessel_pos * 0.23 + vec3(3.0, 17.0, 5.0));
	float vessel_c = ridged(vessel_pos * 0.62 + vec3(9.0, 2.0, 15.0));
	float vessels = smoothstep(0.93, 1.0, vessel_a) * 0.26
		+ smoothstep(0.96, 1.0, vessel_b) * 0.14
		+ smoothstep(0.95, 1.0, vessel_c) * 0.10;
	colour = mix(colour, vessel_colour, clamp(vessels, 0.0, 0.34));

	// Pale pink blushes where the mucosa is thinner.
	colour = mix(colour, base_colour * 1.10, smoothstep(0.60, 0.86, low) * 0.18);

	// Cartilage rings. The anterior/lateral wall carries the C-shaped ridges;
	// the posterior membranous wall stays smooth.
	float ring_weight = UV.y;
	float spacing = max(UV2.y, 0.5);
	float phase = 6.2831853 * UV.x / spacing;
	float cartilage = smoothstep(-0.55, 0.18, UV2.x);
	float ring_amp = ring_weight * cartilage * (0.85 + 0.30 * low);
	float ridge = 0.5 + 0.5 * cos(phase);
	float slope = -0.5 * sin(phase) * 6.2831853 / spacing;
	vec3 tangent = normalize(TANGENT);
	// A ridge protrudes into the lumen, so the inward normal tilts along the
	// segment axis opposite the height slope.
	NORMAL = normalize(NORMAL - tangent * (ring_amplitude * slope * ring_amp));

	// Paler cartilage at the crest, slightly darker troughs.
	float crest = ridge * ridge * ring_amp;
	colour = mix(colour, cartilage_colour, crest * 0.28);
	colour *= 1.0 - 0.05 * (1.0 - ridge) * ring_amp;
	colour = mix(colour * vec3(0.95, 0.88, 0.90), colour, cartilage);

	// Glistening wet mucosa: local roughness variation gives specular glints.
	float wet = fbm(p_mm * 0.42 + vec3(21.0, 4.0, 9.0));
	float wet_mask = smoothstep(0.44, 0.62, wet);
	// The lens can sit ~2.5 mm from a wall. Suppress broad directional specular
	// glare and giant wet flecks there (real close-up glints stay small).
	float near_wall = 1.0 - smoothstep(0.004, 0.010, length(VERTEX));
	ALBEDO = colour;
	ROUGHNESS = mix(roughness_base + 0.10, roughness_base - 0.12, wet_mask);
	ROUGHNESS = mix(ROUGHNESS, 0.62, near_wall * 0.85);
	SPECULAR = specular_amount * mix(1.0, 0.25, near_wall);

	float rim = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), 3.0);
	// Sparse wet flecks + soft grazing sheen read as a moist, glistening film.
	float fleck = smoothstep(0.82, 0.96, value_noise(p_mm * 4.8 + vec3(4.0, 8.0, 2.0)))
		* wet_mask * (0.35 + 0.65 * rim);
	EMISSION = colour * 0.03 + vec3(0.16, 0.05, 0.05) * rim * 0.10
		+ vec3(0.92, 0.70, 0.62) * (fleck * 0.45 * (1.0 - near_wall * 0.85)
		+ rim * wet_mask * 0.10 * (1.0 - near_wall * 0.6));
}
