# 数据与界面

- JMReaderApp 创建共享状态。ViewsBrowse 提供浏览入口，ViewsReader 协调章节、面板和编辑上下文。
- ReaderCanvas 管理 UIScrollView 与唯一缩放目标 paper。ReaderStrip 按原始坐标排列页面，复用可见区域的图块。ReadingPoint 连接图内比例与屏幕采样线。
- 原图加载和解码由图像管线承担。滚动修正不改变图片分辨率。离线索引由 OfflineLibrary 管理。
- UserBackup 与 Core/Backup 负责备份、身份核对和合并。126 还支持 JmViewer 备份，129 保留 JM+ 格式 1 和 2。
- LocalBooks 解析 ZIP 目录，调用系统 Compression 解压 DEFLATE 数据，再核对大小和 CRC。RAR 由 UnrarBridge 处理。
- 首页与收藏页共用 MemberPortrait。登录账号没有可用头像时显示系统图标。
