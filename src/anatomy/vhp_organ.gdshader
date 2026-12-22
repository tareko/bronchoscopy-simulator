shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_opaque, specular_schlick_ggx;

// VHP-derived oral/laryngeal mucosa. Vertex colour carries the cryosection
// tissue colour; procedural mottling, vessels, papillae and micro-bump add
// detail under the scope tip light. No light generation, no emission.
uniform vec3 tint : source_color = vec3(1.0, 0.98, 0.98);
uniform vec3 deep_mul : source_color = vec3(0.68, 0.55, 0.58);
uniform vec3 vessel_colour : source_color = vec3(0.45, 0.10, 0.13);
uniform float roughness_base = 0.72;
uniform float specular_amount = 0.16;
uniform float papilla_amount = 0.0;
uniform float bump_strength = 0.14;
uniform float lens_rolloff = 0.38;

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
	vec3 vcol = COLOR.rgb * tint;
	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 p_mm = world_pos * 1000.0;
	float low = fbm(p_mm * 0.04 + vec3(11.0, 3.0, 7.0));
	float mid = fbm(p_mm * 0.15 + vec3(2.0, 9.0, 4.0));
	float grain = fbm(p_mm * 0.8 + vec3(5.0, 1.0, 8.0));
	float mott = clamp(0.58 + (low - 0.5) * 0.45 + (mid - 0.5) * 0.22
		+ (grain - 0.5) * 0.12, 0.0, 1.0);
	vec3 colour = mix(vcol * deep_mul, vcol, mott);
	colour *= mix(vec3(1.03, 0.99, 0.96), vec3(0.98, 0.96, 1.01), mid);

	float vessel_a = ridged(p_mm * 0.06 + vec3(13.0, 7.0, 23.0));
	float vessel_b = ridged(p_mm * 0.18 + vec3(3.0, 17.0, 5.0));
	float vessel_c = ridged(p_mm * 0.5 + vec3(8.0, 2.0, 19.0));
	float vessels = smoothstep(0.93, 1.0, vessel_a) * 0.22
		+ smoothstep(0.96, 1.0, vessel_b) * 0.10
		+ smoothstep(0.97, 1.0, vessel_c) * 0.06;
	colour = mix(colour, vessel_colour, clamp(vessels, 0.0, 0.28));

	// Tongue papillae / glandular speckles: pale bumps on the dorsal surface.
	float pap = smoothstep(0.56, 0.88, value_noise(p_mm * 2.1 + vec3(4.0, 9.0, 6.0)));
	vec3 papilla_col = clamp(vcol * 1.16 + vec3(0.08, 0.07, 0.06), 0.0, 1.0);
	colour = mix(colour, papilla_col, pap * papilla_amount);

	// Micro-bump: perturb the world normal from a value-noise gradient.
	vec3 n_world = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float eps = 0.7;
	vec3 bp = p_mm * 1.25 + vec3(31.0, 17.0, 5.0);
	float b0 = value_noise(bp);
	float bx = value_noise(bp + vec3(eps, 0.0, 0.0));
	float by = value_noise(bp + vec3(0.0, eps, 0.0));
	float bz = value_noise(bp + vec3(0.0, 0.0, eps));
	vec3 grad = vec3(bx - b0, by - b0, bz - b0) / eps;
	grad -= n_world * dot(grad, n_world);
	n_world = normalize(n_world - grad * bump_strength);
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);

	float wet = fbm(p_mm * 0.4 + vec3(21.0, 4.0, 9.0));
	float wet_mask = smoothstep(0.42, 0.62, wet);
	float lens_prox = 1.0 - smoothstep(0.004, 0.022, length(VERTEX));
	ALBEDO = colour * mix(1.0, lens_rolloff, lens_prox);
	ROUGHNESS = mix(roughness_base + 0.10, roughness_base - 0.12, wet_mask);
	ROUGHNESS = mix(ROUGHNESS, 0.92, lens_prox * 0.85);
	SPECULAR = specular_amount * mix(1.0, 0.10, lens_prox);
}
