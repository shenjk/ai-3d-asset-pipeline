# 现有 GLB 优化指南（无需 Blender 的快速通道 + Blender 深度通道）

适用对象：AI 生成、下载或上游交付的 `.glb`，手上不一定有 `.blend` 源文件。
目标：在不破坏写实外观和游戏逻辑（命名节点、炮塔/炮口枢轴、材质槽）的前提下，做可验证的体积/显存/性能优化。

> **Cocos 目标默认约束**：只交付**无扩展的标准 GLB（PNG/JPEG 贴图）**。脚本默认走 `cocos-3.8.8` profile：`optimize_geometry.sh` 默认 `standard`（gltf-transform，无扩展）、`optimize_textures.sh` 默认 `standard`（仅对不透明 BaseColor/Emissive 转 JPEG，Normal/ORM 保持 PNG）、`optimize_glb.sh` 默认 `--profile cocos-3.8.8`（拒绝引入扩展的模式）、`validate_glb.sh` 默认 `--profile cocos-3.8.8`（`extensionsRequired` 为空、`extensionsUsed` 白名单、图片仅 png/jpeg）。`KHR_texture_basisu`、`EXT_meshopt_compression`、`KHR_mesh_quantization` 在 Cocos Creator 3.8.8 不可用（§2.5），仅当目标运行时验证支持时加 `--allow-extensions`（或 `--profile open`）才产出。误用扩展的产物用 `gltf/normalize_glb.sh` 转回标准 GLB。门禁覆盖所有入口：`optimize_geometry.sh` / `optimize_textures.sh` / `generate_lod.py` 的扩展模式未加 `--allow-extensions` 一律 exit 2；默认 profile 下输入已有不兼容扩展时在改动前 exit 2 并提示先 normalize，standard 产物写出后再复核 profile（不通过 exit 1 并保留产物供诊断）。

## 0. 先纠正几个常见误解（核验结果）

| 说法 | 核验结论 |
|---|---|
| "`compress_ktx2.sh` 依赖旧版 `toktx`，需要升级" | **不成立**。本仓库为双路径：优先 `ktx create`（v5），回退 `toktx`（4.x）。见 `gltf/KTX_CLI_COMPAT.md`。 |
| "LOD 自动生成必须用 Blender" | **不准确**。无 Blender 也能做近似 LOD：`gltfpack -si`（`gltf/generate_lod.py`）或 `gltf-transform simplify`。但它们是**整文件统一比例**的几何简化，不建 `Tank_LOD1` 这类对象级 LOD 组、不按类别区分；hero 资产仍应用 `blender/lod_generator.py`。 |
| "`gltf-transform jpeg` 可以随手压贴图" | **危险**。`--formats "*"` 或默认槽位会把 **Normal / ORM 也压成 JPEG**（法线块状伪影、数据通道失真），并丢弃 alpha。`optimize_textures.sh --mode standard` 已限定 `--formats png --slots {baseColorTexture,emissiveTexture}`；且预检到 `alphaMode` 为 MASK/BLEND 时任一时，BaseColor 保持 PNG，只转 Emissive。 |
| "`weld` 一定减小体积" | **不成立**。`weld` 只合并位级完全相同的顶点；在合成样本上 5.6 KB → 9.35 KB。`optimize_geometry.sh` 的 `--weld` 为显式 opt-in，且放在 `--simplify` 之前（简化器受益于焊接后的拓扑）。 |
| "`optimize --texture-compress ktx2` 一把梭" | 对写实资产**危险**：gltf-transform 4.5.1 的 `optimize` 默认 `flatten=true`、`join=true`、`simplify=true`、`texture-size=2048`、`palette=true`，会压平节点层级、合并网格、轻微减面并缩小贴图。本仓脚本改为显式分步命令，不用 `optimize` 默认值。 |
| "`gltf-transform` 的 `simplify` 参数和 `gltfpack -si/-se` 一样" | **不一样**。`gltf-transform simplify --ratio` 是保留的**顶点**比例，`--error` 是网格半径的比例（默认 0.0001）；`gltfpack -si` 是**三角形**比例，`-se` 是网格尺寸的比例（默认 0.01）。脚本按模式使用各自默认：standard `0.001` / gltfpack `0.01`。 |
| "KTX2 放进 GLB 就能省显存" | 只在运行时**转码**成目标 GPU 格式后才省；在 Cocos 3.8.8 中直接不可用（见 §2.5）。JPEG 只降下载体积，不降 GPU 显存（2048² RGBA8 解码 ≈ 16 MiB）。 |
| "gltfpack 可做 KTX2/`-tc`" | 取决于构建：npm 的 gltfpack 是 Node 构建，明确报 `built without BasisU support`；只有 meshoptimizer 官方原生二进制支持。本仓纹理路径走 `gltf-transform` + `ktx`。 |

## 1. 能力矩阵：哪些不用 Blender，哪些必须用

| 操作 | 无需 Blender | 依赖工具 | 本仓入口 | 备注 |
|---|---|---|---|---|
| 结构与预算分析（三角面、Draw Call 估算、贴图/显存估算、实例化候选、profile 兼容性） | ✅ | Python 3.8+（仅标准库） | `gltf/inspect_glb.py [--profile cocos-3.8.8]` | 报告 `compatibility{profile, ok, issues}` |
| 清理未引用资源、去重、贴图名回填 | ✅ | `gltf-transform` + Python | `gltf/optimize_glb.sh`（默认） / `gltf/restore_texture_names.py` | 不新增扩展的"安全清理"；gltf-transform 会丢 `textures[].name`，脚本结束时按 `images[].name`/字节哈希从源 GLB 回填，避免 Cocos 出现 `UnnamedTexture-N` |
| 按资产等级组合清理、几何和贴图优化 | ✅ | `gltf-transform` + Python | `gltf/optimize_glb.sh --tier hero\|mid-prop\|clutter` | 有损一次处理预设；数值来自 `optimization_tiers`，无扩展并自动校验 Cocos profile |
| 几何标准优化（顶点重排 / 可选焊接 / 可选减面） | ✅ | `gltf-transform` | `gltf/optimize_geometry.sh`（默认 `standard`） | 不新增扩展；**Cocos 3.8.8 可用** |
| 顶点量化 / Meshopt 压缩 | ✅ | `gltfpack`（原生构建） | `gltf/optimize_geometry.sh --mode quantize\|meshopt` | 引入 `KHR_mesh_quantization`（`-cc` 再加 `EXT_meshopt_compression`）；**Cocos 3.8.8 不支持** |
| 贴图标准优化（缩放 / 不透明 BaseColor·Emissive → JPEG） | ✅ | `gltf-transform` | `gltf/optimize_textures.sh`（默认 `standard`） | 无扩展、PNG/JPEG；**Cocos 3.8.8 可用** |
| 贴图 → KTX2（ETC1S/UASTC，`KHR_texture_basisu`） | ✅ | `gltf-transform` + KTX-Software `ktx` ≥4.4 | `gltf/optimize_textures.sh --mode mixed\|etc1s\|uastc --allow-extensions` | **Cocos 3.8.8 不可用** |
| 高级产物 → 标准 GLB（KTX2→PNG、量化→float32） | ✅ | `gltf-transform` | `gltf/normalize_glb.sh` | 拒绝 `EXT_meshopt_compression`（无法反解）；末尾自动 profile 校验 |
| 近似 LOD 副本 | ✅ | `gltfpack` | `gltf/generate_lod.py` | 默认 `-noq`；输出 `<stem>_lodN.glb` |
| glTF 规范校验 + profile 卡关 | ✅ | `gltf-transform validate` 或 `gltf_validator` | `gltf/validate_glb.sh`（默认 `--profile cocos-3.8.8`） | 规范错或 profile 不通过均非零退出 |
| 单张贴图独立转 KTX2 | ✅ | `ktx` 或 `toktx` | `gltf/compress_ktx2.sh` | 双路径兼容 |
| UV 重展、法线修复/重算、高低模烘焙、PBR 材质重建、语义化对象级 LOD、反解 meshopt | ❌ 需 Blender | Blender 4.x | `blender/*.py` | 先 `bpy.ops.import_scene.gltf` 导入现有 GLB，保存原始 GLB 后再导出 |
| Cocos 真机性能验收 | ❌ | Cocos Creator 3.8.4+ / 真机 | `cocos/INTEGRATION.md`、`cocos/IMPORT_SETTINGS.md`、`cocos/RUNTIME_OPTIMIZATION.md`、`cocos/performance_acceptance.md` | 文件变小 ≠ 帧率/显存一定变好 |

## 2. 模式与命令

配置文件：`config/glb_optimization_profiles.json`（`optimization_tiers` 是一次性优化档位；`profiles`、`cocos_3_8_8`、`cocos_budget`、`modes`、工具要求和警告记录其余规则）。多级 LOD 参数仍单独放在 `config/lod_profiles.json`。

### 模式 A：快速安全清理（默认无新扩展）

```bash
./gltf/inspect_glb.py tank.glb --output reports/tank_before.json
./gltf/optimize_glb.sh tank.glb tank_clean.glb
./gltf/validate_glb.sh tank_clean.glb --report reports/tank_after.json
```

执行：`gltf-transform prune --keep-leaves true --keep-solid-textures true` → `dedup`。
- `--keep-leaves true`：保留命名空节点（炮塔/炮口/挂点枢轴）。默认 prune 会删掉空的命名节点，必须显式保留。
- `--keep-solid-textures true`：避免把纯色贴图改写成材质 factor。
- 不新增扩展、不改变几何与贴图，风险最低。

### 模式 A1：按资产等级一键优化（有损，Cocos 标准 GLB）

```bash
# Hero 资产：顶点简化目标 0.85，贴图边长上限 2048
./gltf/optimize_glb.sh tank.glb tank_hero.glb --tier hero --report-dir reports

# 先预览 mid-prop 档会执行的步骤，不创建产物
./gltf/optimize_glb.sh cover.glb cover_mid.glb --tier mid-prop --dry-run

# Clutter 档并覆盖本次参数
./gltf/optimize_glb.sh debris.glb debris_small.glb --tier clutter \
  --simplify 0.5 --max-size 384 --lock-border
```

`hero` / `mid-prop` / `clutter` 的默认简化目标分别为 `0.85` / `0.65` / `0.45`，贴图边长上限分别为 `2048` / `1024` / `512`。处理顺序为 cleanup（prune + dedup）→ weld → standard 几何 simplify + reorder → standard 贴图处理 → Cocos 3.8.8 校验。standard 贴图策略会保留 Normal / ORM PNG，并按 alpha 安全规则处理 BaseColor。可用 `--simplify`、`--max-size`、`--max-error`、`--lock-border`、`--jpeg-quality` 覆盖本次参数；`--textures none` 可跳过贴图步骤。tier 是有损的一次处理预设，不会生成多级 LOD，也不产生 KTX2、Meshopt 或量化扩展。`--profile open`、`--allow-extensions` 和扩展型几何/贴图模式不能与 tier 组合。加 `--report-dir` 时 before / after 报告都使用 `cocos-3.8.8` profile。

### 模式 A2：标准几何优化（默认 `standard`，无扩展）

```bash
# 仅顶点重排（默认）：对 GPU 顶点缓存友好
./gltf/optimize_geometry.sh tank.glb tank_std.glb
# 可选减面 + 锁边界；--weld 需显式开启
./gltf/optimize_geometry.sh tank.glb tank_std_lod.glb --simplify 0.5 --lock-border --weld
# 或经统一入口（已含 cleanup 时用 --geometry standard 替代 cleanup）
./gltf/optimize_glb.sh tank.glb tank_std.glb --geometry standard --textures standard --report-dir reports
```

流程：`weld`（可选）→ `simplify --ratio <ratio> --error <error> [--lock-border true]`（可选）→ `reorder --target performance`。
注意：`--ratio` 是顶点保留比例，`--error` 默认 `0.001`（网格半径比例）。减面为有损：检查轮廓、炮管/履带等细长件与阴影。不引入任何扩展，命名节点层级不变。
实测边界（§4.3）：平面着色 / UV 接缝拆分的硬表面网格在 `--lock-border` 下每个孤岛的边界都被锁住，`--simplify 0.5 / 0.2 / 0.1`（配 `--error 0.001 / 0.01 / 0.05`）可能得到同一结果（拓扑下限）；**不要去掉 `--lock-border`**——关掉后 `--simplify 0.1 --max-error 0.05` 会把整根开口炮管折叠消失。`--max-error` 建议 ≤ `0.005`。

### 模式 A+：几何压缩（需要运行时支持扩展）

```bash
# 量化 + EXT_meshopt_compression
./gltf/optimize_geometry.sh tank.glb tank_meshopt.glb --mode meshopt --allow-extensions
# 仅 KHR_mesh_quantization
./gltf/optimize_geometry.sh tank.glb tank_quant.glb --mode quantize --allow-extensions
# 经统一入口必须显式放行
./gltf/optimize_glb.sh tank.glb tank_meshopt.glb --geometry meshopt --allow-extensions
```

`gltfpack` 在量化/Meshopt 模式下会**把网格拆到新的未命名子节点**并挂到原命名节点下（`Hull → 未命名 mesh 节点`），命名节点、命名材质、extras 保留（`-kn -km -ke`）。
Cocos 3.8.8：`EXT_meshopt_compression` GLB 导入失败；仅 `KHR_mesh_quantization` 告警不支持。不要在 Cocos 3.8.x 交付这两种产物；未加 `--allow-extensions` 时脚本 exit 2，加 `--allow-extensions`（或 `optimize_glb.sh --profile open`）仅用于已验证支持扩展的运行时。

### 模式 B：纹理优化（无 Blender）

```bash
# 默认 standard：可缩小 + 不透明 BaseColor/Emissive 转 JPEG；Normal/ORM 保持 PNG
./gltf/optimize_textures.sh tank.glb tank_std.glb --max-size 1024 --jpeg-quality 88
# 等价：./gltf/optimize_glb.sh tank.glb tank_std.glb --textures standard --max-size 1024

# KTX2 路径（需 --allow-extensions；Cocos 3.8.8 不可用）
./gltf/optimize_textures.sh tank.glb tank_ktx2.glb --max-size 1024 --mode mixed --allow-extensions
```

standard 流程：
1. Python 预检 GLB：任一材质 `alphaMode` 为 `MASK`/`BLEND` → BaseColor 不转 JPEG，只转 Emissive；否则 `--slots {baseColorTexture,emissiveTexture}` 转 JPEG。
2. `gltf-transform resize --width N --height N`（`--max-size 0` 不缩放）。
3. `gltf-transform jpeg --formats png --slots ... --quality 88`。
normal/ORM/occlusion 槽不在槽位列表内，保持 PNG；若无可转换贴图则输出未改动副本并提示原因。

KTX2 流程（`--mode mixed`）：`resize`（可选）→ `uastc`（normal/occlusion/metallicRoughness 槽，`--level 3 --zstd 18`）→ `etc1s`（其余槽，`--quality 255 --compression 5`）。`etc1s`/`uastc` 单编码模式可用 `--pattern`/`--slots` 筛选。
未加 `--allow-extensions` 时脚本直接报错退出（exit 2）。

### 模式 B2：normalize（把旧的高级产物转回标准 GLB）

```bash
./gltf/normalize_glb.sh tank_advanced.glb tank_std.glb
```

`ktxdecompress`（KTX2→PNG）→ `dequantize`（量化→float32）→ `prune --keep-leaves true --keep-solid-textures true` → `dedup` → `validate_glb.sh --profile cocos-3.8.8`（失败则非零退出并保留输出供诊断；`--skip-validate` 可跳过）。
检测到 `EXT_meshopt_compression` 时直接报错（gltf-transform 无 meshopt 解压器）：回源重新导出。KTX2 与量化两类产物可转回标准 GLB；meshopt 产物会被拒绝。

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
./gltf/inspect_glb.py tank.glb --profile cocos-3.8.8 --output reports/tank_glb_report.json
```

报告包含：Draw Call 估算、实例化三角形/顶点、唯一网格统计、贴图槽位映射、每张贴图分辨率与编码字节、PNG/JPEG 估算显存（RGBA8，未含 mip）、KTX2 图片列表、重复贴图、实例化候选、命名空节点、非 2 的幂贴图、缺失切线/UV/法线、外部资源 URI、扩展使用/强依赖，以及 `compatibility`（`profile`、`ok`、`issues`；`--strict-profile` 不通过时 exit 3）。
结合 `cocos/performance_acceptance.md` 与 `cocos/RUNTIME_OPTIMIZATION.md` 在 Cocos Creator 3.8.4+ 与真机验收；`config/glb_optimization_profiles.json` 的 `cocos_budget` 只作起点参考，不是实测阈值。

### 2.5 Cocos Creator 3.8.x 兼容范围

| GLB / 资源 | Cocos Creator 3.8.8 导入结果 |
|---|---|
| 标准 GLB（PNG/JPEG 内嵌贴图，无扩展） | ✅ 完整导入：prefab / mesh / material / ImageAsset（`.png`/`.jpg`）/ Texture2D |
| `KHR_texture_basisu`（内嵌 KTX2） | ❌ 警告 `未支持的 GLTF 扩展：KHR_texture_basisu`；内嵌图 `Unknown image type`、`imported=false`，贴图成 `UnnamedTexture-*` 占位 |
| `EXT_meshopt_compression` | ❌ 整个 GLB 导入失败（`Start offset ... is outside the bounds of the bufferRange`），无 prefab |
| `KHR_mesh_quantization` | ⚠️ 警告 `未支持的 GLTF 扩展：KHR_mesh_quantization`，不可交付 |
| 独立 `.ktx2` | ❌ 仅导入为通用 `cc.Asset`，不是 `cc.Texture2D` |

- 对 Cocos 3.8.x 只交付无扩展标准 GLB；贴图压缩用 Cocos 构建面板按平台配置（ASTC/ETC2 等）。
- 3.8.8 导入器支持的扩展白名单：`KHR_lights_punctual`、`KHR_materials_pbrSpecularGlossiness`、`KHR_materials_unlit`、`KHR_texture_transform`、`CESIUM_RTC`、`WEB3D_quantized_attributes`。
- `validate_glb.sh` 默认 profile 把上述三种扩展产物判 FAILED（exit 1）；`normalize_glb.sh` 可把 KTX2 / 量化产物转回标准 GLB（meshopt 除外）。
- 导入器选项（`meshOptimize`/`meshCompress`/`meshSimplify`/`meshCluster`/`lods`）见 `cocos/IMPORT_SETTINGS.md`；运行时策略见 `cocos/RUNTIME_OPTIMIZATION.md`。

### 无 Blender 近似 LOD

```bash
python gltf/generate_lod.py tank.glb --category hero
python gltf/generate_lod.py tank.glb --ratios 0.5,0.25,0.1 --output-dir lod
```

- 读取 `config/lod_profiles.json` 的比例；输出 `<stem>_lodN.glb`（小写）与 `reports/<stem>_glb_lod_report.json`。
- 默认 `-noq`（不引入量化扩展），可选 `--quantize` / `--meshopt`（Cocos 3.8.8 不可用；未带 `--allow-extensions` 时 exit 2）；始终 `-kn -km -ke`。默认先检查输入 `cocos-3.8.8` 兼容性（不兼容则提示 `normalize_glb.sh`），输出逐个复核，不通过则删除该 LOD 并 exit 1。
- `config/lod_profiles.json` 中 `cocos_3_8_8` / `cocos_budget` 为元数据块（不是比例列表）；误用作 `--category` 会明确报错并列出可用的比例类别。
- 局限：单一比例作用于整个文件、顶点/UV 接缝保持有限、不生成引擎内 LOD 切换配置。报告里已标注该警告。

## 3. 工具安装与版本

| 工具 | 已验证版本 | 安装 | 本仓用到的命令 |
|---|---|---|---|
| Python | 3.13（仅标准库） | 系统/Blender 自带均可 | `inspect_glb.py`、`generate_lod.py` |
| gltf-transform | `@gltf-transform/cli` 4.5.1 | `npm install -g @gltf-transform/cli` | `prune`、`dedup`、`resize`、`etc1s`、`uastc`、`validate`、`inspect`、`reorder`、`simplify`、`weld`、`jpeg`、`ktxdecompress`、`dequantize` |
| KTX-Software | 需 `ktx` ≥ 4.4（gltf-transform 硬编码检查 4.4.0）；5.x 见 `KTX_CLI_COMPAT.md` | 官方发布包 | `ktx create`（由 gltf-transform 调用）；独立调用见 `compress_ktx2.sh` |
| gltfpack | 1.3（原生构建） | meshoptimizer releases | 仅几何：`-kn -km -ke -cc -si -se -slb -noq -r` |
| Cocos Creator | 3.8.8 | Cocos Dashboard | 仅用于导入实测，不在构建链路内调用 |

KTX-Software 5.x：`gltf-transform` 4.5.1 内部生成 `ktx create --format ... --encode uastc|basis-lz --uastc-quality --generate-mipmap --assign-tf --assign-primaries --zstd ...`。`optimize_textures.sh --mode mixed --allow-extensions` 在 5.0.0-rc2 与 4.4.2 均跑通；内嵌 KTX2 提取后 `ktx validate --gltf-basisu` 通过（Base Color = ETC1S + SRGB/BT709，Normal = UASTC + LINEAR/UNSPECIFIED，mip 完整）。差异见 `gltf/KTX_CLI_COMPAT.md`。

## 4. 已知限制与实测结论

### 4.1 管线

- 默认路径（cleanup / standard 几何 / standard 贴图 / normalize）输出无扩展、PNG/JPEG，`validate_glb.sh` 返回 `RESULT: OK (spec + profile cocos-3.8.8)`；带 KTX2 / 量化 / meshopt 的输入在默认 profile 下判 FAILED（exit 1）。
- `optimize_glb.sh`、`optimize_geometry.sh`、`optimize_textures.sh`、`generate_lod.py` 在默认 profile 下均拒绝引入扩展的模式（exit 2），要求 `--allow-extensions`（`optimize_glb.sh` 也可用 `--profile open`，其 `--report-dir` 报告改按 `--profile none` 输出）。未放行扩展时，输入不兼容会在改动前 exit 2 并提示 `normalize_glb.sh`；standard 产物写出后复核不通过则 exit 1 并保留产物。
- `normalize_glb.sh`：KTX2 → PNG、量化 → float32 通过；`EXT_meshopt_compression` 直接拒绝（exit 1）。
- 贴图名：gltf-transform 会丢 `textures[].name`，`restore_texture_names.py` 按 `images[].name` / 字节哈希从源 GLB 回填（优化脚本结束时自动调用）。
- `alphaMode` 为 MASK/BLEND 时 BaseColor 保持 PNG，仅转 Emissive；无可转换贴图时输出未改动副本并提示。
- 所有脚本拒绝 `input == output`；输出已存在需 `--force`。

### 4.2 贴图（standard）

- Normal 与 ORM 保持 PNG，且与源**逐字节相同**（sha256 不变，standard 模式只动 BaseColor/Emissive），切线空间法线方向不会被改变。
- BaseColor JPEG q88：贴图 PSNR ≈ 38.1 dB / SSIM ≈ 0.97；同机位渲染整机 PSNR ≈ 57.3 dB / SSIM ≈ 0.9997，特写 ≈ 49.3 dB / 0.997；差异只落在文字/焊缝边缘，10× 差值图无 8×8 宏块。
- JPEG 只降下载体积（1024² BaseColor 约 -64%），不降 GPU 显存（仍按 1024² RGBA8 解码，4 MiB/张）。

### 4.3 几何简化（`--simplify` + `--lock-border`）

- 合成硬表面资产 0.5 比例：1656 → 1184 三角形，连通块 91 → 91，各部件包围盒漂移 0，退化三角形 0；炮管 288→48、炮口 144→92、天线 168→44、负重轮 80→76、侧裙 12→11；细长件未断裂，轮廓 IoU 0.9977（侧视）/ 0.9997（整机）。
- **拓扑下限**：平面着色 + UV 接缝拆分使每个小块成为孤岛，`--lock-border` 锁住所有孤岛边界，`--simplify 0.5 / 0.2 / 0.1` 可能停在同一个结果。要更低面数需先在 Blender 焊接/合并材质，或改用 `gltfpack -si`。
- **不要去掉 `--lock-border`**：无锁边 + `--simplify 0.1 --max-error 0.05` 会把整根开口炮管折叠消失（总包围盒不变，只有连通块数 91→90 能暴露）。`--max-error` 建议 ≤ 0.005；减面后应对比连通块 / 部件数量，不只看 bbox。
- `--weld` 只合并位级相同顶点，不保证体积变小（样本上 5.6 → 9.35 KB），保持 opt-in。

### 4.4 未验证

- 真机 GPU 内存 / 首屏加载 / 帧时间（需按 `cocos/performance_acceptance.md` 在目标设备实测；`config/glb_optimization_profiles.json` 的 `cocos_budget` 为起点参考、非实测值）。
- 以上数字来自合成资产与软件光栅渲染；真实写实资产（共享平滑法线、多重 UV、骨骼、实例）的减面表现与 JPEG 观感需用真实资产复跑同一流程（原始/产物同机位渲染 + 差值图）。
