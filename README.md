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
  <a href="#安装与更新">安装指南</a> ·
  <a href="CHANGELOG.md">更新记录</a> ·
  <a href="CONTRIBUTING.md">贡献</a>
</p>

## 比起原版，JM+ 多了啥？

熟悉的搜索、分类、收藏和评论都在。登录 JMComic 账号，就能接着翻云端收藏。JM+ 把更多选择留给了你，尤其是下面这几个时候。

### 「我都翻到下一话了，图呢？」

在 **设置 → 漫画阅读 → 预加载** 里，本话和下一话的预加载页数可以分开调，各选 0～12 页。比如下一话设成 2 页，网络条件允许时，JM+ 会提前加载下一话的前两张图。

遇上线路慢，可以先测速再手动换线。要坐地铁？出门前把想看的几话下载好，没信号也能接着看。

### 「借你看张照片，没说借你看这页啊！」

打开 **设置 → 外观、网络与隐私 → 后台遮挡**，切走时用纯黑或高斯模糊盖住阅读画面。还怕别人点进来？开启「设备密码或生物识别解锁」，再把「离开后锁定」设为「立即」。

想让这次阅读跳过本地历史和进度记录，还可以开「无痕阅读」。手动收藏和下载照常保留，源站仍可能记录访问。

### 「这么大的 iPad，跨页得摊开看才过瘾。」

看长条就一路往下滑，看跨页就把 iPad 横过来，全屏打开「横屏双页」。左右两半没对上？试试「错开一页配对」，把拆开的画面拼回来。想看清角落里的小字，直接放大原图。读到一半可以把书签留在长图中间，下次不用从头找那一格。

### 「我自己存的漫画也能放进来吗？」

能。书架可以放 JM 下载的章节，也能导入 ZIP、CBZ、RAR 漫画包。换换口味，EPUB、TXT 小说和 PDF 也能在这里读。

## 安装与更新

[稳定版 0.11.0（126）](https://github.com/Howard-577/JM-Plus/releases/tag/v0.11.0) 适合日常使用。[0.11.1（127）](https://github.com/Howard-577/JM-Plus/releases/tag/v0.11.1) 是预发布版。128 为候选版，129 仍在开发中。私有仓库的下载链接需要相应的 GitHub 访问权限。

1. 在同一版本的 **Assets** 中下载未签名的 IPA 和 `SHA256.txt`。签名前核对文件摘要，亦可查阅[历版校验值](Docs/versions.md)。
2. 如果正在升级，先导出 JM+ 备份，单独保存书籍原件和下载内容。**请勿先卸载旧版。**
3. 使用自己的签名工具签名并安装 IPA。覆盖更新时沿用原签名身份和设备上实际使用的 Bundle ID。打开应用核对收藏、阅读位置和书架，再清理旧文件。

<details>
<summary>如何校验下载的 IPA？</summary>

在下载目录运行对应命令，将输出的 64 位十六进制摘要与同版 SHA256.txt 逐位比对。文件名有变化时替换为实际名称。摘要不符请停止安装。

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath '.\JM+-0.11.0.ipa'
```

```sh
shasum -a 256 'JM+-0.11.0.ipa'
```

</details>

## 常见问题

**能把桌面上的 JM+ 图标也藏起来吗？**

JM+ 的「后台遮挡」只遮住应用切换器里的预览。桌面图标是否能隐藏，取决于系统提供的功能。

**为什么安装后出现了两个 JM+？**

先保留两个应用。检查签名工具是否改写了 Bundle ID，回到仍有数据的旧应用导出备份，确认备份可用后再处理重复安装。

**换设备时，一份 JSON 备份够吗？**

请另外保留书籍和下载文件，并准备重新登录。JM+ 自身的格式 1 和 2 备份可用于恢复收藏和进度，部分设置会被覆盖。恢复前也要备份目标设备上的数据。

**怎样反馈阅读位置或缩放问题？**

请注明版本、设备方向、阅读模式和触发手势，例如“横屏双页，跨章后双击缩小”。[反馈指南](CONTRIBUTING.md)列出了复现所需的信息和隐私注意事项。

## 从源码构建

在 macOS 上使用 Xcode 26.x 打开 `JMReader.xcodeproj`，选择 `JMReader` 方案。工程内包含 UnRAR 源码，真机安装需要自己的签名配置。维护者请先查阅[开发流程](Docs/Development.md)和[验证范围](Docs/Validation.md)。

`main` 保留稳定版应用代码，`develop` 用于下一版开发。可从[工程结构](Docs/Architecture.md)了解阅读器与数据存储的关系。

## 许可与致谢

JM+ 由 Howard-577 维护。有权授权的原创代码采用 [GNU AGPL 第 3 版](LICENSE)（`AGPL-3.0-only`），允许商业使用。整包再分发仍有待核实的授权，详见[版权声明](COPYRIGHT.md)和[来源清单](Docs/Provenance.md)。

感谢 denia-dev 的 jmcomic-app、liweimin39 的 JmViewer、zhangronghua 的 Jmcomic-webUI，以及 Alexander Roshal 的 UnRAR。各项目的署名与许可分别保留。

JM+ 是独立阅读工具，与第三方内容服务无隶属关系。作品版权归各自权利人所有，请仅使用有权访问和保存的内容。
