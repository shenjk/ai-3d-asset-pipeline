# Cocos Creator 3.8.x 运行时优化

目标：在写实画质不降级的前提下控制 Draw Call、GPU 显存、帧时间与加载峰值。
原则：**先用 `gltf/inspect_glb.py` 与 Cocos 构建结果量化，再改运行时**；任何优化都要在目标机型（微信小游戏真机 + PC）上复测。

## 1. Draw Call

- **同 Mesh + 同 Material 的重复物件**（岩石、树木、路灯、碎石）：启用材质 Instancing（3.8 材质面板 `useInstancing` / 代码 `material.useInstancing = true`），并确保节点共享同一个 Mesh 与 Material 实例（`new Material()` 按实例复制会打断合批）。
- **材质共享**：同一 Glb 不要为每个节点克隆材质；需要变体时用 `MaterialInstance` 或贴图图集，避免拆散合批。
- **静态场景合批**：同区域、同材质的小道具可按区块合并网格（保留碰撞与剔除粒度），不要整场景合并。
- **剔除**：开启视锥剔除；大型建筑按部件拆分以利遮挡剔除；避免把整张地图放进一个 Mesh。
- **阴影**：减少投射阴影的物件数量与光源数；每个投影光源都会增加 Draw Call。

实测：`inspect_glb.py` 的 `geometry.drawCallsEstimate` = 每个场景节点上每个 primitive 计数之和，改完 GLB 后对比该值，再在 Cocos Profiler 里看实际 `Render / Draw Call`。

## 2. LOD

- **资产侧**：`gltf/generate_lod.py` 产出 `<stem>_lod1.glb`…（整文件统一比例、`-noq` 无扩展）。hero 资产优先 `blender/lod_generator.py` 做对象级 LOD。
- **引擎侧**：
  - 3.8 导入了 LOD 模型可在 GLB 导入器勾选 `lods` 由 LOD0 自动生成（见 `IMPORT_SETTINGS.md`）；已有 `_lodN.glb` 时用 `cc.LODGroup` 手动挂载各级节点，不要重复生成。
  - 屏幕比例阈值参考 `config/lod_profiles.json` 的 `cocos_budget.max_screen_ratio_thresholds`（0.5 / 0.15 / 0.05 为起点，需按镜头与设备实测）。
  - 切换跳变明显时加过渡（淡入淡出/交叉）或缩小阈值间距；不要对 hero 近景设过激的 LOD1 比例。
- 阴影级联/阴影距离与 LOD 一起调，避免远物件仍投影。

## 3. 贴图与显存

- 构建面板按平台选压缩格式（ASTC/ETC2 等）与最大尺寸；GPU 显存取决于解码后的压缩格式与分辨率，不取决于 PNG/JPEG 文件大小。
- 2048² RGBA8 解码 ≈ 16 MiB；mobile 低端机把 ORM/Emissive 降到 1024 或 512，hero 近景才上 4096（参考 `config/glb_optimization_profiles.json` 的 `cocos_budget`）。
- Normal/ORM 不转 JPEG；BaseColor/Emissive 在 `alphaMode` 全 OPAQUE 时可用 JPEG（`--textures standard`）。
- 动态加载的贴图用完 `texture.destroy()` / 释放资源包，避免常驻多套变体。

## 4. 加载与内存

- 按战场区块/场景拆分资源包，首屏只加载可见区域；预加载下一区块，别一次实例化数百个复杂 prefab。
- 复用 prefab 实例池（炮弹、碎石、特效），避免频繁 instantiate/destroy 触发 GC。
- 用 `assetManager` 的引用计数与 `releaseAsset` 管理整包释放；加载完成后释放中间 `ImageAsset` 不必要副本。
- 真机关注：首屏加载时间、解码后内存峰值、温度降频；PC 低/中/高配置分档记录。

## 5. 测量与记录

1. `./gltf/validate_glb.sh out.glb --profile cocos-3.8.8` 通过。
2. `./gltf/inspect_glb.py out.glb --output reports/out.json` 记录三角面、Draw Call 估算、贴图显存估算。
3. Cocos 编辑器 Profiler：Render / Draw Call、Frame Time（CPU/GPU）、Texture Memory、Memory。
4. 真机：帧率、帧时间分布、内存峰值、首屏时间、发热。
5. 验收项与记录表见 `cocos/performance_acceptance.md`；验收不通过先回退最近一次改动（保留每步生成前的备份）。
