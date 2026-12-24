# Redder 下一阶段功能进度追踪

方案见 [下一阶段阅读与内容管理方案](reading-next-features-plan.md)。

更新于 2026-12-24。起点基线为 `049b63e`，收尾提交至 `75e666b`。状态只在对应功能的代码、专项测试和验收记录都完成后更新。

## 当前总览

| 阶段 | 已验收 | 计划项 | 当前状态 |
|---|---:|---:|---|
| 已有基础能力 | 6 | 6 | 已验收 |
| P0 阅读效率 | 0 | 4 | 代码和专项测试完成，设备验收待做 |
| P1 离线和连续消费 | 0 | 5 | 代码和专项测试完成，设备验收待做 |
| P2 知识沉淀和系统集成 | 0 | 6 | 代码和专项测试完成，设备与平台验收待做 |

已有基础能力包括阅读排版、文章位置恢复、朗读与音频缓存、私人笔记、阅读统计与日历、自动滚动。它们不重复计入本阶段新功能。

## P0 · 阅读效率

| ID | 交付项 | 状态 | 代码 | 功能测试 | 性能验证 | 备注 |
|---|---|---|---|---|---|---|
| REX-01 | 智能文章目录 | 待验收 | `article_outline.dart`, `article_outline_sheet.dart`, `article_detail_page.dart` | `article_outline_test.dart`、`article_outline_sheet_test.dart` 通过，覆盖编号标题、小标题和当前章节高亮 | 待做 Android Release 目录打开和锚点跳转短测 | 支持 H1～H6、编号标题和明确小标题，稳定锚点，无标题简短正文不留空入口 |
| REX-02 | 从当前位置开始朗读 | 待验收 | `narration.dart`, `narration_document.dart`, `article_detail_page.dart`, `excerpts/article_selection.dart` | `narration_test.dart`、`narration_queue_test.dart` 通过，覆盖跨标签选句、重复段落消歧和当前可见段落定位 | 待做 Android Release 当前段落、选中句和 Edge 缓存短测 | 支持阅读工具从可见段落开始、长按选中句开始，匹配失败提示且不退回文章开头 |
| REX-03 | 多图画廊模式 | 待验收 | `image_viewer_page.dart` | `image_viewer_test.dart`、`scrolling_test.dart` 通过，覆盖网格、连续看图、图注和切换后保持当前索引 | 待做真实 48 图冷、热缓存请求短测 | 在图文、缩略图网格和竖向连续看图间切换，连续模式按视口懒加载，返回恢复文章位置 |
| REX-04 | 自定义滑动操作 | 待验收 | `swipe_action.dart`, `article_list_page.dart`, `timeline_settings_page.dart`, `app_settings.dart`, `reeder_toast.dart` | `swipe_action_test.dart`、设置仓储与数据库迁移专项通过，覆盖左右短滑、长滑、下一篇、旧值迁移和撤销 | 待做 Android Release 真实短长滑和撤销提示短测 | 左右短滑和长滑可分别配置为已读、收藏、稍后阅读、下一篇或关闭，沿用账号与同步范围 |

## P1 · 离线和连续消费

| ID | 交付项 | 状态 | 代码 | 功能测试 | 性能验证 | 备注 |
|---|---|---|---|---|---|---|
| REX-05 | 文章完整离线包 | 待验收 | `article_detail_controller.dart`, `article_action_bar.dart`, `article_prefetch.dart` | `article_detail_controller_test.dart`、`article_prefetch_test.dart` 通过，覆盖缓存容量、缺失图片重试和开关关闭提示 | 待做断网打开、缺失图片重试和容量边界短测 | 保存正文并补齐缓存图片，遵守容量上限；文章操作区分离线可用、部分图片缺失和仅正文离线可重试 |
| REX-06 | 朗读队列 | 待验收 | `narration_queue.dart`, `narration_queue_page.dart`, `article_detail_page.dart`, `narration_controls.dart` | `narration_queue_test.dart`、朗读和文章控制器专项通过，覆盖顺序自然连播、跳过当前、队列结束返回和偏好隔离 | 待做 Android/iOS 锁屏和连续朗读页面短测 | 队列按账号持久化，播放严格遵循队列顺序；自然读完或点跳过切下一条，手动停止不推进，不修改播客队列 |
| REX-07 | 朗读净化规则 | 待验收 | `narration_document.dart` | `narration_test.dart` 已覆盖代码节点、独立网址和版权段跳过，原有隐藏节点和媒体节点测试继续通过 | 待做 Edge TTS 真实净化短测 | 只改变朗读文本，保留原文 HTML、搜索、划线、笔记和朗读高亮偏移 |
| REX-08 | 阅读报告增强 | 待验收 | `usage_meter.dart`, `usage_page.dart`, `reading_report_card.dart`, `reading_progress.dart`, 数据库迁移 v39 | `usage_test.dart`、`reading_report_test.dart` 通过，覆盖逐篇前台时长与进度、完成率、连续天数、订阅源排行和时段分布 | 待补 Android Release 365 天滚动和账号切换短测 | 独立记录逐篇前台阅读时长与最远进度，完成需至少 10 秒且进度达到 90%；访问和批量已读不计入完成 |
| REX-09 | 订阅源健康 | 待验收 | `feed_health.dart`, `feed_health_page.dart`, `feed_local_ds.dart`, `feed_refresh_service.dart` | `feed_health_test.dart`、本地数据源和刷新服务专项通过，覆盖连续失败、7 天低阅读率、账号隔离和删除清理 | 待补 Android Release 多账号和长时间无数据短测 | 统计真实抓取连续失败和近期高更新低阅读率，保留长期未抓取与数据不足状态，不推断服务端故障 |

## P2 · 知识沉淀和系统集成

| ID | 交付项 | 状态 | 代码 | 功能测试 | 性能验证 | 备注 |
|---|---|---|---|---|---|---|
| REX-10 | 阅读标尺和段落聚焦 | 待验收 | `reading_focus_overlay.dart`, `article_detail_page.dart`, `article_action_bar.dart` | `reading_focus_overlay_test.dart` 通过，覆盖滚动前后按实际段落边界聚焦 | 待做不同主题、横屏和真实触摸短测 | 根据视口中心实际段落高度弱化前后文，随正文懒加载和滚动更新，保留滚动、搜索、划线和自动滚动 |
| REX-11 | 自定义字体导入 | 待验收 | `custom_font.dart`, `reading_layout.dart`, `reading_settings_page.dart` | 排版和设置页回归通过 | 待做 Android/iOS 真机字体回退、重启恢复和损坏字体短测 | 支持选择 TTF/OTF，复制到应用私有目录并通过 `FontLoader` 注册，阅读排版保存字体路径并保留系统回退 |
| REX-12 | 每日回顾 | 待验收 | `daily_review_page.dart`, `excerpts.dart` | 使用现有摘录和私人笔记数据，阅读统计回归通过 | 待做账号切换和跨日边界短测 | 新增每日回顾页面，按当前账号显示当天划线和私人笔记，点击可返回文章 |
| REX-13 | 摘录分享卡片 | 待验收 | `excerpt_share_card.dart`, `excerpts_page.dart` | 复用当前账号摘录列表和 Markdown 导出，PNG 生成逻辑已接入 | 待做 Android/iOS 系统分享短测和长文本裁切验证 | 生成包含标题、来源、摘录和私人笔记的 PNG 卡片，分享前写入临时目录并自动清理 |
| REX-14 | WebDAV 备份 | 待验收 | `webdav_backup.dart`, `webdav_backup_page.dart`, `data_settings_page.dart`, `app_router.dart` | `webdav_backup_test.dart` 通过，覆盖按账号导出恢复、旧历史数据隔离、逐篇阅读统计和密码排除 | 待做真实 WebDAV 服务、断网、超时和大库短测 | 使用 HTTPS WebDAV 上传 JSON 备份，凭据存系统安全存储；包含当前账号阅读数据和新增统计表，不包含密码、同步队列、图片/音频缓存；恢复只覆盖当前账号范围 |
| REX-15 | 系统分享接收和桌面入口 | 待验收 | `incoming_share.dart`, `app.dart`, Android `MainActivity.kt`/`shortcuts.xml`, iOS `ShareExtension`, `AppDelegate.swift`/`Info.plist` | `incoming_share_test.dart`、`home_shortcuts_test.dart` 通过，覆盖 URL 去重、冷热启动入口、继续阅读及未读数量更新 | 待做 Android/iOS 真机系统分享、冷启动和主屏快捷入口短测 | Android/iOS 提供稍后阅读、继续阅读和带真实未读数入口；静态桌面项与动态未读计数分离，iOS 使用场景代理接收冷启动动作。原生编译和真机行为待验 |

## 性能基准执行记录

| 轮次 | 基线或功能 | 设备与构建 | 场景 | 结果 | 记录 |
|---|---|---|---|---|---|
| B00 | `6bd9c8d` 当前版本 | Android Release，MuMu Android 15，720×1280，60 Hz，Vulkan | 四篇文章、长文滚动、排版重排 | 部分完成 | `docs/reading-next-features-performance.md`。图片请求数量待补测 |
| B01 | REX-01～REX-04 | Flutter 全量测试 916 项 | P0 功能回归 | 916 项通过 | Android Release 页面短测和图片请求基准仍待执行 |
| B02 | REX-05～REX-09 | Flutter 全量测试 916 项 | 离线、朗读队列、报告和订阅源 | 功能专项通过 | 断网、365 天查询和真实设备短测仍待执行 |
| B04 | `747513f` 收尾功能（含目录扫描修复） | Android Release `qa24`，MuMu Android 15，三轮 | 87015 打开、版面重排、32,000 像素滚动 | 部分通过：位置保持通过；首屏正文可见 106.9～187.9 ms、滚动和字号重排存在超标帧 | `docs/reading-next-features-performance.md`；`flutter test --no-pub` 960 项通过，未通过项不写成已验收 |
| B03 | 全部上线候选 | 待执行 | Android Release 与 iPhone 真机 | 待执行 | 发布前执行 |

## 更新规则

- 开工时把状态改为开发中，并写明涉及文件和依赖。
- 代码完成后改为待验收，补上专项测试命令和结果。
- 性能指标通过后才改为已验收。存在慢帧、内存峰值或缓存边界问题时保留为部分通过。
- 每次更新记录提交 SHA。未提交的本地代码只写工作区状态，不写成已交付。
