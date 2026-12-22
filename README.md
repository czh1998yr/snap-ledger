<div align="center">

<img src="ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png" width="120" alt="海先生记账本图标" />

# 海先生记账本

**Snap Ledger · 敲一下背面，账就记好了**

本地优先的 Flutter 记账应用，为 iOS 截屏 / 通知自动记账而生。

[![Flutter CI](https://github.com/czh1998yr/snap-ledger/actions/workflows/flutter-ci.yml/badge.svg)](https://github.com/czh1998yr/snap-ledger/actions/workflows/flutter-ci.yml)
![Flutter](https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-green)

</div>

---

## 它能做什么

### 自动记账
| 能力 | 说明 |
| --- | --- |
| 敲背面截屏记账 | 微信 / 支付宝付款后敲一下手机背面，快捷指令截屏 OCR，弹出记账表单，确认即入账，全程不切 App |
| 通知自动记账 | 支付通知 / 银行短信 / Apple Pay 交易触发快捷指令，文本直达记账表单 |
| 中文支付解析 | 内置离线规则引擎 + 中文商户词库，识别金额、商户、支付方式与分类；可选 AI 解析，失败自动回退离线规则 |
| 视觉 AI 识图 | 截图直达视觉模型识别，发送前端侧自动打码手机号 / 地址 / 余额 |
| 熟客记忆 | 学习你的商户归类习惯，越用越准；可管理已学习商户与永不归类名单 |
| 识账规则 | 自定义解析规则，适配你自己的账单格式 |

### 账本管理
| 能力 | 说明 |
| --- | --- |
| 账单导入 | 微信 / 支付宝账单文件导入，智能去重，重复账目一键清理 |
| AI 复核 | AI 批量检查账目分类与异常，逐条确认修正 |
| 周期收支 | 房租、订阅、工资等固定收支每月自动落账 |
| 分类与途径 | 消费分类、支付途径均可自定义图标与墨色，同步至 iOS 快捷记账 |
| 预算与统计 | 月度 / 年度预算，分类统计与趋势 |
| 消费画像 | 每月生成消费人格报告：月光浪客、烟火饕客、守海极简家……本地推演或 AI 定制 |

### 同步与扩展
| 能力 | 说明 |
| --- | --- |
| WebDAV 同步 | 可选。填自己的 WebDAV（坚果云 / Alist / NAS），多端双向合并，删除墓碑防复活；不填则纯本地 |
| 小组件与手表 | iOS 主屏小组件看本月支出，Apple Watch 查看与快速记一笔 |
| 数据导出 | JSON 备份 / 恢复，CSV 导出 |
| 诊断日志 | 本地日志自动脱敏（密钥 / 手机号 / 卡号打码），方便排查问题不泄隐私 |
| 水墨界面 | 宣纸画卷 + 莫兰迪水墨色系，宽屏自动居中成卷 |

## 快速开始

```sh
flutter pub get
flutter analyze
flutter test
flutter run
```

iOS 端需要 macOS + Xcode：打开 `ios/Runner.xcworkspace`，选择自己的签名团队后运行。

### 配置敲背面记账

1. 在「快捷指令」新建：截屏 → OCR 识别文本 → 打开 URL `snapledger://add?text=[识别的文本]`
2. 命名为「海先生截屏记账」
3. 设置 → 辅助功能 → 触控 → 轻点背面，绑定该快捷指令

付款完成页敲两下背面，记账表单就会弹出来。

## 数据与隐私

- 账本默认只存在本机，不依赖任何后端服务
- 启用 WebDAV 后，账单快照写入你所选目录的 `hai_ledger_sync.json`，请使用可信 HTTPS 与专用应用密码
- 启用 AI 解析后，账单文本 / 截图会发给你配置的模型服务商，请先确认其数据处理政策
- 反馈解析问题时只提交虚构样本，不要提交真实账单、卡号或证书

## 技术栈

Flutter · Dart · Swift（App Intents / Vision OCR / WidgetKit）· WebDAV

## 许可证

[MIT](LICENSE)
