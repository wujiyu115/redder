# Redder 下一阶段功能进度追踪

方案见 [下一阶段阅读与内容管理方案](reading-next-features-plan.md)。

更新于 2026-12-20。代码基线为 `6bd9c8d`。当前工作区已提交至 `e357812`。状态只在对应功能的代码、专项测试和验收记录都完成后更新。

## 当前总览

| 阶段 | 已验收 | 计划项 | 当前状态 |
|---|---:|---:|---|
| 已有基础能力 | 6 | 6 | 已验收 |
| P0 阅读效率 | 0 | 4 | 功能完成，设备验收待做 |
| P1 离线和连续消费 | 0 | 5 | 部分功能完成，连续消费和设备验收待做 |
| P2 知识沉淀和系统集成 | 0 | 6 | 部分功能完成，平台能力待做 |

已有基础能力包括阅读排版、文章位置恢复、朗读与音频缓存、私人笔记、阅读统计与日历、自动滚动。它们不重复计入本阶段新功能。

## P0 · 阅读效率

| ID | 交付项 | 状态 | 代码 | 功能测试 | 性能验证 | 备注 |
|---|---|---|---|---|---|---|
| REX-01 | 智能文章目录 | 待验收 | `article_outline.dart`, `article_outline_sheet.dart`, `article_detail_page.dart` | `test/features/article_detail/article_outline_test.dart` 2 项通过 | 待做 Android Release 目录打开和锚点跳转短测 | 已支持 H1～H6、层级缩进、稳定锚点和无标题时隐藏入口 |
| REX-02 | 从当前位置开始朗读 | 待验收 | `narration.dart`, `article_detail_page.dart`, `reading_progress.dart`, `article_action_bar.dart` | 起始句、中文混排、现有朗读专项通过 | 待做 Android Release 当前段落触发和 Edge 缓存短测 | 已支持从当前可见段落匹配句子，从指定句开始朗读 |
| REX-03 | 多图画廊模式 | 待验收 | `image_viewer_page.dart`, `article_detail_page.dart` | `scrolling_test.dart`、`image_viewer_test.dart` 已覆盖网格入口、滑动和图注显示 | 待做真实 48 图冷、热缓存请求短测 | 在现有图片查看器增加缩略图网格和当前图片图注，保持文章图片顺序 |
| REX-04 | 自定义滑动操作 | 待验收 | `swipe_action.dart`, `article_list_page.dart`, `timeline_settings_page.dart`, `app_settings.dart`, `reeder_toast.dart` | `swipe_action_test.dart`、设置与迁移专项通过，支持撤销提示 | 待做 Android Release 真实滑动和撤销提示短测 | 左右方向可分别配置为已读、收藏、稍后阅读或关闭，动作复用现有账号范围和同步逻辑，完成后提供撤销 |

## P1 · 离线和连续消费

| ID | 交付项 | 状态 | 代码 | 功能测试 | 性能验证 | 备注 |
|---|---|---|---|---|---|---|
| REX-05 | 文章完整离线包 | 开发中 | `article_detail_controller.dart`, `article_action_bar.dart` | 复用正文缓存和图片缓存，文章控制器专项通过 | 待补断网打开、图片缺失重试和存储容量短测 | 文章页新增保存离线入口，正文写入 `article_cache`，图片写入现有图片缓存，离线列表自动可见 |
| REX-06 | 朗读队列 | 开发中 | `narration_queue.dart`, `narration_queue_page.dart`, `article_detail_controller.dart`, `article_action_bar.dart` | 文章控制器、朗读专项通过，支持队列页面、排序、移除和清空 | 待补连续朗读和 Android Release 页面短测 | 使用 `home_entries` 按账号持久化文章 ID，文章页可加入队列并打开队列页面，排序不改变播客队列 |
| REX-07 | 朗读净化规则 | 待验收 | `narration_document.dart` | `narration_test.dart` 已覆盖代码节点、独立网址和版权段跳过，原有隐藏节点和媒体节点测试继续通过 | 待做 Edge TTS 真实净化短测 | 只改变朗读文本，保留原文 HTML、搜索、划线、笔记和朗读高亮偏移 |
| REX-08 | 阅读报告增强 | 待验收 | `usage_meter.dart`, `usage_page.dart`, `reading_report_card.dart` | `usage_test.dart` 通过，新增完成文章、阅读字数、活跃天数和主要订阅源摘要 | 待补真实 365 天查询和账号切换短测 | 统计摘要基于阅读历史和前台阅读数据，不直接把批量已读计入完成数 |
| REX-09 | 订阅源健康 | 待验收 | `feed_health.dart`, `feed_health_page.dart`, `settings_page.dart` | `feed_health_test.dart`、设置页专项通过 | 待做多账号和长时间无数据短测 | 使用本地最近抓取时间、文章数量和最新文章时间标记正常、长期未抓取或数据不足，不推断服务端故障 |

## P2 · 知识沉淀和系统集成

| ID | 交付项 | 状态 | 代码 | 功能测试 | 性能验证 | 备注 |
|---|---|---|---|---|---|---|
| REX-10 | 阅读标尺和段落聚焦 | 待验收 | `reading_focus_overlay.dart`, `article_detail_page.dart`, `article_action_bar.dart` | 文章阅读回归通过，标尺作为阅读工具叠加层实现 | 待做不同主题、横屏和真实触摸短测 | 从更多操作打开低对比度阅读标尺，弱化上下文并保留原有滚动、搜索、划线和自动滚动 |
| REX-11 | 自定义字体导入 | 待验收 | `custom_font.dart`, `reading_layout.dart`, `reading_settings_page.dart` | 排版和设置页回归通过 | 待做 Android/iOS 真机字体回退、重启恢复和损坏字体短测 | 支持选择 TTF/OTF，复制到应用私有目录并通过 `FontLoader` 注册，阅读排版保存字体路径并保留系统回退 |
| REX-12 | 每日回顾 | 待验收 | `daily_review_page.dart`, `excerpts.dart` | 使用现有摘录和私人笔记数据，阅读统计回归通过 | 待做账号切换和跨日边界短测 | 新增每日回顾页面，按当前账号显示当天划线和私人笔记，点击可返回文章 |
| REX-13 | 摘录分享卡片 | 待验收 | `excerpt_share_card.dart`, `excerpts_page.dart` | 复用当前账号摘录列表和 Markdown 导出，PNG 生成逻辑已接入 | 待做 Android/iOS 系统分享短测和长文本裁切验证 | 生成包含标题、来源、摘录和私人笔记的 PNG 卡片，分享前写入临时目录并自动清理 |
| REX-14 | WebDAV 备份 | 待验收 | `webdav_backup.dart`, `webdav_backup_page.dart`, `data_settings_page.dart`, `app_router.dart` | `test/data/services/webdav_backup_test.dart` 通过，覆盖当前账号过滤、恢复和密码排除 | 待做真实 WebDAV 服务、断网、超时和大库短测 | 使用 HTTPS WebDAV 上传 JSON 备份，凭据存系统安全存储。备份包含当前账号及本地阅读数据，不包含密码、同步队列、图片/音频缓存。恢复前确认并只覆盖当前账号范围 |
| REX-15 | 系统分享接收和桌面入口 | 待验收 | `incoming_share.dart`, `app.dart`, Android `MainActivity.kt`/`AndroidManifest.xml`, iOS `ShareExtension`, `AppDelegate.swift` | `test/data/services/incoming_share_test.dart` 通过，覆盖 URL 提取、按账号保存、Later 标记和重复去重 | 待做 Android/iOS 真机系统分享、冷启动和主屏快捷入口短测 | Android 接收 `ACTION_SEND` 文本和 URI，iOS 提供 Share Extension。分享链接写入 Shared links 并加入 Later，Android/iOS 均提供打开 Later 的桌面快捷入口 |

## 性能基准执行记录

| 轮次 | 基线或功能 | 设备与构建 | 场景 | 结果 | 记录 |
|---|---|---|---|---|---|
| B00 | `6bd9c8d` 当前版本 | Android Release，MuMu Android 15，720×1280，60 Hz，Vulkan | 四篇文章、长文滚动、排版重排 | 部分完成 | `docs/reading-next-features-performance.md`。图片请求数量待补测 |
| B01 | REX-01～REX-04 | Flutter 全量测试 916 项 | P0 功能回归 | 916 项通过 | Android Release 页面短测和图片请求基准仍待执行 |
| B02 | REX-05～REX-09 | Flutter 全量测试 916 项 | 离线、朗读队列、报告和订阅源 | 功能专项通过 | 断网、365 天查询和真实设备短测仍待执行 |
| B03 | 全部上线候选 | 待执行 | Android Release 与 iPhone 真机 | 待执行 | 发布前执行 |

## 更新规则

- 开工时把状态改为开发中，并写明涉及文件和依赖。
- 代码完成后改为待验收，补上专项测试命令和结果。
- 性能指标通过后才改为已验收。存在慢帧、内存峰值或缓存边界问题时保留为部分通过。
- 每次更新记录提交 SHA。未提交的本地代码只写工作区状态，不写成已交付。
