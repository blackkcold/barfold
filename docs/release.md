# 发布与更新

BarFold 只做直接分发：`.zip` + Sparkle 2 appcast，不上架 App Store，不公证。完整签名背景见 [signing.md](signing.md)。

## 前置条件

- 只使用已备份的 **BarFold Code Signing** 身份、口令和 Sparkle 密钥，不要重建同名证书。材料留在仓库外；只有实际构建或签名才需要相应私钥。
- macOS、Swift 工具链、Python 3.9+。使用 SwiftPM 解析的 `Sparkle/bin/generate_appcast` 和 `BinaryDelta`，不从其他构建目录挑同名工具。
- `version.txt` 和 `CHANGELOG.md` 顶部版本一致，下一条二级版本标题是上一版。核对目标 `blackkcold/barfold`、变更清单、源提交、构建配置和签名身份。未审阅的本地改动不能一起发布。

离线检查脚本（隔离目录和假签名端，不启动应用，不是正式验签）：

```bash
python3 scripts/test-release.py
```

## 上一版输入

构建前把上一个正式 Release 的 ZIP、同名 `.zip.sha256` 和 `appcast.xml` 放在 **同一** 目录：`release/<上一版>/` 或 `.build/release-inputs/<上一版>/`。例如 [v0.4.0](https://github.com/blackkcold/barfold/releases/tag/v0.4.0) 的三个文件放在 `.build/release-inputs/0.4.0/`，不影响已有 `release/0.4.0/BarFold.app`。先比对发布平台的三个 SHA-256，再核对校验文件指向的 ZIP。脚本不联网下载旧包。

脚本复核校验和、旧 App 标识、版本和更新地址，使用 v0.4.0 公钥指纹校验原始 feed 签名和 ZIP 签名。两个位置都没有输入时明确报告完整包；只要存在部分输入、链接、校验错误或来源冲突就停止。不要把旧版 App 或自行重压的 ZIP 当成线上旧包。

## 发版步骤

1. 先做开发验证，再做正式候选。审阅 `release/<version>/BarFold-<version>.md`（首行 `# BarFold <version>`）；缺失时按当前版本的变更记录生成，不混入旧版。
2. 构建并验证固定身份：

   ```bash
   scripts/build.sh --local-signed
   scripts/signing-check.sh
   ```

3. 生成或复核同一份 App 对应的 ZIP、校验和与 appcast。**只生成本地产物，不创建 tag 或远端 Release。**

   ```bash
   scripts/release.sh --signed
   ```

   产物：

   - `release/<version>/BarFold-<version>.zip`
   - `release/<version>/BarFold-<version>.zip.sha256`
   - `release/<version>/BarFold-<version>.md`
   - `release/<version>/*.delta`（仅在清单实际引用时）
   - `release/<version>/appcast.xml`

4. 核对脚本输出。只允许一个更新条目；版本、最低系统、说明、下载地址、字节长度与实际资产对应。CryptoKit 验证原始清单签名覆盖的前缀及各包的 Ed25519 签名，不能只看是否有签名字段。若 Sparkle 没生成适用差分，记录完整包原因；若生成，先用 `BinaryDelta apply` 从已验证旧包还原，再比对候选 App 的逐文件内容、权限、链接并验签。验证失败不能跳过差分继续发布。

5. 先完成下方真机验收。单独确认提交清单、推送、PR、合并、标签和 Release；受保护的 `main` 只走 PR。核对标签指向已验收的提交，不得重新构建已验收版本。发布时先准备草稿，上传 ZIP、`.zip.sha256`、清单引用的全部差分，**最后上传 `appcast.xml`**，用同版 `.md` 作正文。只上传点名的文件，不上传隐藏目录或通配整个版本目录。

6. 核对远端每个同名资产的摘要，缺失或冲突先停。获准公开后检查 `releases/latest/download/appcast.xml` 实际指向该正式版本，再回拉验证签名和包摘要。不要把预发布或缓存中的旧清单误判为已完成更新。

## 失败与续跑

- 首次直接执行 `scripts/release.sh --signed` 可以从零构建。正常三步执行时复用已验签候选；已有的 `.build-<摘要>.json` 记录输入、配置及签名模式，文件名关联完整 App 内容。保留这些回执和 `.barfold.lock`。缺失或被改动的回执不能靠手工补写放行。
- 中断后在原目录重跑相同步骤。ZIP 已有而校验文件缺失时，先逐项比对 App，再补校验文件。清单已存在时只复核，不重签。清单生成只操作私有副本，全部通过才把清单放到正式路径。`.build.*`、`.archive.*`、`.appcast.*` 保留用于排错。
- 仅允许将已识别、未打包的开发 App 保留在私有目录后换成新构建。已签名、已归档、来源不明或内容冲突的产物不会被覆盖。冲突时先核查原产物；不要删锁、删回执、强行重建或把开发 ZIP 当正式 ZIP。

## 真机验收（须另行授权）

- `scripts/e2e.sh` 会退出已有实例、启动开发版并实际折叠菜单栏。只在获准的环境、正式签名前运行。`scripts/signing-check.sh --adhoc` 检查开发包，不是正式验签。
- 用同一正式候选，先确认目标应用的菜单栏图标直接右键确有独立菜单。用户在面板上对同一图标做一次完整物理右键，确认正确应用的原生菜单可选、可关闭，未重复弹出，关闭后自动收回和指针恢复正常；另核多屏和遮挡拒绝。未能确认时停止，不连续盲点。CLI 成功或收到投递回执不能代替菜单验收。
- 旧版在隔离验收环境走受控 HTTPS 更新源，验证发现版本、下载、签名、退出替换和重启。确认 App 与 CLI 都升至目标版本，证书指纹不变、登录项和已有授权保持，`barfold doctor` 无失败。`file://`、模拟服务或手工替换不能证明原地升级；没有合适环境或可控更新源时标为未验证，不发布。

## 开发包

```bash
scripts/release.sh --adhoc
```

只生成 zip，不生成 appcast；`SUPublicEDKey` 为空时 `UpdateController` 不启动 Sparkle，菜单里的“检查更新”会明确提示未配置。这是有意的 fail-soft，不是缺陷。

## 回滚

- 出现问题时停止推广，保留原始资产、签名清单与标签，先预演更高版本号的修正版。把旧版重新设为最新不会让已升级用户自动降级。
- 不要删除旧 Release 的 zip，否则已安装客户端的更新检查会 404。
- 证书不随版本回滚；身份永远保持同一张。
