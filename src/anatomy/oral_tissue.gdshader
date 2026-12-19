shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_opaque, specular_schlick_ggx;

// Mucosa for the oral/laryngeal teaching anatomy (tongue, palate, epiglottis,
// vocal folds): smooth organic mottling and fine vessels, no cartilage rings,
// no emission. Like the airway wall it is lit only by the scope tip light.
uniform vec3 base_colour : source_color = vec3(0.74, 0.38, 0.36);
uniform vec3 deep_colour : source_color = vec3(0.42, 0.14, 0.16);
uniform vec3 vessel_colour : source_color = vec3(0.45, 0.10, 0.13);
uniform float roughness_base = 0.30;
uniform float specular_amount = 0.70;
uniform float mottle_scale = 1.0;
uniform float bump_strength = 0.55;
uniform float papilla_amount = 0.0;
uniform vec3 papilla_colour : source_color = vec3(0.78, 0.50, 0.45);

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
	vec3 p_mm = world_pos * 1000.0 * mottle_scale;
	float low = fbm(p_mm * 0.055 + vec3(11.0, 3.0, 7.0));
	float mid = fbm(p_mm * 0.18 + vec3(2.0, 9.0, 4.0));
	float grain = fbm(p_mm * 0.85 + vec3(5.0, 1.0, 8.0));
	float mott = clamp(0.52 + (low - 0.5) * 0.60 + (mid - 0.5) * 0.30
		+ (grain - 0.5) * 0.18, 0.0, 1.0);
	vec3 colour = mix(deep_colour, base_colour, mott);
	colour *= mix(vec3(1.04, 0.98, 0.95), vec3(0.97, 0.95, 1.02), mid);

	float vessel_a = ridged(p_mm * 0.07 + vec3(13.0, 7.0, 23.0));
	float vessel_b = ridged(p_mm * 0.21 + vec3(3.0, 17.0, 5.0));
	float vessel_c = ridged(p_mm * 0.55 + vec3(8.0, 2.0, 19.0));
	float vessels = smoothstep(0.93, 1.0, vessel_a) * 0.24
		+ smoothstep(0.96, 1.0, vessel_b) * 0.12
		+ smoothstep(0.97, 1.0, vessel_c) * 0.08;
	colour = mix(colour, vessel_colour, clamp(vessels, 0.0, 0.30));

	// Tongue papillae / glandular speckles: small pale bumps and colour spots.
	float pap = smoothstep(0.58, 0.88, value_noise(p_mm * 2.2 + vec3(4.0, 9.0, 6.0)));
	colour = mix(colour, papilla_colour, pap * papilla_amount);

	// Fine micro-bump: perturb the world normal from a value-noise gradient.
	// This gives oral mucosa pores/papillary grain under the moving tip light.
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

	float wet = fbm(p_mm * 0.42 + vec3(21.0, 4.0, 9.0));
	float wet_mask = smoothstep(0.44, 0.62, wet);
	// Oral structures sit right in front of the lens. Roll exposure off there
	// (the way the scope camera does) so tongue and folds stay pink rather than
	// clipping to white; the tip light remains the only illumination.
	float lens_prox = 1.0 - smoothstep(0.003, 0.018, length(VERTEX));
	ALBEDO = colour * mix(1.0, 0.26, lens_prox);
	ROUGHNESS = mix(roughness_base + 0.10, roughness_base - 0.12, wet_mask);
	ROUGHNESS = mix(ROUGHNESS, 0.75, lens_prox * 0.80);
	SPECULAR = specular_amount * mix(1.0, 0.18, lens_prox);
}
