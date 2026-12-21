class_name ArenaStyle
extends RefCounted
## Gives the imported arena.glb its in-engine materials (textures, glass, emission).
##
## Note: in Godot 4 the final emission is (emission colour + emission texture) * energy, so whenever an
## emission texture is used the emission colour has to be BLACK (the colour is baked in the texture).

static func apply(root: Node) -> void:
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(i) as StandardMaterial3D
			if m == null:
				continue
			var nw := _style(String(m.resource_name), m)
			if nw != null:
				mi.set_surface_override_material(i, nw)
		if mi.name == "Stands" or mi.name == "Props":
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


static func _style(nm: String, src: StandardMaterial3D) -> StandardMaterial3D:
	var m := src.duplicate() as StandardMaterial3D
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	match nm:
		"floor":
			m.albedo_texture = G.tex("floor_albedo")
			m.albedo_color = Color.WHITE
			m.emission_enabled = true
			m.emission_texture = G.tex("floor_emission")
			m.emission = Color.BLACK
			m.emission_energy_multiplier = 1.2
			m.metallic = 0.2
			m.roughness = 0.42
		"wall_blue", "wall_orange":
			var team := "blue" if nm == "wall_blue" else "orange"
			m.albedo_texture = G.tex("wall_panel")
			m.albedo_color = Color(0.55, 0.62, 0.95) if team == "blue" else Color(1.0, 0.68, 0.45)
			m.roughness = 0.45
			m.metallic = 0.5
			if G.tex_exists("wall_emission_" + team):
				m.emission_enabled = true
				m.emission_texture = G.tex("wall_emission_" + team)
				m.emission = Color.BLACK
				m.emission_energy_multiplier = 1.1
		"cove_blue", "cove_orange":
			var tc: Color = G.TEAM_COLORS[0 if nm == "cove_blue" else 1]
			m.albedo_color = Color(0.05, 0.06, 0.09) + tc * 0.12
			m.albedo_color.a = 1.0
			m.metallic = 0.35
			m.roughness = 0.5
			m.emission_enabled = true
			m.emission = tc
			m.emission_energy_multiplier = 0.12
		"net":
			m.albedo_texture = G.tex("net")
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.albedo_color = Color(1, 1, 1, 0.9)
		"glass":
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
			m.albedo_color = Color(0.55, 0.75, 1.0, 0.10)
			m.roughness = 0.05
			m.metallic = 0.0
			m.metallic_specular = 1.0
		"crowd", "crowd_blue", "crowd_orange":
			m.albedo_texture = G.tex(nm)
			m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
			m.emission_enabled = true
			m.emission_texture = G.tex(nm)
			m.emission = Color.BLACK
			m.emission_energy_multiplier = 0.55
			m.roughness = 1.0
			m.metallic = 0.0
		"ad_blue", "ad_orange", "ad_white":
			m.albedo_texture = G.tex(nm)
			m.emission_enabled = true
			m.emission_texture = G.tex(nm)
			m.emission = Color.BLACK
			m.emission_energy_multiplier = 1.3
			m.roughness = 0.4
		_:
			pass
	return m
