# Garmin Forerunner 265 (`fr265`) RideNav & Connect IQ 插件 — 完整交接文档（Handoff for GPT）

> **交接时间**：2026-12-29
> **工作区根目录**：`f:\code\Garming-apps`（私有自用仓库，勿公开推送 `developer_key/`）
> **目标设备**：**Garmin Forerunner 265 (`fr265`)**（46mm，416×416 圆形 AMOLED 触屏，内置蓝牙音乐，CIQ `5.2.0`，非 `fr265s`）+ **安卓手机**
> **开发者密钥**：`f:\code\Garming-apps\developer_key\developer_key`
> **Connect IQ SDK 路径**：`C:\Users\hao\AppData\Roaming\Garmin\ConnectIQ\Sdks\connectiq-sdk-win-9.3.1-2026-12-07-7ab200325`

---

## 一、已完成的全部工作日志（Milestones）

### 阶段 1：自研 Garmin Connect IQ 全栈调试与仿真插件（已完成并通过 32/32 验收）
- **插件全局安装位置**（与 Antigravity 其他插件统一管理，已被自动发现并启用）：
  `C:\Users\hao\.gemini\config\plugins\garmin-connectiq\`
- **目录结构**：
  - `plugin.json` / `mcp_config.json` / `README.md`
  - `rules/AGENTS.md`（FR265 开发铁律与内存上限）
  - `skills/garmin-ciq-dev/SKILL.md`（标准开发/仿真/烧屏检测/调试工作流）
  - `server/__init__.py`
  - `server/sdk.py`（SDK / 设备元数据 / 离线 API 文档索引 / 项目脚手架）
  - `server/compiler.py`（`monkeyc` 编译、严苛类型检查 `-l 2`、Release `.prg` 与部署自检）
  - `server/simulator.py`（Windows DPI 感知仿真器控制、按键/触屏注入、菜单触发、简体中文 `lang_zhs` 切换、截屏+AMOLED 烧屏像素统计、`View Memory` 内存读取、Run No Evil 单元测试执行）
  - `server/debugger.py`（`mdd` 交互式断点调试会话）
  - `server/server.py`（FastMCP 24 个 MCP 工具入口）
- **空白模板测试工程**（已全部编译/仿真验证）：
  - `watchface/wf1`、`app/app1`、`datafield/df1`、`widget/widget1`、`audio/audio1`

### 阶段 2：核心手表应用 `RideNav`（已完成、验证并生成最新 Release `.prg`）
- **工程路径**：`f:\code\Garming-apps\app\RideNav`
- **最新正式包（可直接 USB 拷贝至 FR265 `GARMIN\Apps\`）**：
  `f:\code\Garming-apps\app\RideNav\bin\RideNav_fr265_release.prg`（`71,788 bytes`，0 错误 0 警告，5/5 单元测试通过，运行时内存 `86.0 / 763.6 KB`，`onUpdate()` 分配 `0`）
- **核心代码清单**：
  - `manifest.xml`：`fr265`，`minApiLevel="5.2.0"`，语言 `zhs`+`eng`，权限：`Communications`、`Fit`、`FitContributor`、`PersistedContent`、`Positioning`、`Sensor`、`SensorHistory`、`UserProfile`
  - `source/GeoMath.mc`：Haversine、方位角、Web Mercator 坐标转换、点到折线距离、速度/心率/压力/坡度 RGB 调色
  - `source/RideState.mc`：持久化设置/收藏点（含系统路点写入）、3 种运动模式（`cycling` 骑行 / `hiking` 徒步 / `walking` 步行，匹配 `Activity.SPORT_CYCLING`/`SPORT_HIKING`/`SPORT_WALKING` + `bike`/`walk` 路径模式）、3 档服务器切换（`0=ridenav-worker.luohao-dev.workers.dev`、`1=nav.luohao-dev.com`、`2=http://127.0.0.1:8787`）、原生 `ActivityRecording.Session` 完整记录与自动同步手机佳明 App、3 秒转向全屏弹窗状态、240 点有界轨迹缓冲
  - `source/NavEngine.mc`：偏航检测（>35m 持续 5 秒）、100m 预告 & 30m 临近转向、到达检测（25m）、方向区分轻震动波形（`Attention.VibeProfile`）、PRTS 方向合成提示音（`Attention.ToneProfile`）及切换佳明原生音（`TONE_START`）
  - `source/TileCache.mc`：300 块本地持久离线缓存（`Application.Storage`，满盘自动 LRU 淘汰）+ 12 块 RAM LRU；直连无水印 ArcGIS 全球暗色/街道图源（`World_Dark_Gray_Base` / `World_Street_Map`，注意 URL 为 `/{z}/{y}/{x}`）；支持手动 **蓝牙更新当前 3×3** 与 **Wi-Fi 双比例尺沿线批量缓存（最多 90 块，通过 `SyncDelegate`）**
  - `source/NetClient.mc`：`/api/route` 路线请求、`/api/route.fit` 下载二进制 `.FIT` 写入系统路线库并 `System.exitTo(course.toIntent())` 拉起原生导航（实现锁屏安卓蓝牙耳机真人语音 + 音乐混音共存）、`/api/waypoints` 同步手机网页预选点
  - `source/MapView.mc`：明日方舟 PRTS 战术工业风 UI（45°斜切框、角标、表圈刻度、无开机音效与上线弹窗、字体零重叠）；跨级缩放无缝兜底渲染（放大 `z-1/z-2`、缩小 `z+1` 永不黑屏）；左下角闪烁 `等待GPS / 搜星中 / GPS信号弱` 警示框；四周透明→边缘渐深的心率/压力/坡度光晕滤镜 + 速度染色骑行轨迹；四角实体键对应图标（左 `+`/`-`，右 `≡`/`↩`）；**3 秒全屏转向/掉头/偏航大箭头弹窗（带倒计时条）**
  - `source/MapDelegate.mc`：四角键位映射——`UP/DOWN` 缩放（**绝不拦截长按 `DOWN`，保留原生蓝牙音乐暂停/切歌/音量**）、`START` 进菜单（长按一键收藏）、`BACK` 返回（选点回 GPS / 弹窗提前关闭 / 主图呼出运动模式存档）；单指拖动十字选点；点底栏切 5 种人体数据滤镜；点顶栏复播 3 秒转向弹窗
  - `source/Menus.mc`：快捷操作菜单（含「同步手机网页选点」「更新离线地图」「完整系统与设置」）、6 大类简体中文主菜单、明日方舟风 `SportModeSaveView`（导航结束/到达/按 BACK 选 `01 骑行 / 02 徒步 / 03 步行` 并同步手机佳明 App）与 `WorkoutSummaryView` 归档总结页
  - `source/RideNavApp.mc`：启动启用 **GPS + 北斗 + GLONASS + Galileo L1/L5** 多星双频定位 + 立即读取 `Position.getInfo()` 上次位置居中
  - `source/RideNavTests.mc`：5 项 Run No Evil 单元测试（全部通过）
  - `USER_MANUAL.md`：面向用户的完整使用手册

### 阶段 3：云端后端部署（Cloudflare Workers + 自定义域名已上线）
- **后端代码目录**：`f:\code\Garming-apps\backend\ridenav-worker\`
  - `geo.mjs`（WGS-84 ↔ GCJ-02 <0.5m 互转、Haversine、Douglas-Peucker ≤80 点抽稀）
  - `fit-encoder.mjs`（纯 JS 二进制 Garmin `.FIT` v2.0 路线编码器，含头/尾 CRC-16 与 `course_point` 转向节点，已通过 FR265 原生 `Launch Course?` 实测）
  - `providers.mjs`（FOSSGIS 骑行/步行 OSRM + 高德 `AMAP_KEY` 可选切换 + `/api/search` 地标搜索 + `/api/revgeo` 逆地理编码 + ArcGIS 瓦片代理）
  - `picker-html.mjs`（刚升级并部署上线！手机端精细选点网页：默认 **高德详图** + **高德卫星混合图** + **OSM 骑行路网** 3 图层切换、顶部地标搜索与经纬度粘贴、点图自动识别路名/地标、前端内置精确 GCJ-02 ↔ WGS-84 纠偏确保同步到佳明手表零偏移）
  - `worker.mjs`（Cloudflare Worker + 免费版 SQLite Durable Object `RideNavStore`，口令鉴权默认 `265265`）
  - `local-server.mjs`（本地零依赖 Node 开发服务器 `127.0.0.1:8787`）
  - `test.mjs`（4/4 单元测试通过）
  - `wrangler.jsonc`
- **Cloudflare 线上资源（账号 `hakasorama@gmail.com`，Account ID `973647891f21fb9da9996a6a003fb552`）**：
  - Worker 名称：`ridenav-worker`（已部署含最新高德详图网页版的 5 个模块）
  - 线上域名 1（专属域名，已激活 `active`，Universal SSL `*.luohao-dev.com` 已签发，Worker 路由 `nav.luohao-dev.com/*` 已绑定）：**`https://nav.luohao-dev.com/`**
  - 线上域名 2（备用 `workers.dev`）：**`https://ridenav-worker.luohao-dev.workers.dev/`**
  - 阿里云 DNS 已改为 `kanye.ns.cloudflare.com` / `val.ns.cloudflare.com`（Zone ID `6396098c7e1f7cd46cb31b81bdd8f895`）
  - 接口清单：
    - `GET /` — 手机端高德/卫星/OSM 精细选点收藏页面
    - `GET /api/health` — 健康检查（返回是否配置了 `AMAP_KEY`）
    - `GET /api/route?token=...&from=lat,lon&to=lat,lon&mode=bike|walk&max_pts=80&provider=auto|osrm|amap`
    - `GET /api/route.fit?token=...&from=...&to=...&mode=bike|walk&name=...`
    - `GET / POST /api/waypoints?token=...`
    - `GET /api/search?token=...&q=...&near=lat,lon`
    - `GET /api/revgeo?token=...&lat=...&lon=...`

---

## 二、`garmin-connectiq` 插件位置与完整用法（给接手模型的速查）

- **插件路径**：`C:\Users\hao\.gemini\config\plugins\garmin-connectiq\`
- **技能文档**：`C:\Users\hao\.gemini\config\plugins\garmin-connectiq\skills\garmin-ciq-dev\SKILL.md`
- **开发规则**：`C:\Users\hao\.gemini\config\plugins\garmin-connectiq\rules\AGENTS.md`

### 1. 通过 MCP 工具调用（共 24 个工具，Server 名 `garmin-connectiq_garmin_connectiq`）
- **环境与文档**：`ciq_env_info`、`ciq_list_devices`、`ciq_device_info(device="fr265")`、`ciq_search_docs(query=...)`、`ciq_get_doc(symbol_or_path=...)`
- **工程与编译**：`ciq_create_project`、`ciq_manifest_edit`、`ciq_build(project_dir, device="fr265", typecheck=2, optimization=2, warn=True, release=False)`、`ciq_deploy_check(project_dir, device="fr265", build_release=True)`
- **测试与仿真**：`ciq_run_tests(project_dir, device="fr265")`、`ciq_sim_start`、`ciq_sim_run`、`ciq_sim_status(include_memory=True)`、`ciq_sim_stop`、`ciq_sim_logs`、`ciq_sim_menu(action="lang_zhs" | "ble_connected" | ...)`、`ciq_sim_input(action="button"|"tap"|"swipe", button="enter"|"esc"|"up"|"down"|"menu")`、`ciq_sim_screenshot(device="fr265", crop_display=True, save_path=...)`、`ciq_sim_window`、`ciq_sim_fs`
- **断点调试 (`mdd`)**：`ciq_debug_start`、`ciq_debug_command`、`ciq_debug_inspect`、`ciq_debug_stop`

### 2. 直接 Python 导入用法（推荐用于批量 E2E 自动化脚本，绕过常驻 MCP 旧进程缓存）
```python
import sys
from pathlib import Path
sys.path.insert(0, r"C:\Users\hao\.gemini\config\plugins\garmin-connectiq\server")
import compiler, simulator
from simulator import SIM

PROJ = Path(r"f:\code\Garming-apps\app\RideNav")
# 1. 编译
b = compiler.build_project(PROJ, device="fr265", typecheck=2, optimization=2)
# 2. 单元测试
ut = SIM.run_unit_tests(PROJ, device="fr265", timeout=45.0)
# 3. 启动仿真 + 切简体中文(必须在加载 fr265 后切!) + 截屏
SIM.stop()
SIM.run_app(PROJ, device="fr265", rebuild=False, capture_seconds=2.5)
SIM.trigger_menu(action="lang_zhs", wait_ms=300)
SIM.trigger_menu(action="ble_connected", wait_ms=200)
SIM.run_app(PROJ, device="fr265", rebuild=False, capture_seconds=1.8)
SIM.screenshot(device="fr265", crop_display=True, save_path="screen.png")
# 4. 打包 Release .prg
dep = compiler.deploy_check(PROJ, device="fr265", build_release=True, copy_to_watch=False)
SIM.stop()
```

---

## 三、关键避坑清单与用户偏好（接手必看）

1. **绝不可猜 Monkey C API**：始终用 `ciq_search_docs` / `ciq_get_doc` 查离线 SDK 文档；FR265 无 `MapTrackView`，采用 `Graphics.Dc` 自绘；`instanceof Numeric` 运行时非法，需分类型判断。
2. **模拟器中文字体**：必须加载 `fr265` 后再点 `Settings/Language/Chinese (Simplified) (zhs)`，否则退回 `ww` 字体出现 `◆?` 乱码；不要使用特殊 Unicode 符号（如 `♥`/`→`/`●`），用矢量绘制。
3. **地图瓦片与 `makeImageRequest`**：佳明 `Communications.makeImageRequest()` 走佳明云端图片转码代理——因此**不可指向 `127.0.0.1`**，且 CartoDB 对佳明云端 IP 会返回 `API KEY REQUIRED` 水印；手表端必须用 **无水印 ArcGIS 直连 URL (`/{z}/{y}/{x}`)**，而网页端高德地图（GCJ-02）由前端精确转成 WGS-84 再存入云端。
4. **用户明确偏好（已全部落实，后续改动勿破坏）**：
   - 视觉语言：**明日方舟 PRTS 战术工业风**，**字体绝不可重叠**，**不要开机音效和开机上线弹窗**，界面**不要出现“瓦片”字样**。
   - 按键布局：**左 `UP/DOWN` 缩放 `+`/`-`**（**长按 `DOWN` 绝对不能拦截**，保留原生蓝牙音乐），**右 `START` 进菜单**，**右 `BACK` 返回**。
   - 地图与滤镜：默认**四周透明→边缘渐深心率滤镜 + 速度染色轨迹**；左下角等待 GPS 醒目提示框；主动选蓝牙/Wi-Fi 更新离线地图；尽可能多存（300 块）且缩放不黑屏。
   - 导航提示：转弯/掉头/偏航触发 **3 秒全屏大箭头弹窗 + 方向提示音 + 轻震动**；支持写入 `.FIT` 系统路线库启用蓝牙耳机真人语音。
   - 结束归档：弹出 **骑行 / 徒步 / 步行** 运动模式选择页，保存并自动同步至手机佳明 App。
5. **后续可选增强方向（用户如提出可继续做）**：
   - 如用户申请到免费高德 Web 服务 `AMAP_KEY`，用 Cloudflare Worker Secret 写入 `AMAP_KEY`，`/api/route`、`/api/search`、`/api/revgeo` 会**零代码修改自动升级为高德官方骑行/步行规划与高德 POI 搜索**。
   - 如用户想让手表端默认服务器直接为 `nav.luohao-dev.com`（目前为 `serverMode=0` 即 `workers.dev`，菜单可 1 键切换为 `nav.luohao-dev.com`），只需将 `RideState.mc` 中 `serverMode` 默认值改为 `1` 重打 Release 包即可。
   - 注意用户家里 iStoreOS 路由器开启了 Fake-IP 代理（`198.18.x.x`），刚修改域名 DNS 时可能缓存旧 NXDOMAIN 几分钟，实测 Cloudflare 边缘 IP（`104.21.46.103`）已 100% 正常响应。
