# 阅读与播客竞品功能调研

日期：2026-12-25。范围为 RSS/订阅阅读、稍后读与知识管理、阅读体验与端侧 AI、播客与音频阅读四个方向。依据是竞品官方文档、发布记录和 Redder 当前源码抽查；未做用户访谈、统计采样或真机验证，排序为结合价值、实现成本和隐私风险的建议。

## 先删掉的方向

已从开发范围移除，不再列入候选：

- iOS/Android 播客音效：跳过静音、人声增强、音量均衡
- CarPlay / Android Auto 独立入口
- 双语阅读
- 共享订阅源远端旧文件自动清理

Redder 已具备阅读排版、分页、目录、文内查找、自动滚动、TTS、离线正文、收藏/稍后读、标签、筛选、智能列表、保存搜索、全文搜索、笔记与摘录、每日回顾、分享卡片、阅读统计、播客队列/章节/单集逐字稿搜索、WebDAV、系统分享接收、桌面组件，以下不重复建议。

## 优先建议

| 顺序 | 功能 | 用户价值 | 成本 | 隐私与边界 | 依据 |
|---|---|---|---|---|---|
| 1 | **限时静音关键词或订阅源**：长按静音一天或一周，到期恢复，可查看被隐藏内容 | 热点、剧透、重复刷屏时不用退订 | 中 | 静音词只存本机，按账号隔离；不改变已读状态，明确角标口径 | Feedly 期限/暂停/回看（[文档](https://docs.feedly.com/docs/mute-filters)） |
| 2 | **保存筛选自动动作**：命中筛选的新文章自动加私人标签或加入稍后读，保存前试跑样例 | 减少每天大量手动分类 | 中 | 只对新入库文章生效；禁止自动发布到公开源；动作可撤销、可重放验证 | Inoreader 规则与动作（[2026](https://www.inoreader.com/blog/2026/01/save-time-with-automations.html)） |
| 3 | **跨文章摘录合辑和 Obsidian 增量导出**：按标签/来源汇总多篇划线，点引文回原段，按摘录 ID 只追加新内容 | 写作和长期积累省去复制整理 | 中 | 只写用户选择的目录；记录已写 ID，旧摘录修改不回写；私人笔记默认不导出 | Zotero 8（[发布](https://www.zotero.org/blog/zotero-8/)）、Readwise Obsidian（[文档](https://docs.readwise.io/highlights/docs/exporting-highlights/obsidian)） |
| 4 | **逐字稿区间摘录**：选连续几句保存文本和起止时间，回听在末句停，复用现有摘录、标签和 Markdown | 从一句话找回原声，把文章和播客证据一起整理 | 中 | 只本地保存文本时间；无时间码稿保存文字或时间点，不复制音频 | Snipd（[官网](https://www.snipd.com/)）、Apple Podcasts 逐字稿（[文档](https://podcasters.apple.com/support/5316-transcripts-on-apple-podcasts)） |
| 5 | **搜索增强**：全文搜索超过当前 100 条时继续分页加载；长文目录显示各章节命中数并直达 | 旧文章被热门结果淹没、长文同名术语难找 | 中 | 沿用本机索引；切账号清空分页；查找词不写日志 | Readwise 取消搜索上限/滚动加载（[2025-12](https://blog.readwise.io/update-dec2025/)） |
| 6 | **分享前隐私默认**：摘录图片默认只包含引文和出处，每次单独勾选是否附加私人笔记，生成前预览 | 避免把私人想法误发给同事或公开渠道 | 低 | 分享后无法撤回；取消后清理临时文件；读屏器不暴露折叠的私人笔记 | Android 分享面板（[文档](https://developer.android.com/training/sharing/send)）；当前 Redder 分享卡片直接显示非空笔记，需改为显式选择 |
| 7 | **无障碍与键盘操作**：读屏器按标题跳转、翻页、切换查找命中；iPad 外接键盘方向键翻页、Ctrl/⌘+F、Esc | 视障用户和平板键盘用户可完成阅读 | 中 | 只处理前台交互；TTS 与读屏避免同时播报 | Android 无障碍（[原则](https://developer.android.com/guide/topics/ui/accessibility/principles)）、FreshRSS 快捷键（[1.26.0](https://github.com/FreshRSS/FreshRSS/releases/tag/1.26.0)） |

上表 1–7 已随 `4e96315` 发布，详见[下一阶段功能进度](reading-next-features-progress.md#2026-12-26-调研首批实现已发布)。MuMu 已做交互验证，真机与外部目录验收仍待补齐。

## 后续值得做

| 功能 | 价值 | 成本 | 说明 |
|---|---|---:|---|
| 跨页近重复文章折叠 | 中高 | 中 | 同文件夹、短时间窗、近似标题分组，保留各来源；首版只手动折叠，不联动已读 | 
| 可选的本机正文归档 | 中高 | 高 | 收藏/研究资料固定保存正文快照，原链接失效仍可读；需单独显示占用、允许删除，并明确不参与自动清理或外部备份 |
| 筛选规则组合与预览 | 中 | 中 | 支持满足任一/全部、排除条件，保存前展示样例和命中数 |
| 选中图片 OCR | 中 | 中 | 只识别用户框选区域，校对后复制/朗读/存摘录；默认本机识别，不自动上传图片 |
| 按可用时间生成可编辑听单 | 中高 | 中高 | 基于现有通勤智能列表，按剩余时长、倍速、节目优先级生成，先预览不覆盖手排队列 |
| 结构化章节与勾选播放 | 中高 | 中 | 优先读取 `podcast:chapters`，回退现有说明解析；只听部分章节不标整集完成 | 
| 作者/栏目重点标记 | 中 | 中 | 在原时间线标亮偏好作者，不改变顺序，偏好本地可撤销 | 
| 当前列表条目保留 | 中 | 低 | 隐藏已读或取消星标后当前文章保留到离开列表，避免平板双栏阅读跳行 | 
| 每日阅读分钟目标 | 中 | 低 | 复用阅读统计，默认关闭提醒，按实际前台时间计，批量已读不计 | 
| 旧摘录复习卡 | 中 | 中 | 主动加入的划线生成填空卡，每日回顾按到期复习，退卡保留划线 |

实现状态（2026-12-27 工作区）：跨页近重复折叠/当前条目保留、每日阅读分钟目标、旧摘录复习卡、结构化章节勾选播放（含 RSS `<podcast:chapters url>` 加载）、筛选组合与保存前预览已实现为 REX-35～REX-39；本机正文归档、可编辑听单、作者/栏目重点标记、图片框选本机 OCR 已实现为 REX-40～REX-43。下方另列三项试用功能和暂缓方向。

## 已进入小范围验证

- **摘录式摘要（REX-44）** 按需从当前正文提取原句，点击可回到文中核对，内容留在设备上。
- **播客与文章混排队列（REX-45）** 从原有两个队列中选入条目，单独排序和播放，停止后保留手动编排。
- **远程 OPML 订阅（REX-46）** 本地账号可手动检查公开 HTTPS 清单，确认后仅导入选中的新增来源。清单变动不会删除本地订阅。

## 暂缓的候选

- **端侧翻译** 涉及模型可用性和翻译质量，继续保留原文阅读。
- **Notion 双向同步、Newsletter 自建收信** 涉及持续授权、邮件隐私与服务维护。
- **播客语音备忘、音频剪辑分享**：麦克风权限、音频处理和导出链路重，优先度低于逐字稿摘录。
- **跨设备时间线位置同步**：已有单篇阅读位置同步，列表位置与筛选/排序耦合，适合后续单独设计。

## 主要来源汇总

- Feedly mute filters: https://docs.feedly.com/docs/mute-filters
- Inoreader automations: https://www.inoreader.com/blog/2026/01/save-time-with-automations.html
- Zotero 8: https://www.zotero.org/blog/zotero-8/
- Readwise filtering and examples: https://docs.readwise.io/reader/guides/filtering/query-examples
- Readwise Obsidian export: https://docs.readwise.io/highlights/docs/exporting-highlights/obsidian
- Readwise Mastery cards: https://docs.readwise.io/highlights/guides/mastery
- Readwise updates 2025-12: https://blog.readwise.io/update-dec2025/
- Instapaper permanent archive: https://www.instapaper.com/premium
- Raindrop permanent copy: https://help.raindrop.io/permanent-copy
- Snipd: https://www.snipd.com/
- Apple Podcasts transcripts: https://podcasters.apple.com/support/5316-transcripts-on-apple-podcasts
- Pocket Casts chapters: https://support.pocketcasts.com/knowledge-base/chapters/
- Podcast namespace chapters: https://podcasting2.org/docs/podcast-namespace/tags/chapters
- ML Kit text recognition: https://developers.google.com/ml-kit/vision/text-recognition/v2
- FreshRSS 1.26.0: https://github.com/FreshRSS/FreshRSS/releases/tag/1.26.0
- NetNewsWire releases: https://github.com/Ranchero-Software/NetNewsWire/releases
- Miniflux content manipulation: https://miniflux.app/features.html#content-manipulation

来源内容和竞品支持情况会随版本变化；进入开发前需用目标平台和目标订阅样本复核。涉及正文外发、OCR、翻译、AI 摘要和分享图片的功能，必须先确认隐私边界和可关闭方式。
