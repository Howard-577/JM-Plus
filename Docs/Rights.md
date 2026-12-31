# 许可与来源索引

[逐文件清单](Rights.csv)按仓库路径列出核查依据。候选表示暂未确认全部权利，不能据此认定为原创。混合文件按实际片段分别判断。现有历史提交和发布附件需单独核查。

| 标识 | 依据和适用范围 |
| --- | --- |
| JM | [版权声明](../COPYRIGHT.md)及[专项例外](../LICENSE-EXCEPTION.md)只适用于有权授权的原创部分。增加第三方材料前核对原作者、版本和许可。 |
| IOS | 对照 [jmcomic-app v2.37](https://github.com/denia-dev/jmcomic-app/tree/52da1b295fcf3523b7ff114bbe7250ebd2f7c72b)。匹配和历史改写是调查线索。未取得覆盖历史版本和组合分发的许可。LocalBooks.swift 的 Inflate 注释还提到未具名的参考实现，不能凭与 zlib 的结果比较确定来源。 |
| VIEW | [JmViewer](https://github.com/liweimin39/JmViewer/tree/6294c5c455dfe220bfc0d170caa379183aef892c) 与 [Jmcomic-webUI](https://github.com/zrhcdy/Jmcomic-webUI/tree/0b232484db201a0f352e31cfdf18548403f8b17a) 对照版本采用 MIT。保留[许可](../ThirdPartyNotices/JmViewer-LICENSE)及[包含上游 MIT 文本的声明](../ThirdPartyNotices/JmViewer-NOTICE)。首次导入 1abecd7 有 JmViewer 备份兼容记录。main 的 BackupRestoreView、BackupService、SmokeCheck、UserBackup 仍引用其标识，develop 在 5c3909b 移除了专用路径。具体移植范围仍待核实。 |
| RAR | Alexander Roshal，UnRAR 7.30 beta 2，见[原许可](../ThirdPartyNotices/UnRAR-LICENSE.txt)和[致谢](../JMReader/Unrar/acknow.txt)。crc.cpp 另含 Intel BSD 声明，其他算法来源见致谢。组合和分发要求见[来源记录](Provenance.md)。 |
| ART | 应用图标六个 SVG 图层和介绍页两张 PNG 对应 F4 设计资料。配置版本与作者、外部输入、展示及下游再分发权分别核对。旧头像在 main 和历史标签单独待核。 |
| TOOL | 工程模板、脚本及自动化按实际来源核对。工作流使用 actions/checkout 和 actions/upload-artifact，完整提交固定在[工作流](../.github/workflows/build.yml)中，仅用于自动化。 |

## 更新清单

新增或移动文件时同步更新 CSV。第三方变更记录上游链接、提交、原版权人、许可证和修改范围，核对是否允许组合、商业使用、源码及二进制分发。检查必要声明是否需要随包提供。私人通信、邮箱、凭据及未公开的证明材料留在仓库之外。

[外部服务范围](Services.md) · [交付检查](Distribution.md) · [安全反馈](SecurityReporting.md)
