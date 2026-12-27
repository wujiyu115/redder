# Redder 下一阶段功能进度追踪

方案见 [下一阶段阅读与内容管理方案](reading-next-features-plan.md)。

更新于 2026-12-27。最近已发布基线为 `1.2.0+3`（`92a2f8f`），含 REX-01～46。下表保留各批开发时的验证记录。REX-47 起的本轮改动仍在工作区，发布与设备验收分别记录。

## 当前总览

| 阶段 | 已验收 | 计划项 | 当前状态 |
|---|---:|---:|---|
| 已有基础能力 | 6 | 6 | 已验收 |
| P0 阅读效率 | 0 | 4 | 代码和专项测试完成，设备验收待做 |
| P1 离线和连续消费 | 0 | 5 | 代码和专项测试完成，设备验收待做 |
| P2 知识沉淀和系统集成 | 0 | 6 | 代码和专项测试完成，设备与平台验收待做 |

已有基础能力包括阅读排版、文章位置恢复、朗读与音频缓存、私人笔记、阅读统计与日历、自动滚动。它们不重复计入本阶段新功能。

2026-12-25 两轮开发按[原始 PRD](../PRD.md)、[候选池](reading-podcast-prd.md#候选池与参考)和审查补完 12 项增量功能并修正 REX-01、REX-07 等既有项。下表保留各批次开发时的验收状态，REX-34 及以前的改动已包含在发布基线中。

## P0 · 阅读效率

| ID | 交付项 | 状态 | 代码 | 功能测试 | 性能验证 | 备注 |
|---|---|---|---|---|---|---|
| REX-01 | 智能文章目录 | 待验收（工作区） | `article_outline.dart`, `article_outline_sheet.dart`, `article_detail_page.dart`, `article_content_view.dart` | 2026-12-25：目录和正文相关 19 项通过，新增同文连续锚点跳转回归；长文目录延后到首帧之后并放到后台 isolate | 待做 Android Release 长文目录打开、连续跳转和开销短测 | 支持 H1～H6、编号标题和明确小标题，稳定锚点，无标题简短正文不留空入口；跳转时保持当前目录选择 |
| REX-02 | 从当前位置开始朗读 | 待验收 | `narration.dart`, `narration_document.dart`, `article_detail_page.dart`, `excerpts/article_selection.dart` | `narration_test.dart`、`narration_queue_test.dart` 通过，覆盖跨标签选句、重复段落消歧和当前可见段落定位 | 待做 Android Release 当前段落、选中句和 Edge 缓存短测 | 支持阅读工具从可见段落开始、长按选中句开始，匹配失败提示且不退回文章开头 |
| REX-03 | 多图画廊模式 | 待验收 | `image_viewer_page.dart` | `image_viewer_test.dart`、`scrolling_test.dart` 通过，覆盖网格、连续看图、图注和切换后保持当前索引 | 待做真实 48 图冷、热缓存请求短测 | 在图文、缩略图网格和竖向连续看图间切换，连续模式按视口懒加载，返回恢复文章位置 |
| REX-04 | 自定义滑动操作 | 待验收 | `swipe_action.dart`, `article_list_page.dart`, `timeline_settings_page.dart`, `app_settings.dart`, `reeder_toast.dart` | `swipe_action_test.dart`、设置仓储与数据库迁移专项通过，覆盖左右短滑、长滑、下一篇、旧值迁移和撤销 | 待做 Android Release 真实短长滑和撤销提示短测 | 左右短滑和长滑可分别配置为已读、收藏、稍后阅读、下一篇或关闭，沿用账号与同步范围 |

## P1 · 离线和连续消费

| ID | 交付项 | 状态 | 代码 | 功能测试 | 性能验证 | 备注 |
|---|---|---|---|---|---|---|
| REX-05 | 文章完整离线包 | 待验收 | `article_detail_controller.dart`, `article_action_bar.dart`, `article_prefetch.dart` | `article_detail_controller_test.dart`、`article_prefetch_test.dart` 通过，覆盖缓存容量、缺失图片重试和开关关闭提示 | 待做断网打开、缺失图片重试和容量边界短测 | 保存正文并补齐缓存图片，遵守容量上限；文章操作区分离线可用、部分图片缺失和仅正文离线可重试 |
| REX-06 | 朗读队列 | 待验收 | `narration_queue.dart`, `narration_queue_page.dart`, `article_detail_page.dart`, `narration_controls.dart` | `narration_queue_test.dart`、朗读和文章控制器专项通过，覆盖顺序自然连播、跳过当前、队列结束返回和偏好隔离 | 待做 Android/iOS 锁屏和连续朗读页面短测 | 队列按账号持久化，播放严格遵循队列顺序；自然读完或点跳过切下一条，手动停止不推进，不修改播客队列 |
| REX-07 | 朗读净化规则 | 待验收（工作区） | `narration_document.dart` | 2026-12-25：11 项专项通过，修复超长纯文本网址漏读、嵌套 `div` 误删正文和带 `<br>` 的版权段漏过 | 待做 Edge TTS 真实净化短测 | 只改变朗读文本，保留原文 HTML、搜索、划线、笔记和朗读高亮偏移；长裸网址和带换行的版权段跳过 |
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

## 2026-12-25 增量功能

来源为旧版 PRD 的 P1 项、阅读播客候选池和本轮文档复查确认的缺口。以下“待验收”表示代码和专项测试已完成，但未全部满足真机、性能或外部服务验收条件。

| ID | 交付项 | 状态 | 代码与测试 | 验收缺口或限制 |
|---|---|---|---|---|
| REX-16 | 图片双击缩放 | 待验收 | `image_viewer_page.dart`；`image_viewer_test.dart` 覆盖双击定位放大、再双击恢复及放大后滑动，连续模式切换重置缩放 | 待做真机双击与单指滑动手感短测 |
| REX-17 | 左右分页阅读 | 待验收 | `article_paging.dart`、`article_paging_preference.dart`、`article_detail_page.dart`、`article_action_bar.dart`；详情模块 148 项通过，覆盖按账号持久记忆、段落/图片/行边界、重排边界、首尾页、短篇、自动滚动互斥和选字 | 默认连续滚动，可按账号记住分页选择；为保留完整文字最多重叠四分之一屏，超高图片仍分段；未做真机视觉验证 |
| REX-18 | 正文链接长按预览 | 待验收 | `article_link_preview.dart`、`article_link_preview_fetch.dart`、`article_content_view.dart`；预览及 fetch 专项 46 项通过，覆盖 URL 校验、超时、大小上限、DNS/重定向/私网限制、失败降级、复制和外部打开 | 长按先显示本地链接，用户点击“加载网页预览”后才读取标题、摘要和封面（8 秒总限时，网页 256 KiB、封面 2 MiB）；未连真实网站和 Android/iOS 真机验证 |
| REX-19 | 列表多图标识和头像样式 | 待验收 | `article_image_badge.dart`、列表两个条目组件、`article_local_ds.dart`、`avatar_style_preference.dart`、`timeline_settings_page.dart`；SQL 与模型测试覆盖异常 JSON、空值和重复地址，设置页测试通过 | 搜索包含正文时先做低成本 `<img>` 计数，避免无图行整篇解析；新增圆/方头像保留既有 `rounded` 默认；待真机列表滚动和设置短测 |
| REX-20 | 订阅源刷新耗时诊断 | 待验收 | `feed_health.dart`、`feed_health_page.dart`、刷新服务测试；专项覆盖成功耗时、慢源阈值、无数据和账号隔离 | 使用本机同步实际耗时，不推断服务端故障；待真实慢源短测 |
| REX-21 | 标签 JSON Feed 导出、发布与自动更新 | 待验收（需配置） | `tag_export_actions.dart`、`json_feed_export_service.dart`、`json_feed_publication_service.dart`、`json_feed_auto_publish_service.dart`、`json_feed_auto_publish_bridge.dart`；专项 91 项通过，覆盖账号/标签/目标隔离、每配置独立文件名、授权变更失效、并发锁、重试、内容去重与 HTML 过滤 | 手动发布可另选按标签自动更新，默认关闭；凭据仅存系统安全存储，停用/删标签只清本地授权并保留远端文件（待手动删除）；未连接真实 WebDAV 服务 |
| REX-22 | Android 桌面小组件 | 待验收 | `ReadingWidget.kt`、widget 资源、`MainActivity.kt`、`app.dart`、`incoming_share.dart`；快捷入口与计数 5 项通过；QA 安装包已注册 `ReadingWidget` provider | 提供未读、继续阅读、稍后阅读三个点击区；切换账号清空旧计数；未验证桌面添加、冷启动、点击和真实账号刷新 |
| REX-23 | 自定义应用图标 | 待验收 | `app_icon_service.dart`、`app_icon_section.dart`、`theme_settings_page.dart`、Android alias 与受限启动入口、iOS alternate icon 资源；`app_icon_*_test.dart` 通过 | 三个 launcher alias 负责桌面图标，`MainActivity` 额外声明仅限 `reeder://` 数据的 MAIN/LAUNCHER 过滤器供 Flutter 工具识别，不显示为第二个桌面图标；模拟器启动和单入口查询通过；实际切换图标与 iOS 真机切换待验 |
| REX-24 | Feedly / Inoreader OAuth 接入 | 待验收（需配置） | `oauth_handler.dart`、`oauth_login_page.dart`、`service_login_page.dart`、`edit_account_page.dart`、`sync_engine.dart`、`sync_provider.dart`；OAuth 与令牌刷新专项通过，使用 state + PKCE，不嵌入私密值 | 需通过 `--dart-define` 或 `--dart-define-from-file` 配置 client id / 回调；confidential client 需配置 HTTPS token exchange 地址；未配置时登录安全报错；未做真实服务登录 |
| REX-25 | WebDAV 阅读位置跨设备同步 | 待验收 | `reading_position_sync.dart`、`reading_position_tombstone.dart`、`reading_position_auto_sync.dart`、`webdav_backup_page.dart`；专项 60 项及墓碑修复 20 项通过，覆盖账号隔离、412 冲突、大小/超时限制、删除墓碑防复活、自动同步防抖与单飞 | 自动同步默认关闭，需为具体账号显式开启，手动合并仍保留；本机模式/缺用户名账号需填写独立跨设备标识，授权绑定本地登录/目录/身份；只上传文章哈希、进度和时间；真实 WebDAV 联调待做 |

| REX-26 | iOS WidgetKit 桌面组件 | 待验收（未编译） | iOS `ReadingWidget` 扩展、App Group 共享数据、`AppDelegate.swift` 冷/热启动处理及静态工程/plist/Swift 语法测试 7 项通过 | 中号组件显示未读、继续阅读、稍后阅读，未知计数显示 `—`、真实零为 `0`；本机无 Xcode/Mac，尚未 SDK 编译、签名、真机安装和桌面交互 |
| REX-27 | 账号凭据和发布授权安全 | 待验收（工作区） | `edit_account_page.dart`、`sync_provider.dart` 及对应 2 项专项；换账号/服务/路径必须重新输入密码，OAuth 重授权不沿用旧发布授权，账号编辑或删除清理自动发布发布凭据和配置，自动同步支持删除墓碑 | 已覆盖账号隔离与身份变更；真实账号和服务联调待做 |
| REX-28 | 数据库与历史文章统一清理 | 待验收（工作区） | `database_cleanup_dialog.dart`、`storage_section.dart`、`article_retention.dart`、`storage_cleanup.dart`、`data_settings_page.dart`；保留/账号/同步防重导专项与设置交互 Test 通过，全量 1,119 项通过 | 数据库（含预取正文）点击后统一选择全部/7/30/90/180 天、是否包含未读、清理后压缩或仅压缩；保留收藏、标签、笔记与划线、稍后阅读、阅读进度、音视频和朗读队列，自动保留期限仍只清理过期已读文章；待真机容量和 VACUUM 回归 |

## 2026-12-26 调研首批实现（已发布）

来源为[竞品调研](reading-competitor-research-2026-12.md)优先建议 1–7。本次未改数据库 schema，持久化均复用 `home_entries` 按账号 scope 隔离；新增界面文案暂用局部中英辅助函数，后续统一迁入 `lib/l10n`。全量 `flutter test --no-pub` 1,257 项通过（含 REX-35～43 与 B11 修复回归），`flutter analyze --no-pub` 无错误或警告，仅 16 条既有 info。2026-12-27 OCR/归档原生通道已用 MuMu 独立 Release 包实机验证。

| ID | 交付项 | 状态 | 代码与测试 | 验收缺口或限制 |
|---|---|---|---|---|
| REX-29 | 限时静音来源和关键词 | 待验收（工作区） | `article_mutes.dart`、`mute_ui.dart`、文章/来源列表控制器与页面、`data_settings_page.dart`；`article_mutes_test.dart` 覆盖账号隔离、到期恢复、分页补齐、角标扣除和已读不变 | 长按入口和管理弹窗未做 widget 测试；被静音来源自身时间线显示为空 |
| REX-30 | 筛选规则自动动作 | 待验收（工作区） | `filter_action_service.dart`、`filter_action_providers.dart`、`filter_editor_page.dart`、`sync_lifecycle_bridge.dart`；8 项专项覆盖仅新文章、幂等、账号隔离、拒绝共享/自动发布标签和同步触发 | 仅对新文章生效，保存前预览不写库；编辑器动作区未做 widget 测试 |
| REX-31 | 摘录合辑、Obsidian 增量导出与分享隐私 | 待验收（工作区） | `excerpts.dart`、`excerpts_page.dart`、`excerpt_obsidian.dart`、`excerpt_strings.dart`；覆盖多选合辑按标签/搜索汇总、Markdown 复制/分享、按 ID 增量追加和保留手写内容；分享和合辑默认排除私人笔记并每次显式确认 | 仅写用户选定目录；旧摘录修改不回写；未连真实 Obsidian 仓库 |
| REX-32 | 逐字稿区间摘录 | 待验收（工作区） | `transcript.dart`、`transcript_excerpt.dart`、`excerpts.dart`、`podcast_controller.dart`；`transcript_excerpt_test.dart` 覆盖连续句选择、起止时间、回听末句暂停、取消和账号隔离 | 仅本机保存文本与时间，不复制音频 |
| REX-33 | 搜索分页与章节命中 | 待验收（工作区） | `article_search.dart`、`article_local_ds.dart`、`article_repository.dart`、`search_controller.dart`、`search_page.dart`、`article_outline.dart`、`article_find.dart`、`article_content_view.dart`；B11 修复查找复用静态正文锚点、大跨度跳转按比例分段加载再用锚点精确定位；11,000 条分页、章节芯片、关闭恢复和账号回归通过 | B11 三轮 15/15 次跨章跳转（含末章回首章）目标段落可见且无超标帧；索引中提示不自动重跑查询 |
| REX-34 | 阅读键盘与无障碍 | 待验收（工作区） | `reading_shortcuts.dart`、`article_paging.dart`、`article_find.dart`、`article_outline_sheet.dart`、`article_detail_page.dart`；`reading_shortcuts_test.dart` 覆盖方向/翻页/PageUp/PageDown/Ctrl/⌘+F/Esc、输入框不抢占和读屏播报 | 方向键按滑动方向映射为后退/前进，未做文末再按前进打开下一篇；未做语义焦点重排 |

## 2026-12-27 调研后续批次（已发布）

来源为[竞品调研](reading-competitor-research-2026-12.md)的“后续值得做”表。新增界面文案仍为局部中英辅助函数，未改 `lib/l10n/*.arb`；未改数据库 schema。

| ID | 交付项 | 状态 | 代码与测试 | 验收缺口或限制 |
|---|---|---|---|---|
| REX-35 | 跨页近重复文章折叠与当前条目保留 | 待验收（工作区） | `article_duplicates.dart`、`article_list_strings.dart`、`article_list_controller.dart`、`article_list_page.dart`；`article_duplicates_retention_test.dart` 覆盖跨页分组、持久化/账号隔离、折叠展开 UI、不联动已读、隐藏已读/取消星标后保留与离开清理 | 首版仅手动折叠，相似度 0.6、时间窗 48 小时可调；首条 ID 作为折叠键，后续更早新条目可能改变分组键 |
| REX-36 | 每日阅读分钟目标 | 待验收（工作区） | `reading_goal_service.dart`、`reading_goal.dart`、`usage_meter.dart`、`usage_page.dart`、`reading_settings_page.dart`；`reading_goal_test.dart` 覆盖默认关闭、账号隔离、批量已读不计、目标进度/完成状态和设置持久化 | 提醒复用现有新文章通知通道，在完成目标的阅读会话结束时触发，不是固定时刻每日提醒；未做独立定时调度 |
| REX-37 | 旧摘录复习卡 | 待验收（工作区） | `excerpt_review_service.dart`、`excerpts_page.dart`、`daily_review_page.dart`、`excerpts.dart`、`excerpt_strings.dart`；`excerpt_review_test.dart` 覆盖填空卡生成、去重入卡、到期复习/重排期、退卡保留原摘录、删除摘录清理孤儿卡、账号隔离和私人笔记开关 | 间隔复习为本地简化算法；私人笔记默认不进入卡面；未接沉浸式/系统通知复习提醒 |
| REX-38 | 播客结构化章节与勾选播放 | 待验收（工作区） | `podcast_chapters.dart`、`podcast_service.dart`、`chapter_strings.dart`、`podcast_controller.dart`、`full_player_page.dart`、`episode_actions.dart`、`transcript.dart`；`podcast_chapters_test.dart`、`chapter_selection_test.dart` 覆盖 JSON 优先/回退、只播选中章节、跳过未选、结束不标整集、队列/账号隔离和 `rangeEnd` 兼容。后续补全 RSS `<podcast:chapters url>`：`podcast_chapter_service.dart`、`rss_remote_ds.dart`、`feed_refresh_service.dart` 和专项测试覆盖逐跳 IP 校验、DNS 固定、超时、大小、重定向、账号隔离与清理 | 章节 URL 索引存于临时目录，系统清理后需刷新订阅重建；播放异步加载失败时继续使用内嵌 JSON 或说明时间戳 |
| REX-39 | 筛选规则组合与保存前预览 | 待验收（工作区） | `filter_matcher.dart`、`filter_helpers.dart`、`filter.dart`、`filter_controller.dart`、`filter_editor_page.dart`、`filter_action_strings.dart`、`filter_editor_strings.dart`；`filter_match_mode_test.dart`、`filter_controller_match_mode_test.dart`、`filter_editor_preview_test.dart` 和自动动作回归覆盖 any/all、旧配置兼容、预览计数/样例不写库、账号隔离与安全标签。预览改为 keyset 批次、savedSearch 精确计数和并发/账号失效保护 | 组合模式存入 `includeKeywords` 版本化 envelope，旧纯数组默认 any 保持兼容；预览基于账号全部文章，不套用静音或时间线过期范围；自动动作写回前合并最新配置避免覆盖并发编辑；未新增单独列迁移 |

### 后续四项补齐（已发布）

| ID | 交付项 | 状态 | 代码与测试 | 验收缺口或限制 |
|---|---|---|---|---|
| REX-40 | 本机正文归档 | 待验收（工作区） | `article_archive_service.dart`、`article_archive_page.dart`、文章详情操作与数据设置入口及专项测试 | 只保存可见文字快照，不下载图片；Android `noBackupFilesDir` / iOS Application Support + `isExcludedFromBackup` 免备份路径；不参与自动清理与 WebDAV；账号删除和清除全部数据时清理，失败时保留账号以便重试 |
| REX-41 | 按可用时间生成可编辑听单 | 待验收（工作区） | `listen_plan.dart`、`listen_plan_page.dart`、`listen_plan_strings.dart`、`episode_queue.dart`、`queue_page.dart` 及专项测试 | 按剩余时长、有效倍速和节目高/普通优先级选择通勤列表播客；预览可移除/排序/编辑优先级并确认追加，不覆盖手动队列；节目优先级存 `home_entries`，未做定时自动生成 |
| REX-42 | 作者/栏目重点标记 | 待验收（工作区） | `article_highlights.dart`、`article_list_page.dart`、两种列表行组件及专项测试 | 长按文章可标记/取消作者或栏目，视觉标识与双语读屏语义；按账号存 `home_entries`，原顺序不变，折叠组中带标记成员不被隐藏；未做真机读屏实测 |
| REX-43 | 图片框选本机 OCR | 待验收（工作区） | `image_viewer_page.dart`、`image_ocr_page.dart`、Android `ImageOcrChannel.kt`/`build.gradle`、iOS `AppDelegate.swift` 及 11 项专项测试；MuMu 实机验证免备份目录与本机中英文识别通过 | 仅裁剪选区像素进入本机识别，不上传图片；支持离线朗读（无在线回退）、复制、关联原文保存摘录；Android 内置 ML Kit 中文模型，iOS Vision 需 iOS 14+，未做 iPhone 编译与双平台真机语音验收 |

### 2026-12-27 小范围验证（已发布）

| ID | 功能与入口 | 范围 | 验证与限制 |
|---|---|---|---|
| REX-44 | 文章详情 → 阅读工具 → 摘录式摘要 | 只在用户打开时从当前阅读视图提取至多 3 个完整原句，按文章顺序排列。点击原句可在正文中定位并高亮。20,000 字符及以上使用后台 isolate。 | `article_summary_test.dart`、`article_summary_page_test.dart` 覆盖重复原句、长文反向定位和原文保持。MuMu 已从第三条跳到第六节。规则依赖句末标点，不生成新观点，不翻译。 |
| REX-45 | 朗读队列或播客队列 → 音符列表 → 混排队列 | 从原队列选入、拖动排序、删除并按账号保存。点播放后自然连播，播放时锁定编辑，可暂停朗读或停止。保留两个原队列和文章已读状态。 | `mixed_queue_test.dart`、`podcast_stream_error_test.dart` 覆盖切号、睡眠定时、延迟到达的播完事件、解码失败和进度落在音频末尾。MuMu 核对选入、排序、重装后恢复、删除与原队列。真实音频连续播放和后台控制待验。 |
| REX-46 | 本地账号 → 设置 → 数据与存储 → 远程 OPML 订阅 | 添加公开 HTTPS 清单并手动检查。选择新增来源并确认后才导入。停止跟踪或清单删项保留本地订阅。导入时只取订阅源，不复制远程文件夹。 | `remote_opml_service_test.dart`、`remote_opml_page_test.dart`、`opml_account_test.dart` 覆盖取消、重加、账号切换、空文档、订阅去重和导出隔离。MuMu 验证拒绝 HTTP。清单不接受查询参数，最多 200 个源。未连接真实外部清单。 |

本轮还修正自动动作并发写回与 Later 隐私检查、折叠高亮项的区间已读、损坏保存搜索的提示和修复，以及本机文件清理失败时的重试。OPML 导出只包含当前账号，分享完成后删除临时目录。

补充修正：

- 2026-12-27 第二批审查修复：筛选自动动作写回合并最新配置，不再覆盖并发禁用/改标签；savedSearch 自动动作改 keyset 全量扫描；可选中标签一次读取自动发布索引；损坏 savedSearch 在编辑器和列表侧安全降级；听单失败不显示旧追加栏；折叠隐藏保留重点标记成员；阅读目标卡片读屏去重；清理本机归档与章节索引失败时不再误报清理成功；归档列表容忍并发删除；OCR 等待查看器已请求的图片加载，缺图时可重试。

- 2026-12-27 审查修复：筛选时间线扫描加串行锁避免并发分页重复；折叠隐藏成员不再被区间标已读，折叠状态写入失败回滚、滚动锚点优先可见行并缓存分组；筛选预览防并发重入、`FilterMatcher` 非整词模式不再编译正则；阅读目标提醒改为原子领取；复习卡防连点；播客区间结束增加 `_partialEnded` 防后续完成误标，并统一媒体入口与摘录入口的 JSON 章节解析。

- REX-01：长文目录解析延后到首帧后并在后台 isolate 运行；目录打开时读取当前可见段落并按解析时建立的章节索引高亮，重复段落用滚动进度辅助消歧；段落键统一先归一化空白再截取；修复同文重复跳转不生效，新增回归。
- REX-01 / 图片查看器：画廊改用同一 DOM 解析图片 URL 和图注，覆盖相对地址、单双引号、重复图片和选中索引。
- REX-15 / REX-22 / REX-26：iOS 空计数（切账号加载中）现在传给原生清空旧组件计数；iOS 使用 App Group 单一计数源，移除 `UserDefaults.standard` 镜像；ShareExtension 与 ReadingWidget 的依赖均引用到 Runner。
- 文章打开与重排：Controller 将 feed/标签/缓存/当前账号独立读取并行化；版面字号重排只在封面开关实际变化时重解析导语，降低重排同步开销；详见 B06。
- 网络资源：链接预览固定已验证公网 IP，TLS 保留域名校验，握手/响应超时关闭底层 raw socket；JSON Feed 自动发布及位置同步均加连接/读写超时，避免挂起请求阻塞后续触发。
- REX-07：跳过超过 60 字符的纯文本网址；版权过滤只对叶块执行，避免嵌套 `div` 丢掉正文；保留 `<br>` 分隔版权声明；句序和锚点保持一致。
- 第一轮审查修复：WebDAV 位置同步开关接入 active account；OAuth 刷新缺少 `expires_in` 时清除旧过期时间；公开导出 HTML 过滤空白混淆 scheme；图片查看器切模式清除缩放状态。
- 第二轮审查修复：不同账号内置标签手动/自动发布不再共用固定文件名（每配置独立随机文件名）；账号身份变化不沿用旧发布授权；发布/停用/自动更新按账号加锁并带修订号，避免并发重新上传；停用或删标签不自动删除远端文件，只清本地授权；账号编辑、删除清理对应自动发布凭据；修复已删除阅读位置被自动同步恢复（本地持久墓碑）；自动同步和自动发布补网络超时。
- 后续修复：设置页 WebDAV 备份按钮改用命名路由 `webDavBackup`，修复进入 `/settings/data/webdav` 显示 page not found，并补从数据与存储进入、返回的回归；原独立「清理已读文章」与数据库压缩合并为统一的数据库清理入口，支持全部时间、含未读选项和清理后自动压缩。

## 2026-12-27 原始需求与功能补齐（工作区）

本次推进三批共 12 项。REX-53 NewsBlur 和 REX-54 The Old Reader 属于第四批，尚未接入。

| 编号 | 入口 | 实现与约束 |
|---|---|---|
| REX-47 | 数据与存储 → 导入 OPML | 预览来源、文件夹、重复项和已订阅项。勾选后确认。本地账号逐源写入，同步账号会在对应服务实际订阅，只有本地映射也写入成功才计入成功数。切号后旧预览失效。 |
| REX-49 | 首页 → 订阅源行左侧手柄 | 拖入文件夹标题或拖到下方区域移出。点按保留原有移动菜单。同步账号原地修改分类，保护额外分组。 |
| REX-50 | 添加订阅 → 按内容类型自动分类 | 默认开启，可关闭。只处理本次新增的本地来源，复用或创建 Blogs、Podcasts、Videos、Mixed，不移动已有订阅。 |
| REX-51 | 时间线和文章详情 | J/K 按新旧跳转，O 外部打开，L/B/F 操作标签与收藏，S/D/A 回到保存位置、最新位置和顶部，Space、Shift+Space 翻页或控制播放。输入和弹窗保留自己的按键。 |
| REX-52 | Android、iOS 的 `reed://` | 裸地址打开应用，`reed://example.org/news` 预填 HTTPS 地址。需要用户主动发现和确认。保留原有 `reeder://` 分享入口。 |
| REX-48 | WebDAV 备份 → 同时同步时间线位置 | 先启用阅读位置同步，另行同意时间线同步。单独文件使用条件写入，记录列表、来源和文章哈希、视图选项与时间。以本机文章定位，跳过缺失或身份不明确的视图。同秒冲突采用已接受的远端记录，并保护同步期间的新滚动。 |
| REX-55 | 阅读目标 → 每日提醒 | 默认关闭。初始时间 20:00，可改为本地时间，目标完成提醒独立保留。Android 采用非精确定时，送达可能延后。 |
| REX-56 | 摘录复习 | 到期提醒默认关闭，合并相近到期时间，预排最多 8 批。沉浸模式逐张揭晓和评分，隐藏私人笔记。 |
| REX-58 | 文章阅读与查找 | 改善标题与查找焦点，文末再次按前进键进入下一篇，长按重复事件不自动跨篇。 |
| REX-57 | 播客队列 → 限时听单 | 可保存多套命名方案，按每日时刻生成草案。只补最近一次。手动编辑后保护草案，过期页面不能覆盖或删除新草案。不自动入队或播放。 |
| REX-59 | 远程 OPML → 每日检查 | 各清单独立启用，默认关。只提示新增数，保留页面提示，失败 15 分钟后可重试。需打开预览再选择导入。 |
| REX-60 | 同步账号 → 数据修复 | Feedbin、FreshRSS、Feedly、Inoreader 支持本地重算和可选联网补拉订阅、分组及至多 100 条近期文章。有待同步操作时仅允许本地修复。Reader 保留原有修复路径。 |

听单和远程 OPML 由应用启动、恢复前台及运行中的计时器检查。系统挂起或终止应用时，下一次运行补查。阅读和复习提醒则使用系统本地通知。B16 已用临时账号验证 FreshRSS、Miniflux 和 HTTPS WebDAV。B17 使用 Feedbin 托管试用账号完成 API 联调。Feedly、Inoreader 的 OAuth 登录和同步、iOS 和真实读屏仍需专项验收。

### B16 同步账号专项（工作区）

- FreshRSS 1.31.1 已验证普通同步落库、已读与收藏双向同步、离线重启补发、OPML、分组及 REX-60 补拉。上游隐藏来源后不再清除本地文章和状态。由于上游列表无法区分隐藏与退订，仅在服务端取消的来源可能保留在本地。应用内明确退订已验证。
- Miniflux 2.3.6 已通过原生 API 核对选择性导入、默认分类、分类改名后移动、离线重放与最终文章数量。
- WebDAV 时间线与阅读进度使用两套独立数据库及真实 HTTPS 服务复测。备份 v2 会检查登录身份。存在主键或唯一键冲突时整笔回滚。无用户名的登录依赖原设备的安全存储绑定。v1 本地模式备份保留恢复能力，v1 同步账号备份缺少可验证身份，拒绝恢复。使用旧版前请另存 `reeder-backup.json`，避免新备份写入同一路径后覆盖旧文件。

### B17 Feedbin 托管账号（工作区）

- 使用空白试用账号和 NASA 公开 RSS 验证登录、选择性 OPML、重复跳过、订阅 ID 与来源 ID 映射、分组、改名、已读、收藏及退订。修复首刷只返回数量却未写库、增量时间格式错误和文章发布时间读取错误。复测 5 页共 409 篇全部写入。增量与 REX-60 分别补回 1 篇人为移除的本地副本。
- Feedly 与 Inoreader 注册页要求真人验证。项目尚无已授权的 OAuth 客户端配置，普通网页注册与 Redder 的 API 鉴权分开验收。

## 后续候选调研

已完成四路竞品调研与去重排序，候选功能和来源见[阅读与播客竞品功能调研](reading-competitor-research-2026-12.md)。优先候选为限时静音、筛选自动动作、跨文章摘录合辑与 Obsidian 增量写入、逐字稿区间摘录、搜索增强、分享隐私默认和无障碍/键盘操作；2026-12-26 已在工作区实现为 REX-29～REX-34。2026-12-27 继续实现后续表中的近重复折叠/当前条目保留、每日阅读分钟目标、旧摘录复习卡、章节勾选播放和筛选组合预览（REX-35～REX-39），并补齐本机正文归档、可编辑听单、作者/栏目重点标记、图片框选本机 OCR 和 RSS 章节链接（REX-40～REX-43，详见上节）。音效、CarPlay/Android Auto、双语阅读和远端旧文件自动清理已从范围移除。

## 性能基准执行记录

| 轮次 | 基线或功能 | 设备与构建 | 场景 | 结果 | 记录 |
|---|---|---|---|---|---|
| B00 | `6bd9c8d` 当前版本 | Android Release，MuMu Android 15，720×1280，60 Hz，Vulkan | 四篇文章、长文滚动、排版重排 | 部分完成 | `docs/reading-next-features-performance.md`。图片请求数量待补测 |
| B01 | REX-01～REX-04 | Flutter 全量测试 916 项 | P0 功能回归 | 916 项通过 | Android Release 页面短测和图片请求基准仍待执行 |
| B02 | REX-05～REX-09 | Flutter 全量测试 916 项 | 离线、朗读队列、报告和订阅源 | 功能专项通过 | 断网、365 天查询和真实设备短测仍待执行 |
| B04 | `747513f` 收尾功能（含目录扫描修复） | Android Release `qa24`，MuMu Android 15，三轮 | 87015 打开、版面重排、32,000 像素滚动 | 部分通过：位置保持通过；首屏正文可见 106.9～187.9 ms、滚动和字号重排存在超标帧 | `docs/reading-next-features-performance.md`；`flutter test --no-pub` 960 项通过，未通过项不写成已验收 |
| B05 | `19a9299` + 上一轮工作区 | Flutter 全量测试 1,032 项；Android Release `review25`，MuMu Android 15，720×1280，60 Hz，Vulkan | 87015 冷启打开、版面重排、32,000 像素滚动，单轮 | 部分完成：正文首个可见 68.2 ms；连续滚动 641 帧 P95 2.3 ms、0 帧超过 33 ms；打开转场前 380 ms 最大间隔 76.1 ms，字号重排 P95 71.1 ms（1 帧 71/9 ms） | 首屏达标，转场与重排超标；仅单轮探索性复测 |
| B06 | `19a9299` + 本轮最终工作区 | Flutter 全量测试 1,117 项（删除废弃功能后）、`analyze` 无错误；Android Release `review25`，MuMu Android 15，720×1280，60 Hz，Vulkan | 三轮 87015 冷启打开、字号六次重排、32,000 像素滚动；另测 365 天阅读统计和 2026177 的 48 图冷/热读（最终包） | 部分通过：正文首见 30.5～47.8 ms；转场前 380 ms 最大间隔 31.0/41.0/41.9 ms（2 轮超标）；滚动 P95 1.93～2.06 ms、0 帧超过 33.3 ms、位置保持三轮通过；重排 P95 41.0/25.3/23.7 ms（1 轮超标）；48 图冷读 48 次、热读重复 0 次，图集滚动 P95 1.7 ms、0 帧超过 33.3 ms；365 天查询 2.5 ms、统计滚动 P95 1.4 ms（242 帧 1 帧超过 16.7 ms） | 优化前同机三轮：首见 41.6～74.1 ms、转场 47.1～70.5 ms、滚动 P95 3.6～4.3 ms、重排 P95 25.2～65.3 ms；最终三轮转场 2 轮超标、重排 1 轮超标，不记为完全通过；仍无 iPhone 真机结果 |
| B07 | `ddf699b` + REX-29～REX-34 工作区 | Flutter 全量测试 1,158 项、`analyze` 仅 12 条 info；Android Release `review25` 重构建并安装到 MuMu Android 15 | 功能回归、代码审查修复与 MuMu 真实交互验证 | 通过（功能与真机流程）：静音来源/关键词、管理弹窗取消后角标恢复；筛选创建/预览/启用 Later 后新文章经刷新自动入稍后读；搜索滚动分页到第 45 条、章节命中芯片 4/4 跳转；PageDown/Esc、分页按钮语义与翻页栏；逐字稿区间摘录 0:04–0:12；合辑预览；Obsidian 导出到 Documents 生成 md 与 ledger；分享前确认默认不含私人笔记。实测发现手动刷新不触发自动动作，已补齐手动刷新/单源刷新/下拉刷新路径并复测通过 | 首屏、滚动、重排性能未复测；iOS 真机无障碍与键盘未验 |
| B08 | `ddf699b` + REX-29～34 工作区 | MuMu Android 15，独立 x64 Release 包 `stress26` | 长文三轮、48 图冷读与热读、365 天统计 | 部分通过。首个正文帧光栅化 45.68～74.32 ms，滚动无超过 33.3 ms 的帧。转场 3/3 轮超标，重排 1/3 轮超标 | 见[性能报告](reading-next-features-performance.md#5-执行日志) |
| B09 | 同一工作区 | MuMu Android 15，`stress26`，三轮压力测试与 ADB 交互 | 11,000 篇文章、90% 来源静音、200 个关键词、1,000 条摘录、3,000 句逐字稿、600 个文内命中 | 部分通过（修复前基线）。全文搜索分页顺序、自动动作和增量导出校验通过。长文跨章跳转三轮均有超标帧，末章回首章实际定位失败 | 见[压力测试、复现步骤与限制](reading-next-features-performance.md#b09--同机新功能压力测试)，问题在 B11 修复 |
| B10 | 同一工作区 + B11 修复 | MuMu Android 15，`stress26`，三轮 87015 | 查找与打开优化后的首屏、转场、滚动、重排 | 部分通过。光栅化 53.55～60.44 ms，滚动 0 超过 33.3 ms，重排 0 超过 33.3 ms；转场 1/3 轮超标（此前 3/3） | 见[性能报告 B10](reading-next-features-performance.md#b10--2026-12-26-查找与打开优化复测) |
| B11 | 同一工作区 + B09 修复 | MuMu Android 15，`stress26`，三轮压力测试 | 同 B09 样本复测静音分页、自动动作、预览、摘录、逐字稿和 600 命中跨章跳转 | 通过（功能与压力回归）：静音普通续页 P95 2.27～2.40 ms，保存搜索 13.03～20.61 ms，自动动作 15.89～19.78 ms；跨章 15/15 次目标可见且无超标帧。预览仍 126～157 ms | 见[性能报告 B11](reading-next-features-performance.md#b11--2026-12-26-修复后同条件压力复测)；未重新视觉核对 MuMu 首页 24h 角标 |
| B12 | 同一工作区 + B11 修复 | MuMu Android 15，`stress26`，三轮补测 | 365 天报告、按日/周/订阅源查询、统计页滚动、自动滚动 1000% 与模拟触摸暂停 | 通过：365 天查询 2.43～2.90 ms，统计滚动 P95 1.42～1.51 ms；自动滚动三轮 313 帧，P95 1.75～1.90 ms、最大 3.68 ms，暂停偏移差 0 | 见[性能基准](performance-baseline.md)与[性能报告 B12](reading-next-features-performance.md#b12--2026-12-26-补测统计查询与自动滚动) |
| B13 | `4e96315` + REX-35～43 工作区 | Flutter 全量测试 1,257 项；MuMu Android 15 独立 Release 包 `rex43` | 归档/章节清理与原生 `reeder/article_archive`、`reeder/image_ocr` 通道实机验证 | 通过：本机中英文识别 `本机识别Redder2026`，免备份目录可读写；全量测试 1,257 项、`analyze` 仅 16 条既有 info | 未做 iPhone 编译、双平台真机语音/读屏与系统备份恢复；iOS 真机无障碍、真实云盘/OAuth 仍属 B03 待验项 |
| B14 | `4e96315` + REX-35～46 工作区 | MuMu Android 15 独立 Release 包 `rex46`，Flutter 全量 1,327 项通过，静态分析仅 16 条既有 info | 摘要提取与原句跳转、混排持久化、远程 OPML 入口与地址校验 | 122,089 字符提取 25.95～35.10 ms，第三句查找 31.76～37.08 ms。两组样本共 6/6 命中，未采集页面帧数据 | 见[性能报告 B14](reading-next-features-performance.md#b14--2026-12-27-摘要混排和远程-opml)。外部清单、真实连续播放和 iOS 待验 |
| B15 | `92a2f8f` + 本轮 12 项工作区 | MuMu Android 15 独立 Release 包 `rex60`，Flutter 全量 1,443 项通过，静态分析 15 条 info | 冷热启动订阅预填、拖放入文件夹、翻页与切篇、本地通知排程 | 通过。修复 Android 压缩包读取定时通知失败，重新构建后读回 3 个不同通知 ID，取消后为 0 | 见[性能报告 B15](reading-next-features-performance.md#b15--2026-12-27-订阅整理阅读快捷键与系统排程)。未测实际通知投递、iOS 与外部服务 |
| B16 | `92a2f8f` + 同步修复工作区 | MuMu Android 15 Release `fresh16`、FreshRSS 1.31.1、Miniflux 2.3.6、WsgiDAV 4.4.1 | 真实账号登录、增量、回写、重放、备份与冲突 | 3 个后端实测，Flutter 全量 1,459 项通过 | 见[同步专项 B16](reading-next-features-performance.md#b16--2026-12-27-真实同步账号专项)。未覆盖 Feedbin、Feedly、Inoreader 及两台实体设备 |
| B17 | `92a2f8f` + Feedbin 修复工作区 | Feedbin 托管试用账号、Flutter 测试进程和内存 SQLite | 首刷、增量、补拉和双向状态 | 首刷 409 篇全部落库，测试订阅已清理 | 见[同步专项 B17](reading-next-features-performance.md#b17--2026-12-27-feedbin-托管账号)。未测设备 UI 与帧耗时 |
| B03 | 全部上线候选 | 待执行 | Android Release 与 iPhone 真机 | 待执行 | 发布前执行；iOS Widget 与 icon 未在本机编译 |

## 更新规则

- 开工时把状态改为开发中，并写明涉及文件和依赖。
- 代码完成后改为待验收，补上专项测试命令和结果。
- 性能指标通过后才改为已验收。存在慢帧、内存峰值或缓存边界问题时保留为部分通过。
- 每次更新记录提交 SHA。未提交的本地代码只写工作区状态，不写成已交付。
