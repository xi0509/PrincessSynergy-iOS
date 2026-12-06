# プリンセスシナジー → iOS 移植工程

把这部 **RPG Maker MV 1.6.1 + NW.js** 的 PC 游戏装进 iPhone / iPad 的完整方案：
一个原生 WKWebView 外壳 + 一个离线预处理脚本 + 一套可复现的打包流程。

游戏本体（`www/`，12240 个文件 / 2053 MB）已经在 `build/` 里处理好了，
可以直接跳到 [步骤 2](#步骤-2先用手上的-safari-验证不编译) 或 [步骤 3](#步骤-3xcode-打包)。

装到手机、递给朋友、上架的分步操作见 **[docs/install-and-sign.md](docs/install-and-sign.md)**
（免费 7 天自签 / TrollStore / Ad Hoc / TestFlight / App Store 五条路线 + 报错对照表）。

---

## 这个工程解决了什么

| 原版的问题 | 处理方式 |
| --- | --- |
| 桌面版是 NW.js 套 Chromium，iOS 上没有 NW.js | MV 的 JS 本体能在 WKWebView 里跑，用一个 3.9MB 的 Swift 外壳承载 |
| 资源加密：4584 个 `.rpgmvp` + 4113 个 `.rpgmvo`，`System.json` 里有 `encryptionKey` | `prepare_game.py` 离线解密成 `.png` / 音频，并把 `hasEncrypted*` 置 false（省掉启动时 8000+ 次 XHR+blob） |
| 音频是 Ogg Vorbis，iOS 的 WebAudio 不支持 | ffmpeg 转 AAC（`.m4a`），码率按目录分档，shim 里把 `AudioManager.audioFileExt()` 固定成 `.m4a` |
| 存档走 NW.js 的 `fs.writeFileSync`，WKWebView 里没有 `fs` | 主路径 localStorage（MV 的 web 分支），同时镜像到 `Documents/Save/*.rpgsave`，格式与 PC 版完全一致，可互拷 |
| 移动端 UA 会让 MV 去找不存在的 `.rpgmvm` | 强制 `audioFileExt = '.m4a'`，并且所有资源由本机 HTTP 服务提供 |
| 触摸第一次点击之前 AudioContext 是 suspended，BGM 不出声 | 全屏“轻触屏幕开始”门 + `ctx.resume()` + 播一个 1 帧静音 buffer 彻底解锁 |
| 没有键盘：跳过要用 S、自动要用 A、日志要 Shift、地图菜单是右键 | 常驻半透明虚拟手柄：左侧 8 向方向盘、右侧 6 个圆钮，合成 keyCode / 右键 MouseEvent；对话窗打开时整体上抬让位 |
| 1440×810 画布在手机上要等比缩放，还要防双指缩放 | viewport 锁死 + `gesturestart/touchmove` 拦截 + canvas 交给 MV 自己算 scale |
| 中文补丁的字体是 `SimHei`，iOS 没有 | `Window_Base.prototype.standardFontFace` 改成 PingFang SC / Heiti SC，并强制 `isChinese()` |

---

## 目录结构

```
PrincessSynergy-iOS/
├─ project.yml                      XcodeGen 工程描述（一条命令生成 .xcodeproj）
├─ GameApp/                         Swift 外壳
│  ├─ AppDelegate.swift             @main + RootViewController（游戏/向导切换）
│  ├─ GameViewController.swift      WKWebView + 悬浮菜单 + AVAudioSession 中断处理
│  ├─ SetupViewController.swift     首次启动的导入向导（zip / 文件夹）
│  ├─ GameLibrary.swift             安装位置、解压、校验、存档种子
│  ├─ LocalHTTPServer.swift         进程内 127.0.0.1 HTTP 服务（含 Range 与存档镜像）
│  ├─ Info.plist                    横屏、文件共享、ATS 本地网络、zip 关联
│  └─ Assets.xcassets               AppIcon（1024 单尺寸）+ 启动背景色
├─ WebShim/
│  ├─ ios_shim.js                   注入到 index.html 末尾的运行时补丁（21KB）
│  └─ ios_shim.css                  开始门、横屏提示、错误条、禁缩放
├─ scripts/
│  ├─ prepare_game.py               解密 + 音频转码 + 打补丁 + 断点续跑 + 统计
│  ├─ make_zip.py                   打 game.zip（ZIP_STORED，89 秒 / 1803 MB）
│  └─ serve_web.py                  局域网静态服务，先用手机 Safari 验证
├─ .github/workflows/build-ipa.yml  云端 macOS 编译未签名 ipa
└─ build/                           ← prepare_game.py 的产物
   ├─ www/                          处理好的游戏（可直接静态托管）
   ├─ SaveSeed/                     从 PC 版拷来的 7 个存档
   ├─ game.zip                      www + SaveSeed（1802.8 MB）
   └─ prepare_report.json           文件数 / 字节数 / 耗时 / 错误数
```

---

## 分发速览

| 你想要 | 走哪条 | 有效期 | 一句话 |
|---|---|---|---|
| 自己手机上玩 | 免费 Apple ID + Sideloadly（Windows）或 Xcode（Mac） | **7 天**续签 | 零成本，装完记得开"开发者模式" |
| 自己 + 几个朋友 | 付费账号 $99/年 + **Ad Hoc** | 1 年 / 100 台 | 设备 UDID 先登记进账号 |
| 小范围公测 | **TestFlight** | 每个 build 90 天 | 外部测试要过一次 Beta 审核 |
| 正式上架 | **App Store** | 永久 | 见文档里的"审核现实"一节（5.2 素材授权 + 4.2 最低功能性） |
| 不折腾，先看画面 | `python scripts/serve_web.py --root build/www` | — | iPhone Safari 直接开局域网地址 |

命令、`manifest.plist` 模板、截图规格、限额表、报错对照表全在 **[docs/install-and-sign.md](docs/install-and-sign.md)**；
配套还有 `scripts/make_ipa.sh`（archive + 导出，一条命令）与 `scripts/export-options/*.plist`（adhoc / appstore / development 三份配置）。

## 快速开始

```bash
# 0) 只想要个能玩的成品：把 build/game.zip 传到手机，装好 App 后导入即可
# 1) 想自己重新处理一份：
python scripts/prepare_game.py --src "D:\ddw\1\4\プリンセスシナジー\www" --out build
python scripts/make_zip.py --build build
# 2) 打包
brew install xcodegen
xcodegen generate && open PrincessSynergy.xcodeproj
```

---

## 步骤 1：预处理

```bash
python scripts/prepare_game.py \
  --src  "D:\ddw\1\4\プリンセスシナジー\www" \
  --out  build \
  --ffmpeg "D:\deepseek\工作区\_tools\ffmpeg\bin\ffmpeg.exe" \
  --jobs 8 --zip
```

- `--src` 指向原版 `www`（带 `.rpgmvp/.rpgmvo` 的那份），**不要**指向 `build/www`。
- `--jobs 8`：8 个 ffmpeg 并发。实测 12240 个任务 **323.6 秒**跑完，0 失败。
- 断点续跑：目标文件比源文件新且非空就跳过，中断了直接重跑同一条命令。
- `--skip-audio` / `--skip-images`：只想重做其中一半时用。
- `--limit N`：先试跑 N 个文件，确认参数没问题。
- `--zip` 会在最后调用一次打包（等价于单独跑 `make_zip.py`）。

产物：

| 文件 | 说明 |
| --- | --- |
| `build/www/` | 12242 个文件 / 1800.4 MB。图片全部 `.png`，音频全部 `.m4a` |
| `build/SaveSeed/` | 原版 `www/save/*.rpgsave`（7 个），导入 App 时灌进 `Documents/Save` |
| `build/game.zip` | 12249 个文件 / 1802.8 MB，ZIP_STORED（资源本身已压缩，再压不省空间还慢） |
| `build/prepare_report.json` | 记录用时、字节数、错误数、打补丁前的 System.json 关键字段 |

解密算法（MV 1.6 的 `Decrypter`，见 `www/js/rpg_core.js`）：
文件前 16 字节是固定头 `52 50 47 4D 56 00 00 00 | 00 03 01 | 00 00 00 00 00`，
去掉这 16 字节后，**只有接下来的 16 字节**与 `encryptionKey`（32 位 hex = 16 字节）逐字节 XOR，
其余部分就是原始 PNG / Ogg。所以解密是纯字节运算，不需要跑游戏。

---

## 步骤 2：先在 Safari 里玩起来（不编译、不签名、不需要任何账号）

```bash
python scripts/serve_web.py --root build/www --port 8099
```

Windows 上直接双击根目录的 `本地试玩.bat` 也行。脚本会打印 `http://<你的内网 IP>:8099/`，
iPhone 和电脑连同一个 Wi-Fi，用 Safari 打开它：

1. 轻点屏幕中央，解锁 AudioContext（iOS 要求手势才能出声）
2. 分享菜单 → **添加到主屏幕** → 得到一个全屏无地址栏的“网页 App”
3. 右下角是虚拟手柄，两指点画面等于右键

这条路径就是**完整可玩**的，只是必须让电脑开着。存档做了两层：

- Safari 的 localStorage（主存，容量 5–10 MB，正常够用）
- 每次都镜像一份到这台电脑的 `build/SaveWeb/<fileN>.rpgsave`，**格式与 PC 版 `www/save/` 完全一样**，
  所以清 Safari 数据也不丢，还能和 PC 存档互相拷

同一个服务也能验证：资源路径、AAC 能否解码、Live2D/Spine 是否加载、中文能否显示、存档能否写入。
**先过这一关再进 Xcode，能省掉大量“改一句→重编译→装真机”的循环。**


---

## 步骤 3：Xcode 打包

需要 macOS + Xcode 15+：

```bash
brew install xcodegen
xcodegen generate
open PrincessSynergy.xcodeproj
```

1. 选中 target `PrincessSynergy` → Signing & Capabilities → 选自己的 Team，
   把 Bundle Identifier 改成自己的（默认 `com.local.princesssynergy` 会被别人占用）。
2. 真机运行（免费账号 7 天有效，付费账号 1 年）。
3. 想把游戏数据**内嵌**进 App（启动即玩、不需要导入）：
   把 `build/www` 和 `build/SaveSeed` 放到工程根目录的 `GameData/` 下，
   即 `GameData/www/index.html`、`GameData/SaveSeed/*.rpgsave`。
   `project.yml` 里的 `Embed GameData (optional)` 脚本会在编译后把它们 rsync 进 `.app`。
   > 注意：这会让 ipa 变成 1.8GB+，且 `GameData/` 不要提交进 git（见 `.gitignore`）。

不内嵌也可以：App 本体只有 ~4MB，第一次启动时导入 `game.zip`。

---

## 步骤 4：云端出 ipa（没有 Mac 也能做）

先在本地出源码包：`python scripts/make_dist.py` → `dist/PrincessSynergy-src.zip`（0.73 MB，28 个文件，自动排除 `build/` 与 `GameData/`；sha256 记在 `dist/SHA256SUMS.txt`）。

仓库已带 `.github/workflows/build-ipa.yml`。推到 GitHub 之后，Actions 里点一次：

1. 把整个 `PrincessSynergy-iOS` 推到一个 GitHub 仓库。
2. Actions → 左侧选 **Build unsigned IPA** → Run workflow。
3. 可选填 `game_zip_url`（`game.zip` 的直链，比如自己的对象存储/Release 附件）。
   填了就会把游戏内嵌进去，产出一个“装完即玩”的 ipa；不填就产出 4MB 的瘦 ipa。
4. 下载 artifact `PrincessSynergy-unsigned-ipa`。

未签名 ipa 的安装：用 Sideloadly / AltStore / 自己的企业签名或开发者证书重签后安装。
iOS 15+ 要求签名里带 `get-task-allow` 之外的正确 entitlements，重签时保留 `Info.plist` 原样即可。

---

## 首次启动

App 打开后是导入向导，三条路任选：

- **文件 App**：`文件 → 我的 iPhone → プリンセスシナジー`（`UIFileSharingEnabled` 已开），
  把 `game.zip` 拷进去 → 回到 App 点「选择 game.zip」。
- **隔空投送**：Mac 上右键 `game.zip` → 共享 → 隔空投送 → 选 iPhone → 用本 App 打开
  （`Info.plist` 注册了 `public.zip-archive`，`AppDelegate.application(_:open:)` 会接住）。
- **Finder / iTunes 文件共享**：直接把解压后的 `www` 目录拷进 `Documents/Game/www`
  （12k 个小文件用 Finder 拷会很慢，推荐 zip）。

导入过程会校验 `data/System.json`：如果 `hasEncryptedImages/hasEncryptedAudio` 还是 `true`，
会直接报错提示你先跑 `prepare_game.py`，避免进去以后满屏 404。

想重新导入：删掉 App 的 `Documents/Game` 目录，重启 App 就会回到向导。

### 存档

- 主存：WebKit 的 localStorage（MV web 分支），容量足够 20 个槽位。
- 镜像：每次存档同时写 `Documents/Save/<name>`，文件名与 PC 版一致——
  `file1.rpgsave` … `file20.rpgsave`、`global.rpgsave`（全局信息）、`config.rpgsave`（设置）。
  直接把这几个文件拷到 PC 版 `www/save/` 就能接着玩，反过来也一样。
- 启动时 `importSavesFromFiles()` 会把 `Documents/Save` 里、localStorage 里还没有的存档灌进去。
- localStorage 万一写满（iOS 配额约 5–10MB），会**自动降级为只写文件**，游戏感知不到失败。

---

## 运行时都改了什么（`WebShim/ios_shim.js`）

导出成一个全局 `PS` 对象，方便调试时在 Safari 控制台直接调：

```js
PS.actions.rightClick()   // 右键：地图上开菜单，对话中隐藏/显示窗口（插件 JsScript39Set 绑定的是 isCancelled）
PS.actions.ok()           // 确认（keyCode 13）
PS.actions.skip()         // 按住 S 400ms（JsScript38Set 的跳过键）
PS.actions.auto()         // A（自动播放）
PS.actions.backlog()      // Shift（JsScript218Set 的日志键）
PS.actions.cancel()       // Esc
PS.pad.show() / hide() / toggle()   // 显示、隐藏、切换虚拟手柄
PS.pad.press('ok')        // 模拟按一下手柄按钮（ok/menu/cancel/skip/auto/log）
PS.pad.setOpacity(0.7)    // 调手柄常态透明度（默认 0.92，空闲自动降到 0.42）
PS.banner('文本')          // 底部提示条
PS.opts.debug             // 长按右上角 ☰ 切换
```

补丁清单：

1. `patchAudio()` — `AudioManager.audioFileExt() => '.m4a'`，`Decrypter.hasEncrypted*.= false`。
2. `patchStorage()` — 接管 `saveToWebStorage/loadFromWebStorage/webStorageExists/removeWebStorage`，
   `isLocalMode()` 恒 false（否则会 `require('fs')` 直接抛错）。
3. `patchFont()` — `standardFontFace` = PingFang SC 系；`Game_System.prototype.isChinese()` => true。
4. `installStartGate()` — 全屏“轻触屏幕开始”，点一下解锁 AudioContext 并在 400ms 后补播 BGM。
5. `installTouchGuards()` — 禁 `gesturestart/gesturechange/touchmove` 默认行为、禁双击缩放、拦 contextmenu。
6. `installHoverSynthesis()` — 把 `touchmove` 合成 `mousemove`（部分插件依赖 hover）。
7. `installRotateHint()` — 竖屏时盖一层“请横屏游玩”。
8. `installErrorReporting()` — `window.onerror` / `unhandledrejection` → 底部红条 + 日志，出问题不用连 Mac。
9. `installPad()` — 常驻半透明虚拟手柄：左下 8 向方向盘（吸附 8 扇区、支持斜向同按两个方向键、按住即连续行走），
   右下 6 个按钮（確定 / 選單 / 取消 / SKIP / AUTO / LOG）。
   关键点：`TouchInput` 的监听全挂在 `document` 上，所以手柄每个控件都在自己的 handler 里
   `stopPropagation() + preventDefault()`，否则按一下按钮会被游戏当成"点了一下画面"。
   空闲 4 秒自动降到 0.42 透明度，一碰立刻恢复。
10. `installPadLift()` — 每 240ms 检查 `SceneManager._scene._messageWindow/_choiceWindow/_scrollTextWindow`
   的 `openness`（以及 `$gameMessage.isBusy()`），消息窗一打开就把手柄整体抬到 `26vh`（上限 210px），
   避免盖住对话框文字。
11. 两指点击 = 右键是 MV 1.6 的**原生**行为（`TouchInput._onTouchStart` 里 `touches.length >= 2 → _onCancel`），
    所以即使手柄被隐藏也还能用两指开菜单。

## 虚拟手柄（常驻半透明浮层）

![虚拟手柄 · 1280×720](docs/pad-landscape.png)
![虚拟手柄 · iPhone 横屏 844×390](docs/pad-phone.png)

```
┌──────────────────────────────────────────────────────────────┐
│  ☰（原生，30pt，点=开关手柄 / 长按 0.9s=调试日志）            │
│                                                              │
│                                                              │
│   ╭─────╮                                        (SKIP)(AUTO)(LOG) │
│   │  ▲  │                                                       │
│   │◀ ◎ ▶│                                          ( ✕ )( ≡ )( 確 ) │
│   │  ▼  │                                                       │
│   ╰─────╯                                                       │
└──────────────────────────────────────────────────────────────┘
```

| 控件 | 行为 | 底层动作 |
|---|---|---|
| 方向盘 | 8 扇区吸附，可斜向（同时按两个方向键），按住即连续行走 | `keydown/keyup 37~40` |
| 確 | 确认 / 对话推进 / 菜单决定 | `13` |
| ≡ | 右键：地图开菜单、对话中隐藏/显示窗口 | `mousedown+mouseup(button:2)` |
| ✕ | 取消 / 返回上一级 | `27` |
| SKIP | 按住才跳过（`JsScript38Set` 的跳过键） | `S = 83` |
| AUTO | 自动播放开关 | `A = 65` |
| LOG | 打开回想日志（`JsScript218Set`，Shift） | `16` |

行为细节：

- **不抢点击**：`TouchInput` 的事件全绑在 `document`，所以每个控件都在自己的 handler 里
  `stopPropagation() + preventDefault()`。已验证：合成 `touchstart/touchmove/touchend` 打在手柄上，
  `document` 上"模拟 TouchInput"的监听器收到 **0** 次事件，同时 `PS.keyDown` 收到 `13/39/37/39/40`。
- **自动淡出**：空闲 4 秒降到 0.42 透明度，一碰回到 0.92（`PS.opts.padIdleMs` / `padOpacity`）。
- **让位对话框**：`installPadLift()` 每 240ms 查消息窗/选项窗/滚动文本窗的 `openness`，
  一打开就把手柄整体抬到 `26vh`（上限 210px），关掉再落回原位——所以 1440×810 的对话框文字永远不会被按钮盖住。
- **尺寸自适应**：方向盘 `clamp(104px, 27vh, 150px)`、按钮 `clamp(46px, 14vh, 60px)`，
  iPhone SE 横屏到 iPad 都不会过大或过小；安全区用 `env(safe-area-inset-*)`。
- **竖屏隐藏**：`@media (orientation: portrait)` 直接 `display:none`（此时本来就在提示横屏）。
- **隐藏/唤回**：`PS.pad.hide()` / `PS.pad.show()`，或点右上角 `☰`；隐藏后两指点击仍可开菜单（MV 原生行为）。

原生侧（`LocalHTTPServer`）：只监听回环地址、只认 `127.0.0.1/::1` 的连接、支持 `Range`（206）、
`Cache-Control: immutable` 给大资源，`/__save/<name>` 提供 GET/HEAD/POST/DELETE，
文件名白名单 `[A-Za-z0-9._-]` 且禁止 `..`。

音频会话：`AVAudioSession.Category = .playback` —— 手机静音键不会静音游戏，来电/闹钟打断结束后
`interruptionNotification(.ended)` 会重设会话并让 shim 补播 BGM。

---

## 实测数据

| 项目 | 数值 |
| --- | --- |
| 原版 `www` | 12240 文件 / 2053.0 MB（`img` 1142.8MB / `audio` 789.9MB / `data` 62.8MB） |
| 解密图片 | 4584 个 `.rpgmvp` → `.png`（PNG 签名 `89504E470D0A1A0A` 已抽查） |
| 转码音频 | 4113 个 `.rpgmvo` → `.m4a`（AAC，32/44.1kHz 立体声，96–160kbps，ffprobe 抽查通过） |
| 预处理耗时 | 323.6 秒（8 并发），0 失败 |
| 处理后 `www` | 12242 文件 / 1800.4 MB（比原版小 253MB，主要在音频） |
| `game.zip` | 12249 文件 / 1802.8 MB，87.9 秒 |
| 游戏分辨率 | 1440×810（插件 JsScript214Set 的 Screen Width/Height） |
| 插件数 | 219 个（`www/js/plugins/`，其中 72 个启用） |

---

## 已知限制

- **App 图标是生成的占位图**（`Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png`），可以自己换。
- 性能取决于机型：Live2D（`live2d 672.7MB`）+ Spine + 粒子（`maxParticles=100000`）在 A12 以下可能掉帧。
  游戏内 config 菜单里可以切 `FPS30`（插件 JsScript195Set）。
- 首次进入大场景有 2–3 秒白屏（解码 1440×810 背景），不是卡死。
- 竖屏会被挡住提示，iPad 允许竖屏但游戏画面仍是横屏比例。
- 不支持后台播放：切后台会被系统挂起 WebContent（回来后会自动 reload 一次）。
- WebContent 进程被系统回收（内存压力）时会 reload，未存盘的进度会丢——这是 WebKit 的机制，
  所以建议勤用游戏的存档。
- `汉化补丁/` 与 `协同.7z` 属于 PC 端的工具目录，不参与移植；中文靠 `www/translations.json`
  + `JtJsonTranslationManager` 插件在运行时替换，已随 `www` 一起带走。

---

## 排查清单

| 现象 | 先看这里 |
| --- | --- |
| 黑屏 / 一直转圈 | Mac 上 Safari → 开发 → 你的 iPhone → 选中页面看 Console；App 内长按 ☰ 开调试 |
| 满屏 404 | `build/www/data/System.json` 的 `hasEncrypted*` 是否 false；`img` 下是否还有 `.rpgmvp` |
| 没声音但画面正常 | 是否点过开始门；`audio/` 下是否都是 `.m4a`；`window.PS` 是否存在（shim 没注入） |
| 中文变方块 | `PS.opts.fontFace` 是否含 PingFang SC；`translations.json` 是否在 www 根目录 |
| 存档点了没反应 | Console 里 `PS.opts.saveMirror`；Documents/Save 是否有文件；localStorage 是否超配额 |
| 装到真机后弹“未受信任的开发者” | 设置 → 通用 → VPN与设备管理 → 信任证书；免费账号 7 天要重签 |
| 导入 zip 报“没有找到 index.html” | zip 里要有 `www/index.html`（`make_zip.py` 的产物就是这种结构） |

---

## 给以后改这个工程的人

- 加新的手柄按钮：在 `WebShim/ios_shim.js` 的 `installPad()` 里，DOM 片段加
  `<button class="ps-pad-btn" data-act="yourAct">标签</button>`，再往 `handlers` 对象里加
  `yourAct: function (on) { if (on) { PS.press(XX); } }`（`on=true` 是按下、`false` 是抬起）。
  按钮组是 3 列网格，行数会自动增加；样式在 `ios_shim.css` 的 `#ps-pad .ps-pad-btns`。
- 改手柄布局/大小：`ios_shim.css` 里 `.ps-pad-dpad`（132px 圆盘 + 54px 摇杆头）、
  `.ps-pad-btn`（56px 圆钮）；`@media (min-width: 820px)` 是 iPad 的放大档。
- 原生侧只留一个 30pt 的 `☰`（`GameViewController.buildOverlayMenu()`）：点一下 `PS.pad.toggle()`，
  长按 0.9s 切 `PS.opts.debug`。没别的按钮了——操作全在网页层，改起来不用动 Xcode。
- 想让 shim 更早生效：`ios_shim.js` 目前注入在 `js/main.js` **之后**、`window.onload` **之前**，
  这时 `rpg_*` 与插件都已定义、`Scene_Boot` 还没跑，是打补丁的最佳时机。改到 `main.js` 之前会拿不到 `StorageManager`。
- 想加 HTTP 接口：`LocalHTTPServer.route(_:)` 里加分支；注意只对回环地址开放。
- 想换预处理策略：`prepare_game.py` 的 `BITRATE` 字典按 `audio/<目录名>` 分配码率；
  `SKIP_DIRS` 控制要跳过的目录；`patch_index_html` 有幂等判断（已插入 `ios/ios_shim.js` 就跳过）。
