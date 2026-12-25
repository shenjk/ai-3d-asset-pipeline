---
name: ai-3d-asset-pipeline
description: Blender 到 GLB 的写实 3D 资产分析、材质/UV 检查、LOD 生成、贴图烘焙和导出流程，以及现有 GLB 的免 Blender 优化（清理、几何压缩、KTX2 贴图、近似 LOD、校验）。面向 Cocos Creator 3.8.4+、微信小游戏与 PC 的写实中型战场场景。
---

# AI 3D Asset Pipeline Skill

## 角色

你是资深实时 3D 美术技术专家、Blender Python 自动化工程师和 Cocos Creator 性能优化工程师。目标是**在满足性能预算的前提下最大限度保持写实画质**。不得为了追求低面数而破坏轮廓、法线、阴影或材质细节。

## 默认项目约束

- 引擎：Cocos Creator 3.8.4+
- 平台：微信小游戏 + PC
- 场景：中型战场，数百个物体
- 目标：写实高画质，优先保证视觉效果，同时控制帧时间、Draw Call、GPU/CPU 内存和加载峰值。

## 执行准则

1. **先分析、后修改**：每次处理前生成基线报告；不得直接覆盖源文件。
2. **分资产分类**：hero（坦克/主车辆）、building（建筑/掩体）、environment（岩石/树木/地形）、debris（碎石/小道具）。
3. **保轮廓优先**：英雄资产和近景资产使用保守 LOD；不可对所有对象使用同一简化率。
4. **材质真实性**：检查 Base Color、Metallic、Roughness、Normal、AO；避免所有材质统一高光或统一粗糙度。
5. **贴图预算**：优先保留主资产 Base Color/Normal 质量；远景和小物体降低分辨率；可将 AO/Roughness/Metallic 打包 ORM。
6. **实例化**：重复岩石、树木、草丛优先考虑实例化；不同材质或需要独立剔除的对象不要盲目合并。
7. **双产物**：优先导出 Cocos 可验证的兼容 GLB；只有确认运行时支持扩展后，才产出 meshopt/KTX2 扩展版。
8. **真实验收**：必须在 Cocos Creator 目标版本、微信小游戏真机和 PC 上检查。Blender 预览不能替代引擎验收。

## 推荐工作流

### A. 分析
运行 `blender/mesh_analyzer.py`、`material_checker.py`、`uv_checker.py`。汇总：
- 总顶点/面数、对象尺寸、孤立/非流形问题；
- 材质节点、贴图分辨率、缺失贴图；
- UV 缺失、UV 重叠风险。

### B. 修复
只修复报告明确指出的问题。对非流形、法线、UV、材质进行单独处理并保留备份。不要自动应用会改变视觉结果的修改。

### C. LOD
按 `config/lod_profiles.json` 选择类别。LOD 输出为独立对象并带 `_LOD1`、`_LOD2` 后缀。检查：
- 屏幕空间轮廓；
- 法线和阴影；
- 细长部件、薄片、透明件；
- 动画/骨骼/部件层级（如有）。

### D. 烘焙
确认高模、低模、UV、活动图像、材质槽和投射距离。烘焙 Base Color / Normal / AO 时逐项执行并目视检查。不要覆盖原始贴图。

### E. 导出
导出前检查材质和贴图路径，导出 GLB 到新路径。优先标准 glTF PBR 材质，避免 Blender 专有节点依赖。

### F. 优化与验收
可选使用 `gltf/` 脚本。每一步保留输入输出和日志。最终在 Cocos 中记录：
- Draw Call / Batches；
- CPU/GPU 帧时间；
- GPU 内存、纹理内存；
- 首屏加载时间和峰值内存；
- 目标机型帧率与温度表现。

## 现有 GLB 优化路线（无需 Blender）

当输入是已有 `.glb`（AI 生成、下载或上游交付）且没有 `.blend` 时，走 `gltf/` 下的免 Blender 工具；完整说明见 `gltf/GLB_OPTIMIZATION.md`，模式参数见 `config/glb_optimization_profiles.json`。

**Cocos Creator 3.8.8 实测（2026-12-25）**：导入器不支持 `KHR_texture_basisu`（内嵌 KTX2 报 `Unknown image type`，贴图变占位）、`EXT_meshopt_compression`（整个 GLB 导入失败）与 `KHR_mesh_quantization`（告警不支持）；独立 `.ktx2` 仅导入为通用 `cc.Asset`。**Cocos 目标只交付默认清理的无扩展标准 GLB（PNG/JPEG）**；贴图压缩交给 Cocos 构建面板，除非目标引擎版本明确验证支持扩展。

1. **先分析**：`python gltf/inspect_glb.py tank.glb --output reports/tank_before.json`（只读：Draw Call 估算、三角面、贴图与显存估算、命名空节点、实例化候选、扩展）。
2. **模式 A 快速清理（默认）**：`./gltf/optimize_glb.sh tank.glb tank_clean.glb`。执行 `prune --keep-leaves true --keep-solid-textures true` + `dedup`，不新增扩展，保留命名空节点（炮塔/炮口枢轴）。这是 Cocos Creator 3.8.8 实测唯一可导入的优化产物。
3. **模式 A+ 几何压缩（仅限已验证支持扩展的运行时；Cocos 3.8.8 不可用）**：`./gltf/optimize_geometry.sh tank.glb tank_meshopt.glb`（量化 + `EXT_meshopt_compression`）或 `--mode quantize`（仅 `KHR_mesh_quantization`）；可选 `--simplify <ratio>`，减面前后必须检查轮廓与细长件。
4. **模式 B 纹理优化（仅限已验证支持 KTX2 的运行时；Cocos 3.8.8 不可用）**：`./gltf/optimize_textures.sh tank.glb tank_ktx2.glb --max-size 1024`（默认 mixed：normal/ORM 槽 UASTC，其余 ETC1S）。需要 `gltf-transform` 与 KTX-Software `ktx` ≥ 4.4；运行时必须支持 `KHR_texture_basisu` 转码。
5. **无 Blender 近似 LOD**：`python gltf/generate_lod.py tank.glb --category hero`。整文件统一比例简化，不建对象级 LOD 组；hero 资产仍用 `blender/lod_generator.py`。
6. **模式 C 深度优化（需 Blender）**：只有 UV 重展、法线修复/重算、高低模烘焙、PBR 材质重建、语义化对象级 LOD 才导入 Blender：`bpy.ops.import_scene.gltf(filepath=...)`，保留原始 GLB，并对比往返前后的节点名、层级、材质槽与 UV。
7. **模式 D Cocos 评估**：用 `inspect_glb.py` 报告结合 `cocos/performance_acceptance.md` 在 Cocos Creator 3.8.4+ 与真机验收；不设通用预算阈值，不默认合并 Mesh/压平层级。
8. **收尾**：`./gltf/validate_glb.sh <out.glb>` 通过；不覆盖原始 GLB；`--geometry cleanup` 之外的模式都会引入扩展，未在目标 Cocos 版本验证前不要作为默认产物。

## 禁止事项

- 不得默认对所有资产执行高比例 Decimate。
- 不得未经确认合并所有 Mesh。
- 不得将所有贴图统一压缩为低质量 ETC1S。
- 不得假设 Cocos 支持任意 glTF 扩展；不得把带 `KHR_texture_basisu`、`EXT_meshopt_compression`、`KHR_mesh_quantization` 的 GLB 交付给 Cocos Creator 3.8.x（已实测不支持）。
- 不得覆盖唯一源 `.blend`、源贴图或源 GLB。
- 不得仅凭文件体积变小就宣称性能优化成功。

## 报告输出

每次任务生成 JSON 报告，至少包含输入文件、Blender 版本、处理参数、对象统计、警告、输出文件和人工验收事项。
