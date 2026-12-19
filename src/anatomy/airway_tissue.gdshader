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
uniform vec3 base_colour : source_color = vec3(0.70, 0.42, 0.38);
uniform vec3 deep_colour : source_color = vec3(0.34, 0.11, 0.13);
uniform vec3 cartilage_colour : source_color = vec3(0.84, 0.67, 0.56);
uniform vec3 vessel_colour : source_color = vec3(0.34, 0.06, 0.08);
uniform float ring_amplitude = 0.26;   // mm of inward ridge, as normal tilt
uniform float roughness_base = 0.30;
uniform float specular_amount = 0.75;
uniform float bump_strength = 0.07;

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

	// Thin branching vessels: stretch the field along the airway axis, then
	// warp it so the ridged contours become wavy networks rather than regular
	// loops. Extra capillary scales keep the wall from reading as flat plastic.
	float axial = dot(p_mm, normalize(TANGENT));
	vec3 vessel_pos = normalize(TANGENT) * axial * 0.62
		+ (p_mm - normalize(TANGENT) * axial);
	vec3 warp = vec3(
		value_noise(vessel_pos * 0.035 + vec3(3.0, 11.0, 7.0)),
		value_noise(vessel_pos * 0.035 + vec3(17.0, 5.0, 2.0)),
		value_noise(vessel_pos * 0.035 + vec3(9.0, 21.0, 13.0))) - 0.5;
	vec3 vessel_field = vessel_pos + warp * 9.0;
	float vessel_a = ridged(vessel_field * 0.085 + vec3(13.0, 7.0, 23.0));
	float vessel_b = ridged(vessel_field * 0.23 + vec3(3.0, 17.0, 5.0));
	float vessel_c = ridged(vessel_field * 0.62 + vec3(9.0, 2.0, 15.0));
	float vessel_d = ridged(vessel_field * 1.35 + vec3(5.0, 8.0, 11.0));
	float vessels = smoothstep(0.93, 1.0, vessel_a) * 0.22
		+ smoothstep(0.96, 1.0, vessel_b) * 0.12
		+ smoothstep(0.95, 1.0, vessel_c) * 0.08
		+ smoothstep(0.97, 1.0, vessel_d) * 0.05;
	colour = mix(colour, vessel_colour, clamp(vessels, 0.0, 0.30));

	// Glandular pits/speckles: tiny darker and paler irregularities.
	float pore_noise = value_noise(p_mm * 1.65 + vec3(4.0, 8.0, 6.0));
	float pores = smoothstep(0.64, 0.86, pore_noise);
	colour = mix(colour, deep_colour, pores * 0.03);
	colour = mix(colour, base_colour * 1.08,
		smoothstep(0.86, 0.97, pore_noise) * 0.025);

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
	// Micro-bump: perturb the world normal from a value-noise gradient, giving
	// fine mucosal grain that catches the scope light.
	vec3 n_world = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float eps = 0.7;
	vec3 bp = p_mm * 1.35 + vec3(31.0, 17.0, 5.0);
	float b0 = value_noise(bp);
	float bx = value_noise(bp + vec3(eps, 0.0, 0.0));
	float by = value_noise(bp + vec3(0.0, eps, 0.0));
	float bz = value_noise(bp + vec3(0.0, 0.0, eps));
	vec3 grad = vec3(bx - b0, by - b0, bz - b0) / eps;
	grad -= n_world * dot(grad, n_world);
	n_world = normalize(n_world - grad * bump_strength);
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);

	vec3 tangent = normalize(TANGENT);
	// A ridge protrudes into the lumen, so the inward normal tilts along the
	// segment axis opposite the height slope.
	NORMAL = normalize(NORMAL - tangent * (ring_amplitude * slope * ring_amp));

	// Paler cartilage at the crest, slightly darker troughs.
	float crest = ridge * ridge * ring_amp;
	colour = mix(colour, cartilage_colour, crest * 0.32);
	colour *= 1.0 - 0.05 * (1.0 - ridge) * ring_amp;
	colour = mix(colour * vec3(0.95, 0.88, 0.90), colour, cartilage);

	// Glistening wet mucosa: local roughness variation, lit only by the scope
	// tip. No emission is used: all brightness comes from the tip spot light.
	float wet = fbm(p_mm * 0.42 + vec3(21.0, 4.0, 9.0));
	float wet_mask = smoothstep(0.44, 0.62, wet);
	// Thin mucus streaks run along the wall and lower roughness locally.
	float mucus = smoothstep(0.62, 0.88,
		value_noise(vessel_pos * vec3(0.55, 1.9, 1.5) + vec3(21.0, 4.0, 9.0)));
	wet_mask = clamp(wet_mask + mucus * 0.30, 0.0, 1.0);
	// The lens can sit ~2.5 mm from a wall. Suppress broad close-range specular
	// glare there; real close-up glints remain small.
	float near_wall = 1.0 - smoothstep(0.010, 0.026, length(VERTEX));
	// Close-lens exposure rolloff: surfaces ~8 mm from the tip can face the
	// light head-on and would otherwise clip to a white polygon at the tight
	// laryngeal bend. Keep them tissue-coloured, like an endoscope auto-exposure.
	float lens_prox = 1.0 - smoothstep(0.010, 0.030, length(VERTEX));
	ALBEDO = colour * mix(1.0, 0.08, lens_prox);
	ROUGHNESS = mix(roughness_base + 0.10, roughness_base - 0.12, wet_mask);
	ROUGHNESS = mix(ROUGHNESS, 0.96, near_wall * 0.85 + lens_prox * 0.45);
	SPECULAR = specular_amount * mix(1.0, 0.01, near_wall);
}
