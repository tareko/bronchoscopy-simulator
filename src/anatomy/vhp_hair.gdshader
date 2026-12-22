shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_opaque, specular_schlick_ggx;

// VHP scalp hair cap: dark brown strand noise, soft directional sheen. No light
// generation, no emission.
uniform vec3 hair_colour : source_color = vec3(0.19, 0.13, 0.09);
uniform vec3 highlight_colour : source_color = vec3(0.36, 0.25, 0.17);
uniform float roughness_base = 0.55;
uniform float specular_amount = 0.32;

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

void fragment() {
	vec3 vcol = clamp(COLOR.rgb * 1.35, 0.0, 1.0);
	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 p_mm = world_pos * 1000.0;
	float strands = value_noise(vec3(p_mm.x * 3.2, p_mm.y * 0.55, p_mm.z * 3.2)
		+ vec3(4.0, 1.0, 7.0));
	float fine = value_noise(vec3(p_mm.x * 9.0, p_mm.y * 2.5, p_mm.z * 9.0));
	float clump = value_noise(p_mm * 0.35 + vec3(2.0, 8.0, 4.0));
	vec3 colour = mix(vcol, highlight_colour, smoothstep(0.45, 0.86, strands) * 0.55);
	colour *= 0.82 + 0.24 * clump;
	colour = mix(colour, hair_colour * 0.65, smoothstep(0.72, 0.96, 1.0 - fine) * 0.35);
	ALBEDO = colour;
	ROUGHNESS = roughness_base + (fine - 0.5) * 0.16;
	SPECULAR = specular_amount * (0.65 + 0.35 * strands);
}
