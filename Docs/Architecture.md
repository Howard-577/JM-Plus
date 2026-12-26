# 数据与界面

- JMReaderApp 创建共享状态。ViewsBrowse 提供浏览入口，ViewsReader 协调章节、面板和编辑上下文。
- ReaderCanvas 管理 UIScrollView 与唯一缩放目标 paper。ReaderStrip 按原始坐标排列页面，复用可见区域的图块。ReadingPoint 连接图内比例与屏幕采样线。
- 原图加载和解码由图像管线承担。滚动修正不改变图片分辨率。离线索引由 OfflineLibrary 管理。
- UserBackup 与 Core/Backup 保留历史格式。129 保留本地身份、既有格式标记与合并语义，移除外部备份解析分支。Unrar 和首页头像都有运行时用途。
