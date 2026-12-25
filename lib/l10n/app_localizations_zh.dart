// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get appTitle => 'Reeder';

  @override
  String get loading => '加载中...';

  @override
  String get error => '错误';

  @override
  String errorWithMessage(String message) {
    return '错误：$message';
  }

  @override
  String get settings => '设置';

  @override
  String get appearanceAndReading => '外观与阅读';

  @override
  String get accountsAndData => '账户与数据';

  @override
  String get resetSettingsMessage => '所有偏好将恢复为默认值。账户、订阅和文章会保留。';

  @override
  String get dataCleared => '已清除本地数据';

  @override
  String get appearance => '外观';

  @override
  String get theme => '主题';

  @override
  String get compactMode => '紧凑模式';

  @override
  String get compactModeDesc => '仅显示标题和来源，隐藏缩略图';

  @override
  String get showThumbnails => '显示缩略图';

  @override
  String get showFeedIcons => '显示订阅源图标';

  @override
  String get bilingual => '双语阅读';

  @override
  String get translationConsent =>
      '填写可信的 LibreTranslate 兼容服务地址。确认后会将这篇文章的正文分段发送到该服务。不会附带笔记或账户资料。关闭后停止请求，已发送的内容无法撤回。';

  @override
  String get translateNow => '同意并翻译';

  @override
  String get translationFailed => '翻译未完成，可继续阅读原文';

  @override
  String get readingTools => '阅读工具';

  @override
  String get readingLayout => '阅读排版';

  @override
  String get layoutPresets => '资讯|舒适|书页';

  @override
  String get layoutPapers => '跟随应用|纸白|暖纸|浅绿|浅灰|夜间|OLED';

  @override
  String get layoutGap => '段间距';

  @override
  String get layoutMargin => '左右留白';

  @override
  String get layoutWidth => '正文最大宽度';

  @override
  String get layoutSpacing => '字间距';

  @override
  String get layoutMore => '更多排版';

  @override
  String get layoutBold => '加粗正文';

  @override
  String get layoutIndent => '中文首行缩进';

  @override
  String get layoutJustify => '中文两端对齐';

  @override
  String get layoutSerif => '衬线字体';

  @override
  String get layoutCover => '首段后显示订阅封面';

  @override
  String get layoutProgress => '隐藏|进度条|百分比与时间';

  @override
  String get layoutReset => '还原当前预设';

  @override
  String get layoutDone => '完成';

  @override
  String get layoutFailed => '排版设置保存失败';

  @override
  String get copyCode => '复制代码';

  @override
  String get codeCopied => '代码已复制';

  @override
  String layoutTime(int minutes) {
    return '约剩 $minutes 分钟';
  }

  @override
  String get readAloud => '朗读';

  @override
  String get stopReading => '停止朗读';

  @override
  String get pauseNarration => '暂停朗读';

  @override
  String get resumeNarration => '继续朗读';

  @override
  String get previousParagraph => '上一段';

  @override
  String get nextParagraph => '下一段';

  @override
  String get narrationSpeed => '朗读语速';

  @override
  String get returnToNarration => '回到朗读位置';

  @override
  String get mandarinVoice => '普通话';

  @override
  String get chooseVoice => '选择语音';

  @override
  String get voiceEngine => '发音引擎';

  @override
  String get voiceLanguage => '语言';

  @override
  String get chineseVoice => '中文';

  @override
  String get cantoneseVoice => '粤语';

  @override
  String get filterVoices => '搜索发音人';

  @override
  String get femaleVoice => '女声';

  @override
  String get maleVoice => '男声';

  @override
  String get voiceFavorites => '收藏';

  @override
  String get previewVoice => '试听';

  @override
  String get stopPreview => '停止试听';

  @override
  String get onlineVoices => '在线语音（实验性）';

  @override
  String get voiceConsent =>
      '启用 Edge TTS 后，微软会收到当前句和最多 5 句后续正文。试听仅发送固定示例，不附带私人笔记或账户资料。已播放的音频会缓存在本机，可在存储设置中清除。在线服务不可用时改用系统语音，不会调用付费服务。';

  @override
  String get enableOnline => '启用在线语音';

  @override
  String get offlineOnly => '仅使用系统语音';

  @override
  String get speechFallback => '当前发音人不可用，已切换到备用语音';

  @override
  String get voiceLoadFailed => '在线语音列表加载失败';

  @override
  String get previewFailed => '试听失败，请尝试其他声音';

  @override
  String get voiceSaveFailed => '语音设置保存失败，请重试';

  @override
  String get voiceSelectionHint => '中文和英文可分别选择发音人。';

  @override
  String get voiceSampleZh => '你好，欢迎使用朗读功能。选一个喜欢的声音，享受阅读时光。';

  @override
  String get voiceSampleEn =>
      'Welcome to Reeder. Choose a voice you like and enjoy your reading.';

  @override
  String get englishVoice => '英语';

  @override
  String get mandarinUnavailable => '未找到可用的普通话语音，请在系统设置中下载简体中文语音';

  @override
  String get voiceUnavailable => '无法朗读，请检查系统语音设置';

  @override
  String get readFromHere => '从这里朗读';

  @override
  String get articleOutline => '文章目录';

  @override
  String get close => '关闭';

  @override
  String get readingStats => '阅读统计';

  @override
  String get autoScroll => '自动滚动';

  @override
  String get slowerScroll => '降低滚动速度';

  @override
  String get fasterScroll => '提高滚动速度';

  @override
  String get pauseScroll => '暂停滚动';

  @override
  String get resumeScroll => '继续滚动';

  @override
  String get stopScroll => '关闭自动滚动';

  @override
  String get scrollEnd => '已到文末';

  @override
  String get statsWeek => '周';

  @override
  String get statsMonth => '月';

  @override
  String get statsYear => '年';

  @override
  String get statsPrevious => '上一时段';

  @override
  String get statsNext => '下一时段';

  @override
  String statsAverage(Object time) {
    return '日均 $time';
  }

  @override
  String statsActiveDays(num count) {
    return '阅读 $count 天';
  }

  @override
  String get statsActivity => '阅读日历';

  @override
  String get statsLess => '少';

  @override
  String get statsMore => '多';

  @override
  String statsHours(Object hours, Object minutes) {
    return '$hours 小时 $minutes 分钟';
  }

  @override
  String statsMinutes(Object minutes) {
    return '$minutes 分钟';
  }

  @override
  String statsSeconds(Object seconds) {
    return '$seconds 秒';
  }

  @override
  String get statsHint => '统计当前账号在前台查看文章的时间，含自动滚动。播客收听时长可在读听统计中查看。';

  @override
  String get usageStats => '读听统计';

  @override
  String get byDay => '按日';

  @override
  String get byWeek => '按周';

  @override
  String get listening => '收听';

  @override
  String get clearUsageHint => '清除当前账户的读听统计？历史、收藏和进度都会保留。';

  @override
  String get reading => '阅读';

  @override
  String get fontSizeAndLineHeight => '字体大小与行高';

  @override
  String get fontSizeAndLineHeightDesc => '自定义阅读体验';

  @override
  String get bionicReading => '仿生阅读';

  @override
  String get bionicReadingDesc => '加粗单词开头以加快阅读速度';

  @override
  String get exitFullscreen => '退出全屏';

  @override
  String get fullscreenReading => '全屏阅读';

  @override
  String get fullscreenReadingDesc => '默认以无干扰的全屏视图打开文章';

  @override
  String get markAsReadOnScroll => '滚动时标记为已读';

  @override
  String get markAsReadOnScrollDesc => '滚动经过文章时自动标记为已读';

  @override
  String get swipeActions => '滑动操作';

  @override
  String get swipeLeftAction => '向左滑动';

  @override
  String get swipeRightAction => '向右滑动';

  @override
  String get swipeLeftLongAction => '向左长滑';

  @override
  String get swipeRightLongAction => '向右长滑';

  @override
  String get swipeActionNone => '关闭';

  @override
  String get swipeActionRead => '切换已读状态';

  @override
  String get swipeActionStar => '切换收藏';

  @override
  String get swipeActionLater => '稍后阅读';

  @override
  String get swipeActionDone => '滑动操作已完成';

  @override
  String get undo => '撤销';

  @override
  String get saveOffline => '保存离线';

  @override
  String get offlineRetryImages => '重试缺失图片';

  @override
  String get offlinePartial => '正文已保存，部分图片未缓存';

  @override
  String get offlineTextOnly => '正文离线可用';

  @override
  String get offlineImagesDisabled => '正文已保存，图片缓存已关闭';

  @override
  String get offlineSaveFailed => '保存离线文章失败';

  @override
  String get addNarrationQueue => '加入朗读队列';

  @override
  String get narrationQueue => '朗读队列';

  @override
  String get narrationQueueEmpty => '朗读队列为空';

  @override
  String get clearNarrationQueue => '清空朗读队列';

  @override
  String get reportCompleted => '完成文章';

  @override
  String get reportCompletionRate => '完成率';

  @override
  String get reportWords => '阅读字数';

  @override
  String get reportActiveDays => '连续阅读天数';

  @override
  String get reportTopFeed => '主要订阅源';

  @override
  String get reportFeedRanking => '订阅源排行';

  @override
  String get reportByHour => '阅读时段分布';

  @override
  String get hideReadArticles => '隐藏已读文章';

  @override
  String get hideReadArticlesDesc => '文章读完后从时间线中移除';

  @override
  String get sortOrder => '排序方式';

  @override
  String get newestFirst => '最新优先';

  @override
  String get oldestFirst => '最旧优先';

  @override
  String get timeline => '时间线';

  @override
  String get timelineDesc => '排序方式、分组、内容过期';

  @override
  String get data => '数据';

  @override
  String get dataAndStorage => '数据与存储';

  @override
  String get dataAndStorageDesc => '缓存、刷新、导入/导出';

  @override
  String get feedHealth => '订阅源健康';

  @override
  String get feedHealthHealthy => '最近同步正常';

  @override
  String get feedHealthStale => '长时间未抓取';

  @override
  String get feedHealthNoData => '数据不足';

  @override
  String get feedHealthFetched => '最近抓取';

  @override
  String get feedHealthFailing => '连续抓取失败';

  @override
  String get feedHealthLowReading => '更新量高且阅读率低';

  @override
  String feedHealthFailureCount(int count) {
    return '连续失败 $count 次';
  }

  @override
  String feedHealthReadRate(int percent) {
    return '阅读率 $percent%';
  }

  @override
  String get dailyReview => '每日回顾';

  @override
  String get dailyReviewEmpty => '今天还没有新的划线或笔记';

  @override
  String get readingFocus => '阅读标尺';

  @override
  String get shareExcerptCard => '分享摘录卡片';

  @override
  String get customFont => '自定义字体';

  @override
  String get customFontHint => '导入 TTF 或 OTF 字体';

  @override
  String get customFontSelected => '已选择自定义字体';

  @override
  String get about => '关于';

  @override
  String get aboutReeder => '关于 Reeder';

  @override
  String get resetAllSettings => '重置所有设置';

  @override
  String get reset => '重置';

  @override
  String get themeLight => '浅色';

  @override
  String get themeLightDesc => '简洁的白色背景';

  @override
  String get themeDark => '深色';

  @override
  String get themeDarkDesc => '保护眼睛';

  @override
  String get themeOled => 'OLED 纯黑';

  @override
  String get themeOledDesc => '适用于 OLED 屏幕的纯黑模式';

  @override
  String get themeDarkLight => '深浅混合';

  @override
  String get themeDarkLightDesc => '深色列表，浅色阅读视图';

  @override
  String get themeSystem => '跟随系统';

  @override
  String get themeSystemDesc => '跟随系统外观设置';

  @override
  String get automatic => '自动';

  @override
  String get fontSize => '字体大小';

  @override
  String get lineHeight => '行高';

  @override
  String get preview => '预览';

  @override
  String get previewText =>
      '天地玄黄，宇宙洪荒。这是一段预览文本，展示当前字体大小和行高设置下文章的显示效果。请调整上方的滑块以找到您偏好的阅读体验。';

  @override
  String get refresh => '刷新';

  @override
  String get autoRefresh => '自动刷新';

  @override
  String get autoRefreshInterval => '自动刷新间隔';

  @override
  String get content => '内容';

  @override
  String get contentExpiry => '内容过期';

  @override
  String get contentExpiryDesc => '自动隐藏旧文章';

  @override
  String get wifiPrefetch => 'Wi-Fi 下预取';

  @override
  String get wifiPrefetchHint => '从原站获取正文，开启图片缓存后同时保存图片。优先稍后阅读、收藏和置顶订阅。';

  @override
  String prefetchCount(int count) {
    return '$count 篇';
  }

  @override
  String get storageUsage => '存储占用';

  @override
  String storageTotal(String size) {
    return '合计 $size';
  }

  @override
  String get storageScope => '图片、临时导出文件和数据库由所有账户共用。播客、预取正文和朗读音频仅统计当前账户。';

  @override
  String get clearCache => '清除缓存';

  @override
  String get clearCacheHint => '选择清理项目，保留订阅、收藏、笔记及进度。';

  @override
  String cacheEstimate(String size) {
    return '预计可清理 $size。正文占用的空间可由数据库复用，磁盘空间可能不会立即释放。';
  }

  @override
  String get cacheCleared => '已清理所选项目';

  @override
  String get cacheEmpty => '暂无可清理的缓存';

  @override
  String get cacheUnavailable => '部分项目无法统计，未纳入清理。';

  @override
  String get speechStorage => '朗读音频缓存';

  @override
  String get temporaryExports => '临时导出文件';

  @override
  String get autoEpisodes => '自动下载的播客';

  @override
  String get manualEpisodes => '手动下载及保留的播客';

  @override
  String get removeManualEpisodes =>
      '确定删除所选缓存及手动下载、明确保留的播客文件？这些单集可能无法重新下载。收藏、正在播放和正在下载的单集将保留。';

  @override
  String get cacheSelectionHint =>
      '图片和超过一天的临时导出文件由所有账户共用。正文、朗读音频与播客仅清理当前账户。收藏、正在播放和正在下载的单集会保留。';

  @override
  String get imageStorage => '共享图片缓存';

  @override
  String get articleStorage => '预取正文';

  @override
  String get databaseStorage => '数据库（含预取正文）';

  @override
  String get compactDatabase => '压缩数据库';

  @override
  String get clearPodcastFiles =>
      '清理当前账户的自动下载？手动下载、明确保留、已收藏、正在播放或下载的单集以及收听进度都会保留。连接 Wi-Fi 后可能再次自动下载。';

  @override
  String get clearImageFiles => '清理本机所有账户共用的图片缓存？图片可重新下载，文章和播客下载都会保留。';

  @override
  String get clearArticleFiles =>
      '清理当前账户预取的正文？RSS 原文、笔记、收藏和阅读位置都会保留。连接 Wi-Fi 后可能再次预取。';

  @override
  String reusableSpace(Object size) {
    return '可复用空间约 $size，暂时无需压缩。';
  }

  @override
  String compactionRecommended(Object size) {
    return '可复用空间约 $size，建议点此压缩。';
  }

  @override
  String get compactDatabaseHint =>
      '清理历史文章或仅压缩本机共用数据库。清理默认保留收藏、标签、笔记、稍后阅读、阅读进度和朗读队列，可另行选择时间范围和未读；压缩只回收空闲空间。';

  @override
  String get cacheImages => '缓存图片';

  @override
  String get cacheImagesDesc => '保存图片以供离线阅读';

  @override
  String get cacheLimit => '缓存上限';

  @override
  String get cacheLimitDesc => '图片缓存可占用的最大磁盘空间';

  @override
  String get importExport => '导入 / 导出';

  @override
  String get importOpml => '导入 OPML';

  @override
  String get importOpmlDesc => '从 OPML 文件导入订阅';

  @override
  String get webDavBackup => 'WebDAV 备份';

  @override
  String get webDavBackupDesc => '备份阅读数据和进度';

  @override
  String get webDavConnection => 'WebDAV 连接';

  @override
  String get webDavUrl => 'WebDAV 地址';

  @override
  String get webDavUsername => '用户名（可选）';

  @override
  String get webDavPassword => '密码（可选）';

  @override
  String get webDavActions => '备份与恢复';

  @override
  String get webDavBackupNow => '立即备份';

  @override
  String get webDavBackupHint => '上传当前账号和本地数据';

  @override
  String get webDavRestore => '恢复备份';

  @override
  String get webDavRestoreHint => '覆盖当前账号和本地数据';

  @override
  String get webDavRestoreConfirm => '恢复会覆盖当前账号和本地阅读数据，是否继续？';

  @override
  String get webDavPrivacy =>
      '备份不包含 WebDAV 密码、同步队列或图片/音频缓存。请使用 HTTPS WebDAV，备份正文和私人笔记会以 JSON 形式存放在服务端。';

  @override
  String get webDavInvalidUrl => '请输入有效的 WebDAV 地址';

  @override
  String get webDavDone => 'WebDAV 操作完成';

  @override
  String get webDavReadingSync => '阅读位置同步';

  @override
  String get webDavReadingSyncDesc =>
      '默认关闭，仅对当前账号生效。需有用户名并使用 HTTPS。仅同步文章哈希、进度、阅读模式和时间戳。';

  @override
  String get webDavReadingSyncNow => '合并阅读位置';

  @override
  String get webDavReadingSyncHint => '与 WebDAV 双向合并，保留较新的阅读位置';

  @override
  String get incomingShareSaved => '已保存到稍后阅读';

  @override
  String get exportOpml => '导出 OPML';

  @override
  String get exportOpmlDesc => '将所有订阅导出为 OPML 2.0';

  @override
  String get dangerZone => '危险操作';

  @override
  String get clearAllData => '清除所有数据';

  @override
  String get clearAllDataDesc => '清空本机账户、内容、缓存和设置。保留服务端数据。';

  @override
  String get clear => '清除';

  @override
  String get clearAllDataConfirmTitle => '清除所有数据';

  @override
  String get clearAllDataConfirmMessage =>
      '将移除本机所有账户，永久删除本地订阅、文章、标签、置顶记录、阅读进度、收听进度、播放队列、播客下载、摘录和笔记、读听统计、阅读历史、未同步的更改、共享图片缓存、临时导出文件和设置。不会删除服务端数据。此操作无法撤销。';

  @override
  String get cancel => '取消';

  @override
  String get clearAll => '全部清除';

  @override
  String get manual => '手动';

  @override
  String refreshIntervalMin(int minutes) {
    return '$minutes分钟';
  }

  @override
  String refreshIntervalHour(int hours) {
    return '$hours小时';
  }

  @override
  String get never => '永不';

  @override
  String dayCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 天',
    );
    return '$_temp0';
  }

  @override
  String monthCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个月',
    );
    return '$_temp0';
  }

  @override
  String yearCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 年',
    );
    return '$_temp0';
  }

  @override
  String version(String version) {
    return '版本 $version';
  }

  @override
  String get appDescription => '使用 Flutter 构建的精美 RSS 阅读器';

  @override
  String get links => '链接';

  @override
  String get privacyPolicy => '隐私政策';

  @override
  String get termsOfService => '服务条款';

  @override
  String get sourceCode => '源代码';

  @override
  String get viewOnGithub => '在 GitHub 上查看';

  @override
  String get acknowledgments => '致谢';

  @override
  String get flutter => 'Flutter';

  @override
  String get flutterDesc => 'Google 出品的 UI 框架';

  @override
  String get riverpod => 'Riverpod';

  @override
  String get riverpodDesc => '状态管理';

  @override
  String get isar => 'Isar';

  @override
  String get isarDesc => '本地数据库';

  @override
  String get drift => 'Drift';

  @override
  String get driftDesc => '响应式 SQLite 数据库';

  @override
  String get openSourceLicenses => '开源许可证';

  @override
  String get madeWithFlutter => '使用 Flutter 用 ❤ 制作';

  @override
  String get home => '首页';

  @override
  String get all => '全部';

  @override
  String get articles => '文章';

  @override
  String get podcasts => '播客';

  @override
  String get videos => '视频';

  @override
  String get feeds => '订阅源';

  @override
  String get tags => '标签';

  @override
  String get newFolder => '新建文件夹';

  @override
  String get newTag => '新建标签';

  @override
  String get newFilter => '新建过滤器';

  @override
  String get filters => '过滤器';

  @override
  String get pinned => '置顶';

  @override
  String get pinToHome => '置顶到首页';

  @override
  String get unpin => '取消置顶';

  @override
  String get hideHomeCounts => '隐藏首页计数';

  @override
  String get showHomeCounts => '显示首页计数';

  @override
  String get homeSaveFailed => '首页布局保存失败';

  @override
  String get addFeed => '添加订阅';

  @override
  String get enterFeedUrl => '输入订阅源或网站 URL';

  @override
  String get searching => '搜索中...';

  @override
  String foundFeeds(int count) {
    return '找到 $count 个订阅源：';
  }

  @override
  String get pleaseEnterUrl => '请输入 URL';

  @override
  String get noFeedsFound => '未在此 URL 找到订阅源';

  @override
  String errorDiscoveringFeeds(String error) {
    return '发现订阅源时出错：$error';
  }

  @override
  String get discoverFeeds => '发现订阅源';

  @override
  String feedItemsInfo(int count, String type) {
    return '$count 条内容 · $type';
  }

  @override
  String get later => '稍后阅读';

  @override
  String get bookmark => '书签';

  @override
  String get favorite => '收藏';

  @override
  String get share => '分享';

  @override
  String get browser => '浏览器';

  @override
  String get browserSlowLoading => '网页加载时间较长';

  @override
  String get browserPageLoadFailed => '网页加载失败';

  @override
  String get openInExternalBrowser => '用外部浏览器打开';

  @override
  String get browserExternalOpenFailed => '无法打开外部浏览器';

  @override
  String get search => '搜索';

  @override
  String get highlightText => '划线';

  @override
  String get transcript => '逐字稿';

  @override
  String get noTranscript => '暂时无法读取逐字稿';

  @override
  String get addTimestamp => '记录时间戳';

  @override
  String get privateNote => '私人笔记';

  @override
  String get privateNotes => '私人笔记';

  @override
  String get editPrivateNote => '编辑笔记';

  @override
  String get removePrivateNote => '删除这条笔记？原划线或播客时间戳及标签会保留。';

  @override
  String get noPrivateNotes => '还没有私人笔记。长按文章正文选中文字，或在播客播放页点书签，就能添加笔记。';

  @override
  String exportNotes(int count) {
    return '导出 $count 条';
  }

  @override
  String get editExcerpt => '编辑摘录';

  @override
  String get excerptLabels => '标签（逗号分隔）';

  @override
  String get exportMarkdown => '导出当前结果为 Markdown';

  @override
  String get excerptUnavailable => '原内容已失效，摘录和笔记已保留。';

  @override
  String get myExcerpts => '我的摘录';

  @override
  String get removeExcerpt => '删除这条摘录和笔记？原文不会改变。';

  @override
  String get findInArticle => '文内查找';

  @override
  String get previousHit => '上一处';

  @override
  String get nextHit => '下一处';

  @override
  String get noArticleHit => '当前正文中未找到匹配内容';

  @override
  String get searchArticles => '搜索文章...';

  @override
  String get searchYourArticles => '搜索您的文章';

  @override
  String get searchByTitleContentAuthor => '按标题、摘要或已保存的正文搜索。';

  @override
  String sourceCount(int count) {
    return '$count 个来源';
  }

  @override
  String get smartLists => '智能列表';

  @override
  String get manageSmartLists => '管理智能列表';

  @override
  String get deepReads => '深度阅读';

  @override
  String get resumeList => '继续读听';

  @override
  String get commuteList => '通勤播客';

  @override
  String get weekendList => '周末长文';

  @override
  String get recentFavorites => '最近 7 天收藏';

  @override
  String get saveSearch => '保存搜索';

  @override
  String get thisWeek => '本周';

  @override
  String get searchScope => '搜索范围';

  @override
  String get searchTitle => '标题';

  @override
  String get searchSummary => '摘要';

  @override
  String get searchContent => '已保存的正文';

  @override
  String get searchFolder => '文件夹';

  @override
  String get searchDates => '发布时间';

  @override
  String get searchFilters => '搜索筛选';

  @override
  String get noResultsFound => '未找到结果';

  @override
  String get tryDifferentKeywords => '尝试不同的关键词。';

  @override
  String searchError(String error) {
    return '搜索错误：$error';
  }

  @override
  String get unknownEpisode => '未知节目';

  @override
  String get nowPlaying => '正在播放';

  @override
  String get noEpisodePlaying => '没有正在播放的节目';

  @override
  String get chapters => '章节';

  @override
  String get video => '视频';

  @override
  String get failedToPlayVideo => '视频播放失败';

  @override
  String get unableToPlayVideo => '无法播放视频';

  @override
  String get loadingVideo => '加载视频中...';

  @override
  String get editFilter => '编辑过滤器';

  @override
  String get newFilterTitle => '新建过滤器';

  @override
  String get save => '保存';

  @override
  String get name => '名称';

  @override
  String get filterName => '过滤器名称';

  @override
  String get includeKeywords => '包含关键词';

  @override
  String get includeKeywordsDesc => '内容必须包含以下至少一个关键词。';

  @override
  String get excludeKeywords => '排除关键词';

  @override
  String get excludeKeywordsDesc => '包含以下任一关键词的内容将被过滤。';

  @override
  String get contentTypes => '内容类型';

  @override
  String get contentTypesDesc => '留空则包含所有内容类型。';

  @override
  String get feedTypes => '订阅源类型';

  @override
  String get feedTypesDesc => '留空则包含所有订阅源类型。';

  @override
  String get options => '选项';

  @override
  String get matchWholeWords => '全词匹配';

  @override
  String get matchWholeWordsDesc => '仅匹配完整单词，不匹配部分内容。';

  @override
  String get addKeyword => '添加关键词...';

  @override
  String get article => '文章';

  @override
  String get audio => '音频';

  @override
  String get image => '图片';

  @override
  String get blog => '博客';

  @override
  String get podcast => '播客';

  @override
  String get mixed => '混合';

  @override
  String get deleteFilter => '删除过滤器';

  @override
  String deleteFilterConfirm(String name) {
    return '确定要删除\"$name\"吗？';
  }

  @override
  String get delete => '删除';

  @override
  String get pleaseEnterFilterName => '请输入过滤器名称。';

  @override
  String failedToSaveFilter(String error) {
    return '保存过滤器失败：$error';
  }

  @override
  String get ok => '确定';

  @override
  String get somethingWentWrong => '出了点问题';

  @override
  String get tryAgain => '重试';

  @override
  String get noInternetConnection => '无网络连接';

  @override
  String get checkYourConnection => '请检查网络连接后重试';

  @override
  String get failedToLoadFeed => '加载订阅源失败';

  @override
  String get failedToParseContent => '解析内容失败';

  @override
  String get feedFormatNotSupported => '该订阅源格式可能不受支持';

  @override
  String get retry => '重试';

  @override
  String get noArticlesYet => '暂无文章';

  @override
  String get pullDownToRefresh => '下拉刷新或添加新的订阅源';

  @override
  String get noFeedsYet => '暂无订阅源';

  @override
  String get addFeedToGetStarted => '添加您的第一个 RSS 订阅源以开始使用';

  @override
  String get noTaggedItems => '暂无标记的内容';

  @override
  String get tagArticlesToFindHere => '标记文章后可在此处找到';

  @override
  String get feedSettings => '订阅源设置';

  @override
  String get defaultViewer => '默认查看器';

  @override
  String get articleViewer => '文章';

  @override
  String get readerView => '阅读视图';

  @override
  String get readerSuggestion => '这个订阅源经常只提供摘要。开启自动阅读视图后，打开文章时会向原站请求全文。';

  @override
  String get enableReader => '为此源开启';

  @override
  String get ignoreReader => '不再提示';

  @override
  String get autoReaderView => '自动阅读视图';

  @override
  String get moveTo => '移动到文件夹';

  @override
  String get noFolder => '无文件夹';

  @override
  String get unsubscribe => '取消订阅';

  @override
  String unsubscribeConfirm(String name) {
    return '确定要取消订阅\"$name\"吗？该订阅源的所有文章将被删除。';
  }

  @override
  String get rename => '重命名';

  @override
  String get create => '创建';

  @override
  String get folderName => '文件夹名称';

  @override
  String get tagName => '标签名称';

  @override
  String get renameFolder => '重命名文件夹';

  @override
  String get deleteFolder => '删除文件夹';

  @override
  String deleteFolderConfirm(String name) {
    return '删除\"$name\"？该文件夹中的订阅源将移至根目录。';
  }

  @override
  String get renameTag => '重命名标签';

  @override
  String get deleteTag => '删除标签';

  @override
  String deleteTagConfirm(String name) {
    return '删除\"$name\"？所有标签关联将被移除。';
  }

  @override
  String get refreshFeed => '刷新';

  @override
  String get accounts => '账户';

  @override
  String get syncAccounts => '同步账户';

  @override
  String get syncAccountsDesc => '管理同步服务账户';

  @override
  String get addAccount => '添加账户';

  @override
  String get noSyncAccounts => '未配置同步账户';

  @override
  String get timelineSettingsTitle => '时间线';

  @override
  String get sortOrderSection => '排序方式';

  @override
  String get behaviorSection => '行为';

  @override
  String get contentExpirySection => '内容过期';

  @override
  String get groupByFeed => '按订阅源分组';

  @override
  String get groupByFeedDesc => '按来源订阅源对文章进行分组';

  @override
  String get showFolderIcons => '显示文件夹图标';

  @override
  String get showFolderIconsDesc => '在文件夹名称前显示图标';

  @override
  String get podcastPlayback => '播客播放';

  @override
  String get playbackSpeedDefault => '默认播放速度';

  @override
  String get skipForward => '快进';

  @override
  String get skipBackward => '快退';

  @override
  String get contentExpiryHint => '超过所选时间段的文章将从时间线中隐藏。仍可通过搜索找到。';

  @override
  String get oneWeek => '1 周';

  @override
  String get twoWeeks => '2 周';

  @override
  String get oneMonth => '1 个月';

  @override
  String get threeMonths => '3 个月';

  @override
  String get sixMonths => '6 个月';

  @override
  String get failedToLoadSettings => '加载设置失败';

  @override
  String get deleteAccount => '删除账户';

  @override
  String deleteAccountConfirm(String serviceName, String detail) {
    return '确定要删除 $serviceName 账户（$detail）吗？此操作无法撤销。';
  }

  @override
  String get active => '活跃';

  @override
  String lastSynced(String time) {
    return '上次同步：$time';
  }

  @override
  String get neverSynced => '从未同步';

  @override
  String get thirdPartyServices => '第三方服务';

  @override
  String get selfHostedServices => '自建服务';

  @override
  String get feedbinDesc => '邮箱和密码';

  @override
  String get feedlyDesc => '使用您的账户登录';

  @override
  String get inoreaderDesc => '使用您的账户登录';

  @override
  String get freshRssDesc => '服务器地址、用户名和密码';

  @override
  String get readerDesc => 'Miniflux 等服务的 Google Reader API';

  @override
  String get readerFolderHint => '移入第一条订阅后，分组会同步到服务器。';

  @override
  String signInWith(String service) {
    return '使用 $service 登录';
  }

  @override
  String signInDesc(String service) {
    return '登录您的 $service 账户以同步订阅和阅读进度。';
  }

  @override
  String get serverUrl => '服务器地址';

  @override
  String get serverUrlHint => 'https://reader.example.com';

  @override
  String get username => '用户名';

  @override
  String get email => '邮箱';

  @override
  String get password => '密码';

  @override
  String get signIn => '登录';

  @override
  String get fieldRequired => '此项为必填';

  @override
  String get invalidServerUrl => '请输入以 http:// 或 https:// 开头的有效地址';

  @override
  String oauthNotConfigured(String service) {
    return '$service 的 OAuth 登录尚未配置，请使用支持用户名和密码登录的服务。';
  }

  @override
  String get comingSoon => '即将推出';

  @override
  String get editAccount => '编辑账户';

  @override
  String get saveChanges => '保存更改';

  @override
  String get accountUpdated => '账户更新成功';

  @override
  String get verifyingCredentials => '正在验证凭证…';

  @override
  String get loginSuccess => '已登录，正在同步订阅…';

  @override
  String get accountVerificationFailed => '无法登录，请检查网络连接和账户信息。';

  @override
  String get syncSubscriptions => '正在同步订阅和文章…';

  @override
  String syncProcessed(int processed, int total) {
    return '已处理 $processed / $total 条';
  }

  @override
  String get syncCanLeave => '可以返回首页，同步会继续。';

  @override
  String get firstSyncFailed => '账户已保存，首次同步未完成。请点刷新重试。';

  @override
  String get authenticationFailed => '验证失败，请检查您的凭证。';

  @override
  String get star => '收藏';

  @override
  String get unstar => '取消收藏';

  @override
  String get markRead => '标为已读';

  @override
  String get markUnread => '标为未读';

  @override
  String get markAllAsRead => '全部标为已读';

  @override
  String get historyCleanup => '历史文章';

  @override
  String get cleanupNow => '清理历史文章';

  @override
  String get allTime => '全部时间';

  @override
  String get includeUnread => '同时清理未读文章';

  @override
  String get compactAfterCleanup => '清理后压缩数据库';

  @override
  String get historyProtection =>
      '默认只清理已读文章，可选择时间范围和是否包含未读。保留收藏、标签、笔记与划线、稍后阅读、阅读进度、音视频和朗读队列；有待同步操作时跳过。';

  @override
  String get autoRetention => '自动保留期限';

  @override
  String get retentionHint => '启动时仅清理当前账户中符合条件的已读文章。';

  @override
  String get keepForever => '永久保留';

  @override
  String retentionConfirm(int days) {
    return '以后启动时，自动清理超过 $days 天的已读文章及对应阅读历史。';
  }

  @override
  String pruneCount(int count) {
    return '将清理本机 $count 篇文章及其阅读历史。';
  }

  @override
  String get localRetentionWarning => '本地 RSS 可能不再提供这些文章。操作无法撤销。';

  @override
  String get serverRetentionWarning => '仅删除本机副本，服务端内容保留。';

  @override
  String prunedCount(int count) {
    return '已清理 $count 篇文章';
  }

  @override
  String get noOldArticles => '没有可清理的文章，或仍有待同步操作';

  @override
  String get pruneFailed => '历史文章清理失败，请稍后重试';

  @override
  String get syncMaintenance => '同步维护';

  @override
  String get rebuildReader => '重建本地同步数据';

  @override
  String get rebuildReaderHint =>
      '先提交本账户待同步的操作，再重新获取订阅、分组、最近 1,000 条内容以及未读和收藏。保留笔记、进度和设置。请在联网时使用。';

  @override
  String get rebuildDone => '本地同步数据已重建';

  @override
  String get rebuildFailed => '重建未完成。请检查连接、待同步操作和已退订节目的本地记录。';

  @override
  String get syncing => '同步中…';

  @override
  String get syncNow => '立即同步';

  @override
  String get logout => '退出登录';

  @override
  String logoutConfirm(String serviceName) {
    return '确定要退出 $serviceName 吗？';
  }

  @override
  String get syncStatus => '同步状态';

  @override
  String get syncIdle => '空闲';

  @override
  String get syncError => '同步出错';

  @override
  String get sync => '同步';

  @override
  String get scrollToTop => '滚动到顶部';

  @override
  String get showReadArticles => '显示已读文章';

  @override
  String get loadingMore => '加载更多…';

  @override
  String get failedToLoadArticles => '加载文章失败';

  @override
  String get failedToLoadArticle => '加载文章失败';

  @override
  String get timelineAll => '全部';

  @override
  String get timelineArticles => '文章';

  @override
  String get timelineFeed => '订阅源';

  @override
  String get timelineFolder => '文件夹';

  @override
  String get timelineTag => '标签';

  @override
  String get timelineFilter => '过滤器';

  @override
  String get refreshComplete => '刷新完成';

  @override
  String get refreshFailed => '刷新失败';

  @override
  String opmlImportSuccess(int count) {
    return '已导入 $count 个订阅';
  }

  @override
  String get opmlImportFailed => '导入失败';

  @override
  String get opmlExportFailed => '导出失败';

  @override
  String get notifications => '通知';

  @override
  String get notificationsDesc => '有新文章时发送通知';

  @override
  String timelineUpdates(int count) {
    return '有 $count 条更新';
  }

  @override
  String get keepPosition => '留在原位置';

  @override
  String get jumpToLatest => '跳到最新条目';

  @override
  String get last24Hours => '最近 24 小时';

  @override
  String get readingHistory => '阅读历史';

  @override
  String get noReadingHistory => '还没有阅读记录';

  @override
  String get clearReadingHistory => '清空阅读历史';

  @override
  String get clearHistoryConfirm => '清空当前账户的阅读历史？已读、收藏和阅读进度将保留。';

  @override
  String get readAbove => '上方标为已读';

  @override
  String get readBelow => '下方标为已读';

  @override
  String confirmReadRange(String title, int count) {
    return '以「$title」为界，将 $count 篇未读内容标为已读，不含当前条目。';
  }

  @override
  String get collapsePlayer => '收起播放器';

  @override
  String get pauseEpisode => '暂停播放';

  @override
  String get stopEpisode => '停止播放';

  @override
  String get showSettings => '节目设置';

  @override
  String get showSpeed => '节目倍速';

  @override
  String get showDefault => '跟随全局';

  @override
  String get skipIntro => '跳过片头';

  @override
  String get skipOutro => '跳过片尾';

  @override
  String get resumeRewind => '续播回退';

  @override
  String get autoQueue => '新单集自动加入队尾';

  @override
  String get showSaveFailed => '无法更新节目设置';

  @override
  String get sleepTimer => '睡眠定时';

  @override
  String get sleepChapter => '本章结束';

  @override
  String get sleepEpisode => '本集结束';

  @override
  String get sleepCancel => '取消定时';

  @override
  String get episodeQueue => '播放队列';

  @override
  String get playNext => '下一集播放';

  @override
  String get playLast => '添加到末尾';

  @override
  String get queueEmpty => '没有待播单集';

  @override
  String get clearQueue => '清空待播';

  @override
  String get clearQueueConfirm => '清空待播列表？当前单集将继续播放。';

  @override
  String get removeQueued => '移出队列';

  @override
  String get reorderEpisode => '拖动排序';

  @override
  String get queueFailed => '无法更新播放队列';

  @override
  String get queued => '已加入播放队列';

  @override
  String get playedEpisode => '已听完';

  @override
  String get autoDownload => 'Wi-Fi 自动下载';

  @override
  String keepLatest(int count) {
    return '最近 $count 集';
  }

  @override
  String get skipSilence => '跳过静音';

  @override
  String get enhanceVoice => '人声增强';

  @override
  String get levelVolume => '音量均衡';

  @override
  String get cleanPlayed => '听完后清理自动下载';

  @override
  String get keepDownload => '保留此下载';

  @override
  String get offlineAvailable => '离线可用';

  @override
  String get downloadEpisode => '下载单集';

  @override
  String get pauseDownload => '暂停下载';

  @override
  String get resumeDownload => '继续下载';

  @override
  String get cancelDownload => '取消下载';

  @override
  String get deleteDownload => '删除下载';

  @override
  String get downloadFailed => '下载失败，点按重试';

  @override
  String get storageFull => '存储空间不足，请释放空间后重试';

  @override
  String get playEpisode => '播放单集';

  @override
  String episodeRemaining(String time) {
    return '剩余 $time';
  }

  @override
  String get resumeListening => '继续收听';

  @override
  String get resumeReading => '继续阅读';

  @override
  String get dismissListening => '关闭本集';

  @override
  String get dismissReading => '关闭本篇';

  @override
  String get listeningList => '续听列表';

  @override
  String get readingList => '续读列表';

  @override
  String get dismissAllResume => '全部关闭';

  @override
  String get shortReads => '5 分钟内';

  @override
  String get longReads => '15 分钟以上';

  @override
  String get anyReadLength => '不限阅读时长';

  @override
  String get unread => '未读';

  @override
  String get moreActions => '更多操作';

  @override
  String get onlyUnreadFeeds => '仅显示有未读的订阅';

  @override
  String get showAllFeeds => '显示全部订阅';

  @override
  String get noUnreadFeeds => '订阅都已读完';

  @override
  String get noUnreadArticles => '暂无未读文章';

  @override
  String get expandFolder => '展开文件夹';

  @override
  String get collapseFolder => '折叠文件夹';

  @override
  String get nextArticle => '下一篇';

  @override
  String get endOfTimeline => '已到达时间线末尾';

  @override
  String get openOriginal => '打开原文';

  @override
  String get markingAsRead => '正在标为已读…';

  @override
  String get markedAsRead => '已标为已读';

  @override
  String markAsReadInTimeline(String title) {
    return '将「$title」中的文章全部标为已读？';
  }

  @override
  String get nextArticleFailed => '无法打开下一篇文章';

  @override
  String get markReadFailed => '无法将文章标为已读';

  @override
  String readingMinutes(int minutes) {
    return '阅读约 $minutes 分钟';
  }

  @override
  String get playMedia => '播放媒体';

  @override
  String get readSyncPending => '已标为已读，待同步';

  @override
  String get narrationStartNotFound => '无法从当前位置开始朗读，请选择正文句子';
}
