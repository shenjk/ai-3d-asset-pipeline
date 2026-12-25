# Cocos Creator 集成说明

目标版本：Cocos Creator 3.8.4+（实际项目版本必须固定并回归测试）。

## 推荐导入策略

1. 第一阶段只导入 Blender 导出的标准 GLB，确认节点层级、PBR 材质、贴图、动画均正确。
2. 使用 Cocos Creator 自身的构建和纹理压缩能力，按微信小游戏与 PC 分别构建。
3. 不要默认将 `EXT_meshopt_compression`、`KHR_texture_basisu`、`KHR_mesh_quantization` 或 `EXT_mesh_gpu_instancing` 直接交给 Creator。先验证该版本导入器、构建流程和运行时。
4. 若 Cocos 导入器不支持某扩展，生成标准兼容版；扩展压缩版可供明确支持该扩展的其他 runtime 使用。
5. GLB 导入后检查材质是否发生节点降级。Blender 中复杂节点、程序纹理和体积效果不会自动完整迁移到 glTF PBR。

## Cocos Creator 3.8.8 实测（2026-12-25）

在运行中的 Creator 3.8.8 工程（`Rubiks_Cube`）隔离目录临时导入以下 GLB；测试后已删除临时资产并刷新资产库，未改动工程源码、场景与脚本：

| GLB 变体 | 结果 |
|---|---|
| 标准 GLB（PNG 内嵌贴图，无扩展） | ✅ 导入成功：prefab / mesh / material / ImageAsset（`.png`）/ Texture2D 全部生成 |
| 默认 `optimize_glb.sh` 清理产物（无扩展） | ✅ 导入成功 |
| `KHR_texture_basisu`（KTX2 内嵌贴图） | ❌ 警告 `未支持的 GLTF 扩展：KHR_texture_basisu`；内嵌图导入失败（`Unknown image type`），贴图为占位 |
| `EXT_meshopt_compression` + `KHR_mesh_quantization` | ❌ 整个 GLB 导入失败（`Start offset ... is outside the bounds of the bufferRange`），无 prefab |
| 仅 `KHR_mesh_quantization` | ⚠️ 警告 `未支持的 GLTF 扩展：KHR_mesh_quantization`，不可交付 |
| 独立 `.ktx2` 文件 | ❌ 仅导入为通用 `cc.Asset`（importer `*`），不是 `Texture2D` |

结论：

- 对 Cocos Creator 3.8.x 目标，**只交付无扩展的标准 GLB（PNG/JPEG）**；`KHR_texture_basisu`、`EXT_meshopt_compression`、`KHR_mesh_quantization` 均不可用于当前引擎版本。
- 贴图压缩交给 Cocos 构建面板（按微信小游戏 / PC 目标生成 ASTC/ETC2 等）；不要用 KTX2 替换 GLB 内嵌贴图。
- 扩展版 GLB 仅用于已验证支持这些扩展的其他运行时；升级 Cocos 版本后需重新按本表复测。
- 工具对应：`optimize_glb.sh` / `optimize_geometry.sh` / `optimize_textures.sh` 默认 `cocos-3.8.8` profile（无扩展、PNG/JPEG）；扩展模式必须显式 `--allow-extensions`（或 `--profile open`）；误用扩展产出的 GLB 用 `gltf/normalize_glb.sh` 转回（KTX2→PNG、量化→float32；`EXT_meshopt_compression` 无法反解，会报错拒绝）；导入前用 `gltf/validate_glb.sh <glb> --profile cocos-3.8.8` 卡关。
- 导入器开关与常见问题见 `cocos/IMPORT_SETTINGS.md`；运行时优化见 `cocos/RUNTIME_OPTIMIZATION.md`。

## 场景组织

- 坦克、车辆、可破坏建筑等交互对象保持独立节点。
- 静态且同材质、同空间区域的小型道具可按区域合并，但要保留合理剔除粒度。
- 大量重复树木、碎石、草丛优先评估实例化；需测量实际 Draw Call 和 GPU 性能。
- 将战场按地形区块/视锥可见区域分组，按需加载与释放。
- LOD 切换应避免明显跳变，可使用过渡或抖动策略（视引擎能力）。

## 微信小游戏特别注意

- 以真实目标机型为准测试纹理格式、内存、下载大小、解码时间和 GPU 上传峰值。
- 纹理压缩应由 Cocos 构建目标配置决定，避免把 PC 的纹理资产直接作为微信端最终产物。
- 对首次加载进行分包、预加载和分帧实例化；避免一次性创建数百个复杂对象。
- 监控低端机的 GPU 帧时间和温度降频，而不只看编辑器 FPS。
