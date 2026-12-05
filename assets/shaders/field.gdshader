// Splatterline field style: every bunker, wall and prop in the arenas.
// Look: a lacquered tabletop miniature (see docs/ART_DIRECTION.md):
// - Clear-coat lacquer: one hard, stepped gloss highlight per surface, strength per material.
// - Gilded edge: a thin warm-gold line just inside each silhouette, then ink.
// - Banded "screen-print" lighting with cool tinted shadows (no smooth CG falloff).
// - Procedural surface variation per material kind (world-space, no UV seams).
// - Old paint overspray from past games, concentrated low on every surface.
// - Ground-contact grime, so props sit in the field instead of floating.
// - Dithered fade for occluders the tactical camera looks through.
shader_type spatial;
render_mode cull_back;

// 0 painted, 1 wood, 2 metal, 3 concrete, 4 rubber, 5 foliage, 6 tape/fabric
uniform int kind = 0;
uniform vec3 base_color : source_color = vec3(0.5);
uniform vec3 shadow_tint : source_color = vec3(0.28, 0.30, 0.42);
uniform vec3 grime_color : source_color = vec3(0.16, 0.13, 0.10);
uniform vec3 paint_a : source_color = vec3(0.92, 0.18, 0.55); // arena overspray palette
uniform vec3 paint_b : source_color = vec3(0.62, 0.90, 0.18);
uniform vec3 paint_c : source_color = vec3(1.00, 0.55, 0.10);
uniform float overspray : hint_range(0.0, 1.0) = 0.55;
uniform float roughness_value : hint_range(0.0, 1.0) = 0.85;
uniform float metallic_value : hint_range(0.0, 1.0) = 0.0;
uniform float bands : hint_range(2.0, 6.0) = 3.0;
uniform float rim_strength : hint_range(0.0, 1.0) = 0.35;
uniform float fade : hint_range(0.0, 1.0) = 1.0;
uniform float lacquer : hint_range(0.0, 1.0) = 0.5;
uniform vec3 edge_gold : source_color = vec3(0.85, 0.64, 0.26);
uniform float edge_strength : hint_range(0.0, 1.0) = 0.4;

varying vec3 wpos;
varying vec3 wnorm;

float hash(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float vnoise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x),
				   mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
			   mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x),
				   mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

float fbm(vec3 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p *= 2.03;
		a *= 0.5;
	}
	return v;
}

// 4x4 Bayer matrix for the dithered occluder fade.
float bayer(vec2 p) {
	ivec2 q = ivec2(mod(p, 4.0));
	int idx = q.x + q.y * 4;
	float m[16] = float[](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0, 3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);
	return (m[idx] + 0.5) / 16.0;
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

vec3 surface_variation(vec3 c, vec3 p, vec3 n) {
	if (kind == 1) { // wood: long grain plus plank seams
		float grain = sin((p.y * 3.0 + fbm(p * vec3(0.6, 4.0, 0.6)) * 6.0) * 6.2831);
		float seam = step(0.94, fract((abs(n.x) > 0.5 ? p.z : p.x) * 0.8));
		c *= 0.9 + grain * 0.07;
		c = mix(c, c * 0.55, seam);
	} else if (kind == 2) { // metal: brushed streaks, rust blooms where it's low and wet
		float brush = vnoise(p * vec3(1.0, 40.0, 1.0));
		float rust = smoothstep(0.62, 0.78, fbm(p * 1.7) + (1.0 - clamp(p.y, 0.0, 1.5) / 1.5) * 0.2);
		c *= 0.92 + brush * 0.12;
		c = mix(c, vec3(0.45, 0.22, 0.10), rust * 0.65);
	} else if (kind == 3) { // concrete: speckle, rain streaks, stains
		float speck = step(0.86, hash(floor(p * 18.0)));
		float streak = vnoise(vec3(p.x * 6.0, p.y * 0.4, p.z * 6.0));
		c *= 0.88 + fbm(p * 2.5) * 0.22 - speck * 0.08;
		c = mix(c, c * 0.7, smoothstep(0.55, 0.8, streak) * 0.5);
	} else if (kind == 4) { // rubber: dusty tops, scuffs
		c = mix(c, vec3(0.42, 0.38, 0.33), smoothstep(0.6, 1.0, n.y) * 0.35 + vnoise(p * 9.0) * 0.06);
	} else if (kind == 5) { // foliage: clumped hue shifts so trees don't read as one colour
		float clump = fbm(p * 0.7);
		c = mix(c * vec3(0.85, 1.05, 0.9), c * vec3(1.15, 1.08, 0.75), clump);
	} else if (kind == 6) { // tape / fabric weave
		c *= 0.94 + step(0.5, fract(p.x * 30.0 + p.z * 30.0)) * 0.06;
	}
	return c;
}

void fragment() {
	if (fade < 0.999 && bayer(FRAGCOORD.xy) > fade) {
		discard;
	}
	vec3 c = surface_variation(base_color, wpos, wnorm);

	// Overspray: splotches of old paint, mostly below waist height.
	if (kind != 5) {
		float low = 1.0 - smoothstep(0.3, 1.8, wpos.y);
		float blob = fbm(wpos * 2.2 + vec3(7.1, 0.0, 3.3));
		float dots = step(0.93, hash(floor(wpos * 9.0))) * low;
		float mask = smoothstep(0.66 - overspray * 0.12, 0.7 - overspray * 0.12, blob * (0.55 + low * 0.6)) + dots;
		float pick = vnoise(wpos * 0.35);
		vec3 paint = pick < 0.33 ? paint_a : (pick < 0.66 ? paint_b : paint_c);
		c = mix(c, paint, clamp(mask, 0.0, 1.0) * overspray);
	}

	// Ground-contact grime.
	c = mix(c, grime_color, (1.0 - smoothstep(0.0, 0.35, wpos.y)) * 0.55);

	ALBEDO = c;
	ROUGHNESS = roughness_value;
	METALLIC = metallic_value;
	// Gilded edge then inked rim: a thin gold line just inside the silhouette,
	// darkening to ink at the very edge, so shapes read from the high camera.
	float fres = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float gold = smoothstep(0.52, 0.6, fres) * (1.0 - smoothstep(0.68, 0.76, fres));
	ALBEDO = mix(ALBEDO, edge_gold, gold * edge_strength * (kind == 5 ? 0.3 : 1.0));
	float rim = pow(fres, 3.0);
	ALBEDO *= 1.0 - rim * rim_strength;
}

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0) * ATTENUATION;
	float stepped = floor(ndl * bands + 0.35) / bands;
	vec3 tint = mix(shadow_tint, vec3(1.0), stepped);
	DIFFUSE_LIGHT += tint * LIGHT_COLOR * max(stepped, 0.12) / PI;
	// Lacquer clear coat: a hard-edged gloss highlight (two steps), like the
	// varnish on a painted miniature. Metal keeps its tighter glint on top.
	vec3 h = normalize(VIEW + LIGHT);
	float nh = dot(NORMAL, h);
	float gloss = step(0.985 - lacquer * 0.02, nh) + step(0.93 - lacquer * 0.03, nh) * 0.25;
	SPECULAR_LIGHT += LIGHT_COLOR * gloss * ndl * lacquer * 0.5;
	if (kind == 2) {
		SPECULAR_LIGHT += LIGHT_COLOR * step(0.96, nh) * ndl * 0.25;
	}
}
