@tool
class_name PanoramaCapture
extends Node3D
## Captures the scene around this node in 360 degrees and saves it as an HDRI and/or prints it onto
## meshes. Place it where the main camera will be, link target meshes, press Capture (Inspector).
##
## The capture is HDR and pre-tonemap (linear, exposure 1, no glow / colour adjustment), so the result
## looks right again once the real scene's exposure and tonemapper are applied on top. DOF from
## [member camera_attributes] is baked in. Faces are rendered wider than 90 degrees ([member overscan])
## and cropped, so screen-space effects and DOF do not seam at the cube edges.
## Target meshes get a projection material (no UVs needed): any shape works. The print is exact from
## the capture point; elsewhere it is exact only where the mesh lies on the real geometry, so shape it
## to hug the walls / floor you are replacing.

signal capture_finished(hdri_path: String)

enum Shape { CYLINDER, BOX, SPHERE }

const PROJECTION_SHADER := preload("res://addons/panorama_capture/projection.gdshader")
const EQUIRECT_SHADER := preload("res://addons/panorama_capture/equirect.gdshader")
const FACES := [
	[Vector3.RIGHT, Vector3.UP], [Vector3.LEFT, Vector3.UP],
	[Vector3.UP, Vector3.BACK], [Vector3.DOWN, Vector3.FORWARD],
	[Vector3.BACK, Vector3.UP], [Vector3.FORWARD, Vector3.UP],
]

@export_tool_button("Capture", "Camera3D") var capture_button := capture

@export_group("Output")
## Folder for the .exr, the materials and the sky material. Created if missing.
@export_dir var output_folder := "res://captures"
## File stem: <base_name>.exr, <base_name>_<mesh>.tres, <base_name>_sky.tres, <base_name>_face<i>.exr
@export var base_name := "panorama"
@export var save_hdri := true
## Also save the 6 cube faces (handy for painting fixes in Photoshop; not used by the materials).
@export var save_faces := false
## Also save a PanoramaSkyMaterial using the HDRI (for a Sky / reflections).
@export var save_sky_material := false
## Import the HDRI VRAM-compressed (BC6H, ~8x smaller). Only applied the first time; after that the
## .exr's Import settings are yours.
@export var compress_texture := true

@export_group("Print onto meshes")
## MeshInstance3Ds to print the capture onto. They are hidden during capture and get cast_shadow off.
@export var targets: Array[NodePath] = []
## Brightness of the printed surface (1 = as captured).
@export_range(0.0, 4.0, 0.01) var energy := 1.0
## Shape for "Add Target Mesh" (centred on this node; resize it afterwards).
@export var new_mesh_shape := Shape.CYLINDER
## Size of the new mesh: x = width / diameter, y = height, z = depth.
@export var new_mesh_size := Vector3(400, 250, 400)
@export_tool_button("Add Target Mesh", "MeshInstance3D") var add_mesh_button := add_target_mesh

@export_group("Quality")
@export_enum("512:512", "1024:1024", "2048:2048", "4096:4096") var face_size := 2048
## Each face is rendered this much wider than 90 degrees, then cropped (hides edge seams from DOF,
## SSAO, SSR, SSIL). 1 = off.
@export_range(1.0, 1.5, 0.01) var overscan := 1.15
## Frames rendered per face before it is read (lets SSIL / SDFGI / temporal effects settle).
@export_range(1, 240) var settle_frames := 30
@export_enum("Off:0", "2x:1", "4x:2", "8x:3") var msaa := 2

@export_group("Look")
## Camera attributes for the capture (DOF!). Exposure is forced to 1 so it is not applied twice.
@export var camera_attributes: CameraAttributes
## Optional Environment override; empty = the scene's WorldEnvironment.
@export var environment: Environment
## Bake fog into the capture. Off = the real scene's fog still applies to the printed mesh.
@export var bake_fog := false
@export var near := 0.05
@export var far := 10000.0

@export_group("What to capture")
@export_flags_3d_render var cull_mask := 0xFFFFF
## Nodes to leave OUT of the capture (things that stay real, e.g. the table and board).
@export var hide_during_capture: Array[NodePath] = []

var _busy := false


func _ready() -> void:
	apply_display_mode()


## Compatibility renderer: emission skips exposure + tonemap, so make the projection shader do it
## (AgX, exposure = the scene Environment's tonemap_exposure). Other renderers: engine does it, shader off.
## Runtime-only on the material (not saved unless the .tres is re-saved by a capture).
func apply_display_mode() -> void:
	var compat := RenderingServer.get_current_rendering_method() == "gl_compatibility"
	var expo := 1.0
	var env := _capture_env_source()
	if env:
		expo = env.tonemap_exposure
	for p in targets:
		var mi := get_node_or_null(p) as GeometryInstance3D
		var mat := (mi.material_override if mi else null) as ShaderMaterial
		if mat == null or mat.shader != PROJECTION_SHADER:
			continue
		mat.set_shader_parameter("display_out", compat)
		mat.set_shader_parameter("exposure", expo)


func _capture_env_source() -> Environment:
	if environment:
		return environment
	var root := _scene_root()
	if root:
		for n in root.find_children("*", "WorldEnvironment", true, false):
			if (n as WorldEnvironment).environment:
				return (n as WorldEnvironment).environment
	return null


func capture() -> void:
	if _busy:
		push_warning("PanoramaCapture: already capturing")
		return
	if not is_inside_tree():
		return
	_busy = true
	var low := OS.low_processor_usage_mode
	OS.low_processor_usage_mode = false  # the editor must keep drawing while we wait for frames
	var t0 := Time.get_ticks_msec()
	var hidden := _hide_for_capture()
	var faces := await _render_faces()
	for n in hidden:
		if is_instance_valid(n):
			n.visible = true
	var pano := await _to_equirect(faces)
	var path := _save(faces, pano)
	OS.low_processor_usage_mode = low
	_busy = false
	print("PanoramaCapture: done in %.1f s -> %s" % [(Time.get_ticks_msec() - t0) / 1000.0, path])
	capture_finished.emit(path)


func add_target_mesh() -> void:
	var mi := MeshInstance3D.new()
	match new_mesh_shape:
		Shape.CYLINDER:
			var m := CylinderMesh.new()
			m.top_radius = new_mesh_size.x * 0.5
			m.bottom_radius = new_mesh_size.x * 0.5
			m.height = new_mesh_size.y
			m.radial_segments = 64
			mi.mesh = m
		Shape.BOX:
			var m := BoxMesh.new()
			m.size = new_mesh_size
			mi.mesh = m
		Shape.SPHERE:
			var m := SphereMesh.new()
			m.radius = new_mesh_size.x * 0.5
			m.height = new_mesh_size.x
			m.radial_segments = 64
			m.rings = 32
			mi.mesh = m
	mi.name = "%s_Print" % base_name
	var parent := get_parent() if get_parent() else self
	parent.add_child(mi, true)
	mi.global_transform = Transform3D(Basis.IDENTITY, global_position)
	var root := _scene_root()
	if root:
		mi.owner = root
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var t := targets.duplicate()
	t.append(get_path_to(mi))
	targets = t
	notify_property_list_changed()


# --- capture ------------------------------------------------------------------------------------

func _hide_for_capture() -> Array[Node3D]:
	var out: Array[Node3D] = []
	for p in hide_during_capture + targets:
		var n := get_node_or_null(p) as Node3D
		if n and n.visible:
			n.visible = false
			out.append(n)
	return out


func _capture_env() -> Environment:
	var src := environment
	if src == null:
		var root := _scene_root()
		if root:
			for n in root.find_children("*", "WorldEnvironment", true, false):
				src = (n as WorldEnvironment).environment
				if src:
					break
	if src == null and get_world_3d():
		src = get_world_3d().environment
	var env := src.duplicate() as Environment if src else Environment.new()
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.tonemap_exposure = 1.0
	env.glow_enabled = false
	env.adjustment_enabled = false
	if not bake_fog:
		env.fog_enabled = false
		env.volumetric_fog_enabled = false
	return env


func _render_faces() -> Array[Image]:
	var px := int(ceil(face_size * overscan))
	var vp := SubViewport.new()
	vp.size = Vector2i(px, px)
	vp.use_hdr_2d = true
	vp.msaa_3d = msaa
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var cam := Camera3D.new()
	cam.fov = rad_to_deg(2.0 * atan(overscan))
	cam.near = near
	cam.far = far
	cam.cull_mask = cull_mask
	cam.environment = _capture_env()
	if camera_attributes:
		var a := camera_attributes.duplicate() as CameraAttributes
		a.exposure_multiplier = 1.0
		a.auto_exposure_enabled = false
		cam.attributes = a
	vp.add_child(cam)
	add_child(vp)  # internal, never owned: not saved with the scene
	cam.current = true
	var basis := global_basis.orthonormalized()
	var faces: Array[Image] = []
	for f in FACES:
		cam.global_transform = Transform3D(basis * Basis.looking_at(f[0], f[1]), global_position)
		for i in settle_frames:
			await RenderingServer.frame_post_draw
		var img := vp.get_texture().get_image()
		img.convert(Image.FORMAT_RGBAH)
		faces.append(img)
	vp.queue_free()
	return faces


func _to_equirect(faces: Array[Image]) -> Image:
	var w := mini(face_size * 4, 16384)
	var vp := SubViewport.new()
	vp.size = Vector2i(w, w / 2)
	vp.use_hdr_2d = true
	vp.own_world_3d = true
	vp.world_3d = World3D.new()
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 2.0
	cam.near = 0.1
	cam.far = 10.0
	cam.environment = env
	var mat := ShaderMaterial.new()
	mat.shader = EQUIRECT_SHADER
	mat.set_shader_parameter("overscan", overscan)
	for i in 6:
		mat.set_shader_parameter("face%d" % i, ImageTexture.create_from_image(faces[i]))
	var quad := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(100, 100)
	quad.mesh = qm
	quad.material_override = mat
	quad.position = Vector3(0, 0, -5)
	vp.add_child(cam)
	vp.add_child(quad)
	add_child(vp)
	cam.current = true
	for i in 3:
		await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	img.convert(Image.FORMAT_RGBAH)
	vp.queue_free()
	return img


# --- save + apply -------------------------------------------------------------------------------

func _save(faces: Array[Image], pano: Image) -> String:
	var folder := output_folder.trim_suffix("/")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))
	var hdri := "%s/%s.exr" % [folder, base_name]
	var need_tex := save_hdri or save_sky_material or not targets.is_empty()
	if need_tex:
		pano.save_exr(hdri)
	if save_faces:
		var off := (faces[0].get_width() - face_size) / 2
		for i in 6:
			faces[i].get_region(Rect2i(off, off, face_size, face_size)).save_exr("%s/%s_face%d.exr" % [folder, base_name, i])
	var editor := Engine.is_editor_hint() and Engine.has_singleton("EditorInterface")
	var tex: Texture2D
	if editor and need_tex:
		_write_import(hdri)
		var fs = Engine.get_singleton("EditorInterface").get_resource_filesystem()
		fs.update_file(hdri)
		fs.reimport_files(PackedStringArray([hdri]))
		tex = ResourceLoader.load(hdri, "Texture2D", ResourceLoader.CACHE_MODE_REPLACE)
	if tex == null:
		tex = ImageTexture.create_from_image(pano)  # running game: not a file resource
	for p in targets:
		var mi := get_node_or_null(p) as GeometryInstance3D
		if mi == null:
			push_warning("PanoramaCapture: target %s is not a GeometryInstance3D" % p)
			continue
		var mat := ShaderMaterial.new()
		mat.shader = PROJECTION_SHADER
		mat.set_shader_parameter("panorama", tex)
		mat.set_shader_parameter("energy", energy)
		mat.set_shader_parameter("proj_basis", global_basis.orthonormalized().inverse() * mi.global_basis)
		mat.set_shader_parameter("proj_origin", mi.to_local(global_position))
		if editor:
			var mp := "%s/%s_%s.tres" % [folder, base_name, String(mi.name).validate_filename()]
			ResourceSaver.save(mat, mp)
			mat = ResourceLoader.load(mp, "", ResourceLoader.CACHE_MODE_REPLACE)
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if save_sky_material and editor:
		var sky := PanoramaSkyMaterial.new()
		sky.panorama = tex
		ResourceSaver.save(sky, "%s/%s_sky.tres" % [folder, base_name])
	if editor:
		Engine.get_singleton("EditorInterface").get_resource_filesystem().scan()
	return hdri


func _write_import(path: String) -> void:
	var ip := path + ".import"
	if FileAccess.file_exists(ip):
		return
	var f := FileAccess.open(ip, FileAccess.WRITE)
	f.store_string("[remap]\n\nimporter=\"texture\"\ntype=\"CompressedTexture2D\"\n\n[params]\n\n"
		+ "compress/mode=%d\ncompress/hdr_compression=1\nmipmaps/generate=false\n" % (2 if compress_texture else 0)
		+ "process/hdr_as_srgb=false\nprocess/size_limit=0\ndetect_3d/compress_to=0\n")
	f.close()


func _scene_root() -> Node:
	if not is_inside_tree():
		return null
	if Engine.is_editor_hint():
		return get_tree().edited_scene_root
	return get_tree().current_scene
