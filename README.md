# Panorama Capture

Turns a heavy 3D surrounding (thousands of polygons, lights, textures) into one HDR image, saved as an
HDRI and/or printed onto a simple mesh. DOF can be baked in.

## Use
1. Add Child Node > **PanoramaCapture**. Put it where the gameplay camera will be (the print is exact
   from this point). Rotating the node rotates the HDRI.
2. Inspector:
   - **Look > Camera Attributes**: new CameraAttributesPractical for baked DOF (exposure forced to 1).
   - **What to capture > Hide During Capture**: Exclude opbjects that should remain 3D.
   - **Print onto meshes > Targets**: Select a MeshInstance3D to print onto 
	 or press **Add Target Mesh** to create one.
	 (cylinder / box / sphere centered on the node; then size it to hug the walls and floor you replace).
   - **Output**: folder + base name; HDRI on, faces / sky material optional.
3. Press **Capture**. It will save the captured image and apply it as a texture to the target mesh. Output: `<base>.exr` (equirect, linear HDR, Godot panorama layout),
   `<base>_<mesh>.tres` (projection material, assigned to each target), optional `<base>_sky.tres`
   and `<base>_face0..5.exr`.
4. Either turn off the visibility on the scene and turn on the newly printed target mesh, or Copy the target mesh into your scene in place of the real geometry. The print is stored in
   the mesh's own space, so move or rotate the mesh as a unit and the print follows it.

## Notes
- The capture is pre-tonemap (linear, exposure 1, no glow / adjustments, fog off unless Bake Fog is selected), so
  the destination scene's exposure, tonemapper and fog apply once.
- Projection material = emission on a black surface: tonemapped in Forward+ / Mobile and bounces
  into LightmapGI bakes. Targets get `cast_shadow` off. No UVs needed: any mesh works.
- Exactness: perfect from the capture point; elsewhere, only where the mesh lies on the real
  surface. Objects standing in front of the mesh get flattened onto it (parallax).
- Overscan renders each face wider than 90 degrees, then crops, so DOF / SSAO / SSR don't seam.
- First import of the .exr: VRAM compressed (BC6H), no mipmaps. After that the Import dock is yours.
- Compatibility renderer: emission skips exposure / tonemap there; it needs the manual tonemap
  trick from the Lite experiment (not included).
- Re-capture after any change to the captured geometry or lighting. Editor-only for saving files;
  in a running game the texture stays in memory.
- Check: `res://dev/checks/pano/pano_test.tscn` (orientation + real-vs-print comparison).
# panorama_capture
