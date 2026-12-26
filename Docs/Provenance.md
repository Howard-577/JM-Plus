# 129 来源与许可边界

2026-12-26，开发分支。暂不公开。没有获得针对整套仓库的再许可。对照两个历史源码包的文件摘要、Swift 连续片段和 Git 首次引入记录。最早提交为导入快照，提交者身份不能代替原始作者证明。未匹配不能排除移植，匹配接口也不自动证明侵权。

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

## 暂时排除的部分

下面的文件与历史工程存在连续内容。应按功能分别核对通用声明和具体实现，在确认可再许可或经验证的替换之前不得随自有许可分发。

|模块|文件|必须保持的行为|
|---|---|---|
|业务数据与备份|Store、Models、UserBackup、BackupRestoreView|账户隔离、旧键名、历史数据、格式 1/2 合并与回滚|
|书籍与离线|LocalBooks、ViewsShelf、Downloads|旧书路径、导入、暂停续传、页码和 UTF-16 位置|
|网络与原图|APIClient、ImagePipe|双源、登录、缓存命名、原始像素和阅读顺序|
|浏览与交互|ViewsBrowse、ViewsReader、Comments、ForYou、ComicGrid、DetailView|收藏、评论、推荐、书签、缩放及手势|
|应用入口及列表|JMReaderApp、FavoritesView、HistoryView、SearchView、SettingsView|启动路由、设置键、搜索和历史|

图标七个文件需核对设计原件与许可。Xcode 配置和资源目录模板保留在工程内。公开审查还需覆盖历史提交、旧标签与发布附件。文件分类仅用于审计，[个人非商业草案](Noncommercial-DRAFT.md) 不对这些材料生效。
