shader_type spatial;
// Panorama Capture: prints an equirect HDRI onto ANY mesh by projecting from the capture point.
// No UVs needed. proj_basis / proj_origin are written by PanoramaCapture and are in the MESH's local
// space, so the print stays attached when the mesh is moved, rotated or copied to another scene.
// Output is EMISSION on a black, unlit-looking surface: it gets the scene's exposure + tonemap
// (Forward+ / Mobile) and bounces into LightmapGI bakes.
render_mode cull_disabled, specular_disabled, ambient_light_disabled, shadows_disabled;

uniform sampler2D panorama : filter_linear, repeat_enable, hint_default_black;
uniform mat3 proj_basis = mat3(1.0);
uniform vec3 proj_origin = vec3(0.0);
uniform float energy = 1.0;
// Compatibility renderer: emission reaches the screen WITHOUT exposure / tonemap, so the node sets
// display_out = true and exposure = the Environment's tonemap_exposure, and this shader applies an AgX
// approximation itself. Forward+ / Mobile leave display_out false (the engine does it).
uniform bool display_out = false;
uniform float exposure = 1.0;

vec3 agx_contrast(vec3 x) {
	vec3 x2 = x * x;
	vec3 x4 = x2 * x2;
	return 15.5 * x4 * x2 - 40.14 * x4 * x + 31.96 * x4 - 6.868 * x2 * x + 0.4298 * x2 + 0.1191 * x - 0.00232;
}

vec3 agx_display(vec3 v) {
	const mat3 m = mat3(vec3(0.842479062253094, 0.0423282422610123, 0.0423756549057051),
		vec3(0.0784335999999992, 0.878468636469772, 0.0784336),
		vec3(0.0792237451477643, 0.0791661274605434, 0.879142973793104));
	const float min_ev = -12.47393;
	const float max_ev = 4.026069;
	v = m * max(v, vec3(1e-10));
	v = clamp(log2(v), min_ev, max_ev);
	v = (v - min_ev) / (max_ev - min_ev);
	return clamp(agx_contrast(v), 0.0, 1.0);
}

varying vec3 dir;

void vertex() {
	dir = proj_basis * (VERTEX - proj_origin);
}

void fragment() {
	vec3 d = normalize(dir);
	// Same convention as Godot's PanoramaSkyMaterial (-Z at u = 0 / 1, +X at u = 0.25).
	vec2 uv = vec2(fract(atan(d.x, -d.z) / TAU), acos(clamp(d.y, -1.0, 1.0)) / PI);
	ALBEDO = vec3(0.0);
	ROUGHNESS = 1.0;
	vec3 c = texture(panorama, uv).rgb * energy;
	if (display_out) {
		c = agx_display(c * exposure);
	}
	EMISSION = c;
}
