shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_opaque, specular_schlick_ggx;

// Tooth enamel lit only by the scope tip light: ivory with subtle warm stain
// near the gum line and fine vertical striations, a wet glossy film, and a
// close-lens exposure rolloff. No emission.
uniform vec3 enamel_colour : source_color = vec3(0.58, 0.52, 0.41);
uniform vec3 stain_colour : source_color = vec3(0.48, 0.38, 0.26);
uniform float roughness_base = 0.38;
uniform float specular_amount = 0.72;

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
	// UV.y runs from the gum (0) to the crown tip (1). Finer streaks along the
	// crown and stain near the gum make the individual tooth shapes readable.
	float along = UV.y;
	float streak = value_noise(vec3(UV.x * 26.0, along * 2.5, 11.0));
	float fine = value_noise(vec3(UV.x * 61.0, along * 7.0, 3.0));
	vec3 colour = mix(stain_colour, enamel_colour, smoothstep(0.05, 0.45, along));
	colour *= 0.88 + 0.12 * streak;
	colour *= 0.95 + 0.05 * fine;
	float gum_stain = (1.0 - smoothstep(0.0, 0.22, along)) * 0.35;
	colour = mix(colour, stain_colour, gum_stain);

	float lens_prox = 1.0 - smoothstep(0.003, 0.018, length(VERTEX));
	ALBEDO = colour * mix(1.0, 0.20, lens_prox);
	ROUGHNESS = mix(roughness_base - 0.04, roughness_base + 0.08, fine);
	ROUGHNESS = mix(ROUGHNESS, 0.72, lens_prox * 0.65);
	SPECULAR = specular_amount * mix(1.0, 0.22, lens_prox);
}
