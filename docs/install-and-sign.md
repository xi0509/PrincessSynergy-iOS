# iOS 分发与签名：从上手机到上架

> 面向本工程（`com.local.princesssynergy`，iOS 15.0+，WKWebView 壳 + 1.8 GB 外部资源包）。
> 所有命令都在仓库根目录 `PrincessSynergy-iOS/` 下执行。

---

## 0. 先选路线

| 路线 | 成本 | 有效期 | 上限 | 适合谁 | 麻烦度 |
|---|---|---|---|---|---|
| **免费 Apple ID 自签** | 0 | **7 天**，到期重签 | 每设备 3 个 App、每 7 天 10 个 App ID | 只想自己手机上玩 | ★★☆ |
| **TrollStore 永久签** | 0 | 永久 | 仅特定 iOS 版本 | 系统版本正好在范围里 | ★★★ |
| **付费个人账号 + Ad Hoc** | $99/年 | 1 年（描述文件） | **100 台设备**/类型 | 自己和几个朋友 | ★★☆ |
| **付费账号 + TestFlight** | $99/年 | 每个 build 90 天 | 外部 10000 人 | 小范围公测 | ★★★ |
| **App Store 上架** | $99/年 | 永久 | 全球 | 有素材授权/自有 IP | ★★★★★ |
| **企业签名（第三方"超级签"）** | ¥/月 | 看卖家 | 不限 | 不推荐，随时掉签 | ★ |

**给本工程的推荐**：Windows 用户 → `GitHub Actions 出未签名 ipa` + `爱思助手`（或 `Sideloadly`）签名安装，再用爱思把 `game.zip` 拖进沙盒；能长期用就上 `AltStore` 自动续签；真要给别人用 → 付费账号 + Ad Hoc。

---

## 1. 签名前的五项检查（都已就绪，改代码后复查）

| # | 检查项 | 现状 | 出问题的后果 |
|---|---|---|---|
| 1 | App 图标**不能有 alpha 通道** | ✅ `AppIcon-1024.png` 已压成 RGB | 上传报 `Invalid Image - alpha channel` |
| 2 | `Bundle Identifier` 唯一且已注册 | `com.local.princesssynergy` | 冲突时 Xcode 自动改名，旧存档/描述文件全部失效 |
| 3 | `CURRENT_PROJECT_VERSION` 每次上传递增 | 当前 `28` | 上传报 `must be higher than previous` |
| 4 | `ITSAppUsesNonExemptEncryption = false` | ✅ 已在 Info.plist | 每次上传都要回答出口合规问卷 |
| 5 | 只用回环 HTTP，不触发本地网络权限 | ✅ `NSAllowsLocalNetworking` + 127.0.0.1 | 若改成局域网访问，须加 `NSLocalNetworkUsageDescription` 否则首次请求直接失败 |

> 图标重生成（若换了设计）：
> ```bash
> ffmpeg -f lavfi -i "gradients=s=1024x1024:c0=0x3f1d6b:c1=0x0b0616" -frames:v 1 \
>   -vf "drawtext=fontfile=font.ttf:text='◆':fontcolor=0xF6F0FF:fontsize=540:x=(w-text_w)/2:y=(h-text_h)/2-90" \
>   -pix_fmt rgb24 AppIcon-1024.png     # ← -pix_fmt rgb24 就是去掉 alpha
> ```

---

## 2. 路线 A：免费 Apple ID 自签（7 天）

### A-1 Windows 全流程（不需要 Mac）

```
① GitHub Actions 编译 ──→ ② 下载未签名 ipa ──→ ③ Sideloadly 签名安装 ──→ ④ 手机上信任
```

**① 出包**

仓库已带 `.github/workflows/build-ipa.yml`：

1. 把工程推到 GitHub（`GameData/` 和 `build/` 已被 `.gitignore` 排除，别推 1.8 GB 上去）
2. 仓库 → **Actions** → `Build unsigned IPA` → **Run workflow**
   - `game_zip_url` 留空（只出壳，数据后面用文件导入）
   - 想内嵌就填自己的 `game.zip` 直链（1.8 GB，Actions 会跑很久）
3. 跑完在 **Artifacts** 下载 `PrincessSynergy-unsigned-ipa.zip`，解压得到 `PrincessSynergy-unsigned.ipa`（约 1.5 MB）

**② 装工具（Windows）**

| 工具 | 下载 | 说明 |
|---|---|---|
| iTunes | apple.com 官网版（**不要** Microsoft Store 版） | 提供 Apple Mobile Device 驱动 |
| Sideloadly | sideloadly.io | 签名 + 安装一体 |

装完确认服务在跑：`services.msc` → `Apple Mobile Device Service` → 已启动。

**③ 签名安装**

1. 数据线连 iPhone，手机点「信任此电脑」
2. 打开 Sideloadly，把 ipa **拖到** 左上角图标区
3. `Apple ID` 填你的 Apple ID（免费即可）
4. `Password` 填 Apple ID 密码（开了双重认证的话，第 5 步手机会弹 6 位验证码；若提示认证失败，再改用 appleid.apple.com 生成的 App 专用密码）
5. 点 **Start**，中途手机会弹 6 位验证码，填进去
6. 进度条走到 `Done` —— 桌面上出现 App 图标

**④ 信任与开发者模式**

- 首次点开提示「不受信任的开发者」→ **设置 → 通用 → VPN与设备管理 → 开发者 App → 你的 Apple ID → 信任**
- iOS 16 及以上还会提示「需要开发者模式」→ **设置 → 隐私与安全性 → 开发者模式 → 打开 → 重启**（这条最常被漏掉，表现是点图标闪退）

### A-1b 备选：爱思助手（自带驱动，还能直接管沙盒文件）

Sideloadly 只能"装"，装完那 1.8 GB 还得想办法弄进去；爱思助手一次把**签名安装**和**往 App 的 Documents 拖文件**两件事都办了，Windows 单工具闭环。

**准备**：爱思助手官网版（i4.cn）→ 安装时会让装"苹果驱动"，装完插线，手机上点「信任」。

**① 出 ipa**：同 A-1 的 ①，GitHub Actions 拿 `PrincessSynergy-unsigned.ipa`（未签名即可）。

**② 签名安装**

```
爱思助手 → 工具箱 → IPA 签名 → 添加 IPA 文件
        → 选 PrincessSynergy-unsigned.ipa
        → 输入 Apple ID / 密码（双重认证会弹 6 位码）
        → 开始签名 → 完成后自动安装到设备
```

关键选项：

| 选项 | 怎么选 | 原因 |
|---|---|---|
| **修改 Bundle ID** | **不勾** | 勾了等于换了个 App，沙盒是全新的，存档全丢，还多占一个每周 10 个的 App ID 名额 |
| 设备选择 | 只勾当前插着的那台 | 多勾会多占设备名额 |
| 证书 | 免费账号走「个人签名」 | 见下面三种签名的区别 |

**③ 把游戏数据拖进去（爱思的杀手功能）**

```
爱思助手 → 我的设备 → 应用（游戏） → 找到 PrincessSynergy
        → 右侧「文件」/「沙盒」→ Documents
        → 把 game.zip 直接拖进这个窗口（USB 传，比隔空投送快得多）
```

因为工程里开了 `UIFileSharingEnabled`，爱思能直接浏览 App 的沙盒。拖完回到 App → 选择 `game.zip` → 等 1~3 分钟。

同一个窗口还能反向操作：把 `Documents/Save/*.rpgsave` 拖到电脑，**格式和 PC 版 `www/save/` 完全一样**，直接放进 PC 版存档目录就能接着玩。

**④ 信任 + 开发者模式**：同 A-1 的第 5 步（设置 → 通用 → VPN与设备管理 → 信任；设置 → 隐私与安全性 → 开发者模式）。

**爱思的几种签名，别买错**

| 类型 | 谁在签 | 有效期 | 代价 | 备注 |
|---|---|---|---|---|
| **个人签名（苹果 ID 签名）** | 你自己的 Apple ID | **7 天** | 免费 | 就是本文的路线 A，每 7 天重签一次 |
| 超级签名 | 卖家的开发者证书 | 通常 1 年/按月 | 按设备付费 | 证书被苹果封了就全体掉签 |
| 企业签名 | 卖家的企业证书 | 看卖家 | 按月 | 掉签最频繁，公开分发本身违反企业证书条款 |
| 直接安装 | — | — | — | 只对**已签名**的 ipa / 越狱设备有效，未签名 ipa 直接装会失败 |

**爱思特有的坑**

| 现象 | 原因 | 处理 |
|---|---|---|
| 签名时报「无法创建证书」 | 这个 Apple ID 本周名额用完了（10 个 App ID / 7 天）或设备已达 3 个自签上限 | 换个 Apple ID，或等 7 天，或在爱思里删掉旧的签名记录 |
| 签名成功但装不上 | 手机没信任电脑 / 驱动没装好 | 爱思首页点「修复驱动」，重插线 |
| 装完点图标闪退 | iOS 16+ 没开开发者模式 | 设置 → 隐私与安全性 → 开发者模式 |
| 重签后存档没了 | 爱思先卸载再装，或勾了「修改 Bundle ID」 | 重签前先 `应用 → 备份`，或直接抄走 `Documents/Save` |
| 提示「无法验证 App」 | 7 天到了 | 重新签名，用**覆盖安装**（同 bundle id）保住沙盒 |

### A-2 macOS 直连（有 Mac 的话更快）

```bash
brew install xcodegen
xcodegen generate
open PrincessSynergy.xcodeproj
```

Xcode 里：`PrincessSynergy` target → **Signing & Capabilities**
- Team 选 `你的名字 (Personal Team)`
- Bundle Identifier 改成 `com.你的名字.princesssynergy`（免费账号的 App ID 全局唯一，撞了就换）
- 手机连上 → 顶部设备选你的 iPhone → `⌘R`

命令行等价物：

```bash
./scripts/make_ipa.sh development <你的TEAM_ID>
```

> 免费账号的 profile 只有 **7 天**，第 8 天 App 打不开（数据还在，不丢存档）。

### A-3 自动续签：AltStore / SideStore

| 方案 | 原理 | 代价 |
|---|---|---|
| **AltStore（经典）** | 电脑装 AltServer，手机和电脑同一 Wi-Fi 时后台自动重签 | 电脑要偶尔开着 |
| **SideStore** | 手机端自签，需要一次性配对文件（Windows 用 `jitterbugpair` 导出） | 手机装 WireGuard 常驻 |
| **TrollStore** | 利用 CoreTrust 漏洞，装完**永久**有效 | 只支持 iOS 14.0–17.0（且非 17.0.1+），看你系统版本 |

AltStore 步骤：
1. 电脑装 [AltServer](https://altstore.io)，托盘图标 → `Sideload .ipa`（或用手机浏览器打开 altstore.io 装 AltStore 本体）
2. AltStore 里 `My Apps` → `+` → 选 ipa → 输入 Apple ID
3. `Settings → Refresh After 7 Days` 保持开启，之后连同一 Wi-Fi 会自动续

### A-4 安装后第一次启动

1. 点开 App → 紫色「轻触屏幕开始」
2. 若 shell 里没有内嵌数据 → 进导入页
3. 把 `game.zip`（1.8 GB）送进手机（见第 5 节）→ 选择它 → 等 1~3 分钟
4. 自动进入游戏

---

## 3. 路线 B：付费账号（$99/年）

### B-1 Ad Hoc：装到指定的 100 台设备

**① 登记设备**

App Store Connect → **用户和访问** → **设备** → `+`
- 拿 UDID：手机连电脑 → Finder/iTunes 点设备名下的序列号区域切换成 UDID；或访问 `https://udid.tech` 用 Safari 装描述文件读取
- 设备列表**每年只能重置一次**，别乱加

**② 注册 App ID**

developer.apple.com → Certificates, Identifiers & Profiles → **Identifiers** → `+` → App IDs → Bundle ID 填 `com.local.princesssynergy`（Explicit）→ 能力只勾默认的即可（本工程不用推送/iCloud/App Groups）

**③ 出包**

```bash
# 把 TEAMID1234 换成你的 Team ID（Membership 页面，10 位）
sed -i '' 's/TEAMID1234/你的TEAMID/' scripts/export-options/adhoc.plist   # macOS
./scripts/make_ipa.sh adhoc 你的TEAMID
# 产物: build/ipa/PrincessSynergy.ipa
```

**④ 分发（三选一）**

| 方式 | 做法 |
|---|---|
| 隔空投送 / 微信传文件 | 手机点开 → 用「文件」App 打开 → 点 ipa 图标安装（需设备已登记） |
| Apple Configurator | 批量装，适合一次给多台 |
| **OTA 网页安装** | 传 ipa + `manifest.plist` 到 **HTTPS** 空间，Safari 打开 `itms-services://?action=download-manifest&url=https://你的域名/manifest.plist` |

`manifest.plist` 模板：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>items</key>
  <array>
    <dict>
      <key>assets</key>
      <array>
        <dict>
          <key>kind</key><string>software-package</string>
          <key>url</key><string>https://你的域名/PrincessSynergy.ipa</string>
        </dict>
        <dict>
          <key>kind</key><string>display-image</string>
          <key>url</key><string>https://你的域名/icon-57.png</string>
        </dict>
      </array>
      <key>metadata</key>
      <dict>
        <key>bundle-identifier</key><string>com.local.princesssynergy</string>
        <key>bundle-version</key><string>1.0.28</string>
        <key>kind</key><string>software</string>
        <key>title</key><string>Princess Synergy</string>
      </dict>
    </dict>
  </array>
</dict>
</plist>
```

> OTA 必须 **HTTPS + 有效证书**，自签证书会直接失败。本工程内置 1.8 GB 的话，这个 ipa 会非常大，建议仍走「壳 + 文件导入」。

### B-2 TestFlight

1. 先按 B-1 的 ①② 注册 App ID
2. `./scripts/make_ipa.sh appstore 你的TEAMID`（`appstore.plist` 里 `destination=upload`，跑完自动上传）
3. App Store Connect → 你的 App → **TestFlight** → 等构建处理完成（5~30 分钟，会收到邮件）
4. 填「测试信息」：测试描述、反馈邮箱；**外部测试**需要一次 Beta App Review（通常 1 天）
5. 加测试员：内部（Team 成员，100 人，免审）/ 外部（邮箱或公开链接，10000 人）
6. 每个 build **90 天**后过期，到期前重新上传

### B-3 命令速查

```bash
# 1) 生成工程
xcodegen generate

# 2) archive（带签名）
xcodebuild -project PrincessSynergy.xcodeproj -scheme PrincessSynergy \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -archivePath build/PrincessSynergy.xcarchive \
  -allowProvisioningUpdates DEVELOPMENT_TEAM=你的TEAMID archive

# 3) 导出 ipa（adhoc / appstore / development）
xcodebuild -exportArchive -archivePath build/PrincessSynergy.xcarchive \
  -exportPath build/ipa -exportOptionsPlist scripts/export-options/adhoc.plist \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration

# 4) 只想上传、不要本地 ipa
xcodebuild -exportArchive -archivePath build/PrincessSynergy.xcarchive \
  -exportPath build/ipa -exportOptionsPlist scripts/export-options/appstore.plist \
  -allowProvisioningUpdates
```

> **Xcode 16 改了 `method` 取值**：`app-store` → `app-store-connect`，`ad-hoc` → `release-testing`，`development` → `debugging`。仓库里三份 plist 用的是新名字，Xcode 15 及更早请改回旧名。

---

## 4. 路线 C：App Store 上架

### C-1 建档（App Store Connect）

| 步骤 | 位置 | 填什么 |
|---|---|---|
| 1 | developer.apple.com → Identifiers | App ID：`com.local.princesssynergy` |
| 2 | appstoreconnect.apple.com → 我的 App → `+` → 新建 App | 平台 iOS、名称、主要语言、套装 ID、SKU（随便填 `PS001`） |
| 3 | App 信息 | 类别：游戏 / 角色扮演；内容版权：有第三方素材要如实勾选 |
| 4 | 年龄分级 | 问卷按实际内容填（含衣着暴露/性暗示要选对应项） |
| 5 | 价格与销售范围 | 免费 / 指定国家 |
| 6 | **App 隐私** | 本工程不采集数据 → 选「否，不收集数据」；WKWebView 里的 localStorage 属本机存储，不算采集 |
| 7 | 版本信息 | 描述、关键词（100 字符）、支持 URL、**隐私政策 URL（必填）**、截图 |
| 8 | 构建版本 | 上传后在「构建版本」里选，等处理完成 |

### C-2 素材清单（一次备齐，少一项就卡住）

| 项目 | 规格 | 备注 |
|---|---|---|
| App 图标 | 1024×1024，**RGB 无 alpha** | 已在 `Assets.xcassets/AppIcon.appiconset/` |
| iPhone 截图 | 6.9"（1320×2868）或 6.5"（1284×2778 / 1242×2688），3~10 张 | 至少给一组 |
| iPad 截图 | 13"（2064×2752）或 12.9"（2048×2732） | `TARGETED_DEVICE_FAMILY = 1,2`，**必须给** |
| App 预览 | 可选，15~30 秒 | 不做也行 |
| 隐私政策页 | 任意可访问 URL | 没收集数据也要有 |
| 名称 / 副标题 | ≤30 字符 | 日文名可直接用 |
| 关键词 | ≤100 字符，逗号分隔 | 别堆砌竞品名 |

截图可以直接拿模拟器：Xcode → 选 iPhone 16 Pro Max → `⌘R` → `⌘S` 存图。

### C-3 上传（三种）

| 方式 | 命令/操作 |
|---|---|
| **Xcode Organizer** | `Product → Archive` → `Distribute App → App Store Connect → Upload` |
| **exportArchive 直传** | `scripts/export-options/appstore.plist` 里 `destination=upload`，跑 `make_ipa.sh appstore` |
| **Transporter** | App Store 搜 Transporter，拖 ipa 进去 → 交付 |

> `xcrun altool --upload-app` 在新版 Xcode 里已逐步移除，优先用上面三种。

### C-4 审核现实（先看这两条，再决定要不要花这 $99）

| 规则 | 内容 | 对本工程的影响 |
|---|---|---|
| **5.2.1 知识产权** | 使用他人商标、角色、素材需提供授权证明 | 本工程内嵌的是商业游戏资源，**提交必被要求出示授权**，拿不出就拒 |
| **4.2.2 最低功能性** | 纯网页包装、无原生增值的 App 会被拒 | 本工程有原生 HTTP 服务、文件导入、存档管理、虚拟手柄、音频会话管理，勉强算增值；但「网页壳」的判定权在审核员手里 |

如果要做到真能过审，实际路径只有两条：

1. **换素材**：用自有/已授权的美术、剧本、音乐，代码库和外壳完全复用（`www/data`、`www/img`、`www/audio` 整包替换，`System.json` 保持 `hasEncryptedImages/Audio=false` 即可）。
2. **走 4.2 补强**：把"网页壳"变成"带原生层的播放器"——已有雏形（本地 HTTP 服务、离线资源包管理、手柄映射、存档导入导出、iCloud 同步），再把 iCloud 存档同步、原生存档管理界面做完，过 4.2 的概率会高很多。但 5.2 依然绕不过去。

其余常见拒审点：`2.1` 崩溃/白屏（审核员机器上首次启动必须能走通全流程）、`4.3` 重复应用、`5.1.1` 权限说明缺失（本工程没用相机/相册/定位，暂时无风险）。

---

## 5. 把 1.8 GB 游戏数据送进手机

| 方式 | 步骤 | 速度 | 备注 |
|---|---|---|---|
| **隔空投送** | Mac 上右键 `game.zip` → 共享 → 隔空投送 → 选 iPhone → 手机上「用 PrincessSynergy 打开」 | 快 | 已注册 `public.zip-archive`，会直接唤起 App |
| **文件 App** | iPhone「文件」→ 我的 iPhone → PrincessSynergy → 拷入 `game.zip` → App 内选择 | 中 | 走 `UIFileSharingEnabled` |
| **Finder / iTunes 文件共享** | 连线 → 设备 → 文件 → 选 App → 拖入 zip | 中 | Windows 用 iTunes 12 |
| **iCloud 云盘** | 先传到 iCloud，再在 App 里选 | 慢 | 1.8 GB 上传很久 |
| **局域网直连** | 电脑 `python scripts/serve_web.py --root build/www --port 8099`，iPhone Safari 打开 `http://电脑IP:8099` | 即时 | **只能玩，不能导入**（没有上传接口），适合先验证画面 |

导完检查：App 的「设置 → 通用 → iPhone 储存空间」里能看到体积涨到 ~2 GB。

---

## 6. 体积与限额

| 组成 | 未压缩 | 说明 |
|---|---|---|
| App 壳（不含数据） | ~2.0 MB | ipa ≈ 1.5 MB |
| `GameData/www` 内嵌 | 1.80 GB | ipa ≈ 1.75 GB（PNG/AAC 本身已压缩，deflate 收益 <5%） |
| `game.zip`（用户自带） | 1.80 GB | 不进 ipa，走文件传输 |

| 限额 | 数值 |
|---|---|
| App Store / TestFlight 单包上限 | **4 GB**（未压缩） |
| 蜂窝网络下载提示阈值 | 200 MB（App Store Connect 可调） |
| Ad Hoc 设备数 | 100 台 / 设备类型 / 年 |
| 免费账号 | 每台设备最多 3 个自签 App、每 7 天 10 个 App ID、证书 7 天失效 |
| 设备剩余空间 | 安装需 ≈ 包体 × 2（解压 + 临时） |

> 所以：**别内嵌**。壳 1.5 MB + 用户自己导入 1.8 GB，是这套架构最省事的分发方式；内嵌只在你有 Mac 且只装自己一两台设备时才划算。

---

## 6.5 GitHub 打不开 / 注册页 502

**症状**：浏览器打开 `https://github.com/signup` 白屏、一直转圈，或者直接 `502 Bad Gateway`，而 `https://github.com` 首页却正常。

**不是网络差，也不是操作问题。** 三条命令定位：

```powershell
# 1. hosts 是否被加速器劫持（Steam++ / Watt Toolkit 会写 #S302 标记）
type C:\Windows\System32\drivers\etc\hosts | findstr /i github

# 2. 绕过 hosts 直连真实 IP（20.205.243.166 是 GitHub 当前 A 记录）
curl.exe -m 8 --resolve github.com:443:20.205.243.166 -o NUL -w "%{http_code}\n" https://github.com
#   000 → 国际链路被阻断，本地只能靠加速器

# 3. 加速器对注册页是否可用（必须带浏览器 UA，否则一律被 DataDome 挡）
curl.exe -m 12 -A "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36" -o NUL -w "%{http_code}\n" https://github.com/signup
#   200 → 加速器没问题，清浏览器缓存/关广告拦截插件再试
#   502 → 加速器把这条路径反代挂了（Steam++ 常见）
```

典型结果：hosts 里是 `127.0.0.1 github.com #S302`，首页 200、`/signup` 502。原因有两层——Steam++ 的 Caddy 反代对注册路径转发失败；GitHub 注册页本身还叠加了 DataDome 人机验证（`ct.captcha-delivery.com/c.js`）。

**解法一：手机注册，电脑登录（最省事）**

注册页在电脑上坏，登录页是好的，所以把「注册」挪到手机上：

1. iPhone / Android 用 **4G/5G 流量**打开 `https://github.com/signup`（别连家里 Wi-Fi，绕开同一个出口）。手机也打不开，就在 App Store 装 **GitHub** App 注册。
2. 完成邮箱验证，记下用户名。
3. 回到电脑，浏览器打开 `https://github.com/login` 用密码登录（这一步在加速器下通常正常）。
4. 登录成功后跑根目录 `一键推送.bat`，或在仓库目录执行 `git push -u origin main`。

**解法二：换掉加速器**

- 退出 Steam++，用管理员权限编辑 hosts，注释掉所有 `#S302` 结尾的行，重启浏览器。
- 有可用代理（Clash / V2Ray 等）就打开系统代理，**同时关掉 Steam++**，两者会抢同一批域名。
- 只下载 release / 拉 raw 文件时可用 `https://ghproxy.net/` 前缀代理，但**注册走不了镜像**。

**解法三：完全不用 GitHub**

墙的本质是「需要一条能直连 GitHub 的线路」，两条都走不通就换平台：

- **阿里云效 Flow**（`devops.aliyun.com`）：有 macOS 公共构建机，手机号注册，把 `xcodebuild` 命令原样贴进构建步骤，按构建时长计费。
- **Codemagic**：可用 GitLab / Bitbucket 账号登录，免费额度每月 500 分钟 macOS，但签名仍需 Apple 开发者账号。

**先用 Safari 玩着**：这条路不需要任何账号。电脑跑 `本地试玩.bat`，手机同 Wi-Fi 打开 `http://<电脑IP>:8099/`，Safari 分享 → 添加到主屏幕。等 GitHub 打通了再出 ipa 也不迟。

## 7. 报错对照表

| 现象 | 原因 | 处理 |
|---|---|---|
| 点图标闪退 | iOS 16+ 没开开发者模式 | 设置 → 隐私与安全性 → 开发者模式 |
| 「不受信任的开发者」 | 没信任证书 | 设置 → 通用 → VPN与设备管理 → 信任 |
| 「无法验证 App 完整性」 | 证书过期（7 天）或设备 UDID 不在描述文件里 | 重签 / 把 UDID 加进 ASC |
| Sideloadly 卡在 `Generating` | Apple ID 密码错或没开双重认证 | 改用 App 专用密码 |
| Sideloadly 找不到设备 | iTunes 驱动没装 / Apple Mobile Device Service 没启动 | 装官网 iTunes，重启服务 |
| App 内白屏 | 数据没导入 / `System.json` 仍是加密标志 | 确认跑过 `prepare_game.py`，`hasEncryptedImages=false` |
| App 内无声音 | 静音键 | 已设 `AVAudioSession .playback`，无需处理；若仍无声检查 shim 是否被覆盖 |
| 上传报 `Invalid Image - alpha channel` | 图标带 alpha | 用 `-pix_fmt rgb24` 重导 |
| 上传报 `must be higher than previous` | build 号没涨 | `BUMP=1 ./scripts/make_ipa.sh ...` |
| 上传报 `ITMS-90704 Missing App Icon` | 资产目录没设 AppIcon | 检查 `ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon` |
| `exportArchive` 报 `No signing certificate "iOS Distribution"` | 账号里没有分发证书 | Xcode → Settings → Accounts → Manage Certificates → `+` |
| `The request failed because the software is not available` | OTA 用了 HTTP 或自签证书 | 换 HTTPS 有效证书 |
| 构建出来的 App 打不开 1.8 GB 的包 | 设备空间不足 | 清空间，需要 ≈ 3.6 GB 可用 |

---

## 8. 一页速查

```bash
# ===== Windows 用户 =====
# 1. GitHub → Actions → Build unsigned IPA → Run workflow → 下载 artifact
#    或：爱思助手 → 工具箱 → IPA 签名 → 添加 ipa → Apple ID → 开始签名（自动安装）
# 2. Sideloadly 拖入 ipa → 填 Apple ID 密码 → 手机弹的 6 位码 → Start
# 3. 手机：设置→通用→VPN与设备管理→信任；设置→隐私与安全性→开发者模式→开
# 4. 隔空投送/文件 App 导入 game.zip → 玩
# 第 7 天重签（或装 AltStore 自动续）

# ===== macOS 用户 =====
brew install xcodegen
xcodegen generate
./scripts/make_ipa.sh development 你的TEAMID    # 自签 7 天 / 付费账号 1 年
./scripts/make_ipa.sh adhoc      你的TEAMID    # 100 台设备
./scripts/make_ipa.sh appstore   你的TEAMID    # 直传 App Store Connect

# ===== 只是想在 iPhone 上先看看画面 =====
python scripts/serve_web.py --root build/www --port 8080
# iPhone Safari 打开 http://电脑的局域网IP:8099
```
