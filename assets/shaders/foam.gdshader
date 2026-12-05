// Paintstorm foam: a lumpy, bubbling dome of pale cleaning foam.
// Vertex wobble gives the bubbling silhouette; the surface carries soft
// bubble cells and a faint rainbow sheen (the paint it has dissolved).
// Lit with the same three flat bands as the rest of the field.
shader_type spatial;
render_mode cull_back;

uniform float seed = 0.0;
uniform float age = 0.0;
uniform vec3 base_col : source_color = vec3(0.93, 0.96, 0.98);
uniform vec3 shade_col : source_color = vec3(0.62, 0.72, 0.86);
uniform float bands = 3.0;

varying vec3 lpos;

float hash3(vec3 p) {
	return fract(sin(dot(p, vec3(17.1, 113.3, 71.7))) * 43758.5453);
}

float cells(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	float d = 1.0;
	for (int z = -1; z <= 1; z++)
	for (int y = -1; y <= 1; y++)
	for (int x = -1; x <= 1; x++) {
		vec3 o = vec3(float(x), float(y), float(z));
		vec3 r = o + vec3(hash3(i + o), hash3(i + o + 3.1), hash3(i + o + 7.7)) - f;
		d = min(d, dot(r, r));
	}
	return sqrt(d);
}

void vertex() {
	lpos = VERTEX;
	float t = age * 1.3 + seed;
	float w = sin(VERTEX.x * 5.0 + t) * sin(VERTEX.z * 4.3 - t * 0.8) * 0.06
		+ sin(VERTEX.x * 11.0 - t * 1.7 + VERTEX.z * 9.0) * 0.025;
	VERTEX += NORMAL * w * (0.4 + max(VERTEX.y, 0.0));
}

void fragment() {
	vec3 p = lpos * 6.0 + vec3(seed, age * 0.15, 0.0);
	float c = cells(p);
	float bubble = smoothstep(0.15, 0.55, c);
	vec3 col = mix(base_col * 1.04, base_col * 0.86, bubble);
	float sheen = sin((lpos.x + lpos.z) * 9.0 + seed) * 0.5 + 0.5;
	col += (vec3(1.0, 0.55, 0.85) * sheen + vec3(0.45, 1.0, 0.85) * (1.0 - sheen)) * 0.05 * (1.0 - bubble);
	ALBEDO = col;
	ROUGHNESS = 0.35;
	SPECULAR = 0.4;
}

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0) * ATTENUATION;
	float stepped = floor(ndl * bands + 0.35) / bands;
	vec3 tint = mix(shade_col, vec3(1.0), stepped);
	DIFFUSE_LIGHT += tint * LIGHT_COLOR * max(stepped, 0.35) / PI;
	vec3 h = normalize(VIEW + LIGHT);
	SPECULAR_LIGHT += step(0.96, dot(NORMAL, h)) * LIGHT_COLOR * 0.35 * ATTENUATION;
}
