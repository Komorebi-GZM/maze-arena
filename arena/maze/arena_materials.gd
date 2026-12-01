class_name ArenaMaterials
extends RefCounted

## CC0 素材：Poly Haven 的混凝土 / 沥青 / 金属板，见 assets/CREDITS.md
const DEFAULT_DIR := "res://assets/materials"

var wall: Material
var floor_mat: Material
var trim: Material
var apron: Material
var has_textures := false

## 从 assets 目录构建三套 PBR 材质；贴图缺失时自动回退纯色（clone 下来不下载素材也能跑）。
static func build(dir: String = DEFAULT_DIR) -> ArenaMaterials:
	var m := ArenaMaterials.new()
	m.wall = m._surface(dir, "concrete_wall", Color(1.0, 0.99, 0.97), 0.14, 0.95)
	m.floor_mat = m._surface(dir, "asphalt", Color(0.40, 0.39, 0.37), 0.08, 1.0)
	m.trim = m._surface(dir, "metal_plate", Color(0.62, 0.63, 0.66), 0.30, 0.55)
	# 地坪用同一套混凝土，但压到中灰：广场/基地硬化区要比墙暗、比沥青亮
	m.apron = m._surface(dir, "concrete_wall", Color(0.58, 0.575, 0.55), 0.06, 1.0)
	return m

func _surface(dir: String, folder: String, tint: Color, world_scale: float, rough: float) -> Material:
	var base := "%s/%s" % [dir, folder]
	var albedo_path := base + "/albedo_2k.jpg"
	if not ResourceLoader.exists(albedo_path):
		return _fallback(tint, rough)
	var mat := ORMMaterial3D.new()
	mat.albedo_texture = load(albedo_path) as Texture2D
	mat.albedo_color = tint
	mat.roughness = rough
	if ResourceLoader.exists(base + "/normal_2k.jpg"):
		mat.normal_enabled = true
		mat.normal_texture = load(base + "/normal_2k.jpg") as Texture2D
		mat.normal_scale = 0.55
	if ResourceLoader.exists(base + "/orm_2k.jpg"):
		# Poly Haven 的 arm 图 = AO(R) / Roughness(G) / Metallic(B)，正好是 ORM 的通道布局
		mat.orm_texture = load(base + "/orm_2k.jpg") as Texture2D
	# 墙是 MultiMesh，没有逐块 UV，必须三平面世界投影，否则每块墙都是一个重复图案
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	mat.uv1_scale = Vector3.ONE * world_scale
	mat.uv1_triplanar_sharpness = 8.0
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	has_textures = true
	return mat

func _fallback(color: Color, rough: float) -> Material:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = rough
	mat.metallic = 0.0
	return mat
