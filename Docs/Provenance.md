# JM+ 代码来源与许可范围

2026-12-31 · 以下例外及分发要求适用于包含本次整改的版本。下方 129 的实现记录仅描述开发分支。

[AGPL-3.0-only](../LICENSE) 适用于[版权声明](../COPYRIGHT.md)界定的原创代码，允许商业使用。旧的个人非商业草案从未生效，现已撤回。历史提交、标签和发布包中的第三方材料仍须按各自来源核对。

[逐文件许可索引](Rights.md) · [外部服务核查](Services.md) · [源码与附件交付](Distribution.md)

## 来源与分发范围

| 材料 | 现有证据和下一步 |
| --- | --- |
| 历史 iOS 代码 | 上游仓库元数据未标明许可证。维护者已确认另行取得上游授权，适用版本和范围以原授权为准。 |
| UnRAR | 保留原生解压实现。原许可第 2 条限制开发兼容压缩工具及重建压缩算法。[第 7 条例外](../LICENSE-EXCEPTION.md)只覆盖已获授权的部分。分发前逐项核查桥接层、混合来源代码及其他依赖的组合分发权。 |
| 图标与头像 | 首页两张 PNG 来自现有 F4 设计稿，六个 SVG 图层与工程对应资源一致。沿用现有图标，保留设计来源。当前两个分支均移除了旧头像，旧标签和发布附件仍需单独核查。无法确认授权的素材须取得许可或独立替换。 |
| 历史版本 | 逐版核实提交、标签和发布附件中的代码、资源及署名。当前分支的改动不会更新既有 IPA。 |

## 含 UnRAR 的发行检查

1. 核对授权记录、实际编入的 UnRAR 版本及新增贡献的例外许可。保留原许可第 2 条全文和 Intel BSD 等致谢。授权未齐时暂停整包再分发。
2. 核对 IPA 内的 LICENSE、LICENSE-EXCEPTION.md、COPYRIGHT.md、UnRAR-LICENSE.txt、acknow.txt、JmViewer-LICENSE 和 JmViewer-NOTICE 与发行提交一致。包内文档的相对链接以源码树为准。
3. 通过网络提供 IPA 下载时，在同一位置免费提供该版本的完整对应源码或明确指向等效下载位置。包括所用 UnRAR 源码、桥接代码、工程配置、构建和安装脚本。核对提交和下载权限，不能只提供私有仓库链接或最新分支。
4. 本次例外不追溯确认历史包的授权。保留历史附件的独立审查记录。

## ZIP 解压

首次导入快照 `8b7759b` 已包含手写 Inflate，注释没有明确参考实现的来源。当前 ZIP 方法 8 使用 [Apple Compression](https://developer.apple.com/documentation/compression/compression_zlib) 流式解码，无需随项目分发旧解码器。此变更不改变其余导入代码和历史版本的权属。

## 129 历史核查记录

2026-12-26 的开发分支核查未能确认整库再许可。对照两个历史源码包的文件摘要、Swift 连续片段和 Git 首次引入记录。最早提交为导入快照，提交者身份不能代替原始作者证明。未匹配不能排除移植，匹配接口也不自动证明侵权。

## 已追溯的依赖

- [RARLAB 源码](https://www.rarlab.com/rar/unrarsrc-7.3.2.tar.gz) 的 version.hpp 标明 7.30 beta 2。JMReader/Unrar 内 148 个文件与该包对应文件逐字节一致。保持原库，按[原许可](../ThirdPartyNotices/UnRAR-LICENSE.txt)与[致谢](../JMReader/Unrar/acknow.txt)处理。许可转存时统一换行与行末空白，第二条保留在桥接注释和版权说明中。
- JmViewer 的两份历史声明保留原文。[项目署名](../COPYRIGHT.md) 仅就已核实部分说明适用范围。
- [历史 iOS 工程](https://github.com/denia-dev/jmcomic-app) 的归档未附根许可。本轮另核对上游 b26b3f922c0b03ccfff3b7d9a0a367caa56118e8 的目录、README 和根 LICENSE 路径历史，未找到涵盖 iOS 工程的再分发许可。该提交用于查证现状，历史 ZIP 未内嵌提交号。Android 子目录声明不据此扩展到 iOS。

## 已替换和保留的部分

|范围|处理|
|---|---|
|NovelPagedReader|恢复 128 的 TextKit 排版及翻页。保留插图、分页进展与换版保护。仍按历史混合来源管理|
|Crypto、LineStore、桥接头|用 Apple 系统实现处理既有通信格式，保留线路次序、缓存键和刷新周期。网络服务及协议参数不纳入许可|
|UnrarBridge.h、UnrarBridge.mm|在导入器的空暂存目录解压，校验相对路径，阻止目录越界及链接写入，密码和损坏文件报错|
|Glass、PdfViewer|恢复 128 界面与手势。PDF 保留切换文件时的刷新。仍按历史混合来源管理|
|AvatarArt|移除旧资源。首页与收藏页尝试显示本账号头像，缺少头像时使用系统图标|

本次实现者见过旧源码，保留兼容接口和行为。此记录不证明净室开发。候选修改仍须做功能验收和权属核对。

## 混合来源模块

以下模块保留了历史工程的部分实现。上游部分按原授权处理，修改时需保持下列兼容行为。

|模块|文件|必须保持的行为|
|---|---|---|
|业务数据与备份|Store、Models、UserBackup、BackupRestoreView|账户隔离、旧键名、历史数据、格式 1/2 合并与回滚|
|书籍与离线|LocalBooks、ViewsShelf、Downloads|旧书路径、导入、暂停续传、页码和 UTF-16 位置|
|网络与原图|APIClient、ImagePipe|双源、登录、缓存命名、原始像素和阅读顺序|
|浏览与交互|ViewsBrowse、ViewsReader、Comments、ForYou、ComicGrid、DetailView|收藏、评论、推荐、书签、缩放及手势|
|应用入口及列表|JMReaderApp、FavoritesView、HistoryView、SearchView、SettingsView|启动路由、设置键、搜索和历史|
