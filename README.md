# ai-3d-asset-pipeline

面向 Blender → GLB → Cocos Creator 的自动化 3D 资产处理工具包。目标场景：写实级中型战场、数百个场景物体、微信小游戏 + PC。

## 设计原则

本工具包采用**视觉质量优先、性能预算约束**的策略，而不是无差别减面或压缩：

1. 先检查和报告，再修改；所有破坏性操作均可通过参数显式启用。
2. 重要资产（坦克、车辆、建筑、近景岩石）优先保轮廓、法线和材质细节。
3. 背景资产（远景岩石、碎石、植被）才适合更激进的简化和实例化。
4. LOD 按资产类别配置；不把同一个简化比例套用到所有资产。
5. PBR 贴图优先保留 Base Color / Normal 的视觉质量；ORM 合图和分辨率调整按配置执行。
6. Blender 渲染结果不等于 Cocos 运行时效果。必须在目标设备和 Cocos 构建版本中验收。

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
│   └── platform_profiles.json
├── gltf/
│   ├── optimize_glb.sh
│   ├── compress_ktx2.sh
│   ├── validate_glb.sh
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
- 可选：KTX-Software（v5 用 `ktx`，≤4.x 用 `toktx`；兼容策略见 `gltf/KTX_CLI_COMPAT.md`）、glTF Transform CLI、meshoptimizer `gltfpack`。
- Cocos Creator 3.8.4+；实际 GLB / glTF 扩展支持必须在项目目标版本验证。

## 快速开始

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

## 命令参数

每个脚本均支持 `--help`。Blender 会把 `--` 之后的参数传给脚本：

```bash
blender -b scene.blend --python blender/mesh_analyzer.py -- --help
```

## 推荐处理顺序

1. 保存源 `.blend` 副本并锁定原始资产。
2. `mesh_analyzer.py` / `material_checker.py` / `uv_checker.py` 生成基线报告。
3. 人工或 Agent 先修复非流形、法线、UV、材质问题。
4. 对确实需要的资产运行 `lod_generator.py`，检查轮廓、法线和阴影。
5. 如需高模细节转移，运行 `texture_baker.py`；烘焙前先确认低模 UV、活动图像和投射笼设置。
6. `glb_exporter.py` 导出兼容 GLB。
7. 可选运行 glTF/KTX 优化脚本；不要在同一模型上反复做有损压缩。
8. 导入 Cocos Creator，在微信小游戏真机和 PC 目标设备验收。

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
- 烘焙脚本需要源高模和目标低模处于同一场景，低模有有效 UV；复杂资产建议配置 Cage 或手动调整 `cage_extrusion`。
- glTF Transform / `gltfpack` / KTX-Software 的参数随版本可能变化。先执行各自 `--help`，再在副本上运行。KTX-Software 5.0 已移除 `toktx`，`gltf/compress_ktx2.sh` 会自动改用 `ktx create` 或回退 `toktx`，参数差异见 `gltf/KTX_CLI_COMPAT.md`。
- KTX2/Basis 文件不代表 GPU 显存必然降低；运行时必须转码到设备支持的 GPU 压缩格式。
- Cocos Creator 对 `EXT_meshopt_compression`、`KHR_texture_basisu` 等扩展的导入和运行时支持须按实际版本验证。默认导出建议先使用兼容 GLB。
