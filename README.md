# NTM主题预览 · 苹果版

九号 5 寸仪表 NTM 主题预览工具 iOS 版：主题商城、预览、保存主题。
不上架 App Store，用户自己签名安装。

## 下载 ipa

在 GitHub 仓库的 **Actions** 页面，打开最新一次成功的 `Build unsigned IPA`，
在 Artifacts 里下载 `NTMPreview-ipa`，解压得到 `NTMPreview-unsigned.ipa`。

## 自己签名安装（任选一种）

### 方法一：爱思助手（电脑，推荐新手）
1. 电脑装爱思助手，数据线连 iPhone。
2. 工具箱 → IPA 签名 → 添加 ipa 文件。
3. 用自己的 Apple ID 签名（免费账号即可），签名后安装。
4. 手机上：设置 → 通用 → VPN与设备管理 → 信任你的 Apple ID。

### 方法二：Sideloadly（电脑）
1. 电脑装 Sideloadly，连 iPhone。
2. 拖入 ipa，填自己的 Apple ID，开始安装。
3. 手机上信任开发者（同上）。

### 方法三：AltStore（电脑+手机）
按 AltStore 官网教程装好后，用它打开 ipa 安装，可自动续签。

## 注意
- 免费 Apple ID 签名 **7 天过期**，到期重新签名安装即可，数据一般保留。
- 一个免费账号同时最多签 3 个 App。
- 苹果版不能自动更新：有新版时下载新 ipa 重新签名覆盖安装。
- 保存主题会弹出文件选择，自己选文件夹存，方便找到。

## 开发者构建
公开仓库用 GitHub Actions 免费 macOS 编译。仓库 Secrets 需配置 `GITEE_TOKEN`
（主题广场后端令牌，编译时注入，不进仓库代码）。
