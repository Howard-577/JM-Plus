<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/images/icon-dark.png">
    <img src="Docs/images/icon-light.png" width="108" alt="JM+ 蓝色漫画书图标">
  </picture>
</p>

<h1 align="center">JM+</h1>

<p align="center"><strong>JMComic（禁漫天堂）第三方阅读器<br>适用于 iPad 和 iPhone</strong></p>

<p align="center">
  用原版 JM，看得正起劲又卡了？<br>
  切出去回条消息，后台预览比你还坦诚？<br>
  <strong>试试 JM+，预读下一页，藏好这一页。</strong>
</p>

<p align="center">
  <code>iOS 16+</code> · <code>Swift</code> · <a href="COPYRIGHT.md"><code>AGPL-3.0-only</code></a>
</p>

<p align="center">
  <a href="https://github.com/Howard-577/JM-Plus/releases/tag/v0.11.0"><strong>下载 0.11.0</strong></a> ·
  <a href="#版本与下载">版本信息</a> ·
  <a href="CHANGELOG.md">更新记录</a> ·
  <a href="CONTRIBUTING.md">贡献</a>
</p>

## 阅读特色

### 横屏双页与跨页阅读

JM+ 支持连续卷轴、单页翻阅和横屏双页。横屏时，相邻两页可以并排显示，让横跨两页的分镜完整呈现。封面可单独显示，左右页也能错开一页重新配对，适应不同的排版。阅读方向支持从右向左，原图可自由缩放。

### 自动测速与换线

JM+ 支持多条线路自动测速，优先使用响应快的可用线路。手动指定的线路失效时，应用会自动尝试其他线路。当前章节和下一章的图片支持分别预加载，减少连续翻页和跨章时的等待。

### 阅读进度自动更新

阅读进度会随阅读自动更新，书签则保留你想重看的位置。同一部漫画可以留下多个书签，每个书签都记录章节、页码和长图内的位置，还能单独添加或修改备注。即使已经读到最新一话，也能从书签直接回到之前标记的分镜。

### 新增书签系统

书架中的「我的书签」按作品归类，显示每部漫画的书签数量，支持按作品名、编号或作者查找。每部作品的书签按章节、页码和图内位置排列，也可以批量删除。

## 更多功能

- **浏览与收藏**　支持 JMComic 搜索、分类浏览、个性化推荐和评论，登录后可查看云端收藏。
- **离线阅读**　支持按章节下载、暂停和续传，下载的漫画可在无网络时阅读。
- **本地书架**　支持导入 ZIP、CBZ、RAR 漫画包，以及 EPUB、TXT 小说和 PDF 文档。
- **隐私保护**　后台预览可用纯黑或高斯模糊遮挡，应用支持设备密码或生物识别解锁。无痕阅读会暂停记录本地历史和进度，手动收藏与下载仍会保留，源站仍可能记录访问。

## 版本与下载

[下载稳定版 0.11.0（126）](https://github.com/Howard-577/JM-Plus/releases/tag/v0.11.0) · [预发布版 0.11.1（127）](https://github.com/Howard-577/JM-Plus/releases/tag/v0.11.1) · [SHA-256 校验值](Docs/versions.md)

支持 iPadOS 和 iOS 16 及以上版本。发布包为未签名 IPA，需自行签名安装。仓库目前为私有，下载需要访问权限。

**升级提醒**　覆盖安装前请备份数据，并沿用原签名身份和 Bundle ID。请勿先卸载旧版。书籍原件和离线下载内容需单独保存。

## 开发与反馈

项目采用 Swift 开发，使用 Xcode 26.x。稳定版代码位于 `main`，开发版位于 `develop`。

[工程结构](Docs/Architecture.md) · [开发流程](Docs/Development.md) · [验证范围](Docs/Validation.md) · [问题反馈与贡献指南](CONTRIBUTING.md)

[隐私说明](PRIVACY.md) · [安全反馈](SECURITY.md) · [许可索引](Docs/Rights.md)

## 许可与致谢

JM+ 由 Howard-577 维护。有权授权的原创代码采用 [AGPL-3.0-only](LICENSE)，允许商业使用，并附有[第 7 条 UnRAR 链接例外](LICENSE-EXCEPTION.md)。本地 RAR / CBR 阅读使用的 UnRAR 保留其[原许可](ThirdPartyNotices/UnRAR-LICENSE.txt)。上游 iOS 代码等材料的再分发授权仍待确认，详见[版权声明](COPYRIGHT.md)和[来源清单](Docs/Provenance.md)。

感谢 denia-dev 的 jmcomic-app、liweimin39 的 JmViewer、zhangronghua 的 Jmcomic-webUI，以及 Alexander Roshal 的 UnRAR。各项目的署名与许可分别保留。

JM+ 是独立阅读工具，与第三方内容服务无隶属关系。作品版权归各自权利人所有，请仅使用有权访问和保存的内容。
