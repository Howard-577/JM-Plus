# 开发与归档

完整克隆仓库，用 Xcode 26 打开 JMReader.xcodeproj，选择 JMReader 和 iPad 模拟器。测试脚本从历史提交提取升级样本，浅克隆会缺失对象。用临时检出与专用模拟器运行 bash Tests/build.sh。

在 Actions 手动选择 develop。核对 commit.txt、build.log 和 SHA256.txt，解压核查 Info.plist 和签名状态。真机复核后才能将候选转成稳定版。禁止提交账号、漫画、备份或证书。

设计参考 [Apple 动效](https://developer.apple.com/design/human-interface-guidelines/motion)、[侧栏](https://developer.apple.com/design/human-interface-guidelines/sidebars)、[UIScrollView](https://developer.apple.com/documentation/uikit/uiscrollview) 和 [CADisplayLink](https://developer.apple.com/documentation/quartzcore/cadisplaylink)。
