# Cocos Creator 3.8.8 GLB 导入设置

适用：把标准 GLB（`gltf/optimize_glb.sh` 的 `cocos-3.8.8` profile 产物：无扩展、PNG/JPEG 贴图）导入 Cocos Creator 3.8.8。
前置：先过 `./gltf/validate_glb.sh out.glb --profile cocos-3.8.8`，确保 `extensionsRequired` 为空、`extensionsUsed` 白名单、图片仅 PNG/JPEG。

> 下列导入器选项来自本机 Creator 3.8.8 编辑器 schema（`app.asar` 内 glTF importer 定义）；编辑器 UI 文案/位置以实际版本为准。所有开关都应在目标设备上验证后再落到项目默认值。

## 1. 导入器选项（3.8.8）

| 选项 | 子项 | 作用 | 写实资产建议 |
|---|---|---|---|
| `meshOptimize` | `vertexCache` / `vertexFetch` / `overdraw` | 导入时做顶点缓存/取数/过度绘制重排（引擎内 meshopt） | 可开；本质是无损或近无损索引重排，但会改动顶点顺序，需回归动画/蒙皮 |
| `meshCompress.encode` / `.compress` / `.quantize` | — | 导入时量化/压缩网格数据（引擎内编码） | 默认**关闭**；开启后要确认碰撞/轮廓/蒙皮表现，且该压缩只在 Cocos 资产内生效，不回写 GLB |
| `meshSimplify` | — | 导入时自动减面 | 默认**关闭**。减面比例引擎自动决定、不看轮廓；已由 `optimize_geometry.sh --simplify` 或 LOD 脚本处理过的资产不要再叠 |
| `meshCluster` | — | 网格聚类（供集群/合批使用） | 写实独立物件默认关闭；大量同屏碎件再评估 |
| `lods.enable` | `hasBuiltinLOD` / `options[{faceCount, screenRatio}]` | 导入时由网格自动生成 LOD 级别 | 若已用 `generate_lod.py` 产出 `_lodN.glb`，用独立资产手动挂 LOD，**不要**再自动生成；无 LOD 资产时可开启，`screenRatio` 参考 `config/lod_profiles.json` 的 `cocos_budget` |

推荐基线（写实中型战场资产）：

- `meshOptimize`: 开（`vertexCache`/`vertexFetch`）
- `meshCompress`: 关（先用标准 GLB 验证画质，再按需开启并真机对比）
- `meshSimplify`: 关
- `meshCluster`: 关
- `lods`: 无预制 LOD 时可开；已有 `_lodN.glb` 时关

## 2. 贴图导入要点

- 标准 GLB 内嵌图片导入后成为 `ImageAsset`（`.png` / `.jpg`）→ `Texture2D`。
- GPU 压缩格式在 **Cocos 构建面板的纹理压缩配置** 里按平台选（微信小游戏 / PC 各自的 ASTC/ETC2 等），不要提前把 KTX2 塞进 GLB（3.8.8 实测不支持 `KHR_texture_basisu`）。
- 贴图导入类型：BaseColor/Emissive 用 sRGB；Normal 用 Normal Map 类型；ORM（AO/Roughness/Metallic）关 sRGB。
- 最大尺寸与 mipmap 由贴图资产设置/构建配置决定；`optimize_textures.sh --mode standard` 只做 PNG/JPEG 层面缩放与有损转换，不降 GPU 显存（2048² RGBA8 解码约 16 MiB）。
- Normal / ORM 保持 PNG：脚本已强制不转 JPEG，别在资源管线外手动转。

## 3. 导入后核对清单

- [ ] 控制台无 `未支持的 GLTF 扩展` 警告
- [ ] prefab 层级与 GLB 节点名一致，命名空节点（`TurretPivot` 等）仍在
- [ ] 材质槽：BaseColor / Normal / ORM / Emissive 均指向正确贴图，无 `UnnamedTexture-*` 占位
- [ ] 透明材质 `alphaMode` 为 BLEND/MASK 的仍是 PNG
- [ ] 动画/skin 正常（如适用）
- [ ] prefab 未出现多余空节点或合并后的命名丢失
- [ ] 记录导入前后 `inspect_glb.py` 的三角面、Draw Call 估算、贴图显存估算

## 4. 常见问题

| 现象 | 原因 | 处理 |
|---|---|---|
| `未支持的 GLTF 扩展：KHR_texture_basisu`，贴图缺失 | GLB 内嵌 KTX2 | `./gltf/normalize_glb.sh in.glb out.glb` 转回 PNG |
| 整个 GLB 导入失败，日志 `Start offset ... outside the bounds` | `EXT_meshopt_compression` | 无法反解，回源重新导出；参见 `gltf/GLB_OPTIMIZATION.md` §2.5 |
| 告警 `未支持的 GLTF 扩展：KHR_mesh_quantization` | 量化几何 | `normalize_glb.sh` 会 `dequantize` 还原 float32 |
| 独立 `.ktx2` 导入只是 `cc.Asset` | 3.8.8 无 KTX2 贴图导入器 | 不使用 KTX2，走构建期压缩 |
