# 素材来源与许可

全部素材均为 **CC0 1.0（公有领域）**：可商用、可修改、无需署名。此处记录来源只为可追溯与可替换。

| 文件 | 素材 | 来源 | 许可 |
|---|---|---|---|
| `materials/concrete_wall/{albedo,normal,orm}_2k.jpg` | Concrete Wall 008 | [Poly Haven](https://polyhaven.com/a/concrete_wall_008) | CC0 |
| `materials/asphalt/{albedo,normal,orm}_2k.jpg` | Asphalt 02 | [Poly Haven](https://polyhaven.com/a/asphalt_02) | CC0 |
| `materials/metal_plate/{albedo,normal,orm}_2k.jpg` | Metal Plate | [Poly Haven](https://polyhaven.com/a/metal_plate) | CC0 |
| `env/wasteland_clouds_1k.hdr` | Wasteland Clouds (1K HDR) | [Poly Haven](https://polyhaven.com/a/wasteland_clouds) | CC0 |

## 约定

- `albedo_2k.jpg` → 材质的 `albedo_texture`
- `normal_2k.jpg` → `normal_texture`（导入设置 `compress/normal_map=1`）
- `orm_2k.jpg` → `orm_texture`。Poly Haven 的 **arm** 图通道布局是 AO(R) / Roughness(G) / Metallic(B)，正好等于 Godot 的 ORM。
- 三套贴图都开启 **世界三平面投影**（`uv1_world_triplanar`），因为墙体是 MultiMesh，没有逐块 UV。

## 替换素材

把同名文件覆盖即可，无需改代码：
- 贴图缺失时 `ArenaMaterials` 自动回退到纯色材质（项目仍可运行、测试仍全绿）。
- 换尺寸/风格后建议把 `arena/maze/arena_materials.gd` 里的 `uv1_scale` 与 `albedo_color` 一起重调。
