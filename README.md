# ai-3d-asset-pipeline

面向 Blender → GLB → Cocos Creator 的自动化 3D 资产处理工具包。目标场景：写实级中型战场、数百个场景物体、微信小游戏 + PC。

两条生产路线共用同一套配置、质量标准与验收流程：

- **新模型生产**：Blender 源文件 → 分析/检查 → LOD/烘焙 → 导出 GLB → 可选优化。
- **现有 GLB 优化**：AI 生成/下载/上游交付的 `.glb`，无需 `.blend` 即可做清理、标准几何/贴图优化、近似 LOD；量化/Meshopt/KTX2 仅在已验证支持的运行时使用（Cocos 3.8.8 不支持）。涉及 UV 重展、法线修复、烘焙、语义化 LOD 时再进入 Blender。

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
│   ├── normalize_glb.sh
│   ├── restore_texture_names.py
│   ├── generate_lod.py
│   ├── compress_ktx2.sh
│   ├── validate_glb.sh
│   ├── GLB_OPTIMIZATION.md
│   └── KTX_CLI_COMPAT.md
├── cocos/
│   ├── INTEGRATION.md
│   ├── IMPORT_SETTINGS.md
│   ├── RUNTIME_OPTIMIZATION.md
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

## 安装为 Skill

仓库根目录的 `SKILL.md` 即 Skill 入口，**仓库本身就是一个 Skill 包**。安装方式就是把仓库放到 Agent 的 skills 目录，并保证路径形如 `<skills目录>/ai-3d-asset-pipeline/SKILL.md`。

### 方式一：用户级安装（推荐，所有项目可用）

安装到 WorkBuddy 用户级技能目录 `~/.workbuddy/skills/`：

macOS / Linux（bash/zsh）：

```bash
mkdir -p ~/.workbuddy/skills
git clone https://github.com/shenjk/ai-3d-asset-pipeline.git ~/.workbuddy/skills/ai-3d-asset-pipeline
```

Windows（PowerShell）：

```powershell
New-Item -ItemType Directory -Force "$env:USERPROFILE\.workbuddy\skills" | Out-Null
git clone https://github.com/shenjk/ai-3d-asset-pipeline.git "$env:USERPROFILE\.workbuddy\skills\ai-3d-asset-pipeline"
```

Windows（Git Bash）：与 macOS/Linux 命令相同，`~` 会展开到用户目录：

```bash
mkdir -p ~/.workbuddy/skills
git clone https://github.com/shenjk/ai-3d-asset-pipeline.git ~/.workbuddy/skills/ai-3d-asset-pipeline
```

### 方式二：项目级安装（只在当前项目生效）

适合把技能固定在某个游戏工程里，随项目走：

```bash
mkdir -p "<项目根>/.workbuddy/skills"
git clone https://github.com/shenjk/ai-3d-asset-pipeline.git "<项目根>/.workbuddy/skills/ai-3d-asset-pipeline"
```

说明：本仓库自身的 `.gitignore` 忽略了 `.workbuddy/`。如果把技能装在别的项目里并希望团队共享，需要确认该项目的 `.gitignore` 没有忽略 `.workbuddy/skills/`。

### 方式三：使用已有本地仓库（开发/修改 Skill 时）

不想重复 clone 时，用符号链接把本地仓库挂到 skills 目录：

macOS / Linux：

```bash
ln -s /path/to/ai-3d-asset-pipeline ~/.workbuddy/skills/ai-3d-asset-pipeline
```

Windows（PowerShell，需管理员或已开启开发者模式）：

```powershell
New-Item -ItemType SymbolicLink -Path "$env:USERPROFILE\.workbuddy\skills\ai-3d-asset-pipeline" -Target "E:\projects\ai-3d-asset-pipeline"
```

若无法创建符号链接，直接复制整个仓库目录到 `~/.workbuddy/skills/ai-3d-asset-pipeline`（每次改完 Skill 需重新复制）。

### 验证安装

```bash
# 确认入口文件存在（Windows Git Bash 把 ~ 换成 /c/Users/<用户名>）
ls ~/.workbuddy/skills/ai-3d-asset-pipeline/SKILL.md
```

然后在 WorkBuddy 新开一个会话：

- 输入 `@ai-3d-asset-pipeline`，应出现技能补全；
- 或直接用自然语言描述任务（如“用 ai-3d-asset-pipeline 分析 tank.glb”），Agent 会按 `SKILL.md` 的约束执行。

若未出现：检查 `SKILL.md` 是否**直接位于** `ai-3d-asset-pipeline/` 根目录（不要多套一层目录），并确认技能在设置中处于启用状态。

### 更新 Skill

```bash
git -C ~/.workbuddy/skills/ai-3d-asset-pipeline pull --ff-only
```

### 安装脚本依赖

Skill 只提供流程和脚本，软件按你要走的路线安装。只做 GLB 分析需要 Python；标准 GLB 优化需要 glTF Transform；Blender、gltfpack 和 KTX-Software 分别用于 Blender 生产、近似 LOD/高级几何、KTX2 贴图。

#### Python：运行 GLB 分析与 LOD 脚本

安装 [Python 3.8 或更高版本](https://www.python.org/downloads/)。Windows 运行安装包时启用 **Add Python to PATH**；macOS / Linux 可使用 Python 官方安装包或系统包管理器。这里的 Python 脚本只用标准库，不需要额外 `pip install`。检查：

```bash
python --version
```

#### Blender：新模型生产与深度编辑

从 [Blender 官方下载页](https://www.blender.org/download/)安装项目约定的 Blender 4.x 版本。若需要在终端运行 Blender 自动化脚本，把 Blender 可执行文件所在目录加入 `PATH`；检查：

```bash
blender --version
```

#### glTF Transform：标准 GLB 清理、几何和贴图处理

先安装 [Node.js LTS](https://nodejs.org/en/download/)（包含 npm），然后安装本仓验证过的 CLI 版本：

```bash
node --version
npm --version
npm install --global @gltf-transform/cli@4.5.1
gltf-transform --version
```

#### gltfpack：无 Blender 近似 LOD 与高级几何模式

从 [meshoptimizer Releases](https://github.com/zeux/meshoptimizer/releases) 下载与你的系统和 CPU 架构对应的原生压缩包，解压后把 `gltfpack` 所在目录加入 `PATH`。检查：

```bash
gltfpack -h
```

本仓几何流程使用 meshoptimizer 发布的原生程序。npm 版不支持 BasisU/KTX2 纹理压缩；需要 KTX2 时使用下面的 glTF Transform + KTX-Software 路线。

#### KTX-Software：仅在使用 KTX2 贴图时安装

从 [Khronos KTX-Software Releases](https://github.com/KhronosGroup/KTX-Software/releases) 安装包含 `ktx` CLI 的系统包（本仓 glTF Transform 贴图编码路径要求 `ktx` ≥ 4.4），并把其 `bin` 目录加入 `PATH`。检查：

```bash
ktx --version
```

`compress_ktx2.sh` 还兼容部分旧版 `toktx`；版本差异和调用方式见 [`gltf/KTX_CLI_COMPAT.md`](gltf/KTX_CLI_COMPAT.md)。Cocos Creator 3.8.8 不支持 GLB 内嵌的 KTX2 扩展，Cocos 项目通常不需要安装这项工具。

#### Windows 运行 `.sh` 脚本

安装 [Git for Windows](https://git-scm.com/downloads/win) 后用 Git Bash 运行；也可以使用 WSL。PowerShell 本身不能直接执行仓库里的 Bash 脚本。

#### Cocos Creator：仅用于导入和运行时验收

从 [Cocos Creator 官方下载页](https://www.cocos.com/creator-download)或 Cocos Dashboard 安装项目目标版本。它不参与这些 GLB 命令行脚本的处理；若要复现本仓的导入兼容性结论，请使用 Cocos Creator 3.8.8。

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

# 6. 导出 GLB（默认应用修改器；需要保留实时修改器时加 --no-apply-modifiers）
blender -b scene.blend --python blender/glb_exporter.py -- --output //exports/scene.glb
```

`//` 表示相对当前 `.blend` 文件所在目录。若使用绝对路径，请传入绝对路径。

## 快速开始（用自然语言操作现有 GLB）

如果已安装 `ai-3d-asset-pipeline` Skill，在同一个 Agent 对话里描述目标并继续补充要求即可；Agent 会先分析 GLB，再选择清理、分级优化或 LOD 流程。详细能力矩阵、脚本边界与已知结论见 `gltf/GLB_OPTIMIZATION.md`。Cocos Creator 3.8.8 默认产出无扩展、PNG/JPEG 贴图的标准 GLB。

**先分析，再决定如何处理：**

> 用 `@ai-3d-asset-pipeline` 只读分析 `E:/models/tank.glb`，生成前置报告并说明兼容性、命名空节点、几何和贴图情况。先不要修改文件；根据结果建议适合的优化方式和档位。

**在同一对话里继续执行：**

> 按你刚才建议的 `hero` 档处理这辆坦克，输出到 `E:/models/out/tank_hero.glb`，保留源文件。生成前后报告、检查命名节点和贴图变化，并确认结果通过 Cocos Creator 3.8.8 校验。

**继续调整参数：**

> 保持 `mid-prop` 档，但把顶点简化目标改成 0.8、贴图最长边限制为 1536，并锁定边界。Normal 和 ORM 贴图保留 PNG，输出到新文件；完成后汇报这些调整和验证结果。

**批量处理前先预览：**

> 检查 `E:/models/debris/` 下的 GLB，为每个文件规划 `clutter` 档处理，先展示每个资产的预览步骤和输出路径，暂时不要写文件。

> 预览方案可以，继续逐个处理到 `E:/models/out/debris/`。每个资产独立生成前后报告并校验，保留原文件；如果某个文件不兼容或处理失败，跳过它并说明原因。

这些档位是**有损的一次处理预设**：`hero` 顶点简化目标 `0.85`、贴图上限 `2048`；`mid-prop` 为 `0.65` / `1024`；`clutter` 为 `0.45` / `512`。档位会组合清理、焊接、标准几何简化与重排、标准贴图处理，并校验 Cocos 3.8.8；不会生成 KTX2、Meshopt 或量化扩展。未指定档位时仍使用原有默认清理。更多自然语言任务示例见下方“示例 0”。

<details>
<summary>需要在终端或自动化脚本中直接调用时</summary>

```bash
./gltf/optimize_glb.sh tank.glb tank_hero.glb --tier hero --report-dir reports
./gltf/optimize_glb.sh cover.glb cover_mid.glb --tier mid-prop --simplify 0.8 --max-size 1536 --lock-border
```

</details>

tier 不能与 `--profile open`、`--allow-extensions` 或扩展型几何/贴图模式组合；`--textures none` 可跳过贴图步骤。参数和脚本接口见 `gltf/GLB_OPTIMIZATION.md` 与 `gltf/optimize_glb.sh --help`。

## 使用示例（详细）

### 前置约定

- 以下命令均假设当前目录是 Skill 仓库根目录；如果 Skill 安装在其他位置：

  ```bash
  # Windows Git Bash
  export SKILL_DIR="/c/Users/<用户名>/.workbuddy/skills/ai-3d-asset-pipeline"
  # macOS / Linux
  # export SKILL_DIR="$HOME/.workbuddy/skills/ai-3d-asset-pipeline"
  cd "$SKILL_DIR"
  ```

- `.sh` 脚本需要 bash（Windows 使用 Git Bash 或 WSL）；`.py` 使用 Python 3.8+。
- 示例假设：源资产在 `E:/projects/tank-game/assets-src/`，GLB 在 `E:/models/`，输出放在独立目录；所有脚本都拒绝覆盖输入文件。
- 输出文件已存在时脚本会报错退出，确认可覆盖后加 `--force`。

### 示例 0：用自然语言让 Agent 执行（推荐）

安装 Skill 后，建议在同一个 Agent 对话里逐步描述目标、查看分析结果，再用自然语言继续或调整任务。Agent 会按 `SKILL.md` 选择对应工具；以下示例展示这种接续方式：

**0.1 只读分析（不改文件）**

> 用 `@ai-3d-asset-pipeline` 分析 `E:/models/tank.glb`，只做只读检查，不要修改任何文件。把 JSON 报告写到 `E:/models/reports/tank_before.json`，并汇总：Draw Call 估算、实例化三角面、材质/贴图数量、贴图显存估算、命名空节点、实例化候选、`extensionsRequired` 和所有 warnings。如果缺少分析工具请直接说明。

**0.2 根据分析结果继续做默认清理**

> 接着刚才的分析结果，对 `E:/models/tank.glb` 做默认快速清理，输出到 `E:/models/out/tank_clean.glb`，保留源文件。生成前后报告并验证；最后对比文件大小、节点数、材质和贴图数量、命名空节点及扩展列表。

**0.3 根据建议继续做分级优化（有损，Cocos 标准 GLB）**

> 继续按 `hero` 档处理 `E:/models/tank.glb`，输出到 `E:/models/out/tank_hero.glb`，保留源文件。这个档位使用简化目标 0.85 和贴图上限 2048；生成前后报告并通过 Cocos 3.8.8 校验，最后说明几何和贴图的变化。

**0.4 先预览，再继续批量处理**

> 先检查 `E:/models/debris/` 下的 GLB，并逐个展示按 `clutter` 档处理会做什么、输出到哪里。暂时不要写入文件。

> 预览没问题，继续逐个处理到 `E:/models/out/debris/`。保留输入文件，每个资产单独生成报告并校验；`clutter` 档的简化目标是 0.45、贴图上限是 512。遇到不兼容资产时跳过并报告。

**0.5 在上一轮方案上继续改参数**

> 继续处理 `E:/models/cover.glb`，使用 `mid-prop` 档，但把简化目标改成 0.8、贴图最长边改成 1536，并锁定几何边界。输出新文件，保留 Normal 和 ORM 的 PNG 格式，生成前后报告并校验。

**0.6 先输出兼容版，再按目标运行时决定是否启用扩展**

> 用 `@ai-3d-asset-pipeline` 处理 `E:/models/tank.glb`：先用默认清理输出 `E:/models/out/tank_clean.glb`（不要覆盖原文件，保留炮塔/炮口等命名空节点），运行 `validate_glb.sh` 与 `inspect_glb.py` 并对比前后报告。然后判断：我的目标是 Cocos Creator 3.8.x 时，只保留这份无扩展标准 GLB，不要生成 meshopt 或 KTX2 版本（这些扩展不被支持）；如果目标运行时已确认支持 `EXT_meshopt_compression` 与 `KHR_texture_basisu`，再分别生成 meshopt 版和 `mixed` KTX2 版（`--max-size 1024`），并报告各自新增的 `extensionsRequired` 与验证要求。

> 说明：Cocos Creator 3.8.8 实测不支持 `KHR_texture_basisu`、`EXT_meshopt_compression`、`KHR_mesh_quantization`（见 `gltf/GLB_OPTIMIZATION.md` §2.5）。

**0.7 无 Blender 近似 LOD**

> 用 `@ai-3d-asset-pipeline` 的免 Blender LOD 流程，为 `E:/models/tank.glb` 按 `hero` 类别生成 LOD，输出到 `E:/models/out/lod/`，报告写到 `E:/models/reports/tank_lod.json`。先检查 `gltfpack` 是否可用；完成后列出每个 LOD 的三角面比例、文件大小比例和扩展列表，并说明该流程不做对象级 LOD 的局限。

**0.8 判断是否需要进入 Blender**

> 用 `@ai-3d-asset-pipeline` 评估 `E:/models/tank.glb`：先只读分析，列出哪些问题/优化必须进入 Blender（如 UV 重展、法线烘焙、对象级 LOD、PBR 材质重建），给出保留原文件的导入/导出顺序和往返差异检查清单，不要直接修改原文件。

下面的示例 1 及之后章节是手动终端操作参考。通过 Agent 使用时，优先参考示例 0，在同一对话中用自然语言描述目标和后续调整即可。

### 示例 1：Blender 源文件 → 检查 → LOD → 烘焙 → 导出 → 清理

适用于新模型生产。假设 `E:/projects/tank-game/assets-src/tank.blend` 已保存并锁定原件。

```bash
cd "E:/projects/ai-3d-asset-pipeline"   # 或 cd "$SKILL_DIR"
SRC="E:/projects/tank-game/assets-src"
OUT="E:/projects/tank-game/assets-out"
REP="E:/projects/tank-game/reports"
mkdir -p "$OUT" "$REP"

# 1) 基线检查（只读）
blender -b "$SRC/tank.blend" --python blender/mesh_analyzer.py --   --output "$REP/tank_mesh_report.json"
blender -b "$SRC/tank.blend" --python blender/material_checker.py -- --output "$REP/tank_material_report.json"
blender -b "$SRC/tank.blend" --python blender/uv_checker.py --       --output "$REP/tank_uv_report.json"

# 2) 按 hero 类别生成 LOD 副本（不删除原模型；默认保留 Decimate 修改器）
blender -b "$SRC/tank.blend" --python blender/lod_generator.py -- \
  --profile config/lod_profiles.json --category hero \
  --output "$REP/tank_lod_report.json"

# 3) 高模烘焙到低模（需场景中命名 Tank_LP 与 Tank_HP / Tank_HP_*）
#    先用 NORMAL，确认无误后再单独跑 DIFFUSE / AO
blender -b "$SRC/tank.blend" --python blender/texture_baker.py -- \
  --map NORMAL --resolution 2048 --output-dir "$SRC/baked"

# 4) 导出 GLB 到新路径
blender -b "$SRC/tank.blend" --python blender/glb_exporter.py -- \
  --output "$OUT/tank.glb"

# 5) 对导出 GLB 做结构检查与规范校验
python gltf/inspect_glb.py "$OUT/tank.glb" --output "$REP/tank_glb_before.json"
./gltf/validate_glb.sh "$OUT/tank.glb"

# 6) 可选：无损清理（不新增扩展，产出标准兼容 GLB）
./gltf/optimize_glb.sh "$OUT/tank.glb" "$OUT/tank_clean.glb" --report-dir "$REP"
```

要点：

- `--` 之后才是脚本参数；路径建议用绝对路径，`//` 表示相对 `.blend` 所在目录。
- 先看三份检查报告中的 warnings，只修明确问题：非流形、缺 UV、贴图缺失、材质异常。
- `blender/lod_generator.py --profile config/lod_profiles.json --category hero` 使用 `hero` 比例 `0.82 / 0.58 / 0.32`，生成 `Tank_LOD1..3` 副本（不删除源对象）；`--apply` 可应用修改器（默认保留实时修改器），`--selected-only` 只处理选中对象。报告里的 `vertices` / `polygons` 取自已求值网格（减面后数量，与是否 `--apply` 无关），另附 `source_vertices` / `source_polygons` 记录源网格面数。
- `blender/glb_exporter.py` 默认应用修改器（`--apply-modifiers`）；网格带形态键等需要保留实时修改器时加 `--no-apply-modifiers`，导出报告会记录 `apply_modifiers`。
- `blender/texture_baker.py` 的 `--map` 支持 `DIFFUSE` / `NORMAL` / `AO`，默认 `NORMAL`；低模对象名以 `_LP` 结尾，高模为同名 `_HP` 或 `_HP_*`。烘焙产物输出到 `--output-dir`，不覆盖源贴图。
- 导出后用 `inspect_glb.py` / `validate_glb.sh` 验证；默认清理之外的有损/扩展选项先不要加，确定 Cocos 支持后再用。

`config/lod_profiles.json` 默认比例：

| 类别 | LOD 比例（源 → 依次） |
|---|---|
| `hero`（坦克/主角车辆） | `0.82 / 0.58 / 0.32` |
| `building`（建筑/掩体） | `0.72 / 0.48 / 0.25` |
| `environment`（岩石/树木/地形） | `0.68 / 0.42 / 0.20` |
| `debris`（碎石/小道具） | `0.50 / 0.25 / 0.10` |

### 示例 2：现成 GLB 快速清理（无 Blender，最安全）

适用于下载或 AI 生成的 GLB，只清理未引用的材质/网格/贴图/访问器并去重，**不新增扩展、不改变几何和贴图**。

```bash
cd "E:/projects/ai-3d-asset-pipeline"
IN="E:/models/tank.glb"
OUT="E:/models/out"
REP="E:/models/reports"
mkdir -p "$OUT" "$REP"

# 1) 清理前基线
python gltf/inspect_glb.py "$IN" --output "$REP/tank_before.json"

# 2) 默认清理：prune --keep-leaves true --keep-solid-textures true → dedup
./gltf/optimize_glb.sh "$IN" "$OUT/tank_clean.glb" --report-dir "$REP"

# 3) 规范校验（并再生成一份结构报告）
./gltf/validate_glb.sh "$OUT/tank_clean.glb" --report "$REP/tank_after.json"
```

实际执行的核心命令：

```bash
gltf-transform prune tank.glb tank_clean.pruned.glb --keep-leaves true --keep-solid-textures true
gltf-transform dedup tank_clean.pruned.glb tank_clean.glb
```

验证前后变化（把路径换成本次输出）：

```bash
python - <<'PY'
import json

base = "E:/models/reports/tank"
for tag in ("before", "after"):
    with open(f"{base}_{tag}.json", encoding="utf-8") as f:
        d = json.load(f)
    print(tag,
          "bytes=", d["fileBytes"],
          "nodes=", d["counts"]["nodes"],
          "materials=", d["counts"]["materials"],
          "images=", d["counts"]["images"],
          "drawCalls~", d["geometry"]["drawCallsEstimate"],
          "requiredExt=", d["extensions"]["required"],
          "namedEmpty=", d["hierarchy"]["namedEmptyNodes"])
PY
```

验收要点：

- `RESULT: OK (spec + profile cocos-3.8.8).`；兼容 profile 不通过（例如带 KTX2 / 量化扩展）会 `PROFILE RESULT: cocos-3.8.8 FAILED` 并以非零退出。若机器上没有 `gltf-transform` / `gltf_validator`，只会显示结构检查、profile 检查并提示未做规范校验。
- `requiredExt` 保持为空或与清理前一致；`namedEmpty` 中应保留 `TurretPivot` 等炮塔/炮口/挂点空节点。
- 如果未引用资源已清空，`materials/images/accessors` 数量应下降，但三角面数不变。
- 同一输出路径再次运行会报 `output exists ... (use --force to overwrite)`，这是防误覆盖保护。

### 示例 3：几何优化（standard 无扩展 / 量化-Meshopt 需运行时支持）

**standard（默认，无扩展，Cocos 3.8.8 可用）**：`gltf-transform reorder --target performance`，可选 `--weld`（opt-in，可能增大体积）与 `--simplify <ratio> --max-error <fraction> --lock-border`（`--ratio` 为顶点保留比例，`--error` 默认 0.001 网格半径比例）。

```bash
cd "E:/projects/ai-3d-asset-pipeline"
IN="E:/models/tank.glb"
OUT="E:/models/out"
REP="E:/models/reports"
mkdir -p "$OUT" "$REP"

# 1) 仅顶点重排（默认 standard）
./gltf/optimize_geometry.sh "$IN" "$OUT/tank_std.glb"

# 2) 标准减面（有损；检查轮廓与细长件）
./gltf/optimize_geometry.sh "$IN" "$OUT/tank_std_lod.glb" --simplify 0.5 --lock-border

# 3) 统一入口组合
./gltf/optimize_glb.sh "$IN" "$OUT/tank_std_all.glb" --geometry standard --textures standard --report-dir "$REP"

# 4) 校验
./gltf/validate_glb.sh "$OUT/tank_std_all.glb" --report "$REP/tank_std_after.json"
```

**量化 / Meshopt（引入扩展；Cocos 3.8.8 不可用，需 `--allow-extensions` / `--profile open`）**：

```bash
# 1) 量化 + EXT_meshopt_compression（体积更小）
./gltf/optimize_geometry.sh "$IN" "$OUT/tank_meshopt.glb" --mode meshopt --allow-extensions

# 2) 仅 KHR_mesh_quantization
./gltf/optimize_geometry.sh "$IN" "$OUT/tank_quant.glb" --mode quantize --allow-extensions

# 3) 几何 + 简化（gltfpack：-si 为三角形比例，-se 默认 0.01 网格尺寸比例）
./gltf/optimize_geometry.sh "$IN" "$OUT/tank_simplified.glb" \
  --mode meshopt --simplify 0.5 --max-error 0.01 --lock-border \
  --report "$REP/tank_geometry.json" --allow-extensions

# 4) 统一入口必须显式放行扩展
./gltf/optimize_glb.sh "$IN" "$OUT/tank_meshopt2.glb" --geometry meshopt --allow-extensions
```

要点：

- 核心命令：standard = `gltf-transform [weld] [simplify --ratio --error --lock-border true] reorder --target performance`；高级 = `gltfpack -i IN -o OUT -kn -km -ke [-cc] [-si RATIO -se MAX_ERROR] [-slb]`。
- `optimize_geometry.sh --mode quantize|meshopt` 未带 `--allow-extensions` 时直接 exit 2（不会调用 gltfpack）；默认 profile 下输入含不兼容扩展也会在改动前 exit 2，standard 产物写出后按 `cocos-3.8.8` profile 复核。
- `--mode meshopt` 引入 `KHR_mesh_quantization` + `EXT_meshopt_compression`；`--mode quantize` 只引入 `KHR_mesh_quantization`。两者都会写入 `extensionsRequired`。**Cocos Creator 3.8.8 实测**：仅 `KHR_mesh_quantization` 会告警"未支持的 GLTF 扩展"；`EXT_meshopt_compression` 导致整个 GLB 导入失败（`Start offset ... outside the bounds of the bufferRange`）。**不要将这两种产物交付给 Cocos Creator 3.8.x**；其他运行时须先实测。
- `gltfpack` 可能把网格拆到一个新的未命名子节点下；命名节点、命名材质和 `extras` 会通过 `-kn -km -ke` 保留。检查 `inspect_glb.py` 的节点数、命名空节点和实例化候选。
- 普通 `optimize_glb.sh` 调用中的 `--simplify` 需配 `--geometry standard|quantize|meshopt`，不能与 `cleanup` 同用；`--tier` 会自动选择 standard 几何并应用档位简化目标。对 hero 资产先检查轮廓和细长部件；需要多级简化副本时可用示例 5 的 `generate_lod.py`。
- 简化前检查炮管、履带、天线等细长件是否断裂；`--lock-border` 可减少开放边界裂缝。
- gltf-transform 会丢 `textures[].name`，脚本结束时会用 `gltf/restore_texture_names.py` 从源 GLB 回填，避免 Cocos 出现 `UnnamedTexture-N`。

### 示例 4：贴图优化（standard 无扩展 / KTX2 高级）

**standard（默认，无扩展）**：可选 `resize` + 仅对 OPAQUE 材质的 BaseColor/Emissive 槽 `jpeg --quality 88`；Normal/ORM 保持 PNG；预检到任一材质 `alphaMode` 为 MASK/BLEND 时 BaseColor 保持 PNG、仅转 Emissive。

```bash
./gltf/optimize_textures.sh "$IN" "$OUT/tank_std.glb" --max-size 1024 --jpeg-quality 88
# 等价：./gltf/optimize_glb.sh "$IN" "$OUT/tank_std.glb" --textures standard --max-size 1024
```

JPEG 只降低下载体积，不降低 GPU 显存（2048² RGBA8 解码约 16 MiB）。

**KTX2（`KHR_texture_basisu`；Cocos 3.8.8 不可用，必须加 `--allow-extensions`）**。先确认工具版本：

```bash
gltf-transform --version    # 需要能正常执行的 @gltf-transform/cli（实测 4.5.1）
ktx --version               # 需要 KTX-Software >= 4.4；只有旧版 toktx 不够
```

```bash
cd "E:/projects/ai-3d-asset-pipeline"
IN="E:/models/tank.glb"
OUT="E:/models/out"
REP="E:/models/reports"
mkdir -p "$OUT" "$REP"

# 1) mixed + 最长边 1024（normal/ORM 槽 → UASTC，其余 → ETC1S）
./gltf/optimize_textures.sh "$IN" "$OUT/tank_ktx2.glb" --max-size 1024 --mode mixed --allow-extensions

# 2) 单编码器：全部 UASTC（质量优先）或全部 ETC1S（体积优先）
./gltf/optimize_textures.sh "$IN" "$OUT/tank_all_uastc.glb" --mode uastc --allow-extensions
./gltf/optimize_textures.sh "$IN" "$OUT/tank_all_etc1s.glb" --mode etc1s --max-size 2048 --allow-extensions

# 3) 只处理部分贴图：按名称/URI 用 --pattern；单编码模式下还可按槽位 --slots
./gltf/optimize_textures.sh "$IN" "$OUT/tank_color_ktx2.glb" \
  --mode etc1s --pattern '*color*' --slots baseColorTexture --allow-extensions

# 4) 统一入口（扩展模式显式加 --allow-extensions）
./gltf/optimize_glb.sh "$IN" "$OUT/tank_ktx2_2.glb" \
  --textures mixed --max-size 1024 --quality 255 --clevel 5 --uastc-level 3 --zstd 18 --allow-extensions

# 5) 校验与结构检查（KTX2 产物在 cocos-3.8.8 profile 下 FAILED 是预期结果，故用 --profile none 只看规范）
./gltf/validate_glb.sh "$OUT/tank_ktx2.glb" --profile none --report "$REP/tank_ktx2_after.json"
python gltf/inspect_glb.py "$OUT/tank_ktx2.glb" --json | python -c "import sys,json; d=json.load(sys.stdin); print(d['extensions']); print([(i['name'], i['width'], i['height'], i['format'], i['slots']) for i in d['textures']['images']])"
```

脚本内部顺序（未带 `--allow-extensions` 时 exit 2 并说明原因）：

1. `gltf-transform resize --width N --height N`（仅缩放 PNG/JPEG，已有 KTX2 会跳过；`--max-size 0` 不缩放）
2. `gltf-transform uastc --level 3 --zstd 18 --slots "{normalTexture,occlusionTexture,metallicRoughnessTexture}"`
3. `gltf-transform etc1s --quality 255 --compression 5`（只处理仍是 PNG/JPEG 的贴图）

要点与限制：

- 输出会声明 `KHR_texture_basisu`；**运行时必须支持 KTX2/Basis 转码**，否则改用标准兼容 GLB。**Cocos Creator 3.8.8 实测不支持 `KHR_texture_basisu`**：内嵌 KTX2 图片导入报 `Unknown image type`、`imported=false`，材质贴图变成 `UnnamedTexture-*` 占位；独立 `.ktx2` 仅导入为通用 `cc.Asset`。Cocos 目标请用 `--mode standard`，由 Cocos 构建面板做纹理压缩。
- `mixed` 模式的第二遍 `etc1s` 依赖 gltf-transform 自动跳过已是 KTX2 的贴图；不要在 `mixed` 下再手动传 `--slots` 限制第二遍。
- `--pattern` 按贴图名/URI 的 glob 匹配；`--slots` 仅在 `etc1s` / `uastc` 单编码模式下生效。
- KTX2 不会自动降低 GPU 显存；显存取决于运行时最终转码到的 GPU 压缩格式，仍需真机测量。
- 保存原始 GLB；对有透明通道、法线细节或小尺寸文字的贴图，先对比压缩前后画质再决定是否降分辨率。
- 误产出的 KTX2 / 量化 GLB 用 `./gltf/normalize_glb.sh old_ktx2.glb fixed_std.glb` 转回标准 GLB（KTX2→PNG、量化→float32；`EXT_meshopt_compression` 无法反解会报错）。

### 示例 5：无 Blender 近似 LOD

适用于只需快速得到多个简化副本的场景；它以整个文件为单位按比例简化，不创建对象级 LOD 组。

```bash
cd "E:/projects/ai-3d-asset-pipeline"
IN="E:/models/tank.glb"
OUT="E:/models/out/lod"
REP="E:/models/reports"
mkdir -p "$OUT" "$REP"

# 1) 按 hero 类别读取 config/lod_profiles.json（0.82 / 0.58 / 0.32）
python gltf/generate_lod.py "$IN" --category hero --output-dir "$OUT"

# 2) 自定义比例（覆盖 --category）
python gltf/generate_lod.py "$IN" --ratios 0.5,0.25,0.1 \
  --output-dir "$OUT" --report "$REP/tank_custom_lod.json"

# 3) 可选：带量化 / Meshopt（会引入扩展，需显式 --allow-extensions；默认 -noq 不引入扩展）
python gltf/generate_lod.py "$IN" --category building --output-dir "$OUT" --meshopt --allow-extensions --force

# 4) 校验每个 LOD 文件
for f in "$OUT"/tank_lod*.glb; do
  ./gltf/validate_glb.sh "$f" --report "$REP/$(basename "$f" .glb)_after.json"
done
```

输出与报告：

- 生成 `<stem>_lod1.glb`、`_lod2.glb`……（小写）；默认报告为 `reports/<stem>_glb_lod_report.json`。
- 报告中包含每个 LOD 的三角面数/比例、顶点数/比例、文件大小/比例、Draw Call 估算和 `extensionsRequired`，以及 `warning` 字段说明局限。
- 默认参数：`-noq -kn -km -ke`，`--max-error 0.01`，可选 `--lock-border`（等价 `-slb`）、`--quantize`、`--meshopt`。`--quantize` / `--meshopt` 未带 `--allow-extensions` 时 exit 2；默认先按 `cocos-3.8.8` profile 检查输入（不兼容则提示先 `normalize_glb.sh`），每个 LOD 输出也按同 profile 复核，失败则删除该产物并 exit 1。报告 `settings` 记录 `compatibilityProfile` / `allowExtensions`。
- 局限：整文件统一比例、不保留自定义 LOD 切换配置、不按资产语义区分细节；hero 资产或需要 `Tank_LOD1` 对象级 LOD 时，使用 Blender 路线的 `blender/lod_generator.py`。
- `config/lod_profiles.json` 里的 `cocos_3_8_8` / `cocos_budget` 是元数据块，不能作为 `--category`（会报错并列出可用比例类别）。

### 示例 6：深度优化（GLB → Blender → 检查/修复 → 重新导出）

当需要 UV 重展、法线修复/重算、高低模烘焙、PBR 材质重建或对象级 LOD 时，进入 Blender。**原始 GLB 必须保留**，且 Blender 往返可能丢失或改写 `EXT_meshopt_compression`、`KHR_texture_basisu`、实例化、extras 或特殊节点结构。

```bash
cd "E:/projects/ai-3d-asset-pipeline"
IN="E:/models/tank.glb"
WORK="E:/models/work"
REP="E:/models/reports"
mkdir -p "$WORK" "$REP"

# 1) 先把 GLB 导入 Blender 并另存 .blend（不覆盖原始 GLB）
blender -b --python-expr "import bpy; bpy.ops.wm.read_factory_settings(use_empty=True); bpy.ops.import_scene.gltf(filepath='E:/models/tank.glb'); bpy.ops.wm.save_as_mainfile(filepath='E:/models/work/tank_import.blend')"

# 2) 在导入后的 .blend 上检查（只读）
blender -b "$WORK/tank_import.blend" --python blender/mesh_analyzer.py --    --output "$REP/tank_import_mesh.json"
blender -b "$WORK/tank_import.blend" --python blender/material_checker.py -- --output "$REP/tank_import_material.json"
blender -b "$WORK/tank_import.blend" --python blender/uv_checker.py --      --output "$REP/tank_import_uv.json"

# 3) 人工/Agent 修复后，按需生成对象级 LOD（结果保存在 .blend 中，导出时包含）
blender -b "$WORK/tank_import.blend" --python blender/lod_generator.py -- \
  --profile config/lod_profiles.json --category hero --output "$REP/tank_import_lod.json"

# 4) 重新导出 GLB 到新路径
blender -b "$WORK/tank_import.blend" --python blender/glb_exporter.py -- \
  --output "$WORK/tank_from_blender.glb"

# 5) 对比原始 GLB 与 Blender 往返后的 GLB
python gltf/inspect_glb.py "$IN" --output "$REP/tank_orig_inspect.json"
python gltf/inspect_glb.py "$WORK/tank_from_blender.glb" --output "$REP/tank_roundtrip_inspect.json"
./gltf/validate_glb.sh "$WORK/tank_from_blender.glb"
```

往返后必须核对：

- 节点名称、层级、命名空节点是否保留（炮塔/炮口枢轴不能丢）；
- 材质名与贴图槽（Base Color / Normal / ORM / Emissive）是否错位，贴图路径是否丢失；
- UV 通道、法线方向、顶点色、骨骼/动画（如有）是否保留；
- `extensionsUsed / extensionsRequired` 是否被改写，原扩展版 GLB 不要作为往返输入；先以标准兼容 GLB 为中间产物。

### 示例 7：常见报错与处理

| 报错/现象 | 原因 | 处理 |
|---|---|---|
| `ERROR: gltf-transform not found` | 未安装 CLI | `npm install -g @gltf-transform/cli`，重开终端确认 `gltf-transform --version` |
| `ERROR: KTX-Software CLI 'ktx' not found` | 只装了旧版 `toktx` 或未加 PATH | 安装 KTX-Software ≥ 4.4 的 `ktx` 并加入 PATH |
| `ERROR: gltfpack not found` | 未安装或只有不完整构建 | 下载 meshoptimizer release 的原生 `gltfpack` 并加入 PATH |
| `output exists ... (use --force ...)` | 输出文件已存在 | 换输出名，或确认后加 `--force` |
| `input and output are the same file` | 试图原地覆盖源 GLB | 输出到新路径；脚本一律拒绝原地修改 |
| `ERROR: --simplify requires --geometry standard (extension-free) or quantize/meshopt` | 简化需显式选择几何模式 | 改用 `--geometry standard / quantize / meshopt`，或用 `generate_lod.py` 生成近似 LOD |
| `ERROR: profile cocos-3.8.8 forbids extension-adding outputs ...` | 默认 profile 拒绝引入扩展的模式（quantize/meshopt/KTX2） | 用 standard 模式；或确认运行时支持后加 `--allow-extensions`（或 `--profile open`） |
| `ERROR: --mode quantize adds KHR_mesh_quantization ...` / `ERROR: --quantize adds ...` / `--meshopt adds ...` | `optimize_geometry.sh` / `generate_lod.py` 默认 profile 拒绝扩展模式 | 改用 standard 或默认 LOD；确认运行时支持后加 `--allow-extensions` |
| `ERROR: input GLB is not Cocos Creator 3.8.8 compatible` | 输入含不支持的扩展（KTX2/量化/meshopt）或非 PNG/JPEG 图片 | 先跑 `./gltf/normalize_glb.sh <in.glb> <fixed.glb>`，或确认扩展有意保留后加 `--allow-extensions`（`optimize_glb.sh` 也可用 `--profile open`） |
| `ERROR: output GLB fails the cocos-3.8.8 profile check` | standard 产物写出后复核未通过（产物已保留供诊断） | 先 normalize 输入再重跑，或确认无需扩展后用 standard 模式 |
| `RESULT: glTF spec validation reported errors` | GLB 本身或优化产物不符合 glTF 2.0 | 查看校验详情，回到上一步产物或更保守的参数后重试 |
| `PROFILE RESULT: cocos-3.8.8 FAILED` / `RESULT: profile check (cocos-3.8.8) FAILED` | GLB 含不兼容扩展（KTX2/meshopt/量化）或非 PNG/JPEG 图片 | 用 `normalize_glb.sh` 转回标准 GLB，或改用 standard 产物 |
| `ERROR: EXT_meshopt_compression cannot be undone by gltf-transform` | normalize 无法反解 meshopt | 从 `.blend` 源或 meshopt 之前的原始 GLB 重新导出 |
| `WARN: no glTF spec validator found` | 机器上既无 `gltf-transform` 也无 `gltf_validator` | 安装其一；此时仅完成了结构检查 |
| Windows PowerShell 无法执行 `./gltf/*.sh` | `.sh` 需要 bash | 改用 Git Bash / WSL；Blender 与 Python 命令可在任意 shell 执行 |
| 脚本报 `Permission denied` | 可执行位丢失（Windows 检出常见） | 用 `bash gltf/optimize_glb.sh ...` 调用，或 `chmod +x gltf/*.sh` |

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
3. 告诉 Agent 目标是只清理、按资产等级综合处理，还是单独优化几何/贴图；它会选择默认清理、tier、几何或贴图流程（脚本入口分别为 `optimize_glb.sh`、`optimize_geometry.sh`、`optimize_textures.sh`）。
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
- Cocos Creator 对 `EXT_meshopt_compression`、`KHR_texture_basisu`、`KHR_mesh_quantization` 的导入和运行时支持须按实际版本验证。**Cocos Creator 3.8.8 实测**：这三种扩展均不支持（KTX2 内嵌图报 `Unknown image type`；meshopt GLB 整体导入失败；quantization 告警不支持），仅无扩展的标准 GLB 可正常导入。对 Cocos 3.8.x 脚本默认走 `cocos-3.8.8` profile（`cleanup` / `standard` 几何 / `standard` 贴图），扩展模式需显式 `--allow-extensions`；贴图压缩交给 Cocos 构建面板；导入器开关与运行时优化见 `cocos/IMPORT_SETTINGS.md`、`cocos/RUNTIME_OPTIMIZATION.md`，实测与 profile 规则见 `gltf/GLB_OPTIMIZATION.md` §2.5。
- 体积变小不等于性能提升：合并 Mesh 可能破坏视锥剔除与实例化，需以 Cocos 真机实测为准。
- `config/glb_optimization_profiles.json` 中的 `optimization_tiers` 由 `optimize_glb.sh --tier` 直接读取；`config/lod_profiles.json` 由 LOD 工具读取。`config/glb_optimization_profiles.json` 中的 `cocos_budget`、`config/quality_profiles.json`、`config/texture_profiles.json` 仍是参考预算/说明，不自动覆盖命令行选项。预算数值不是设备实测值，需按 `cocos/performance_acceptance.md` 校准。
