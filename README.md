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
  <code>v1.0.0</code> · <code>iOS 16+</code> · <code>Swift</code> · <a href="LICENSE"><code>AGPL-3.0-only</code></a>
</p>

<p align="center">
  <a href="https://github.com/Howard-577/JM-Plus/releases"><strong>下载 JM+</strong></a> ·
  <a href="#安装与升级">安装与升级</a> ·
  <a href="CHANGELOG.md">更新记录</a> ·
  <a href="CONTRIBUTING.md">贡献</a>
</p>

## 阅读特色

### 无缝阅读

支持连续卷轴、单页翻阅和横屏双页等多种阅读模式。横屏时，相邻两页可以无缝拼接，让跨页分镜完整呈现。支持封面独立显示、左右页错位配对以及从右向左阅读。

支持原图阅读与自由缩放，当前章节和下一章节的图片均可提前加载，减少翻页和切换章节时的等待。

### 自动测速与换线

内置多条访问线路，支持自动测速，优先选择响应速度更快的线路。当前线路失效时，JM+ 会自动尝试其他可用线路，同时保留手动选择线路的自由。

### 阅读记录更新

阅读进度随阅读自动更新，精确记录上次阅读的章节、页码以及长图中的具体位置。再次打开作品时，可以直接从上次离开的地方继续阅读。

开启无痕阅读后，将暂停记录阅读历史与进度。

### 新增书签系统

喜欢的分镜、精彩的剧情，都可以随时添加书签。

同一部漫画支持添加多个书签，每个书签独立保存章节、页码和具体阅读位置，并支持自定义备注。即使已经读完最新一话，也能随时回到喜欢的画面。

书架新增「我的书签」，支持按作品归类、搜索、排序及批量管理，让收藏的每一个阅读片段都有迹可循。

### 液态玻璃原生支持

原生支持 iOS 26 与 iPadOS 26 的 Liquid Glass（液态玻璃）设计，搜索栏、悬浮控件、操作面板等界面元素融入系统原生玻璃效果，带来更加通透、自然的视觉体验。

同时兼容 iOS 16 至 iOS 18 等旧版系统，自动采用适配的磨砂玻璃效果。

## 更多功能

- **浏览与收藏**　支持 JMComic 搜索、分类浏览、个性化推荐和评论，登录后可查看云端收藏。
- **离线阅读**　支持按章节下载、暂停和续传，下载的漫画可在无网络时阅读。
- **本地书架**　支持导入 ZIP、CBZ、RAR 漫画包，以及 EPUB、TXT 小说和 PDF 文档。
- **隐私保护**　后台预览可用纯黑或高斯模糊遮挡，应用支持设备密码或生物识别解锁。无痕阅读会暂停记录本地历史和进度，手动收藏与下载仍会保留，源站仍可能记录访问。

## 安装与升级

[前往 Releases 下载](https://github.com/Howard-577/JM-Plus/releases) · [历史版本](Docs/versions.md)

JM+ 支持 iOS 和 iPadOS 16 及以上版本。选择发布页附件中的 `.ipa` 文件，使用自己的签名工具签名后安装。GitHub 自动生成的 Source code 压缩包仅包含源码。

**升级提醒**　覆盖安装前请备份数据，并沿用原签名身份和 Bundle ID。请勿先卸载旧版。书籍原件和离线下载内容需单独保存。

## 开发与贡献

发布分支为 `main`，日常开发使用 `develop`。开发环境和验证步骤见[贡献指南](CONTRIBUTING.md)。

## 许可与致谢

JM+ 由 Howard-577 维护。原创代码在有权授权的范围内采用 [AGPL-3.0-only](LICENSE)，附 [UnRAR 链接例外](LICENSE-EXCEPTION.md)。各部分的许可范围见[版权声明](COPYRIGHT.md)。

感谢 denia-dev 的 jmcomic-app、liweimin39 的 JmViewer、zhangronghua 的 Jmcomic-webUI，以及 Alexander Roshal 的 UnRAR。各项目的署名与许可分别保留。

JM+ 是独立阅读工具，与第三方内容服务无隶属关系。作品版权归各自权利人所有，请仅使用有权访问和保存的内容。
