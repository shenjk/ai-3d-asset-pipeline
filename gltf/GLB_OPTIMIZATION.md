# 现有 GLB 优化指南（无需 Blender 的快速通道 + Blender 深度通道）

适用对象：AI 生成、下载或上游交付的 `.glb`，手上不一定有 `.blend` 源文件。
目标：在不破坏写实外观和游戏逻辑（命名节点、炮塔/炮口枢轴、材质槽）的前提下，做可验证的体积/显存/性能优化。

> **Cocos Creator 3.8.8 实测结论（2026-12-25）**：对 Cocos 目标，只交付**无扩展的标准 GLB（PNG/JPEG 贴图）**。自本轮起所有脚本默认走 `cocos-3.8.8` profile：`optimize_geometry.sh` 默认 `standard`（gltf-transform，无扩展）、`optimize_textures.sh` 默认 `standard`（仅对不透明 BaseColor/Emissive 转 JPEG，Normal/ORM 保持 PNG）、`optimize_glb.sh` 默认 `--profile cocos-3.8.8`（拒绝引入扩展的模式）、`validate_glb.sh` 默认 `--profile cocos-3.8.8`（`extensionsRequired` 为空、`extensionsUsed` 白名单、图片仅 png/jpeg）。`KHR_texture_basisu`、`EXT_meshopt_compression`、`KHR_mesh_quantization` 在本机 Creator 3.8.8 导入失败或告警不支持（§2.5），仅当目标运行时明确验证支持时加 `--allow-extensions` 才产出。误用扩展的旧产物用 `gltf/normalize_glb.sh` 转回标准 GLB。

## 0. 先纠正几个常见误解（核验结果）

| 说法 | 核验结论 |
|---|---|
| "`compress_ktx2.sh` 依赖旧版 `toktx`，需要升级" | **已过时**。本仓库已重写为双路径：优先 `ktx create`（v5），回退 `toktx`（4.x）。见 `gltf/KTX_CLI_COMPAT.md`。 |
| "LOD 自动生成必须用 Blender" | **不准确**。无 Blender 也能做近似 LOD：`gltfpack -si`（`gltf/generate_lod.py`）或 `gltf-transform simplify`。但它们是**整文件统一比例**的几何简化，不建 `Tank_LOD1` 这类对象级 LOD 组、不按类别区分；hero 资产仍应用 `blender/lod_generator.py`。 |
| "`gltf-transform jpeg` 可以随手压贴图" | **危险**。`--formats "*"` 或默认槽位会把 **Normal / ORM 也压成 JPEG**（法线块状伪影、数据通道失真），并丢弃 alpha。`optimize_textures.sh --mode standard` 已限定 `--formats png --slots {baseColorTexture,emissiveTexture}`；且预检到 `alphaMode` 为 MASK/BLEND 时任一时，BaseColor 保持 PNG，只转 Emissive。 |
| "`weld` 一定减小体积" | **不成立**。`weld` 只合并位级完全相同的顶点；在合成样本上 5.6 KB → 9.35 KB。`optimize_geometry.sh` 的 `--weld` 为显式 opt-in，且放在 `--simplify` 之前（简化器受益于焊接后的拓扑）。 |
| "`optimize --texture-compress ktx2` 一把梭" | 对写实资产**危险**：4.5.1 默认 `flatten=true`、`join=true`、`simplify=true`、`texture-size=2048`、`palette=true`，会压平节点层级、合并网格、轻微减面并缩小贴图。本仓脚本改为显式分步命令，不用 `optimize` 默认值。 |
| "`gltf-transform` 的 `simplify` 参数和 `gltfpack -si/-se` 一样" | **不一样**。`gltf-transform simplify --ratio` 是保留的**顶点**比例，`--error` 是网格半径的比例（默认 0.0001）；`gltfpack -si` 是**三角形**比例，`-se` 是网格尺寸的比例（默认 0.01）。脚本按模式使用各自默认：standard `0.001` / gltfpack `0.01`。 |
| "KTX2 放进 GLB 就能省显存" | 只在运行时**转码**成目标 GPU 格式后才省；在 Cocos 3.8.8 中直接不可用（见 §2.5）。JPEG 只降下载体积，不降 GPU 显存（2048² RGBA8 解码 ≈ 16 MiB）。 |
| "gltfpack 可做 KTX2/`-tc`" | 取决于构建：npm 的 gltfpack 是 Node 构建，明确报 `built without BasisU support`；只有 meshoptimizer 官方原生二进制支持。本仓纹理路径走 `gltf-transform` + `ktx`。 |

## 1. 能力矩阵：哪些不用 Blender，哪些必须用

| 操作 | 无需 Blender | 依赖工具 | 本仓入口 | 备注 |
|---|---|---|---|---|
| 结构与预算分析（三角面、Draw Call 估算、贴图/显存估算、实例化候选、profile 兼容性） | ✅ | Python 3.8+（仅标准库） | `gltf/inspect_glb.py [--profile cocos-3.8.8]` | 报告 `compatibility{profile, ok, issues}` |
| 清理未引用资源、去重、贴图名回填 | ✅ | `gltf-transform` + Python | `gltf/optimize_glb.sh`（默认） / `gltf/restore_texture_names.py` | 不新增扩展的"安全清理"；gltf-transform 会丢 `textures[].name`，脚本结束时按 `images[].name`/字节哈希从源 GLB 回填，避免 Cocos 出现 `UnnamedTexture-N` |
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

配置文件：`config/glb_optimization_profiles.json`（`profiles`、`cocos_3_8_8`、`cocos_budget`、`modes`、工具要求、警告）。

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
实测边界（§5.3）：平面着色 / UV 接缝拆分的硬表面网格在 `--lock-border` 下每个孤岛的边界都被锁住，`--simplify 0.5 / 0.2 / 0.1`（配 `--error 0.001 / 0.01 / 0.05`）得到同一结果（拓扑下限）；**不要去掉 `--lock-border`**——关掉后 `--simplify 0.1 --max-error 0.05` 会把整根开口炮管折叠消失。`--max-error` 建议 ≤ `0.005`。

### 模式 A+：几何压缩（需要运行时支持扩展）

```bash
# 量化 + EXT_meshopt_compression
./gltf/optimize_geometry.sh tank.glb tank_meshopt.glb --mode meshopt
# 仅 KHR_mesh_quantization
./gltf/optimize_geometry.sh tank.glb tank_quant.glb --mode quantize
# 经统一入口必须显式放行
./gltf/optimize_glb.sh tank.glb tank_meshopt.glb --geometry meshopt --allow-extensions
```

`gltfpack` 在量化/Meshopt 模式下会**把网格拆到新的未命名子节点**并挂到原命名节点下（`Hull → 未命名 mesh 节点`），命名节点、命名材质、extras 保留（`-kn -km -ke`）。
Cocos 3.8.8：`EXT_meshopt_compression` GLB 导入失败；仅 `KHR_mesh_quantization` 告警不支持。不要在 Cocos 3.8.x 交付这两种产物（可用 `--profile open` 绕开 profile 拦截）。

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
检测到 `EXT_meshopt_compression` 时直接报错（gltf-transform 无 meshopt 解压器）：回源重新导出。把 `out_meshopt.glb`/`out_quant.glb`/`real_tex.glb` 三类样本转成标准 GLB 均实测通过（`_quant` 经 `dequantize`、`_tex` 经 `ktxdecompress`；`_meshopt` 被拒绝）。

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

### 2.5 Cocos Creator 3.8.8 导入实测（2026-12-25）

方法：在运行中的 Cocos Creator 3.8.8 工程（`E:\projects\Rubiks_Cube`）临时放入 `assets/__wb_verify__/` 测试 GLB，通过 `asset-db` 刷新并导入；记录子资产导入结果与 `temp/logs/project.log`。测试后已删除该目录并刷新资产库，工程源码/场景/脚本未改动。

| 测试 GLB | 扩展（required） | Creator 3.8.8 结果 |
|---|---|---|
| `baseline_png.glb` | 无 | ✅ 全部导入：内嵌 PNG → `gltf-embeded-image` 产出 `.png`、贴图、材质、网格、prefab |
| `cleaned_png.glb`（默认 `optimize_glb.sh`） | 无 | ✅ 导入成功 |
| `ktx2_mixed.glb`（`optimize_textures.sh` KTX2 产物） | `KHR_texture_basisu` | ❌ 警告 `未支持的 GLTF 扩展：KHR_texture_basisu`；内嵌图 `Importer exec failed / Unknown image type`，`imported=false`；生成 `UnnamedTexture-*` 占位贴图 |
| `meshopt_ktx2.glb` | `KHR_mesh_quantization` + `KHR_texture_basisu` | ❌ 两扩展均告警不支持；全部内嵌 KTX2 图片导入失败 |
| `quant_only.glb`（`--mode quantize`） | `KHR_mesh_quantization` | ⚠️ 警告 `未支持的 GLTF 扩展：KHR_mesh_quantization`；仅结构可导入，不可交付 |
| `meshopt_only.glb`（`--mode meshopt`） | `EXT_meshopt_compression` + `KHR_mesh_quantization` | ❌ 整个 GLB 导入失败，无 prefab：`Start offset 1296 is outside the bounds of the bufferRange` |
| `standalone.ktx2` | — | ❌ 仅作为通用 `cc.Asset` 导入，不是 `cc.Texture2D` |

结论：

1. Cocos Creator 3.8.8 的 glTF 导入器**不支持** `KHR_texture_basisu`、`EXT_meshopt_compression`、`KHR_mesh_quantization`。这些产物在文件层面有效（`ktx validate --gltf-basisu` 通过），但**不能直接交给 Cocos 3.8.8**。
2. 对 Cocos 3.8.x 目标：交付标准 GLB（PNG/JPEG，`extensionsRequired` 为空）；贴图压缩使用 Cocos 构建面板按平台配置（ASTC/ETC2 等）。
3. `validate_glb.sh` 默认 `--profile cocos-3.8.8` 会把上述三种产物判为 FAILED（exit 1）；`normalize_glb.sh` 可把 KTX2 / 量化产物转回标准 GLB（meshopt 除外）。
4. 3.8.8 导入器自身支持的白名单（来自实测/schema）：`KHR_lights_punctual`、`KHR_materials_pbrSpecularGlossiness`、`KHR_materials_unlit`、`KHR_texture_transform`、`CESIUM_RTC`、`WEB3D_quantized_attributes`。导入器选项（`meshOptimize`/`meshCompress`/`meshSimplify`/`meshCluster`/`lods`）见 `cocos/IMPORT_SETTINGS.md`。

### 无 Blender 近似 LOD

```bash
python gltf/generate_lod.py tank.glb --category hero
python gltf/generate_lod.py tank.glb --ratios 0.5,0.25,0.1 --output-dir lod
```

- 读取 `config/lod_profiles.json` 的比例；输出 `<stem>_lodN.glb`（小写）与 `reports/<stem>_glb_lod_report.json`。
- 默认 `-noq`（不引入量化扩展），可选 `--quantize` / `--meshopt`（Cocos 3.8.8 不可用）；始终 `-kn -km -ke`。
- `config/lod_profiles.json` 中 `cocos_3_8_8` / `cocos_budget` 为元数据块（不是比例列表）；误用作 `--category` 会明确报错并列出可用的比例类别。
- 局限：单一比例作用于整个文件、顶点/UV 接缝保持有限、不生成引擎内 LOD 切换配置。报告里已标注该警告。

## 3. 工具安装与版本（实测于 2026-12-25）

| 工具 | 验证版本 | 安装 | 本仓用到的命令 |
|---|---|---|---|
| Python | 3.13（仅标准库） | 系统/Blender 自带均可 | `inspect_glb.py`、`generate_lod.py` |
| gltf-transform | `@gltf-transform/cli` 4.5.1 | `npm install -g @gltf-transform/cli` | `prune`、`dedup`、`resize`、`etc1s`、`uastc`、`validate`、`inspect`、`reorder`、`simplify`、`weld`、`jpeg`、`ktxdecompress`、`dequantize` |
| KTX-Software | 需 `ktx` ≥ 4.4（gltf-transform 硬编码检查 4.4.0）；5.x 见 `KTX_CLI_COMPAT.md` | 官方发布包 | `ktx create`（由 gltf-transform 调用）；独立调用见 `compress_ktx2.sh` |
| gltfpack | 1.3（原生构建） | meshoptimizer releases | 仅几何：`-kn -km -ke -cc -si -se -slb -noq -r` |
| Cocos Creator | 3.8.8（本机 `C:\ProgramData\cocos\editors\Creator\3.8.8`） | Cocos Dashboard | 仅用于导入实测，不在构建链路内调用 |

KTX-Software 5.0.0-rc2 配合说明：`gltf-transform` 4.5.1 内部生成 `ktx create --format ... --encode uastc|basis-lz --uastc-quality --generate-mipmap --assign-tf --assign-primaries --zstd ...`，逐项核对 rc2 文档均存在；2026-12-25 用真实 KTX 5.0.0-rc2 跑通 `optimize_textures.sh --mode mixed --allow-extensions`，提取内嵌 KTX2 后 `ktx validate --gltf-basisu` 全部通过（Base Color ETC1S+SRGB/BT709，Normal UASTC+LINEAR/UNSPECIFIED，mip 完整）。详见 `gltf/KTX_CLI_COMPAT.md`。

## 4. 验收清单

实测环境（2026-12-25，Windows x64）：Python 3.13、`@gltf-transform/cli` 4.5.1、gltfpack 1.3、KTX-Software 5.0.0-rc2；样本为合成 `sample.glb`（4 节点 / 双材质槽 / 3 张贴图含 1 张未使用）与 `real_tex.glb`、`out_meshopt.glb`、`out_quant.glb`；Cocos 侧为 Creator 3.8.8 + `Rubiks_Cube` 工程临时隔离目录导入。

- [x] `inspect_glb.py` 改动前后报告已生成（含 `--profile cocos-3.8.8` 的 `compatibility`：标准产物 OK；KTX2 产物 FAILED 并列出 3 条 issue）
- [x] `validate_glb.sh`：默认 `--profile cocos-3.8.8` 对 `standard` 清理/标准几何/标准贴图/normalize 产物输出 `RESULT: OK (spec + profile cocos-3.8.8)`；对 `real_tex.glb`（KTX2）返回 exit 1 并列出 profile issues
- [x] 默认路径不引入任何扩展：`optimize_glb.sh`（默认 / `--geometry standard --textures standard`）、`optimize_geometry.sh`（默认）、`optimize_textures.sh`（默认）输出 `extensionsUsed/Required` 为空
- [x] `optimize_glb.sh` 在 `cocos-3.8.8` profile 下拒绝 `--geometry quantize|meshopt` 与 `--textures mixed|etc1s|uastc`（exit 2），要求 `--allow-extensions`（或 `--profile open`）；`optimize_textures.sh` 非 standard 模式同样要求 `--allow-extensions`（exit 2）
- [x] 贴图标准模式：OPAQUE 材质 BaseColor/Emissive → JPEG，Normal/ORM 保持 PNG（报告验证 `color`/`unused`=jpeg、`normal`=png）；`alphaMode=BLEND` 样本下 BaseColor 保持 PNG、仅 Emissive 转 JPEG（构造 `sample_blend.glb` 实测 WARN 与输出）
- [x] 几何标准模式：`reorder --target performance`、`--weld`（opt-in）、`--simplify 0.5 --lock-border` 跑通且命名节点 `TurretPivot` 保留；`--weld` 在样本上确实使体积增大（5.6 KB → 9.35 KB），故不默认开启
- [x] `normalize_glb.sh`：`real_tex.glb`（KTX2）→ PNG 并通过 profile；`out_quant.glb`（量化）→ `dequantize` 后通过；`out_meshopt.glb` 被明确拒绝（exit 1）
- [x] `generate_lod.py`：输出改为小写 `_lodN.glb`；默认 `-noq`（无扩展）；`--category cocos_3_8_8` 报错提示元数据块并列出比例类别
- [x] KTX2 贴图色彩空间正确（上一轮 KTX 5.0.0-rc2 实测，`ktx validate --gltf-basisu` 通过，mip 完整）
- [x] Cocos Creator 3.8.8 导入实测完成：无扩展 PNG/JPEG 标准 GLB 导入成功；KTX2 / meshopt / quantize 变体失败或不支持（§2.5）
- [x] 本轮新增的 standard 产物在 Cocos Creator 3.8.8 复测（`Rubiks_Cube` 临时隔离目录，测后已删除并刷新资产库，日志无扩展警告）：`reorder + JPEG`（`--geometry standard --textures standard`）、`--weld --simplify 0.5 --lock-border`、`normalize`（KTX2→PNG）、默认 `cleanup` 四种 GLB 全部 `imported=true`，prefab/material/mesh/texture 子资产齐全；贴图子资产名为 `color_tex`/`normal_tex`/`unused_tex`（normalize 产物因源 GLB 的 texture 本无名，仍为 `UnnamedTexture-N`，但材质/贴图均已正确导入）
- [x] 贴图名保持：gltf-transform 丢 `textures[].name`；`restore_texture_names.py` 按 `images[].name` / 字节哈希从源 GLB 回填（`optimize_glb.sh` / `optimize_geometry.sh` / `optimize_textures.sh` 结束时自动调用）
- [x] 法线方向未翻转、无明显块状伪影（§5.1/§5.2，证据 `reports/visual_check/`）：标准模式后 Normal 与 ORM PNG 与源**逐字节相同**（sha256 不变，法线零改动）；左侧光渲染中铆钉/接缝为“左上迎光、右下投影”的凸起方向；BaseColor JPEG q88 贴图 PSNR 38.11 dB / SSIM 0.969、整机渲染 57.27 dB / SSIM 0.9997、特写 49.26 dB / 0.9967，10× 差值图只落在文字/焊缝边缘，无 8×8 块状（`01`/`02`/`03`/`04`）
- [x] 网格简化后炮管、履带、天线等细长件与薄片未断裂（`--simplify 0.5 --lock-border`，合成 hero 资产，§5.3）：连通块 91 → 91 无缺失、总包围盒与各部件包围盒漂移均 0.0000、退化三角形 0；炮管 288→48、炮口 144→92、天线 168→44、负重轮 80→76/个、侧裙 12→11/片，天线 4× 放大连续无断口、炮口端盖完整、负重轮保持圆形；轮廓 IoU 0.9977（侧视）/ 0.9997（整机）（`05`/`06`）。风险对照：去掉 `--lock-border` 后整根炮管消失
- [ ] Cocos 目标设备上 GPU 内存 / 首屏加载 / 帧时间实测不劣化（需真机：本机无 Android `adb`/真机连接，未执行）。可离线核对的项：标准路径贴图仍 1024² RGBA8 解码（每张 4 MiB，`inspect_glb.py` 估算显存前后同为 12 MiB）、Draw Call 1→1、下载体积 1.45 MB → 1.16 MB（-20%）；帧时间/首屏须按 `cocos/performance_acceptance.md` 在目标设备实测
- [x] 原始 GLB 未被覆盖（所有脚本拒绝 `input == output`；输出已存在需 `--force`）

## 5. 目视与画质核验（2026-12-25）

用合成 hero 资产对本仓默认输出做逐像素与逐部件核验；证据在 `reports/visual_check/`（`visual_check.json` 为量化原始数据）。

**测试资产**：`hero.glb` 合成坦克——车体 / 前装甲板 / 炮塔 / 2 个舱盖 / 炮管（288 三角形，开口管）/ 炮口制退器 / 天线（半径 0.02、长 ≈1.8）/ 2 条履带 / 2 片侧裙（厚 0.035）/ 10 个负重轮 / 尾部储物箱，共 1656 三角形、1645 顶点；3 张 1024² PBR 贴图（baseColor：迷彩 + 铆钉 + 焊缝 + 划痕 + 锈流 + `T-01` 字样 + 危险条纹；normal：同源高度场生成的切线空间法线（OpenGL +Y）；ORM：AO / 粗糙度 / 金属度），单材质 `TankPaint`。

**方法**：three.js r160 + GLTFLoader 在无头 Edge（SwiftShader）中渲染 1200×700、sRGB 输出，相机由源模型包围盒计算并固定，灯光固定（半球光 + 右上主光 + 相机侧补光 + 后侧轮廓光）；原始与优化产物用同一相机/灯光截图后逐像素比对。另渲染一组“左侧低角度侧光”判断法线方向。差值图按 6× / 10× 放大后目视。

| 证据文件（`reports/visual_check/`） | 内容 |
|---|---|
| `01_texture_basecolor_crop.jpg` | baseColor 1:1 裁切：PNG 源 / JPEG q88 / 差值×6 |
| `02_render_full_orig_vs_std.jpg` | 整机：原始 vs `--geometry standard --textures standard` |
| `03_render_close_orig_vs_std.jpg` | 炮塔特写：原始 vs standard |
| `04_render_raking_normal_direction.jpg` | 左侧光法线方向核验 + 铆钉/接缝 2× 放大 |
| `05_render_side_orig_vs_simplify.jpg` | 侧视轮廓：原始 vs `--simplify 0.5 --lock-border` |
| `06_thinparts_crops_orig_vs_simplify.jpg` | 天线 / 炮口 / 负重轮放大对照 |

### 5.1 贴图：JPEG 只进颜色槽，法线/ORM 零改动

| 贴图槽 | 源 → 标准模式 | 字节数 | 与源逐字节相同 | 贴图 PSNR / SSIM |
|---|---|---|---|---|
| baseColor | PNG → JPEG q88 | 434,040 → 154,134（-64%） | 否（预期） | 38.11 dB / 0.9692 |
| normal | PNG → PNG | 756,208 → 756,208 | **是**（sha256 `512ad24c…`） | ∞（零改动） |
| ORM（occlusion + metallicRoughness） | PNG → PNG | 189,608 → 189,608 | **是**（sha256 `52d9b2f4…`） | ∞（零改动） |

渲染像素对比（1200×700，同相机同灯光）：

| 视图 | PSNR | SSIM | max\|diff\| | >8/255 的像素 | >24/255 的像素 |
|---|---|---|---|---|
| 整机（`02`） | 57.27 dB | 0.99966 | 8 | 0 | 0 |
| 特写（`03`） | 49.26 dB | 0.99671 | 26 | 1039（0.124%） | 1 |
| 侧光（`04`） | 52.78 dB | 0.99820 | 18 | 179（0.021%） | 0 |

### 5.2 法线方向与块状伪影

- **法线数据未被重建**：normal PNG 与源逐字节一致（sha256 相同），标准模式只动 baseColor。`04` 侧光图中铆钉、舱盖边、焊缝都表现为“迎光侧（左上）亮、背光侧（右下）暗”的凸起；若切线空间 G 通道被翻转会呈现凹坑——standard 与原始两图光影方向一致。
- **JPEG 伪影只在颜色槽高对比边缘**：`01` 右侧 6× 差值图中 `T-01` 字边、焊缝、划痕处可见 1~2 像素宽细线，没有 8×8 宏块；`03` 的 10× 差值图整体极暗且均匀，特写里唯一 26/255 的峰值出现在 `T-01` 笔画边缘（1039 个 >8 的像素里占 0.124%，1 个 >24）。
- **结论**：1024² 级贴图在 q88 下“目视不可分辨”；JPEG 省的是下载体积（baseColor 434 → 154 KB），不省显存（仍按 1024² RGBA8 解码，单张 4 MiB）。`alphaMode` 为 MASK/BLEND 时 BaseColor 保持 PNG 的规则见 §2 模式 B。

### 5.3 减面：细长件与薄片

`optimize_geometry.sh hero.glb out.glb --simplify 0.5 --lock-border`（`--error 0.001`）：1656 → 1184 三角形，1645 → 1366 顶点，**连通块 91 → 91**，总包围盒与每个部件包围盒漂移均 0.0000，退化三角形 0。

| 部件 | 三角形（前 → 后） | 包围盒漂移 | 目视结论（`06`） |
|---|---|---|---|
| 炮管（开口圆管，r=0.075，长 2.33） | 288 → 48 | 0.0000 | 管径/长度不变，连续无断口 |
| 炮口制退器（管 96 + 端盖 24×2） | 144 → 92 | 0.0000 | 端盖仍在，无破洞 |
| 天线（管 144 + 端盖 12×2，r=0.02） | 168 → 44 | 0.0000 | 4× 放大连续、粗细一致 |
| 舱盖 ×2（管 40 + 端盖 20×2） | 80 → 76 / 个 | 0.0000 | 圆形完好 |
| 负重轮 ×10（管 40 + 端盖 20×2） | 80 → 76 / 个 | 0.0000 | 保持圆形 |
| 侧裙 ×2（薄板，厚 0.035） | 12 → 11 / 片 | 0.0000 | 未消失、未破洞 |
| 整体渲染 | — | — | 轮廓 IoU：侧视 0.9977、整机 0.9997；渲染 PSNR 41.57 / 41.03 dB |

实测出的边界（写进模式 A2 的注意事项）：

1. **拓扑下限**：该资产为平面着色 + UV 接缝拆分（每面独立顶点、每个小块都是孤岛），`--lock-border` 锁住所有孤岛边界，因此 `--simplify 0.5 / 0.2 / 0.1` 配 `--error 0.001 / 0.01 / 0.05` 都停在 1184 三角形 / 1366 顶点同一结果。想更低面数需先在 Blender 焊接、合并材质、重算法线，或改用 `gltfpack -si`（整文件三角形比例）。
2. **不要去掉 `--lock-border`**：同一资产 `--simplify 0.1 --max-error 0.05` 且无 `--lock-border` 时，整根炮管（288 三角形）被完全折叠消失（连通块 91 → 90；总包围盒不变，所以只看 bbox 发现不了）。`--simplify 0.5 --max-error 0.005` 无锁边为 1148 三角形、炮管仍在。结论：细长开口管件必须带 `--lock-border`，`--max-error` 不超过 0.005，减面后要对比**部件/连通块数量**而不只是总包围盒。
3. `--weld` 在该样本上是 no-op（没有位级相同的顶点），与 `--simplify` 联用结果与不加 `weld` 完全相同。

### 5.4 局限

- 合成资产验证的是**工具管线行为**；真实写实坦克（共享平滑法线、烘焙贴图、多重 UV、骨骼、实例）的减面表现与 JPEG 观感仍需用真实资产复跑同样流程（渲染原始与产物各一张同机位图 + 10× 差值图即可）。
- 目视为 1200×700 软件光栅（SwiftShader），不是真机 GPU 采样；各向异性过滤、mipmap 与 BC/ASTC 压缩后的观感可能略有差异。
- 真机 GPU 内存 / 首屏 / 帧时间未测（§4 清单末项）。
