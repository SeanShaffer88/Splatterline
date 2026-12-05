// Splatterline rig segments without a Kenney mesh (upper arms, thighs, hips,
// gloves, toes): flat kit colour with the same banded light, lacquer gloss,
// finish and Chroma-Camo dither as kit.gdshader, so they read as one figure.
shader_type spatial;

uniform vec3 base_color : source_color = vec3(0.8, 0.2, 0.2);
uniform vec3 shadow_tint : source_color = vec3(0.30, 0.30, 0.45);
uniform float bands : hint_range(2.0, 6.0) = 3.0;
uniform float rim_strength : hint_range(0.0, 2.0) = 0.6;
uniform vec3 rim_color : source_color = vec3(0.8, 0.2, 0.2);
instance uniform float camo = 0.0;
instance uniform float finish_bright = 0.0;
instance uniform float finish_dull = 0.0;

float bayer4(vec2 p) {
	ivec2 q = ivec2(mod(p, 4.0));
	int idx = q.x + q.y * 4;
	float m[16] = float[](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0, 3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);
	return (m[idx] + 0.5) / 16.0;
}

void fragment() {
	float wave = 0.5 + 0.5 * sin(TIME * 7.0 + VERTEX.y * 9.0);
	if (camo > 0.01 && bayer4(floor(FRAGCOORD.xy / 2.0)) < camo * (0.8 + wave * 0.12)) {
		discard;
	}
	vec3 c = base_color;
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	c = mix(c, vec3(l) * 0.7, finish_dull);
	ALBEDO = c;
	ROUGHNESS = 0.8;
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.5);
	EMISSION = rim_color * rim * rim_strength * 0.35 + rim_color * finish_bright * 0.35;
	EMISSION += mix(vec3(0.62, 0.96, 1.0), rim_color, 0.35) * camo * (0.25 + rim * 2.2) * wave;
}

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0) * ATTENUATION;
	float stepped = floor(ndl * bands + 0.35) / bands;
	DIFFUSE_LIGHT += mix(shadow_tint, vec3(1.0), stepped) * LIGHT_COLOR * max(stepped, 0.15) / PI;
	float nh = dot(NORMAL, normalize(VIEW + LIGHT));
	SPECULAR_LIGHT += LIGHT_COLOR * step(0.975, nh) * ndl * 0.35 * (1.0 - finish_dull);
}
