shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_opaque, specular_schlick_ggx;

// External head/neck skin: warm uneven complexion, pores, subtle redness and
// soft wet sheen. Lit by scene lights (the external preview light); no emission.
uniform vec3 skin_colour : source_color = vec3(0.72, 0.52, 0.41);
uniform vec3 deep_colour : source_color = vec3(0.53, 0.33, 0.26);
uniform vec3 blush_colour : source_color = vec3(0.72, 0.36, 0.30);
uniform float roughness_base = 0.52;
uniform float specular_amount = 0.42;
uniform float bump_strength = 0.20;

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

void fragment() {
	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 p_mm = world_pos * 1000.0;
	float low = fbm(p_mm * 0.035 + vec3(4.0, 7.0, 2.0));
	float mid = fbm(p_mm * 0.14 + vec3(11.0, 3.0, 8.0));
	float fine = fbm(p_mm * 0.8 + vec3(5.0, 1.0, 9.0));
	float mott = clamp(0.50 + (low - 0.5) * 0.55 + (mid - 0.5) * 0.25, 0.0, 1.0);
	vec3 colour = mix(deep_colour, skin_colour, mott);
	colour *= 0.96 + 0.08 * fine;
	// Warm broken capillaries/redness, strongest where noise peaks.
	float blush = smoothstep(0.52, 0.78, fbm(p_mm * 0.06 + vec3(21.0, 5.0, 13.0)));
	colour = mix(colour, blush_colour, blush * 0.10);
	// Dark stubble/pore dots on the lower face.
	float stubble = smoothstep(0.62, 0.86, value_noise(p_mm * 1.8 + vec3(8.0, 2.0, 6.0)));
	float lower_face = smoothstep(-20.0, -45.0, world_pos.y * 1000.0);
	colour = mix(colour, deep_colour * 0.72, stubble * 0.20 * lower_face);

	// Micro-bump on the skin surface.
	vec3 n_world = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float eps = 0.7;
	vec3 bp = p_mm * 1.6 + vec3(31.0, 17.0, 5.0);
	float b0 = value_noise(bp);
	float bx = value_noise(bp + vec3(eps, 0.0, 0.0));
	float by = value_noise(bp + vec3(0.0, eps, 0.0));
	float bz = value_noise(bp + vec3(0.0, 0.0, eps));
	vec3 grad = vec3(bx - b0, by - b0, bz - b0) / eps;
	grad -= n_world * dot(grad, n_world);
	n_world = normalize(n_world - grad * bump_strength);
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);

	ALBEDO = colour;
	ROUGHNESS = roughness_base + (fine - 0.5) * 0.14;
	SPECULAR = specular_amount;
}
