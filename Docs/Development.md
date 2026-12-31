# 开发与归档

main 维护稳定版，develop 集中开发。任何提交都不触发构建。

授权后先检查工作区和唯一账本，确认待打包分支头、版本、预算和目标仓库。候选流程只接受手动请求，填写完整 SHA、授权编号、版本号和构建号。单作业上限 15 分钟。不重试、不启动模拟器。派发后只读跟踪，核对同次 IPA、SHA256.txt、commit.txt 及[对应源码与交付清单](Distribution.md)。工作流输入只提供追踪与防误操作，不能代替真实授权。

Tests/build.sh 保留为历史综合回归工具，依赖旧提交、完整 Git 历史和专用模拟器。它不属于候选发布流程，不能用来自动追加验证。Apple 参考库和授权账本留在仓库外。

参考 [UIScrollViewDelegate](https://developer.apple.com/documentation/uikit/uiscrollviewdelegate)、[CADisplayLink](https://developer.apple.com/documentation/quartzcore/cadisplaylink) 和 [动效](https://developer.apple.com/design/human-interface-guidelines/motion)。
