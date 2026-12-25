# KTX-Software CLI 兼容说明（旧 `toktx` → v5 `ktx`）

适用版本：KTX-Software **v5.0.0-rc2**（https://github.com/KhronosGroup/KTX-Software/releases#release-v5.0.0-rc2）对比 legacy 4.x。

## 结论

| 项目 | 现状 | 处理 |
|---|---|---|
| 旧脚本 `gltf/compress_ktx2.sh` | 调用 `toktx --t2 --encode ... OUT IN` | 5.0 起 `toktx` 已被删除，脚本直接报 `toktx not found` |
| 5.0 替代 | `ktx create [options] IN... OUT` | 参数名、位置顺序、必填项均变化 |
| 兼容方案 | `gltf/compress_ktx2.sh` 已重写为双路径 | 自动探测：`ktx`（≥4.3 且支持 `create`）优先，其次 `toktx`；可用 `--modern` / `--legacy` 强制 |

5.0 移除的 legacy 工具（release notes「The legacy tools have been removed」）：
`toktx`、`ktx2ktx2`、`ktx2check`、`ktxinfo`、`ktxsc`。`ktx` 套件是它们的超集。

## 工具替换映射

| legacy 工具 | v5 命令 |
|---|---|
| `toktx` | `ktx create` |
| `ktx2ktx2` | `ktx convert` |
| `ktx2check` | `ktx validate` |
| `ktxinfo` | `ktx info` |
| `ktxsc` | `ktx deflate`（或 `ktx encode`） |

## `toktx` → `ktx create` 逐项差异

| legacy 4.x (`toktx`) | v5 (`ktx create`) | 影响 |
|---|---|---|
| `toktx [opts] OUT IN` | `ktx create [opts] IN... OUT` | **位置参数顺序反转，输出文件必须在最后**（最容易踩的坑） |
| `--t2` | 已删除 | `ktx create` 只产出 KTX2，去掉即可 |
| （无） | `--format <VkFormat>` **必填** | 必须显式指定格式枚举（如 `R8G8B8A8_SRGB`、`R8G8B8A8_UNORM`），它同时锁定传输函数（sRGB / linear） |
| `--encode etc1s` | `--encode basis-lz` | 编码器名称变化（4.4 的 `toktx` 也接受 `basis-lz` 别名） |
| `--encode uastc` | `--encode uastc-ldr-4x4` | `uastc` 仍是别名但 **5.0 起已弃用**；新增 `uastc-hdr-4x4`、`uastc-hdr-6x6i`。**4.3/4.4 的 `ktx create` 不认 `uastc-ldr-4x4`**，脚本按 `ktx create --help` 能力自动降级为 `uastc` |
| `--clevel N` | `--clevel N` | 名称不变，范围 `[0,6]`，**默认值由 2 变为 1**（脚本显式传 5，不受影响） |
| `--qlevel N` | `--qlevel N` | 名称不变，范围 `[1,255]`，默认 128（脚本显式传 255） |
| `--uastc_quality N` | `--uastc-quality N` | **下划线 → 连字符**；范围 `[0,4]`，默认 2 |
| `--genmipmap` | `--generate-mipmap` | 生成 mip 链。**注意 `toktx --mipmap` 不是生成 mip**，它表示「输入本身就是各级 mip」，单张输入会报 `too few input images for N levels`；脚本 legacy 路径已改用 `--genmipmap` |
| `--zcmp N` | `--zstd N` | 同时新增 `--zlib N`；二者 **不可与 basis-lz 共用**；`--zstd` 范围 `[1,22]` |
| `--vflip` | `--assign-texcoord-origin` / `--convert-texcoord-origin` | 原点语义重构（`top-left` / `bottom-left`） |
| `--assign_oetf` / `--convert_oetf` / `--assign_primaries` | `--assign-tf` / `--convert-tf` / `--assign-primaries` | oetf 系列选项已移除；v5 与 4.3+ 的 `ktx create` 均用新名 |
| `--rec2020` | 已移除 | 5.0 取消该选项（EXR 色彩空间自动推断） |
| （无） | `--normal-mode`、`--normalize`、`--premultiply-alpha`、`--scale`、`--width/--height`、`--threads N`、`--astc-quality`、`--compare-ssim/--compare-psnr`、`@/@@` 文件列表 | 新能力 |

`ktx create`（5.x）的 `--encode` 合法值：`basis-lz`、`uastc-ldr-4x4`（别名 `uastc`，弃用）、`uastc-hdr-4x4`、`uastc-hdr-6x6i`。
`ktx create`（4.3/4.4）的 `--encode` 合法值：`basis-lz`、`uastc`。

## 色彩空间：必须显式 `--assign-tf` / `--assign-primaries`

`KHR_texture_basisu` 只接受两种 DFD 组合：

- `KHR_DF_PRIMARIES_BT709` + `KHR_DF_TRANSFER_SRGB`（颜色贴图）
- `KHR_DF_PRIMARIES_UNSPECIFIED` + `KHR_DF_TRANSFER_LINEAR`（法线 / ORM 等线性数据）

`ktx create` 在只给 `--format`、不给 `--assign-*` 时会沿用输入文件的色彩信息。8-bit PNG 没有色彩标记时默认 **BT709 + SRGB**；于是 `--format R8G8B8A8_UNORM`（只改传输函数为 LINEAR）会得到 **BT709 + LINEAR**，`ktx validate --gltf-basisu` 直接报 `error-6304`、`warning-5004`（非合规但被 libktx 接受）。因此脚本在 modern 路径默认补齐：

| `--format` | 默认 `--assign-tf` | 默认 `--assign-primaries` |
|---|---|---|
| `*_SRGB`（如 `R8G8B8A8_SRGB`） | `srgb` | `bt709` |
| 其他（如 `R8G8B8A8_UNORM`） | `linear` | `none` |

在 `-- <extra args>` 中显式传 `--assign-tf` / `--assign-primaries` 时，脚本不再追加默认值。legacy 路径对应传 `--assign_oetf` / `--assign_primaries`，保证 UASTC 产物为 LINEAR + UNSPECIFIED。

## 等价命令对照（本项目）

### ETC1S（颜色贴图）

```bash
# 旧（4.x）
toktx --t2 --encode etc1s --clevel 5 --qlevel 255 --genmipmap --assign_oetf srgb --assign_primaries bt709 out.ktx2 in.png
# 新（5.x）
ktx create --format R8G8B8A8_SRGB --encode basis-lz --clevel 5 --qlevel 255 --generate-mipmap --assign-tf srgb --assign-primaries bt709 in.png out.ktx2
```

### UASTC（法线 / 线性数据）

```bash
# 旧（4.x）
toktx --t2 --encode uastc --uastc_quality 3 --genmipmap --assign_oetf linear --assign_primaries none out.ktx2 in.png
# 新（5.x）
ktx create --format R8G8B8A8_UNORM --encode uastc-ldr-4x4 --uastc-quality 3 --generate-mipmap --assign-tf linear --assign-primaries none in.png out.ktx2
```

两条路径默认都生成完整 mip 链（`--generate-mipmap` / `--genmipmap`）。

脚本调用方式不变：

```bash
./gltf/compress_ktx2.sh albedo.png albedo.ktx2 etc1s
./gltf/compress_ktx2.sh normal.png normal.ktx2 uastc
./gltf/compress_ktx2.sh albedo.png albedo.ktx2 etc1s --format R8G8B8_SRGB
./gltf/compress_ktx2.sh normal.png normal.ktx2 uastc -- --zstd 18
./gltf/compress_ktx2.sh normal.png normal.ktx2 uastc --legacy   # 强制走 toktx
```

## 格式（`--format`）选择注意事项

旧脚本未声明色彩空间，`toktx` 按输入文件推断；v5 必须显式给出 `--format`，它是语义的一部分，脚本据此附带对应的 `--assign-tf/--assign-primaries`：

| 贴图类型 | 建议 `--format` | 说明 |
|---|---|---|
| Base Color / Emissive（PNG 为 sRGB） | `R8G8B8A8_SRGB`（无 alpha 可 `R8G8B8_SRGB`） | 默认赋 `srgb` + `bt709` |
| Normal / ORM（线性数据） | `R8G8B8A8_UNORM` 或 `R8G8B8_UNORM` | 默认赋 `linear` + `none`，满足 KHR_texture_basisu |
| 仅 RG 的法线（2 通道） | `R8G8_UNORM` | 配合 `--normal-mode` 时输出 X+Y 两通道 |

排查方式：`--warn-on-color-conversions` 显式告警，或 `--fail-on-color-conversions` 让隐式转换直接失败，避免颜色被静默改掉。

## 可选增强（按需加在 `--` 之后）

- UASTC 减小磁盘体积：`-- --zstd 18`（等价旧 `--zcmp 18`；`--zstd`/`--zlib` 不能与 basis-lz 合用，脚本会把 ktx 的 fatal 原样返回非 0 退出码）。
- 法线贴图：`-- --normal-mode`（输出 2 通道 X+Y；shader 需恢复 Z）；长度未归一化时先 `--normalize`。
- 质量对比：`-- --compare-ssim` / `--compare-psnr` 输出 SSIM/PSNR。
- 校验：`ktx validate --gltf-basisu out.ktx2`（检查 KHR_texture_basisu 的尺寸/布局/色彩空间约束；4.4 与 5.0-rc2 的 `ktx validate` 均有 `-g/--gltf-basisu`）。脚本已在 modern 路径自动执行，失败仅告警，`KTX_NO_VALIDATE=1` 可跳过。
- 查看：`ktx info out.ktx2`；回读：`ktx extract`。

## 确定性 / CI 注意

- 已知问题：GCC 构建的 libktx 在 x86_64 与 arm64 上 zlib deflate 结果可能非逐位一致（跨架构产物哈希不可比）。
- UASTC RDO 多线程结果每次运行不同；需要可复现时用 `--threads 1`（或 UASTC RDO 的确定性开关）。
- `ktx create` 的 `--uastc-quality` 与 `--clevel/--qlevel` 默认值相较 `toktx` 有调整；显式传参即可保持旧行为（脚本已固定传入）。
- 生成 mipmap 时默认 wrap mode 改为 `CLAMP`（与旧 `toktx` 一致）。

## libktx API 变更（仅后续接入 C/C++ 工具时相关）

- `ktxBasisParams.uastc`（bool）→ `codec`（`KTX_BASIS_CODEC_NONE/ETC1S/UASTC_LDR_4x4/UASTC_HDR_4x4/UASTC_HDR_6x6_INTERMEDIATE`）。
- `ktxBasisParams.compressionLevel` → `etc1sCompressionLevel`。
- Windows 上 `ktx_off_t` 由无符号改为有符号。
- DFD JSON 输出字段 `channelType` → `channelId`（影响 `ktx info` / `ktx compare` 的 JSON 解析）。
- CMake 最低版本 3.23；feature 开关改名并加前缀（`LIBKTX_FEATURE_KTX1/KTX2/VK_UPLOAD/GL_UPLOAD/ETC_UNPACK`）。

## 版本策略建议

v5.0.0-rc2 是预发布版（其遵循的 KTX 规范 Document Revision 5 尚未定稿），不建议直接作为唯一生产版本：

1. **现状保持**：固定 KTX-Software 4.4.x（`ktx` 与 `toktx` 并存，脚本自动走 modern 的 `ktx create`；只有旧 `toktx` 时才走 legacy）。
2. **并行试点**：CI 额外安装 5.0.0-rc2，用 `--modern`/默认 `ktx` 路径跑同一批贴图，对比体积、SSIM/PSNR（`--compare-ssim`）与 `ktx validate --gltf-basisu` 结果。
3. **切换条件**：Cocos Creator 目标版本能导入生成的 KTX2、微信小游戏真机转码正常后，再统一升 v5，脚本无需改动（自动走 modern 路径）。
   **2026-12-25 实测：Cocos Creator 3.8.8 不支持 `KHR_texture_basisu`**（内嵌 KTX2 解码报 `Unknown image type`，standalone `.ktx2` 仅导入为通用 `cc.Asset`，不是 `Texture2D`）。因此 KTX2 产物目前**不可交付给 Cocos 3.8.x**，仅供已确认支持 KTX2/Basis 转码的运行时使用；Cocos 目标的贴图压缩请使用引擎构建期纹理压缩（详见 `gltf/GLB_OPTIMIZATION.md` §2.5 与 `cocos/INTEGRATION.md`）。
4. **回退**：`--legacy` 强制 `toktx`，或把 PATH 中的 `ktx` 移除即回退到 4.x `toktx` 路径。

## 实测记录（2026-12-25）

环境：Windows x64；KTX-Software **5.0.0-rc2**（`ktx version: v5.0.0-rc2~3`）与 **4.4.2** 官方安装包；输入为 64×64 PNG（albedo / normal）。命令与结果：

| 用例 | 实际行为 | 结果 |
|---|---|---|
| v5 modern `etc1s` | 见上方命令对照 | `levelCount=7`、`KTX_SS_BASIS_LZ`、ETC1S、SRGB/BT709；`ktx validate --gltf-basisu` 通过 |
| v5 modern `uastc` | 见上方命令对照 | `levelCount=7`、UASTC、LINEAR/UNSPECIFIED；validate 通过 |
| v5 `uastc -- --zstd 18` | `--zstd 18` 追加在默认参数之后 | `supercompressionScheme=KTX_SS_ZSTD`；validate 通过 |
| v5 `etc1s -- --zstd 18` | ktx 报 `Cannot encode to BasisLZ and supercompress with Zstd.` | 退出码 1（预期） |
| 4.4.2 自动（`ktx` + `toktx` 都在） | 选中 modern；`--encode uastc`（自动降级，不用 `uastc-ldr-4x4`） | 通过，validate 通过 |
| 4.4.2 仅 `toktx` 在 PATH | 自动走 legacy，命令见上方对照 | 通过；`levelCount=7`，UASTC 为 LINEAR/UNSPECIFIED |

实测中修复的 4 个问题：ETC1S 未生成 mip、UASTC 默认色彩空间不合规、4.3/4.4 不认 `uastc-ldr-4x4`、legacy 误用 `--mipmap` 且 UASTC 未赋线性。

## 验收清单

- [x] `compress_ktx2.sh albedo.png albedo.ktx2 etc1s` → 日志打印 `ktx create --format R8G8B8A8_SRGB --encode basis-lz --clevel 5 --qlevel 255 --generate-mipmap --assign-tf srgb --assign-primaries bt709 ... input.png output.ktx2`
- [x] `ktx info albedo.ktx2` 显示 BasisLZ（`KHR_DF_MODEL_ETC1S`）、`KHR_DF_TRANSFER_SRGB`/`BT709`、`levelCount=7`（64×64 → 完整 mip 链）
- [x] `compress_ktx2.sh normal.png normal.ktx2 uastc` → `--encode uastc-ldr-4x4 --uastc-quality 3 --generate-mipmap --assign-tf linear --assign-primaries none`，`ktx info` 显示 `KHR_DF_MODEL_UASTC`、`LINEAR`/`UNSPECIFIED`、`levelCount=7`
- [x] `ktx validate --gltf-basisu` 对 etc1s / uastc / uastc+zstd / 4.4 两种路径的产物均返回成功
- [x] `-- --zstd 18` 对 uastc 生效（`KTX_SS_ZSTD`）；对 etc1s 报错并返回非 0（预期）
- [x] 旧环境（PATH 中只有 `toktx`）自动走 legacy：`toktx --t2 --encode etc1s|uastc ... --genmipmap ... OUT IN`；PATH 中同时有 4.4 的 `ktx` 时优先走 modern；`--legacy` 可强制 legacy
- [ ] 产物接入 glTF `KHR_texture_basisu` 并在 Cocos 目标版本 + 真机验证转码 — **2026-12-25 实测失败**：Cocos Creator 3.8.8 警告 `未支持的 GLTF 扩展：KHR_texture_basisu`，内嵌图片 `Importer exec failed / Unknown image type`，仅生成 `UnnamedTexture-*` 占位贴图；`.ktx2` 独立文件仅导入为 `cc.Asset`。在 Cocos 支持前，Cocos 目标改用 PNG/JPEG 标准 GLB + 引擎构建期纹理压缩（见 `gltf/GLB_OPTIMIZATION.md` §2.5）
