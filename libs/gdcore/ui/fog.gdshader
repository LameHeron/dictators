// Fog of war as an old paper map. The fog chunk textures hold a mask:
// red = how unexplored (1) versus only fogged (0), alpha = coverage (soft
// edges). Under fogged areas the terrain already drawn is redrawn in sepia
// ink on paper; unexplored areas are plain paper.
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;
uniform sampler2D paper : repeat_enable, filter_nearest;
uniform float ink = 0.75;

varying vec2 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
	vec4 m = texture(TEXTURE, UV);
	if (m.a <= 0.001) {
		discard;
	}
	vec3 paper_c = texture(paper, world_pos / vec2(textureSize(paper, 0))).rgb;
	vec3 under = texture(screen_tex, SCREEN_UV).rgb;
	float lum = dot(under, vec3(0.299, 0.587, 0.114));
	// Dark strokes of the terrain become brown ink on the paper.
	vec3 sepia = paper_c * mix(1.0, 0.35 + 0.95 * lum, ink);
	// Blending into a transparent target scales red by alpha: undo that.
	vec3 col = mix(sepia, paper_c, clamp(m.r / m.a, 0.0, 1.0));
	COLOR = vec4(col, m.a);
}
