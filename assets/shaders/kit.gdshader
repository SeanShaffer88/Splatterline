// Splatterline team kits for the Kenney blocky character atlas.
// Recolours the jersey (torso + sleeves) and pants regions of each character's
// own texture into the team palette, preserving the artist's shading, skin and
// small details, then prints the team's pattern on the jersey. Lighting is the
// same banded style as field.gdshader, with a team-coloured rim.
//
// Atlas regions (normalised UV, 1024px template):
//   torso  x 0.000-0.438, y 0.672-1.000
//   arms   x 0.469-1.000, y 0.521-0.750
//   legs   x 0.469-1.000, y 0.781-1.000
shader_type spatial;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform vec3 kit_primary : source_color = vec3(0.78, 0.12, 0.2);
uniform vec3 kit_secondary : source_color = vec3(0.12, 0.12, 0.14);
uniform vec3 kit_accent : source_color = vec3(0.95, 0.95, 0.92);
// 0 hoops, 1 chevron, 2 diagonal sash, 3 halftone dots
uniform int pattern = 0;
uniform float pattern_strength : hint_range(0.0, 1.0) = 0.85;
uniform vec3 shadow_tint : source_color = vec3(0.30, 0.30, 0.45);
uniform float bands : hint_range(2.0, 6.0) = 3.0;
uniform float rim_strength : hint_range(0.0, 2.0) = 0.6;
// Skin is sampled from the centre of the face so every character keeps theirs.
uniform vec2 skin_probe = vec2(0.19, 0.33);
// Per-player values (set_instance_shader_parameter), so one shared material
// serves the whole team.
instance uniform float camo = 0.0;          // Chroma-Camo strength 0..1
instance uniform float finish_bright = 0.0; // Neon flash kit
instance uniform float finish_dull = 0.0;   // Matte field kit

float bayer4(vec2 p) {
	ivec2 q = ivec2(mod(p, 4.0));
	int idx = q.x + q.y * 4;
	float m[16] = float[](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0, 3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);
	return (m[idx] + 0.5) / 16.0;
}

float region(vec2 uv, vec4 r) {
	return step(r.x, uv.x) * step(uv.x, r.z) * step(r.y, uv.y) * step(uv.y, r.w);
}

float luma(vec3 c) {
	return dot(c, vec3(0.299, 0.587, 0.114));
}

// Re-shade a target colour with the source pixel's relative brightness.
vec3 reshade(vec3 src, vec3 target, float ref) {
	float k = clamp(luma(src) / ref, 0.35, 1.45);
	return target * k + max(k - 1.0, 0.0) * 0.25;
}

float kit_pattern(vec2 uv) {
	vec2 t = (uv - vec2(0.0, 0.672)) / vec2(0.438, 0.328); // torso-local 0..1
	if (pattern == 0) {
		return step(0.5, fract(t.y * 4.0)) * step(0.3, t.y);
	} else if (pattern == 1) {
		return step(0.55, fract((t.y + abs(t.x - 0.5) * 0.8) * 3.0));
	} else if (pattern == 2) {
		float d = fract((t.x + t.y) * 1.2);
		return step(0.42, d) * step(d, 0.62);
	}
	vec2 g = fract(t * vec2(10.0, 8.0)) - 0.5;
	return step(length(g), mix(0.12, 0.38, t.y));
}

void fragment() {
	// Chroma-Camo: dissolve most of the body in a shimmering dither so the
	// player reads as "hidden" while the spectator can still track them.
	float wave = 0.5 + 0.5 * sin(TIME * 7.0 + VERTEX.y * 9.0);
	if (camo > 0.01 && bayer4(floor(FRAGCOORD.xy / 2.0)) < camo * (0.8 + wave * 0.12)) {
		discard;
	}
	vec4 src = texture(albedo_tex, UV);
	vec3 c = src.rgb;
	vec3 skin = texture(albedo_tex, skin_probe).rgb;
	bool is_skin = distance(c, skin) < 0.16;

	float torso = region(UV, vec4(0.0, 0.672, 0.438, 1.0));
	float arms = region(UV, vec4(0.469, 0.521, 1.0, 0.75));
	float legs = region(UV, vec4(0.469, 0.781, 1.0, 1.0));
	bool background = luma(c) < 0.16 && abs(c.r - c.b) < 0.04; // atlas padding

	if (!is_skin && !background) {
		if (torso > 0.5 || arms > 0.5) {
			c = reshade(src.rgb, kit_primary, 0.55);
			if (torso > 0.5) {
				c = mix(c, reshade(src.rgb, kit_accent, 0.55), kit_pattern(UV) * pattern_strength);
			}
		} else if (legs > 0.5) {
			c = reshade(src.rgb, kit_secondary, 0.5);
		}
	}
	c = mix(c, vec3(luma(c)) * 0.7, finish_dull);
	ALBEDO = c;
	ROUGHNESS = 0.8;
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.5);
	EMISSION = kit_primary * rim * rim_strength * 0.35 + kit_primary * finish_bright * 0.35;
	// Suit shimmer: a cyan-to-team-colour rim that ripples while camo is on.
	EMISSION += mix(vec3(0.62, 0.96, 1.0), kit_primary, 0.35) * camo * (0.25 + rim * 2.2) * wave;
}

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0) * ATTENUATION;
	float stepped = floor(ndl * bands + 0.35) / bands;
	DIFFUSE_LIGHT += mix(shadow_tint, vec3(1.0), stepped) * LIGHT_COLOR * max(stepped, 0.15) / PI;
	// Glossy-figure lacquer: one hard highlight, dulled by the Matte finish.
	float nh = dot(NORMAL, normalize(VIEW + LIGHT));
	SPECULAR_LIGHT += LIGHT_COLOR * step(0.975, nh) * ndl * 0.35 * (1.0 - finish_dull);
}
