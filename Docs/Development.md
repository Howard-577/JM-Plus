# 开发指南

用 Xcode 26.x 打开 `JMReader.xcodeproj`，选择 `JMReader` 方案。部署目标为 iOS 16 及以上。工程已包含 UnRAR，ZIP 解压使用系统 Compression 框架。

`main` 维护稳定版，日常开发和 PR 面向 `develop`。开始前可查看[工程结构](Architecture.md)，提交时写明改动和[验证结果](Validation.md)。

打包工作流仅支持手动触发。推送和提交 PR 不会触发打包。发行文件及源码核对方式见[交付清单](Distribution.md)。`Tests/build.sh` 是历史回归脚本，需要完整的 Git 历史和专用模拟器。
