# 现有 GLB 优化指南（无需 Blender 的快速通道 + Blender 深度通道）

适用对象：AI 生成、下载或上游交付的 `.glb`，手上不一定有 `.blend` 源文件。
目标：在不破坏写实外观和游戏逻辑（命名节点、炮塔/炮口枢轴、材质槽）的前提下，做可验证的体积/显存/性能优化。

> **Cocos Creator 3.8.8 实测结论（2026-12-25）**：对 Cocos 目标，只交付**无扩展的标准 GLB（PNG/JPEG 贴图）**，即默认 `optimize_glb.sh` 清理模式。`KHR_texture_basisu`、`EXT_meshopt_compression`、`KHR_mesh_quantization` 在本机 Cocos Creator 3.8.8 工程中**未能导入或仅告警不支持**，详见 §2.5。KTX2/meshopt 产物仅供已验证支持这些扩展的其他运行时使用。

## 0. 先纠正几个常见误解（核验结果）

| 说法 | 核验结论 |
|---|---|
| "`compress_ktx2.sh` 依赖旧版 `toktx`，需要升级" | **已过时**。本仓库上一轮已重写为双路径：优先 `ktx create`（v5），回退 `toktx`（4.x）。见 `gltf/KTX_CLI_COMPAT.md`。 |
| "现有工具包共 19 个文件" | 原始版本是 19 个；加入 `.gitignore`、`.gitattributes`、`gltf/KTX_CLI_COMPAT.md` 后为 22 个，本指南新增后更多。 |
| "LOD 自动生成必须用 Blender" | **不准确**。无 Blender 也能做近似 LOD：`gltfpack -si`（本仓 `gltf/generate_lod.py`）或 `gltf-transform simplify`。但它们是**整文件统一比例**的几何简化，不建 `Tank_LOD1` 这类对象级 LOD 组、不按类别区分；hero 资产仍应用 `blender/lod_generator.py`。 |
| "`optimize_glb.sh` 可以直接优化 GLB" | 能力有限制：旧版脚本硬性要求同时安装 `gltf-transform` **和** `gltfpack`，且默认 `gltfpack -cc` 会引入 `EXT_meshopt_compression` + `KHR_mesh_quantization`，与 README "默认产出兼容 GLB" 策略冲突。已重写（见下）。 |
| "纹理优化不需要 Blender 就能 KTX2" | 成立，但**不是零依赖**：`gltf-transform`（4.5.x 实测）的 `etc1s`/`uastc` 子命令内部 `spawn("ktx", ["create", ...])`，仍需 **KTX-Software ≥ 4.4 的 `ktx` CLI**（旧 `toktx` 不够）。其 `optimize --texture-compress ktx2` 默认还会把贴图压到 2048 并 flatten/join/simplify。 |
| "法线烘焙需要 Blender" | 在本工具包内成立（`blender/texture_baker.py`）；严格说烘焙是独立工序，也可用 Substance/xNormal 等，但不在本仓范围。UV 重展、法线修复、PBR 材质重建需要 Blender 或同类 DCC 工具。 |
| "gltfpack 可做 KTX2/`-tc`" | 取决于构建：**npm 的 gltfpack 是 Node 构建，明确报 `built without BasisU support`**（已实测）；只有 meshoptimizer 官方原生二进制支持 `-tc/-tu`。本仓纹理路径因此走 `gltf-transform` + `ktx`。 |
| "`gltf-transform optimize` 一把梭" | 对写实资产**危险**：4.5.1 默认 `flatten=true`、`join=true`、`simplify=true`、`texture-size=2048`、`palette=true`，会压平节点层级、合并网格、轻微减面并缩小贴图。本仓脚本改为显式分步命令，不用 `optimize` 默认值。 |

## 1. 能力矩阵：哪些不用 Blender，哪些必须用

| 操作 | 无需 Blender | 依赖工具 | 本仓入口 | 备注 |
|---|---|---|---|---|
| 结构与预算分析（三角面、Draw Call 估算、贴图/显存估算、实例化候选、警告） | ✅ | Python 3.8+（仅标准库） | `gltf/inspect_glb.py` | 也可读 `gltf-transform inspect`，但本脚本无 Node/Python 三方依赖 |
| 清理未引用资源、去重（材质/网格/贴图/访问器） | ✅ | `gltf-transform` | `gltf/optimize_glb.sh`（默认） | 不新增扩展的"安全清理"，Cocos Creator 3.8.8 实测可导入 |
| 顶点量化 / Meshopt 压缩 / 近似减面 | ✅ | `gltfpack`（原生构建） | `gltf/optimize_geometry.sh` | 引入 `KHR_mesh_quantization`（`-cc` 再加 `EXT_meshopt_compression`）；`-kn -km -ke` 保留命名节点/材质/extras。**Cocos Creator 3.8.8 不支持** |
| 近似 LOD 副本 | ✅ | `gltfpack` | `gltf/generate_lod.py` | 整文件比例简化，非对象级 LOD 组、非引擎内切换；默认 `-noq` 不引入扩展 |
| 贴图缩放、PNG/JPEG → KTX2（ETC1S/UASTC）并写入 `KHR_texture_basisu` | ✅ | `gltf-transform` + KTX-Software `ktx` ≥4.4 | `gltf/optimize_textures.sh` | 混合模式按材质槽：normal/occlusion/metallicRoughness → UASTC，其余 → ETC1S。**Cocos Creator 3.8.8 不支持** |
| glTF 规范校验 | ✅ | `gltf-transform validate` 或 `gltf_validator` | `gltf/validate_glb.sh` | 叠加 `inspect_glb.py` 结构与可移植性警告 |
| 单张贴图独立转 KTX2（接入前预处理/对比） | ✅ | `ktx` 或 `toktx` | `gltf/compress_ktx2.sh` | 双路径兼容 |
| UV 重新展开、法线修复/重算、高低模烘焙、PBR 材质重建、语义化对象级 LOD 与命名 | ❌ 需 Blender | Blender 4.x | `blender/*.py` | 先 `bpy.ops.import_scene.gltf` 导入现有 GLB，保存原始 GLB 后再导出 |
| Cocos 真机性能验收 | ❌ | Cocos Creator 3.8.4+ / 真机 | `cocos/INTEGRATION.md`、`cocos/performance_acceptance.md` | 文件变小 ≠ 帧率/显存一定变好 |

## 2. 四种模式 → 本仓命令

配置文件：`config/glb_optimization_profiles.json`（模式、默认参数、工具要求、已知限制）。

### 模式 A：快速安全清理（无 Blender，默认无新扩展）

```bash
./gltf/inspect_glb.py tank.glb --output reports/tank_before.json
./gltf/optimize_glb.sh tank.glb tank_clean.glb
./gltf/validate_glb.sh tank_clean.glb --report reports/tank_after.json
```

执行：`gltf-transform prune --keep-leaves true --keep-solid-textures true` → `dedup`。
- `--keep-leaves true`：保留命名空节点（炮塔/炮口/挂点枢轴）。实测默认 prune 会删掉空的命名节点，必须显式保留。
- `--keep-solid-textures true`：避免把纯色贴图改写成材质 factor（保守起见）。
- 不新增扩展、不改变几何与贴图，风险最低。**这是 Cocos Creator 3.8.8 下唯一实测可导入的优化产物。**

### 模式 A+：几何压缩（需要运行时支持扩展）

```bash
# 量化 + EXT_meshopt_compression（体积最小）
./gltf/optimize_geometry.sh tank.glb tank_meshopt.glb
# 仅 KHR_mesh_quantization
./gltf/optimize_geometry.sh tank.glb tank_quant.glb --mode quantize
# 或经统一入口
./gltf/optimize_glb.sh tank.glb tank_meshopt.glb --geometry meshopt --report-dir reports
```

实测注意：`gltfpack` 在量化/Meshopt 模式下会**把网格拆到一个新的未命名子节点**并挂到原命名节点下（`Hull → 未命名 mesh 节点`），命名节点、命名材质、extras 保留；依赖 "网格直接挂在命名节点上" 的脚本需回归测试。

> **Cocos Creator 3.8.8**：`EXT_meshopt_compression` GLB 导入失败；仅 `KHR_mesh_quantization` 也会告警不支持。不要在 Cocos 3.8.x 交付这两种产物。

### 模式 B：纹理优化（无 Blender）

```bash
./gltf/optimize_textures.sh tank.glb tank_ktx2.glb --max-size 1024
# 等价于 optimize_glb.sh tank.glb tank_ktx2.glb --textures mixed --max-size 1024
```

流程（`--mode mixed` 默认，对应 `config/texture_profiles.json` 策略）：
1. `gltf-transform resize --width N --height N`（仅 PNG/JPEG；已有 KTX2 会跳过；`--max-size 0` 不缩放）
2. `gltf-transform uastc --level 3 --zstd 18 --slots "{normalTexture,occlusionTexture,metallicRoughnessTexture}"`
3. `gltf-transform etc1s --quality 255 --compression 5`（第二遍只处理仍为 PNG/JPEG 的贴图，已转 KTX2 的自动跳过）

其他模式：`--mode etc1s` / `--mode uastc` 全部贴图走单一编码；可用 `--pattern`（按贴图名/URI）与 `--slots`（单编码模式）筛选。
输出会声明 `KHR_texture_basisu`；**运行时必须支持 KTX2/Basis 转码**，否则用兼容 GLB。

> **Cocos Creator 3.8.8**：不支持 `KHR_texture_basisu`，内嵌 KTX2 图片解码失败（`Unknown image type`）。Cocos 目标的贴图压缩请交给 Cocos 构建面板的纹理压缩能力，不要先转 KTX2。

### 模式 C：深度优化（需要 Blender）

现有 GLB → Blender 导入 → 检查/修复 → LOD/烘焙 → 导出 → 模式 A/B 后处理：

```python
import bpy
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=r"D:\3D-Projects\models\tank.glb")
```

然后用 `blender/mesh_analyzer.py`、`material_checker.py`、`uv_checker.py`、`lod_generator.py`、`texture_baker.py`、`glb_exporter.py`。
注意：往返 Blender 可能丢失/改写 `EXT_meshopt_compression`、`KHR_texture_basisu`、GPU instancing、自定义 extras/特殊节点结构；**原始 GLB 必须保留**，并对比导入导出差异（节点名、层级、材质槽、UV）。

### 模式 D：Cocos 性能评估（只读分析）

```bash
./gltf/inspect_glb.py tank.glb --output reports/tank_glb_report.json
```

报告包含：Draw Call 估算、实例化三角形/顶点、唯一网格统计、贴图槽位映射、每张贴图分辨率与编码字节、PNG/JPEG 估算显存（RGBA8，未含 mip）、KTX2 图片列表、重复贴图、实例化候选（同一网格被多个节点引用）、命名空节点、非 2 的幂贴图、缺失切线/UV/法线、外部资源 URI、扩展使用/强依赖。
结合 `cocos/performance_acceptance.md` 在 Cocos Creator 3.8.4+ 与真机验收；报告不做"通用预算"判定，避免一刀切阈值。

### 2.5 Cocos Creator 3.8.8 导入实测（2026-12-25）

方法：在运行中的 Cocos Creator 3.8.8 工程（`E:\projects\Rubiks_Cube`）临时放入 `assets/__wb_verify__/` 测试 GLB，通过 `asset-db` 刷新并导入；记录子资产导入结果与 `temp/logs/project.log`。测试后已删除该目录并刷新资产库，工程源码/场景/脚本未改动。

| 测试 GLB | 扩展（required） | Creator 3.8.8 结果 |
|---|---|---|
| `baseline_png.glb` | 无 | ✅ 全部导入：3 张内嵌 PNG（`gltf-embeded-image` 产出 `.png`）、贴图、材质、网格、prefab |
| `cleaned_png.glb`（默认 `optimize_glb.sh`） | 无 | ✅ 导入成功：2 张内嵌 PNG、贴图、材质、网格、prefab |
| `ktx2_mixed.glb`（`optimize_textures.sh` 产物） | `KHR_texture_basisu` | ❌ 警告 `未支持的 GLTF 扩展：KHR_texture_basisu`；3 张内嵌图 `Importer exec failed / Unknown image type`，`imported=false`；生成 `UnnamedTexture-*` 占位贴图，材质无有效贴图 |
| `meshopt_ktx2.glb`（组合流程产物，实际 required = `KHR_mesh_quantization` + `KHR_texture_basisu`） | 同上 + `KHR_mesh_quantization` | ❌ 两扩展均告警不支持；网格/prefab 可导入，但全部内嵌 KTX2 图片导入失败 |
| `quant_only.glb`（`--mode quantize`） | `KHR_mesh_quantization` | ⚠️ 警告 `未支持的 GLTF 扩展：KHR_mesh_quantization`；仅结构可导入，几何按未量化语义处理，不可交付 |
| `meshopt_only.glb`（`optimize_geometry.sh` 默认） | `EXT_meshopt_compression` + `KHR_mesh_quantization` | ❌ 整个 GLB 导入失败，无 prefab：`Start offset 1296 is outside the bounds of the bufferRange`（导入器不解码 meshopt bufferView） |
| `standalone.ktx2` | — | ❌ 仅作为通用 `cc.Asset`（importer `*`）导入，不是 `cc.Texture2D`，无法直接用于材质 |

结论：

1. Cocos Creator 3.8.8 的 glTF 导入器**不支持** `KHR_texture_basisu`、`EXT_meshopt_compression`、`KHR_mesh_quantization`。`gltf/KTX_CLI_COMPAT.md` 与 `gltf/optimize_textures.sh` 生成的 KTX2 产物在文件层面有效（`ktx validate --gltf-basisu` 通过），但**不能直接交给 Cocos 3.8.8**。
2. 对 Cocos 3.8.x 目标：交付标准 GLB（PNG/JPEG，`extensionsRequired` 为空）；贴图压缩使用 Cocos 构建面板按平台配置（ASTC/ETC2 等），不要用 KTX2 替换 GLB 内嵌贴图。
3. `inspect_glb.py` 现会在 `extensionsRequired` 命中上述扩展时给出 Cocos 3.8.8 不兼容警告；各脚本也在启用对应模式时打印警告 NOTE。

### 无 Blender 近似 LOD

```bash
python gltf/generate_lod.py tank.glb --category hero
# 自定义比例 / 输出目录
python gltf/generate_lod.py tank.glb --ratios 0.5,0.25,0.1 --output-dir lod
```

- 读取 `config/lod_profiles.json` 的比例；输出 `<stem>_LODN.glb` 与 `reports/<stem>_glb_lod_report.json`。
- 默认 `-noq`（不引入量化扩展），可选 `--quantize` / `--meshopt`；始终 `-kn -km -ke`。
- 局限：单一比例作用于整个文件、顶点/UV 接缝保持有限、不生成引擎内 LOD 切换配置。报告里已标注该警告。

## 3. 工具安装与版本（实测于 2026-12-25）

| 工具 | 验证版本 | 安装 | 本仓用到的命令 |
|---|---|---|---|
| Python | 3.13（仅标准库） | 系统/Blender 自带均可 | `inspect_glb.py`、`generate_lod.py` |
| gltf-transform | `@gltf-transform/cli` 4.5.1 | `npm install -g @gltf-transform/cli` | `prune`、`dedup`、`resize`、`etc1s`、`uastc`、`validate`、`inspect` |
| KTX-Software | 需 `ktx` ≥ 4.4（gltf-transform 4.5.1 硬编码检查 4.4.0）；5.x 参见 `KTX_CLI_COMPAT.md` | 官方发布包 | `ktx create`（由 gltf-transform 调用）；独立调用见 `compress_ktx2.sh` |
| gltfpack | 1.3（原生构建） | meshoptimizer releases | 仅几何：`-kn -km -ke -cc -si -se -slb -noq -r` |
| Cocos Creator | 3.8.8（本机 `C:\ProgramData\cocos\editors\Creator\3.8.8`） | Cocos Dashboard | 仅用于导入实测，不在构建链路内调用 |

KTX-Software 5.0.0-rc2 配合说明：`gltf-transform` 4.5.1 内部生成的是 `ktx create --format ... --encode uastc|basis-lz --uastc-quality --generate-mipmap --assign-tf --assign-primaries --zstd --no-endpoint-rdo --no-selector-rdo`，逐项核对 rc2 的 `ktx create` 文档均仍存在（`--encode uastc` 为已弃用别名，仍可用）。已于 2026-12-25 用真实 KTX-Software 5.0.0-rc2 跑通 `optimize_textures.sh`：`sample.glb` 经 `uastc`（normal 槽）+ `etc1s`（color 槽）生成 `KHR_texture_basisu`，`validate_glb.sh` 通过；提取内嵌 KTX2 后 `ktx validate --gltf-basisu` 全部通过，Base Color 为 ETC1S + SRGB/BT709、Normal 为 UASTC + LINEAR/UNSPECIFIED，mip 链完整。详见 `gltf/KTX_CLI_COMPAT.md` 的实测记录。

## 4. 验收清单

实测环境（2026-12-25，Windows x64）：Python 3.13、`@gltf-transform/cli` 4.5.1、gltfpack 1.3、KTX-Software 5.0.0-rc2；样本为合成 `sample.glb`（4 节点 / 双材质槽 / 3 张贴图含 1 张未使用）；Cocos 侧为 Creator 3.8.8 + `Rubiks_Cube` 工程临时隔离目录导入。

- [x] `inspect_glb.py` 改动前后报告均已生成，记录节点数、Draw Call 估算、三角面、贴图字节/显存估算、扩展变化
- [x] `validate_glb.sh`：`glTF spec validation passed`（默认清理、meshopt、KTX2 纹理混合流程的产物均通过）
- [x] 命名节点层级未被破坏：默认清理 / meshopt / KTX2 流程后命名空节点 `TurretPivot` 仍在
- [x] 默认清理不引入任何扩展（`extensionsUsed`/`extensionsRequired` 均为空）；几何/纹理流程所需的 `KHR_mesh_quantization`、`EXT_meshopt_compression`、`KHR_texture_basisu` 仅在使用对应选项时出现，并打印需目标运行时支持的 NOTE
- [x] KTX2 贴图色彩空间正确：Base Color = ETC1S + SRGB/BT709，Normal = UASTC + LINEAR/UNSPECIFIED（提取 GLB 内嵌 KTX2 经 `ktx validate --gltf-basisu` 校验通过，mip 链完整）
- [x] Cocos Creator 3.8.8 导入实测完成：默认清理（无扩展、PNG）导入成功；KTX2 / meshopt / quantize 变体失败或告警不支持（见 §2.5）
- [ ] 法线方向未翻转、无明显块状伪影（需在 Cocos / 引擎中目视确认；本次仅验证导入，未做渲染截图对比）
- [ ] 网格简化后炮管、履带、天线等细长件与薄片未断裂（需真实坦克资产验证，合成样本无法覆盖）
- [ ] Cocos 目标设备上 GPU 内存 / 首屏加载 / 帧时间实测不劣化（需真机；本机未执行）
- [x] 原始 GLB 未被覆盖（脚本均拒绝 `input == output`；输出已存在需 `--force`）
