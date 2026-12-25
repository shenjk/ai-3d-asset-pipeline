---
name: ai-3d-asset-pipeline
description: Blender 到 GLB 的写实 3D 资产分析、材质/UV 检查、LOD 生成、贴图烘焙和导出流程，以及现有 GLB 的免 Blender 优化（清理、按资产等级组合优化、标准几何/贴图优化、量化/Meshopt、KTX2、近似 LOD、normalize、校验）。默认 cocos-3.8.8 兼容 profile（无扩展、PNG/JPEG）；面向 Cocos Creator 3.8.4+、微信小游戏与 PC 的写实中型战场场景。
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

**Cocos Creator 3.8.8 实测**：导入器不支持 `KHR_texture_basisu`（内嵌 KTX2 报 `Unknown image type`，贴图变占位）、`EXT_meshopt_compression`（整个 GLB 导入失败）与 `KHR_mesh_quantization`（告警不支持）；独立 `.ktx2` 仅导入为通用 `cc.Asset`。**脚本默认走 `cocos-3.8.8` profile：产出无扩展、PNG/JPEG 贴图的标准 GLB**；需要扩展的模式必须显式 `--allow-extensions`（或 `--profile open`），且仅限已验证支持该扩展的运行时。贴图压缩交给 Cocos 构建面板。

1. **先分析**：`python gltf/inspect_glb.py tank.glb --profile cocos-3.8.8 --output reports/tank_before.json`（只读：Draw Call 估算、三角面、贴图与显存估算、命名空节点、实例化候选、扩展、`compatibility{profile, ok, issues}`）。
2. **模式 A 快速清理（默认）**：`./gltf/optimize_glb.sh tank.glb tank_clean.glb`。执行 `prune --keep-leaves true --keep-solid-textures true` + `dedup`，无扩展，保留命名空节点（炮塔/炮口枢轴）；贴图名由 `restore_texture_names.py` 回填。
   - **按资产等级一键优化（有损）**：已有 GLB 需要一次完成清理、几何和贴图预算时，调用 `./gltf/optimize_glb.sh tank.glb tank_hero.glb --tier hero --report-dir reports`。`hero` / `mid-prop` / `clutter` 分别使用顶点简化目标 `0.85` / `0.65` / `0.45` 与贴图边长上限 `2048` / `1024` / `512`；依次执行 cleanup、weld、standard simplify/reorder、standard 贴图处理，再校验 Cocos 3.8.8。可用 `--simplify`、`--max-size`、`--max-error`、`--lock-border`、`--jpeg-quality` 调整单次参数；要先预览时加 `--dry-run`。此路径不产生 glTF 扩展。未提供 `--tier` 时仍走上面的默认清理。
3. **标准几何/贴图（默认，无扩展，Cocos 3.8.8 可用）**：`./gltf/optimize_geometry.sh tank.glb tank_std.glb`（默认 `standard`：`reorder --target performance`，可选 `--weld`（opt-in，可能变大）与 `--simplify <ratio> --max-error <fraction> --lock-border`，`--ratio` 为顶点比例、`--error` 默认 0.001 网格半径比例）；`./gltf/optimize_textures.sh tank.glb tank_std_tex.glb [--max-size N] [--jpeg-quality 88]`（默认 `standard`：仅 OPAQUE 材质 BaseColor/Emissive 转 JPEG，Normal/ORM 保持 PNG；`alphaMode` 为 MASK/BLEND 时 BaseColor 保持 PNG）。或 `./gltf/optimize_glb.sh ... --geometry standard --textures standard`。默认门禁先检查输入是否兼容 `cocos-3.8.8`（不兼容先 `normalize_glb.sh`，否则 exit 2），standard 产物写出后再复核 profile。
4. **高级模式（仅限已验证支持扩展的运行时；Cocos 3.8.8 不可用，需 `--allow-extensions`）**：`optimize_geometry.sh ... --mode meshopt|quantize --allow-extensions`（`KHR_mesh_quantization` / `EXT_meshopt_compression`）；`optimize_textures.sh ... --mode mixed|etc1s|uastc --allow-extensions`（`KHR_texture_basisu`，需 KTX-Software `ktx` ≥ 4.4）；`generate_lod.py ... --quantize|--meshopt --allow-extensions`；`optimize_glb.sh ... --geometry meshopt|quantize --textures mixed|etc1s|uastc --allow-extensions`。默认 profile 下这些组合直接 exit 2（所有入口统一拦截，不静默产出扩展 GLB）。
5. **normalize（高级产物 → 标准 GLB）**：`./gltf/normalize_glb.sh old_adv.glb fixed_std.glb`。`ktxdecompress` → `dequantize` → `prune` → `dedup` → 自动 `validate_glb.sh --profile cocos-3.8.8`；检测到 `EXT_meshopt_compression` 直接报错（无法反解，回源重导）。
6. **无 Blender 近似 LOD**：`python gltf/generate_lod.py tank.glb --category hero`。默认 `-noq`（无扩展），输出 `<stem>_lodN.glb`（小写）；整文件统一比例简化，不建对象级 LOD 组；hero 资产仍用 `blender/lod_generator.py`。`--quantize` / `--meshopt` 需 `--allow-extensions`；输入先按 `cocos-3.8.8` profile 检查（不兼容先 `normalize_glb.sh`），输出逐个复核。
7. **模式 C 深度优化（需 Blender）**：只有 UV 重展、法线修复/重算、高低模烘焙、PBR 材质重建、语义化对象级 LOD（或反解 meshopt）才导入 Blender：`bpy.ops.import_scene.gltf(filepath=...)`，保留原始 GLB，并对比往返前后的节点名、层级、材质槽与 UV。`blender/glb_exporter.py` 默认应用修改器，`--no-apply-modifiers` 可关闭；`blender/lod_generator.py` 报告的 `vertices` / `polygons` 来自求值后网格（含实时修改器效果）。
8. **模式 D Cocos 评估**：用 `inspect_glb.py` 报告结合 `cocos/IMPORT_SETTINGS.md`（导入器选项）、`cocos/RUNTIME_OPTIMIZATION.md`（运行时优化）与 `cocos/performance_acceptance.md` 在 Cocos Creator 3.8.4+ 与真机验收；`config` 中的 `cocos_budget` 只是起点参考，不默认合并 Mesh/压平层级。
9. **收尾**：`./gltf/validate_glb.sh <out.glb> --profile cocos-3.8.8` 通过（`RESULT: OK (spec + profile cocos-3.8.8)`）；不覆盖原始 GLB；未在目标 Cocos 版本验证前不要用 `--allow-extensions` 交付扩展 GLB。

## 禁止事项

- 不得默认对所有资产执行高比例 Decimate。
- 不得未经确认合并所有 Mesh。
- 不得将所有贴图统一压缩为低质量 ETC1S。
- 不得假设 Cocos 支持任意 glTF 扩展；不得把带 `KHR_texture_basisu`、`EXT_meshopt_compression`、`KHR_mesh_quantization` 的 GLB 交付给 Cocos Creator 3.8.x（已实测不支持）；不得在未实测支持时用 `--allow-extensions` / `--profile open` 产出并交付扩展 GLB。
- 不得覆盖唯一源 `.blend`、源贴图或源 GLB。
- 不得仅凭文件体积变小就宣称性能优化成功。

## 报告输出

每次任务生成 JSON 报告，至少包含输入文件、Blender 版本、处理参数、对象统计、警告、输出文件和人工验收事项。
