# WorkBuddy AI Linux — 国际版安装包定位与下载工具

> 非官方社区项目，与腾讯无隶属关系。本项目只提供"如何找到官方安装包"的方法与脚本，不托管、不打包、不修改任何腾讯二进制文件。
>
> Unofficial community tool. Not affiliated with Tencent. No vendor binaries are hosted here.

**WorkBuddy AI** 是腾讯 WorkBuddy 的国际版（官网 <https://www.workbuddy.ai>，包名 `workbuddyai`，桌面项 `Name=WorkBuddy AI`）。官网下载页**默认展示 Windows**；点开"其他版本"后有 **macOS（Apple 芯片 / Intel 芯片）和 Windows** 三个入口，**唯独没有 Linux**。本工具解决一个具体问题：**腾讯 CDN 上其实存在 Linux 构建**，只是官方 Linux 更新接口版本滞后、URL 路径写错、且不提供 SHA-256，导致按官网或官方接口都拿不到最新的 Linux 包。

本项目把"找到真实下载地址"的过程固化成一个脚本：从信息准确的 macOS / Windows 更新接口取最新构建标识，套入 Linux 的命名模板，修正已知的路径错误，再用 HTTP HEAD 验证候选地址，最后可选下载并记录本地哈希基线。

> **macOS / Windows 去哪了？** 它们不需要本工具——官网"其他版本"里直接给出了 dmg / exe（实测 Mac Apple 芯片为 `WorkBuddy-darwin-arm64-<版本>-<hash>.dmg`），更新接口也给了带官方 SHA-256 的准确地址，按官网下载即可。本项目只为官网缺失的那一半（Linux）补位，脚本借用 mac/win 的构建标识，只是把 Linux 的坑填平。

> 网页上传的脚本可能没有可执行位：如遇 `Permission denied`，先执行 `chmod +x find-workbuddy-ai.sh`，或用 `bash find-workbuddy-ai.sh ...` 运行。

## Why this exists

The international edition of WorkBuddy is branded **WorkBuddy AI** (domain `workbuddy.ai`, package `workbuddyai`, desktop entry `Name=WorkBuddy AI`). Its official download page shows Windows by default and offers macOS (Apple Silicon / Intel) plus Windows under "Other versions" — but **no Linux option**. Yet Linux `.deb` / `.rpm` builds do exist on Tencent's CDN. The problem is that the Linux update feed lags behind, returns a broken URL, and publishes no SHA-256 — so neither the website nor the feed gives you a usable latest Linux installer. This script derives the real URL and verifies it before downloading. macOS and Windows are out of scope here: the website and feed already give accurate URLs (with official SHA-256) for those platforms.

## 为什么能这么做

腾讯为同一次构建产出所有平台的安装包，并共用一个 build hash。实测同一 hash（如 `fa32a818`）下 macOS 的 dmg 与 zip、Windows 的 exe、Linux x64/arm64 的 deb 与 rpm 全部存在。因此：

- macOS/Windows feed 中的 `<version>-<build hash>` 是当前最新构建，可用于 Linux；
- Linux feed 里的路径段 `linux-x64-deb` 是错的，真实对象在 `linux-x64`；
- 候选 URL 不能凭"命名规律"直接使用，**必须 HEAD 验证**（见下方"信任边界"）。

## 快速开始 / Quick start

只探测，不下载（默认行为，安全）：

```bash
./find-workbuddy-ai.sh --check
```

下载最新 x64 deb 到当前目录：

```bash
./find-workbuddy-ai.sh --download
```

其它用法：

```bash
./find-workbuddy-ai.sh --download --channel rpm          # rpm
./find-workbuddy-ai.sh --download --arch arm64           # arm64 deb
./find-workbuddy-ai.sh --download --version 5.12.5.46571376-fa32a818  # 锁定版本
OUT_DIR=/path/to/dir ./find-workbuddy-ai.sh --download    # 指定输出目录
PROXY=http://127.0.0.1:7897 ./find-workbuddy-ai.sh --check  # 需要代理时
```

环境要求：`bash`、`curl`、`python3`；下载时还需要 `aria2c`（脚本用 16 分片并行，单连接约 1.3 MB/s，16 连接可达约 13 MiB/s）。代理是**可选**的，脚本内没有硬编码任何本地代理地址。

## 接口与命名规则 / Feed and naming

国际版更新接口：

```
https://www.workbuddy.ai/v2/update?platform=<platform>
```

常见 `platform` 参数与返回值（2026-12-16 实测）：

| platform | 服务端版本 | 说明 |
|---|---|---|
| `workbuddy-win32-x64-user` | 5.12.5.46571376 | 最新，含 build hash，有 SHA-256 |
| `workbuddy-darwin-arm64` | 5.12.5.46571376 | 最新，feed 给的是 zip |
| `workbuddy-linux-x64-deb` | 5.5.2.37849279 | **滞后**，URL 404，无 SHA-256 |
| `workbuddy-linux-x64-rpm` | 5.5.2.37849279 | 同上 |
| `workbuddy-linux-arm64-deb` | 5.5.2.37849279 | 同上 |
| `workbuddy-linux-arm64-rpm` | 5.5.2.37849279 | 同上 |

注意 feed 的 `version` 字段**不含** build hash，hash 在 `url` 的文件名里：

```
WorkBuddy-win32-x64-user-5.12.5.46571376-fa32a818.exe
                        └──────────┬──────────┘
                        完整构建标识 = 5.12.5.46571376-fa32a818
```

URL 修正规则：

```
feed 给的（404）：
  .../linux-x64-deb/WorkBuddy-linux-x64-deb-<version>-<hash>.deb

实际存在的（200）：
  .../linux-x64/WorkBuddy-linux-x64-<version>-<hash>.deb
```

即目录段与文件名前缀中的 `linux-{arch}-{fmt}` 改为 `linux-{arch}`。域名始终为 `download.codebuddy.ai`，源 bucket 为 `codebuddy-1328495429.cos.accelerate.myqcloud.com`。

## 信任边界 / Trust boundaries

- **域名与 HTTPS** 只能证明"你连的是腾讯的服务器、传输未被篡改"，不能证明"服务器返回的文件就是你预期的那份构建"。
- **国际版接口不发布 Linux 包的 SHA-256**（`sha256hash` 字段为空），所以无法与官方校验值比对。脚本在下载后写一份 `.baseline.txt`，记录 URL、大小、ETag、Last-Modified 和本地计算的 SHA-256，供以后重装或升级时对照。
- COS bucket 不允许列目录（`AccessDenied`），无法枚举可用对象；腾讯也没有公开文档保证 build hash 永远跨平台同步。因此**候选 URL 必须经 HEAD 验证**，脚本在验证失败时直接报错退出，不做猜测式下载。
- 观察到过"同版本号原地重传"的情况（文件名与版本号不变但内容变化），所以建议保留每次下载的基线记录。

## 相关项目 / Related

- [ziyue67/workbuddy-linux](https://github.com/ziyue67/workbuddy-linux)：面向**国内版**的一键安装脚本与版本索引，deb/rpm × x64/arm64，质量很高，但不覆盖国际版。本项目补的是国际版（WorkBuddy AI）那一半。
- [flatpark/flatpark](https://github.com/flatpark/flatpark)：Flatpak 打包了国际版（`com.tencent.WorkBuddyAI`），但当前固定版本已落后于 bucket 中的最新构建。
- [noor-latif/workbuddy-linux](https://github.com/noor-latif/workbuddy-linux)：同样提供国际版安装脚本，固定版本较旧。

## 搜索关键词 / Keywords

WorkBuddy AI, WorkBuddy AI Linux, WorkBuddy international, WorkBuddy 国际版, workbuddy.ai, workbuddyai, Tencent WorkBuddy, Linux deb, Linux rpm, x64, arm64, download installer, CDN, update feed

## 许可与免责 / License and disclaimer

本仓库的脚本与文档采用 MIT 许可证。WorkBuddy AI 是腾讯的专有软件，其二进制不受本仓库许可覆盖。本项目不隶属于腾讯，也不对其服务的可用性或构建内容作任何保证。详见 [DISCLAIMER](DISCLAIMER)。
