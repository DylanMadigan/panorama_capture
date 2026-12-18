shader_type spatial;
// Panorama Capture (internal): turns 6 overscanned cube faces into one equirect image on the GPU.
render_mode unshaded, cull_disabled, depth_test_disabled, shadows_disabled, fog_disabled;

uniform sampler2D face0 : filter_linear, repeat_disable;
uniform sampler2D face1 : filter_linear, repeat_disable;
uniform sampler2D face2 : filter_linear, repeat_disable;
uniform sampler2D face3 : filter_linear, repeat_disable;
uniform sampler2D face4 : filter_linear, repeat_disable;
uniform sampler2D face5 : filter_linear, repeat_disable;
uniform float overscan = 1.0;

// Same order as PanoramaCapture.FACES (Basis.looking_at(forward, up)).
const vec3 FWD[6] = vec3[](vec3(1.0, 0.0, 0.0), vec3(-1.0, 0.0, 0.0), vec3(0.0, 1.0, 0.0), vec3(0.0, -1.0, 0.0), vec3(0.0, 0.0, 1.0), vec3(0.0, 0.0, -1.0));
const vec3 UPV[6] = vec3[](vec3(0.0, 1.0, 0.0), vec3(0.0, 1.0, 0.0), vec3(0.0, 0.0, 1.0), vec3(0.0, 0.0, -1.0), vec3(0.0, 1.0, 0.0), vec3(0.0, 1.0, 0.0));

void fragment() {
	float phi = SCREEN_UV.x * TAU;
	float theta = SCREEN_UV.y * PI;
	vec3 d = vec3(sin(theta) * sin(phi), cos(theta), -sin(theta) * cos(phi));
	vec3 a = abs(d);
	int f;
	if (a.x >= a.y && a.x >= a.z) {
		f = d.x > 0.0 ? 0 : 1;
	} else if (a.y >= a.z) {
		f = d.y > 0.0 ? 2 : 3;
	} else {
		f = d.z > 0.0 ? 4 : 5;
	}
	vec3 fz = -FWD[f];
	vec3 fx = normalize(cross(UPV[f], fz));
	vec3 fy = cross(fz, fx);
	vec2 uv = vec2(dot(d, fx), -dot(d, fy)) / dot(d, FWD[f]) / overscan * 0.5 + 0.5;
	vec3 c;
	if (f == 0) { c = texture(face0, uv).rgb; }
	else if (f == 1) { c = texture(face1, uv).rgb; }
	else if (f == 2) { c = texture(face2, uv).rgb; }
	else if (f == 3) { c = texture(face3, uv).rgb; }
	else if (f == 4) { c = texture(face4, uv).rgb; }
	else { c = texture(face5, uv).rgb; }
	ALBEDO = c;
}
