// Splatterline field floor. One shader, three surfaces:
//   0 turf   - mowed stripes running toward each base (reads like a sports pitch)
//   1 slab   - poured concrete slabs with expansion joints and oil stains
//   2 forest - leaf litter over dirt, worn paths along the centre line
// All three carry faded paint splats from earlier games and the same banded
// lighting as field.gdshader, so floor and props share one look.
shader_type spatial;
render_mode cull_back;

uniform int surface = 0;
uniform vec3 col_low : source_color = vec3(0.30, 0.49, 0.20);
uniform vec3 col_high : source_color = vec3(0.42, 0.60, 0.27);
uniform vec3 accent : source_color = vec3(0.55, 0.45, 0.30);
uniform vec3 shadow_tint : source_color = vec3(0.23, 0.25, 0.40);
uniform vec3 paint_a : source_color = vec3(1.0, 0.18, 0.53);
uniform vec3 paint_b : source_color = vec3(0.71, 1.0, 0.12);
uniform vec3 paint_c : source_color = vec3(1.0, 0.54, 0.12);
uniform float splat_amount : hint_range(0.0, 1.0) = 0.35;
uniform float stripe_width = 4.0;
uniform float bands : hint_range(2.0, 6.0) = 3.0;
// Live paint from this match (PaintMap grid, R = team 0, G = team 1).
uniform sampler2D live_paint : filter_linear, repeat_disable;
uniform vec4 paint_rect = vec4(-36.0, -25.0, 72.0, 50.0); // x0, z0, width, depth
uniform vec3 team0 : source_color = vec3(0.85, 0.14, 0.2);
uniform vec3 team1 : source_color = vec3(0.12, 0.44, 0.85);
uniform float live_amount = 0.0;

varying vec3 wpos;

float hash2(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash2(i), hash2(i + vec2(1, 0)), f.x),
			   mix(hash2(i + vec2(0, 1)), hash2(i + vec2(1, 1)), f.x), f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p *= 2.07;
		a *= 0.5;
	}
	return v;
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = wpos.xz;
	float n = fbm(p * 0.18);
	vec3 c = mix(col_low, col_high, n);

	if (surface == 0) {
		// Mowed stripes perpendicular to the centre line, plus blade speckle.
		float stripe = step(0.5, fract(p.x / (stripe_width * 2.0)));
		c *= mix(0.92, 1.06, stripe);
		c *= 0.94 + hash2(floor(p * 6.0)) * 0.1;
	} else if (surface == 1) {
		// 6 m slabs, dark joints, oil stains, chipped highlights.
		vec2 g = abs(fract(p / 6.0) - 0.5);
		float joint = step(0.485, max(g.x, g.y));
		float slab_id = hash2(floor(p / 6.0));
		c *= 0.9 + slab_id * 0.16;
		float oil = smoothstep(0.62, 0.72, fbm(p * 0.3 + 11.0));
		c = mix(c, accent, oil * 0.55);
		c = mix(c, c * 0.45, joint);
	} else {
		// Forest floor: dirt shows through where the leaf litter wears thin,
		// strongest on the paths that run along the river.
		float path = 1.0 - smoothstep(4.0, 9.0, abs(p.x));
		float worn = smoothstep(0.45, 0.65, fbm(p * 0.35) + path * 0.25);
		c = mix(c, accent, worn * 0.7);
		float leaf = step(0.9, hash2(floor(p * 3.0)));
		c = mix(c, c * vec3(1.25, 1.0, 0.6), leaf * 0.5);
	}

	// Faded splats left by earlier games: soft blobs plus a ring of droplets.
	vec2 cell = floor(p / 5.0);
	vec2 local = fract(p / 5.0) - 0.5;
	float h = hash2(cell);
	vec2 centre = (vec2(hash2(cell + 3.1), hash2(cell + 7.7)) - 0.5) * 0.5;
	float r = length(local - centre) + (fbm(p * 1.6) - 0.5) * 0.05;
	float h2 = hash2(cell + 13.7);
	float splat = step(r, 0.05 + h2 * 0.06) * step(1.0 - splat_amount * 0.45, h);
	vec3 paint = h2 < 0.4 ? paint_a : (h2 < 0.7 ? paint_b : paint_c);
	c = mix(c, paint, splat * 0.38);

	// Live paint: the 0.5 m grid, edges broken up with noise so it reads as
	// splatter rather than squares. Fresh paint is glossy (low roughness).
	float wet = 0.0;
	if (live_amount > 0.0) {
		vec2 uvp = (p - paint_rect.xy) / paint_rect.zw;
		vec2 lp = texture(live_paint, uvp).rg;
		float edge = (fbm(p * 2.6 + 5.0) - 0.5) * 0.5;
		float m0 = smoothstep(0.1, 0.2, lp.r - lp.g * 0.6 + edge * 0.6);
		float m1 = smoothstep(0.1, 0.2, lp.g - lp.r * 0.6 + edge * 0.6);
		c = mix(c, team0 * (0.82 + lp.r * 0.25), m0 * 0.85 * live_amount);
		c = mix(c, team1 * (0.82 + lp.g * 0.25), m1 * 0.85 * live_amount);
		wet = max(m0, m1) * live_amount;
	}

	ALBEDO = c;
	ROUGHNESS = mix(surface == 1 ? 0.8 : 0.95, 0.2, wet);
}

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0) * ATTENUATION;
	float stepped = floor(ndl * bands + 0.35) / bands;
	vec3 tint = mix(shadow_tint, vec3(1.0), stepped);
	DIFFUSE_LIGHT += tint * LIGHT_COLOR * max(stepped, 0.2) / PI;
}
