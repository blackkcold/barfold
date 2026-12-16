# 签名与密钥

BarFold 采用**固定自签身份**分发，不上架 App Store，也不做 Apple 公证。目标是让每次升级后的 TCC 授权、通知权限和登录项审批保持稳定：只要证书叶节点不变，macOS 就把新旧版本视为同一个 App。

## 为什么不能重建证书

`codesign` 的 designated requirement 绑定证书叶节点。重建一张同名证书会得到新的指纹，macOS 会把它当成另一个 App：

- 辅助功能等可选 TCC 授权需要重新授予（核心折叠不申请；可选的菜单栏管理/刘海面板会请求辅助功能，合成右键中继还会请求事件合成权限；登录项审批也会重置）；
- 登录项需要重新批准；
- 用户已保存的信任设置失效。

因此：**证书只备份，不重建**。如果 p12 丢失，只能接受一次身份重置，并重新走一遍授权流程。

## 密钥材料

全部位于 `~/.config/barfold/signing`（`0700`），绝不可提交到仓库：

| 文件 | 用途 | 备份 |
|---|---|---|
| `BarFold.p12` | 固定身份的私钥 + 证书 | 1Password + 离线第二份 |
| `BarFold.p12.password` | p12 的随机口令 | 1Password |
| `BarFold.crt` | 证书（可公开） | 仓库外 |
| `Sparkle.edseed` | Sparkle EdDSA 私钥种子（32 字节 base64） | 1Password + 离线第二份 |
| `Sparkle.public-key` | 由种子推导的公钥，写入 `SUPublicEDKey` | 可公开 |

`SIGNING_DIR` 由 `BARFOLD_SIGNING_DIR` 指定，默认在家目录下。材料只保存在受保护目录内，私有文件权限 `0600`。`scripts/build.sh` 用标准输入向临时钥匙串导入身份，不把口令作为子进程参数，也不回显交互记录。不要开跟踪或在终端粘贴私钥。

## 恢复与首次初始化

BarFold 已有正式版本，**只能恢复原身份**。获准后可检查本机材料和 1Password 登录状态：

```bash
scripts/setup-signing.sh check
```

`check` 不生成密钥。不要在当前项目运行 `apply` 来补缺失文件。它仅用于从未分发过的新身份初始化，检测到任何部分材料也会拒绝重建。初始化使用受限文件传递 p12 口令，种子经标准输入推导公钥。初始化内容：

- RSA 3072、10 年、`CA:FALSE`、`extendedKeyUsage=critical,codeSigning` 的自签证书；
- 随机口令的 `BarFold.p12`；
- 32 字节 EdDSA 种子，并用 CryptoKit 推导公钥。

脚本故意不自动上传 1Password：创建后请手动建立两个 Secure Note：

1. `BarFold Code Signing`：附上 `BarFold.p12`、`BarFold.p12.password`，备注 SHA-256 指纹。
2. `BarFold Sparkle EdDSA`：附上 `Sparkle.edseed`，备注公钥。

备份与恢复须单独确认，不能把秘密写入仓库、日志或普通回收站。

## 构建

```bash
# 开发
scripts/build.sh --debug --adhoc
scripts/signing-check.sh --adhoc

# 固定身份
scripts/build.sh --local-signed
scripts/signing-check.sh
```

构建过程：

1. `swift build -c release --arch arm64`；
2. 组装 `BarFold.app`，嵌入 `Sparkle.framework`；
3. 先记录用户搜索列表，再建一次性钥匙串（10 分钟自动锁定），导入并设置 partition list；只从该临时钥匙串签名；
4. 先签 Sparkle 内嵌的 XPC/Updater/Autoupdate，再签 framework、CLI、App；
5. 恢复并回读搜索列表；验证临时钥匙串文件身份后才使用系统接口处置。恢复或处置失败即退出，保留错误所指的私有位置，先核查再继续，不手动删除或重建；
6. 对七个目标核验 `Authority=BarFold Code Signing`、非 ad-hoc 和 v0.4.0 的证书叶指纹约束，再执行 `codesign --verify --deep --strict`；检查 Bundle ID、App 和 CLI 版本、更新地址、公钥与签名策略。

`TeamIdentifier=not set` 是自签的正常结果，不是失败条件。

## 分发

- 直接分发 `.zip`（或 DMG），不上架 App Store。
- 不公证、不启用 Hardened Runtime。自签没有 Team ID，启用 library validation 会拒绝加载 Sparkle。
- 首次打开需要右键 → 打开，或在系统设置 → 隐私与安全性中选“仍要打开”。这是自签的代价，不做绕过。
- 不要把 `BarFold.app` 放进 iCloud Drive / 同步盘再运行；移动 App 后登录项路径会失效，需要在设置里重新开启。

## 更新链

Sparkle 2 使用 EdDSA：

- `SUPublicEDKey` 来自 `Sparkle.public-key`；
- `generate_appcast --ed-key-file -` 通过标准输入读取 `Sparkle.edseed`，对更新包和清单签名；
- `scripts/lib/verify-eddsa.swift` 使用公开的 v0.4.0 更新公钥摘要固定信任来源，验证签名时不需要私钥。校验和不能替代数字签名。

构建、验签、旧包输入和失败续跑见 [发布与更新](release.md)。不要手改已签名的 App、ZIP、差分或 appcast。

## 故障

| 现象 | 处理 |
|---|---|
| `scripts/build.sh --local-signed` 报缺 p12 | 先 `op signin`，把 p12 和口令 materialize 到 `SIGNING_DIR` |
| `security import` 后 codesign 仍弹窗 | 检查 `set-key-partition-list` 是否执行成功 |
| `signing-check.sh` 报 Authority 不对 | 确认 `SIGN_IDENTITY` 与证书 CN 完全一致 |
| 升级后登录项失效 | 证书换了（不应发生）；或 App 被移动，重新开启登录项 |
| Sparkle 报 `SUPublicEDKey` 无效 | 公钥与 appcast 签名不匹配；不要重新生成种子，检查是否用错了密钥 |
