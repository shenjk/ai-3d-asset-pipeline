# ai-3d-asset-pipeline

面向 Blender → GLB → Cocos Creator 的自动化 3D 资产处理工具包。目标场景：写实级中型战场、数百个场景物体、微信小游戏 + PC。

两条生产路线共用同一套配置、质量标准与验收流程：

- **新模型生产**：Blender 源文件 → 分析/检查 → LOD/烘焙 → 导出 GLB → 可选优化。
- **现有 GLB 优化**：AI 生成/下载/上游交付的 `.glb`，无需 `.blend` 即可做清理、几何压缩、KTX2 贴图与近似 LOD；涉及 UV 重展、法线修复、烘焙、语义化 LOD 时再进入 Blender。

## 设计原则

本工具包采用**视觉质量优先、性能预算约束**的策略，而不是无差别减面或压缩：

1. 先检查和报告，再修改；所有破坏性操作均可通过参数显式启用。
2. 重要资产（坦克、车辆、建筑、近景岩石）优先保轮廓、法线和材质细节。
3. 背景资产（远景岩石、碎石、植被）才适合更激进的简化和实例化。
4. LOD 按资产类别配置；不把同一个简化比例套用到所有资产。
5. PBR 贴图优先保留 Base Color / Normal 的视觉质量；ORM 合图和分辨率调整按配置执行。
6. Blender 渲染结果不等于 Cocos 运行时效果。必须在目标设备和 Cocos 构建版本中验收。
7. 不覆盖原始资产：GLB 优化脚本拒绝 `input == output`，输出已存在时需显式 `--force`。

## 目录

```text
ai-3d-asset-pipeline/
├── SKILL.md
├── README.md
├── blender/
│   ├── common.py
│   ├── mesh_analyzer.py
│   ├── material_checker.py
│   ├── uv_checker.py
│   ├── lod_generator.py
│   ├── texture_baker.py
│   └── glb_exporter.py
├── config/
│   ├── quality_profiles.json
│   ├── lod_profiles.json
│   ├── texture_profiles.json
│   ├── platform_profiles.json
│   └── glb_optimization_profiles.json
├── gltf/
│   ├── inspect_glb.py
│   ├── optimize_glb.sh
│   ├── optimize_geometry.sh
│   ├── optimize_textures.sh
│   ├── generate_lod.py
│   ├── compress_ktx2.sh
│   ├── validate_glb.sh
│   ├── GLB_OPTIMIZATION.md
│   └── KTX_CLI_COMPAT.md
├── cocos/
│   ├── INTEGRATION.md
│   └── performance_acceptance.md
└── reports/
    └── .gitkeep
```

## 环境要求

- Blender 4.x（建议使用项目团队统一验证的具体小版本）。
- Python 脚本由 Blender 自带 Python 执行；不要用系统 Python 直接运行依赖 `bpy` 的脚本。
- GLB 免 Blender 脚本（`inspect_glb.py`、`generate_lod.py`）只需系统或 Blender 自带的 Python 3.8+（仅标准库，无第三方依赖）。
- 可选：KTX-Software（v5 用 `ktx`，≤4.x 用 `toktx`；兼容策略见 `gltf/KTX_CLI_COMPAT.md`）、glTF Transform CLI（实测 4.5.1）、meshoptimizer `gltfpack`。
- KTX2 贴图路径要求 `ktx` CLI ≥ 4.4（`gltf-transform` 4.5.x 内部调用 `ktx create`）。
- Cocos Creator 3.8.4+；实际 GLB / glTF 扩展支持必须在项目目标版本验证。

## 快速开始（Blender 源文件路线）

在项目根目录运行：

```bash
# 1. 分析模型，不修改文件
blender -b scene.blend --python blender/mesh_analyzer.py -- --output reports/mesh_report.json

# 2. 检查材质
blender -b scene.blend --python blender/material_checker.py -- --output reports/material_report.json

# 3. 检查 UV
blender -b scene.blend --python blender/uv_checker.py -- --output reports/uv_report.json

# 4. 为选中/全部 Mesh 生成 LOD（默认只生成副本，不删除原模型）
blender -b scene.blend --python blender/lod_generator.py -- --profile config/lod_profiles.json --category hero --output reports/lod_report.json

# 5. 贴图烘焙（先在副本文件/测试场景中执行）
blender -b scene.blend --python blender/texture_baker.py -- --resolution 2048 --output-dir //baked

# 6. 导出 GLB
blender -b scene.blend --python blender/glb_exporter.py -- --output //exports/scene.glb
```

`//` 表示相对当前 `.blend` 文件所在目录。若使用绝对路径，请传入绝对路径。

## 快速开始（现有 GLB 优化路线，无需 Blender）

详细能力矩阵、工具限制与验收清单见 `gltf/GLB_OPTIMIZATION.md`；模式与默认参数见 `config/glb_optimization_profiles.json`。

```bash
# 1. 结构与预算分析（只读，纯 Python）
python gltf/inspect_glb.py tank.glb --output reports/tank_before.json

# 2. 默认快速清理：prune 未引用资源 + dedup，不新增 glTF 扩展
./gltf/optimize_glb.sh tank.glb tank_clean.glb

# 3. 几何压缩（引入 KHR_mesh_quantization / EXT_meshopt_compression）
./gltf/optimize_geometry.sh tank.glb tank_meshopt.glb              # 量化 + Meshopt
./gltf/optimize_geometry.sh tank.glb tank_quant.glb --mode quantize # 仅量化

# 4. 贴图缩放 + KTX2（需要 gltf-transform 与 KTX-Software ktx >= 4.4）
./gltf/optimize_textures.sh tank.glb tank_ktx2.glb --max-size 1024

# 5. 无 Blender 近似 LOD（整文件比例简化，输出无新增扩展）
python gltf/generate_lod.py tank.glb --category hero

# 6. 校验（结构检查 + glTF 规范校验）
./gltf/validate_glb.sh tank_clean.glb --report reports/tank_after.json
```

组合入口：`./gltf/optimize_glb.sh <in.glb> <out.glb> [--geometry cleanup|none|quantize|meshopt] [--textures none|mixed|etc1s|uastc] ...`。
默认值为 `--geometry cleanup --textures none`，即仅做无损清理、产出标准兼容 GLB。需要扩展支持时才显式启用 `quantize` / `meshopt` / `mixed`。

## 命令参数

每个脚本均支持 `--help`。Blender 会把 `--` 之后的参数传给脚本：

```bash
blender -b scene.blend --python blender/mesh_analyzer.py -- --help
```

## 推荐处理顺序

### 新模型生产

1. 保存源 `.blend` 副本并锁定原始资产。
2. `mesh_analyzer.py` / `material_checker.py` / `uv_checker.py` 生成基线报告。
3. 人工或 Agent 先修复非流形、法线、UV、材质问题。
4. 对确实需要的资产运行 `lod_generator.py`，检查轮廓、法线和阴影。
5. 如需高模细节转移，运行 `texture_baker.py`；烘焙前先确认低模 UV、活动图像和投射笼设置。
6. `glb_exporter.py` 导出兼容 GLB。
7. 可选运行 glTF/KTX 优化脚本；不要在同一模型上反复做有损压缩。
8. 导入 Cocos Creator，在微信小游戏真机和 PC 目标设备验收。

### 现有 GLB 后处理

1. 保留原始 GLB，永不原地覆盖。
2. `inspect_glb.py` 生成基线报告（Draw Call 估算、三角面、贴图与显存估算、命名空节点、扩展）。
3. 只需清理 → 默认 `optimize_glb.sh`；需要几何压缩 → `optimize_geometry.sh`；需要 KTX2 → `optimize_textures.sh`。
4. 需要近似 LOD → `generate_lod.py`；需要对象级 LOD、UV 重展、法线修复或烘焙 → 进入 Blender 深度流程（见 `gltf/GLB_OPTIMIZATION.md`）。
5. `validate_glb.sh` 校验，对比修改前后的 inspect 报告，再在 Cocos 目标版本与真机验收。

## 质量与性能策略

| 资产类别 | 视觉策略 | 性能策略 |
|---|---|---|
| 坦克/主角车辆 | 保轮廓、炮管/履带/舱盖等关键细节；高质量 Normal | 多级 LOD；远景减少内部结构；材质共享 |
| 建筑/掩体 | 保持轮廓和关键破损细节 | 合理拆分遮挡单元；远景 LOD |
| 大型岩石 | 轮廓优先，法线细节烘焙 | Decimate 需检查轮廓；实例化重复资产 |
| 碎石/草木 | 近景保细节，远景可简化 | GPU Instancing、密度分区、距离裁剪 |
| 地形 | 轮廓与地貌层次优先 | 分块、LOD、纹理分层和可见性管理 |

## 重要限制

- LOD 生成器是基于 Blender Decimate Modifier 的通用起点，不会自动理解资产语义。坦克履带、细长炮管、树枝、薄片结构需要单独检查。
- 无 Blender 的 `generate_lod.py`（`gltfpack -si`）对整文件统一比例简化，不创建 `Tank_LOD1` 等对象级 LOD 组，也不生成引擎内 LOD 切换配置；hero 资产优先使用 `blender/lod_generator.py`。
- 烘焙脚本需要源高模和目标低模处于同一场景，低模有有效 UV；复杂资产建议配置 Cage 或手动调整 `cage_extrusion`。
- glTF Transform / `gltfpack` / KTX-Software 的参数随版本可能变化。先执行各自 `--help`，再在副本上运行。KTX-Software 5.0 已移除 `toktx`，`gltf/compress_ktx2.sh` 会自动改用 `ktx create` 或回退 `toktx`，参数差异见 `gltf/KTX_CLI_COMPAT.md`。
- KTX2/Basis 文件不代表 GPU 显存必然降低；运行时必须转码到设备支持的 GPU 压缩格式。
- Cocos Creator 对 `EXT_meshopt_compression`、`KHR_texture_basisu` 等扩展的导入和运行时支持须按实际版本验证。默认导出建议先使用兼容 GLB。
- 体积变小不等于性能提升：合并 Mesh 可能破坏视锥剔除与实例化，需以 Cocos 真机实测为准。
