// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Reeder';

  @override
  String get loading => 'Loading...';

  @override
  String get error => 'Error';

  @override
  String errorWithMessage(String message) {
    return 'Error: $message';
  }

  @override
  String get settings => 'Settings';

  @override
  String get appearanceAndReading => 'Appearance & Reading';

  @override
  String get accountsAndData => 'Accounts & Data';

  @override
  String get resetSettingsMessage =>
      'Restore default preferences? Your accounts, subscriptions and articles will be kept.';

  @override
  String get dataCleared => 'Local data cleared';

  @override
  String get appearance => 'Appearance';

  @override
  String get theme => 'Theme';

  @override
  String get compactMode => 'Compact Mode';

  @override
  String get compactModeDesc => 'Show articles without thumbnails';

  @override
  String get showThumbnails => 'Show Thumbnails';

  @override
  String get showFeedIcons => 'Show Feed Icons';

  @override
  String get bilingual => 'Bilingual reading';

  @override
  String get translationConsent =>
      'Enter a trusted LibreTranslate-compatible endpoint. With your consent, this article’s paragraphs will be sent to that service without notes or account details. Closing stops further requests. Sent text cannot be recalled.';

  @override
  String get translateNow => 'Agree and translate';

  @override
  String get translationFailed =>
      'Translation incomplete. You can keep reading the original.';

  @override
  String get readingTools => 'Tools';

  @override
  String get readingLayout => 'Reading layout';

  @override
  String get layoutPresets => 'News|Comfort|Book';

  @override
  String get layoutPapers => 'Follow app|White|Warm|Green|Gray|Night|OLED';

  @override
  String get layoutGap => 'Paragraph gap';

  @override
  String get layoutMargin => 'Side margins';

  @override
  String get layoutWidth => 'Maximum width';

  @override
  String get layoutSpacing => 'Letter spacing';

  @override
  String get layoutMore => 'More layout options';

  @override
  String get layoutBold => 'Bold body text';

  @override
  String get layoutIndent => 'Indent Chinese paragraphs';

  @override
  String get layoutJustify => 'Justify Chinese paragraphs';

  @override
  String get layoutSerif => 'Serif font';

  @override
  String get layoutCover => 'Show feed cover after introduction';

  @override
  String get layoutProgress => 'Hide|Bar|Time & %';

  @override
  String get layoutReset => 'Reset this preset';

  @override
  String get layoutDone => 'Done';

  @override
  String get layoutFailed => 'Could not save reading layout';

  @override
  String get copyCode => 'Copy code';

  @override
  String get codeCopied => 'Code copied';

  @override
  String layoutTime(int minutes) {
    return 'About $minutes min left';
  }

  @override
  String get readAloud => 'Read aloud';

  @override
  String get stopReading => 'Stop reading';

  @override
  String get pauseNarration => 'Pause narration';

  @override
  String get resumeNarration => 'Resume narration';

  @override
  String get previousParagraph => 'Previous paragraph';

  @override
  String get nextParagraph => 'Next paragraph';

  @override
  String get narrationSpeed => 'Reading speed';

  @override
  String get returnToNarration => 'Back to narration';

  @override
  String get mandarinVoice => 'Mandarin';

  @override
  String get chooseVoice => 'Choose a voice';

  @override
  String get voiceEngine => 'Speech engine';

  @override
  String get voiceLanguage => 'Language';

  @override
  String get chineseVoice => 'Chinese';

  @override
  String get cantoneseVoice => 'Cantonese';

  @override
  String get filterVoices => 'Search voices';

  @override
  String get femaleVoice => 'Female';

  @override
  String get maleVoice => 'Male';

  @override
  String get voiceFavorites => 'Favorites';

  @override
  String get previewVoice => 'Preview';

  @override
  String get stopPreview => 'Stop preview';

  @override
  String get onlineVoices => 'Online voices (experimental)';

  @override
  String get voiceConsent =>
      'Edge TTS sends the current sentence and up to 5 more to Microsoft. Previews use a fixed sample. Private notes and account details are excluded. Played audio is cached on this device and can be cleared in storage settings. If Edge is unavailable, Reeder uses system voices. No paid services are used.';

  @override
  String get enableOnline => 'Enable online voices';

  @override
  String get offlineOnly => 'Use system voices only';

  @override
  String get speechFallback =>
      'This voice is unavailable. Switched to a backup voice.';

  @override
  String get voiceLoadFailed => 'Could not load online voices';

  @override
  String get previewFailed => 'Preview failed. Try another voice.';

  @override
  String get voiceSaveFailed =>
      'Could not save voice settings. Please try again.';

  @override
  String get voiceSelectionHint =>
      'Choose separate voices for Chinese and English.';

  @override
  String get voiceSampleZh => '你好，欢迎使用朗读功能。选一个喜欢的声音，享受阅读时光。';

  @override
  String get voiceSampleEn =>
      'Welcome to Reeder. Choose a voice you like and enjoy your reading.';

  @override
  String get englishVoice => 'English';

  @override
  String get mandarinUnavailable =>
      'Mandarin voice unavailable. Download a Simplified Chinese voice in system settings.';

  @override
  String get voiceUnavailable => 'Cannot read aloud. Check system voices.';

  @override
  String get readFromHere => 'Read from here';

  @override
  String get articleOutline => 'Article outline';

  @override
  String get close => 'Close';

  @override
  String get readingStats => 'Reading stats';

  @override
  String get autoScroll => 'Auto-scroll';

  @override
  String get slowerScroll => 'Scroll slower';

  @override
  String get fasterScroll => 'Scroll faster';

  @override
  String get pauseScroll => 'Pause scrolling';

  @override
  String get resumeScroll => 'Resume scrolling';

  @override
  String get stopScroll => 'Stop auto-scroll';

  @override
  String get scrollEnd => 'End of article';

  @override
  String get statsWeek => 'Week';

  @override
  String get statsMonth => 'Month';

  @override
  String get statsYear => 'Year';

  @override
  String get statsPrevious => 'Previous period';

  @override
  String get statsNext => 'Next period';

  @override
  String statsAverage(Object time) {
    return 'Daily avg. $time';
  }

  @override
  String statsActiveDays(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count reading days',
      one: '1 reading day',
    );
    return '$_temp0';
  }

  @override
  String get statsActivity => 'Reading calendar';

  @override
  String get statsLess => 'Less';

  @override
  String get statsMore => 'More';

  @override
  String statsHours(Object hours, Object minutes) {
    return '$hours hr $minutes min';
  }

  @override
  String statsMinutes(Object minutes) {
    return '$minutes min';
  }

  @override
  String statsSeconds(Object seconds) {
    return '$seconds sec';
  }

  @override
  String get statsHint =>
      'Time spent viewing articles in the foreground on this account, including auto-scroll. See Reading & listening for podcasts.';

  @override
  String get usageStats => 'Reading & listening';

  @override
  String get byDay => 'Day';

  @override
  String get byWeek => 'Week';

  @override
  String get listening => 'Listening';

  @override
  String get clearUsageHint =>
      'Clear this account’s statistics? History, favorites and progress will stay.';

  @override
  String get reading => 'Reading';

  @override
  String get fontSizeAndLineHeight => 'Font Size & Line Height';

  @override
  String get fontSizeAndLineHeightDesc => 'Customize reading experience';

  @override
  String get bionicReading => 'Bionic Reading';

  @override
  String get bionicReadingDesc =>
      'Bold the beginning of words for faster reading';

  @override
  String get exitFullscreen => 'Exit fullscreen';

  @override
  String get fullscreenReading => 'Fullscreen Reading';

  @override
  String get fullscreenReadingDesc =>
      'Open articles in a distraction-free fullscreen view by default';

  @override
  String get markAsReadOnScroll => 'Mark as Read on Scroll';

  @override
  String get markAsReadOnScrollDesc =>
      'Automatically mark articles as read when scrolled past';

  @override
  String get swipeActions => 'Swipe actions';

  @override
  String get swipeLeftAction => 'Swipe left';

  @override
  String get swipeRightAction => 'Swipe right';

  @override
  String get swipeLeftLongAction => 'Long swipe left';

  @override
  String get swipeRightLongAction => 'Long swipe right';

  @override
  String get swipeActionNone => 'Off';

  @override
  String get swipeActionRead => 'Toggle read state';

  @override
  String get swipeActionStar => 'Toggle favorite';

  @override
  String get swipeActionLater => 'Read later';

  @override
  String get swipeActionDone => 'Swipe action completed';

  @override
  String get undo => 'Undo';

  @override
  String get saveOffline => 'Save offline';

  @override
  String get offlineRetryImages => 'Retry missing images';

  @override
  String get offlinePartial => 'Text saved. Some images are missing.';

  @override
  String get offlineTextOnly => 'Text saved offline';

  @override
  String get offlineImagesDisabled => 'Text saved. Image caching is off.';

  @override
  String get offlineSaveFailed => 'Couldn’t save article offline';

  @override
  String get addNarrationQueue => 'Add to narration queue';

  @override
  String get narrationQueue => 'Narration queue';

  @override
  String get narrationQueueEmpty => 'Narration queue is empty';

  @override
  String get clearNarrationQueue => 'Clear narration queue';

  @override
  String get reportCompleted => 'Completed articles';

  @override
  String get reportCompletionRate => 'Completion rate';

  @override
  String get reportWords => 'Words read';

  @override
  String get reportActiveDays => 'Consecutive reading days';

  @override
  String get reportTopFeed => 'Top source';

  @override
  String get reportFeedRanking => 'Feed ranking';

  @override
  String get reportByHour => 'Reading by time of day';

  @override
  String get hideReadArticles => 'Hide Read Articles';

  @override
  String get hideReadArticlesDesc =>
      'Remove articles from the timeline once they are read';

  @override
  String get sortOrder => 'Sort Order';

  @override
  String get newestFirst => 'Newest First';

  @override
  String get oldestFirst => 'Oldest First';

  @override
  String get timeline => 'Timeline';

  @override
  String get timelineDesc => 'Sort order, grouping, content expiry';

  @override
  String get data => 'Data';

  @override
  String get dataAndStorage => 'Data & Storage';

  @override
  String get dataAndStorageDesc => 'Cache, refresh, import/export';

  @override
  String get feedHealth => 'Feed health';

  @override
  String get feedHealthHealthy => 'Recently synced';

  @override
  String get feedHealthStale => 'Not fetched recently';

  @override
  String get feedHealthNoData => 'Not enough data';

  @override
  String get feedHealthFetched => 'Last fetched';

  @override
  String get feedHealthFailing => 'Repeated fetch failures';

  @override
  String get feedHealthLowReading => 'High volume, low read rate';

  @override
  String feedHealthFailureCount(int count) {
    return '$count consecutive failures';
  }

  @override
  String feedHealthReadRate(int percent) {
    return 'Read rate $percent%';
  }

  @override
  String get dailyReview => 'Daily review';

  @override
  String get dailyReviewEmpty => 'No new highlights or notes today';

  @override
  String get readingFocus => 'Reading ruler';

  @override
  String get shareExcerptCard => 'Share excerpt card';

  @override
  String get customFont => 'Custom font';

  @override
  String get customFontHint => 'Import a TTF or OTF font';

  @override
  String get customFontSelected => 'Custom font selected';

  @override
  String get about => 'About';

  @override
  String get aboutReeder => 'About Reeder';

  @override
  String get resetAllSettings => 'Reset All Settings';

  @override
  String get reset => 'Reset';

  @override
  String get themeLight => 'Light';

  @override
  String get themeLightDesc => 'Clean white background';

  @override
  String get themeDark => 'Dark';

  @override
  String get themeDarkDesc => 'Easy on the eyes';

  @override
  String get themeOled => 'OLED Black';

  @override
  String get themeOledDesc => 'True black for OLED displays';

  @override
  String get themeDarkLight => 'Dark Light';

  @override
  String get themeDarkLightDesc => 'Dark list, light reading view';

  @override
  String get themeSystem => 'System';

  @override
  String get themeSystemDesc => 'Follow system appearance';

  @override
  String get automatic => 'Automatic';

  @override
  String get fontSize => 'Font Size';

  @override
  String get lineHeight => 'Line Height';

  @override
  String get preview => 'Preview';

  @override
  String get previewText =>
      'The quick brown fox jumps over the lazy dog. This is a preview of how your articles will look with the current font size and line height settings. Adjust the sliders above to find your preferred reading experience.';

  @override
  String get refresh => 'Refresh';

  @override
  String get autoRefresh => 'Auto-Refresh';

  @override
  String get autoRefreshInterval => 'Auto-Refresh Interval';

  @override
  String get content => 'Content';

  @override
  String get contentExpiry => 'Content Expiry';

  @override
  String get contentExpiryDesc => 'Automatically hide old articles';

  @override
  String get wifiPrefetch => 'Preload over Wi-Fi';

  @override
  String get wifiPrefetchHint =>
      'Fetch text from original sites and cache images if enabled. Prioritize Later, favorites and pinned feeds.';

  @override
  String prefetchCount(int count) {
    return '$count articles';
  }

  @override
  String get storageUsage => 'Storage usage';

  @override
  String storageTotal(String size) {
    return 'Total $size';
  }

  @override
  String get storageScope =>
      'Images, temporary exports and the database are shared. Podcasts, preloaded text and speech audio are for this account only.';

  @override
  String get clearCache => 'Clear cache';

  @override
  String get clearCacheHint =>
      'Choose what to remove. Keep feeds, favorites, notes and progress.';

  @override
  String cacheEstimate(String size) {
    return 'About $size selected. The database can reuse text storage before space is returned to the device.';
  }

  @override
  String get cacheCleared => 'Selected items cleared';

  @override
  String get cacheEmpty => 'No cache to clear';

  @override
  String get cacheUnavailable =>
      'Some items could not be measured and were excluded.';

  @override
  String get speechStorage => 'Speech audio cache';

  @override
  String get temporaryExports => 'Temporary exports';

  @override
  String get autoEpisodes => 'Automatic downloads';

  @override
  String get manualEpisodes => 'Manual and kept downloads';

  @override
  String get removeManualEpisodes =>
      'Remove selected caches and manually downloaded or kept episodes? Downloads may not be available again. Starred, playing and downloading episodes will be kept.';

  @override
  String get cacheSelectionHint =>
      'Images and temporary exports older than a day are shared. Text, speech audio and podcasts are for this account. Starred, playing and downloading episodes are kept.';

  @override
  String get imageStorage => 'Shared image cache';

  @override
  String get articleStorage => 'Preloaded text';

  @override
  String get databaseStorage => 'Database, including preloaded text';

  @override
  String get compactDatabase => 'Compact database';

  @override
  String get clearPodcastFiles =>
      'Remove this account’s automatic downloads? Keep manual downloads, saved and starred episodes, active transfers, the current episode and listening progress. Automatic downloads may resume on Wi-Fi.';

  @override
  String get clearImageFiles =>
      'Remove cached images for all accounts on this device? They can be downloaded again. Articles and podcast downloads will stay.';

  @override
  String get clearArticleFiles =>
      'Remove this account’s preloaded text? RSS content, notes, favorites and reading positions will stay. Preloading may resume on Wi-Fi.';

  @override
  String reusableSpace(Object size) {
    return 'About $size reusable. No need to compact yet.';
  }

  @override
  String compactionRecommended(Object size) {
    return 'About $size reusable. Tap to compact.';
  }

  @override
  String get compactDatabaseHint =>
      'Clean up old articles or compact the shared database. Cleanup keeps favorites, tags, notes, later reading, progress and the narration queue by default; choose a time range and whether to include unread. Compaction only reclaims free space.';

  @override
  String get cacheImages => 'Cache Images';

  @override
  String get cacheImagesDesc => 'Save images for offline reading';

  @override
  String get cacheLimit => 'Cache Limit';

  @override
  String get cacheLimitDesc => 'Maximum disk space used by cached images';

  @override
  String get importExport => 'Import / Export';

  @override
  String get importOpml => 'Import OPML';

  @override
  String get importOpmlDesc => 'Import subscriptions from an OPML file';

  @override
  String get webDavBackup => 'WebDAV backup';

  @override
  String get webDavBackupDesc => 'Back up reading data and progress';

  @override
  String get webDavConnection => 'WebDAV connection';

  @override
  String get webDavUrl => 'WebDAV URL';

  @override
  String get webDavUsername => 'Username (optional)';

  @override
  String get webDavPassword => 'Password (optional)';

  @override
  String get webDavActions => 'Backup and restore';

  @override
  String get webDavBackupNow => 'Back up now';

  @override
  String get webDavBackupHint => 'Upload the current account and local data';

  @override
  String get webDavRestore => 'Restore backup';

  @override
  String get webDavRestoreHint => 'Replace the current account and local data';

  @override
  String get webDavRestoreConfirm =>
      'Restoring will replace the current account and local reading data. Continue?';

  @override
  String get webDavPrivacy =>
      'The backup excludes the WebDAV password, sync queue, and image/audio caches. Use HTTPS WebDAV. Article content and private notes are stored as JSON on the server.';

  @override
  String get webDavInvalidUrl => 'Enter a valid WebDAV URL';

  @override
  String get webDavDone => 'WebDAV operation completed';

  @override
  String get webDavReadingSync => 'Reading position sync';

  @override
  String get webDavReadingSyncDesc =>
      'Off by default. Requires an account with a username and HTTPS. Only article hashes, progress, view mode and timestamps are shared.';

  @override
  String get webDavReadingSyncNow => 'Merge reading positions';

  @override
  String get webDavReadingSyncHint =>
      'Two-way merge with WebDAV, keeping the newer position';

  @override
  String get incomingShareSaved => 'Saved to Later';

  @override
  String get exportOpml => 'Export OPML';

  @override
  String get exportOpmlDesc => 'Export all subscriptions as OPML 2.0';

  @override
  String get dangerZone => 'Danger Zone';

  @override
  String get clearAllData => 'Clear All Data';

  @override
  String get clearAllDataDesc =>
      'Remove accounts, content, caches and settings on this device. Keep server data.';

  @override
  String get clear => 'Clear';

  @override
  String get clearAllDataConfirmTitle => 'Clear All Data';

  @override
  String get clearAllDataConfirmMessage =>
      'This will remove accounts from this device and permanently delete local feeds, articles, tags, pins, reading progress, listening progress, play queue, podcast downloads, excerpts and notes, reading and listening statistics, reading history, unsynced changes, shared image caches, temporary exports and settings. Server data is kept. This cannot be undone.';

  @override
  String get cancel => 'Cancel';

  @override
  String get clearAll => 'Clear All';

  @override
  String get manual => 'Manual';

  @override
  String refreshIntervalMin(int minutes) {
    return '${minutes}min';
  }

  @override
  String refreshIntervalHour(int hours) {
    return '${hours}h';
  }

  @override
  String get never => 'Never';

  @override
  String dayCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days',
      one: '1 day',
    );
    return '$_temp0';
  }

  @override
  String monthCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count months',
      one: '1 month',
    );
    return '$_temp0';
  }

  @override
  String yearCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count years',
      one: '1 year',
    );
    return '$_temp0';
  }

  @override
  String version(String version) {
    return 'Version $version';
  }

  @override
  String get appDescription => 'A beautiful RSS reader built with Flutter';

  @override
  String get links => 'Links';

  @override
  String get privacyPolicy => 'Privacy Policy';

  @override
  String get termsOfService => 'Terms of Service';

  @override
  String get sourceCode => 'Source Code';

  @override
  String get viewOnGithub => 'View on GitHub';

  @override
  String get acknowledgments => 'Acknowledgments';

  @override
  String get flutter => 'Flutter';

  @override
  String get flutterDesc => 'UI framework by Google';

  @override
  String get riverpod => 'Riverpod';

  @override
  String get riverpodDesc => 'State management';

  @override
  String get isar => 'Isar';

  @override
  String get isarDesc => 'Local database';

  @override
  String get drift => 'Drift';

  @override
  String get driftDesc => 'Reactive SQLite database';

  @override
  String get openSourceLicenses => 'Open Source Licenses';

  @override
  String get madeWithFlutter => 'Made with ❤ using Flutter';

  @override
  String get home => 'Home';

  @override
  String get all => 'All';

  @override
  String get articles => 'Articles';

  @override
  String get podcasts => 'Podcasts';

  @override
  String get videos => 'Videos';

  @override
  String get feeds => 'Feeds';

  @override
  String get tags => 'Tags';

  @override
  String get newFolder => 'New Folder';

  @override
  String get newTag => 'New Tag';

  @override
  String get newFilter => 'New Filter';

  @override
  String get filters => 'Filters';

  @override
  String get pinned => 'Pinned';

  @override
  String get pinToHome => 'Pin to Home';

  @override
  String get unpin => 'Unpin';

  @override
  String get hideHomeCounts => 'Hide counts';

  @override
  String get showHomeCounts => 'Show counts';

  @override
  String get homeSaveFailed => 'Couldn’t save home layout';

  @override
  String get addFeed => 'Add Feed';

  @override
  String get enterFeedUrl => 'Enter feed or website URL';

  @override
  String get searching => 'Searching...';

  @override
  String foundFeeds(int count) {
    return 'Found $count feed(s):';
  }

  @override
  String get pleaseEnterUrl => 'Please enter a URL';

  @override
  String get noFeedsFound => 'No feeds found at this URL';

  @override
  String errorDiscoveringFeeds(String error) {
    return 'Error discovering feeds: $error';
  }

  @override
  String get discoverFeeds => 'Discover Feeds';

  @override
  String feedItemsInfo(int count, String type) {
    return '$count items · $type';
  }

  @override
  String get later => 'Later';

  @override
  String get bookmark => 'Bookmark';

  @override
  String get favorite => 'Favorite';

  @override
  String get share => 'Share';

  @override
  String get browser => 'Browser';

  @override
  String get browserSlowLoading => 'This page is taking longer to load';

  @override
  String get browserPageLoadFailed => 'Couldn\'t load the page';

  @override
  String get openInExternalBrowser => 'Open in External Browser';

  @override
  String get browserExternalOpenFailed => 'Couldn\'t open an external browser';

  @override
  String get search => 'Search';

  @override
  String get highlightText => 'Highlight';

  @override
  String get transcript => 'Transcript';

  @override
  String get noTranscript => 'Transcript unavailable';

  @override
  String get addTimestamp => 'Save timestamp';

  @override
  String get privateNote => 'Private note';

  @override
  String get privateNotes => 'Private notes';

  @override
  String get editPrivateNote => 'Edit note';

  @override
  String get removePrivateNote =>
      'Delete this note? Your highlight or podcast timestamp and tags will be kept.';

  @override
  String get noPrivateNotes =>
      'No private notes yet. Select text in an article or tap the bookmark in the podcast player to add a note.';

  @override
  String exportNotes(int count) {
    return 'Export ($count)';
  }

  @override
  String get editExcerpt => 'Edit excerpt';

  @override
  String get excerptLabels => 'Tags, separated by commas';

  @override
  String get exportMarkdown => 'Export results as Markdown';

  @override
  String get excerptUnavailable =>
      'The original is unavailable. Your excerpt and note are still here.';

  @override
  String get myExcerpts => 'My excerpts';

  @override
  String get removeExcerpt =>
      'Delete this excerpt and note? The original stays unchanged.';

  @override
  String get findInArticle => 'Find in article';

  @override
  String get previousHit => 'Previous match';

  @override
  String get nextHit => 'Next match';

  @override
  String get noArticleHit => 'No match in the current text';

  @override
  String get searchArticles => 'Search articles...';

  @override
  String get searchYourArticles => 'Search your articles';

  @override
  String get searchByTitleContentAuthor =>
      'Search titles, summaries and saved text.';

  @override
  String sourceCount(int count) {
    return '$count sources';
  }

  @override
  String get smartLists => 'Smart Lists';

  @override
  String get manageSmartLists => 'Manage smart lists';

  @override
  String get deepReads => 'Deep reading';

  @override
  String get resumeList => 'Continue reading or listening';

  @override
  String get commuteList => 'Commute podcasts';

  @override
  String get weekendList => 'Weekend reads';

  @override
  String get recentFavorites => 'Favorites from the last 7 days';

  @override
  String get saveSearch => 'Save search';

  @override
  String get thisWeek => 'This week';

  @override
  String get searchScope => 'Search in';

  @override
  String get searchTitle => 'Title';

  @override
  String get searchSummary => 'Summary';

  @override
  String get searchContent => 'Saved text';

  @override
  String get searchFolder => 'Folder';

  @override
  String get searchDates => 'Published within';

  @override
  String get searchFilters => 'Search filters';

  @override
  String get noResultsFound => 'No results found';

  @override
  String get tryDifferentKeywords => 'Try different keywords.';

  @override
  String searchError(String error) {
    return 'Search error: $error';
  }

  @override
  String get unknownEpisode => 'Unknown Episode';

  @override
  String get nowPlaying => 'Now Playing';

  @override
  String get noEpisodePlaying => 'No episode playing';

  @override
  String get chapters => 'CHAPTERS';

  @override
  String get video => 'Video';

  @override
  String get failedToPlayVideo => 'Failed to play video';

  @override
  String get unableToPlayVideo => 'Unable to play video';

  @override
  String get loadingVideo => 'Loading video...';

  @override
  String get editFilter => 'Edit Filter';

  @override
  String get newFilterTitle => 'New Filter';

  @override
  String get save => 'Save';

  @override
  String get name => 'Name';

  @override
  String get filterName => 'Filter name';

  @override
  String get includeKeywords => 'Include Keywords';

  @override
  String get includeKeywordsDesc =>
      'Items must contain at least one of these keywords.';

  @override
  String get excludeKeywords => 'Exclude Keywords';

  @override
  String get excludeKeywordsDesc =>
      'Items containing any of these keywords will be filtered out.';

  @override
  String get contentTypes => 'Content Types';

  @override
  String get contentTypesDesc => 'Leave empty to include all content types.';

  @override
  String get feedTypes => 'Feed Types';

  @override
  String get feedTypesDesc => 'Leave empty to include all feed types.';

  @override
  String get options => 'Options';

  @override
  String get matchWholeWords => 'Match Whole Words';

  @override
  String get matchWholeWordsDesc =>
      'Only match complete words, not partial matches.';

  @override
  String get addKeyword => 'Add keyword...';

  @override
  String get article => 'Article';

  @override
  String get audio => 'Audio';

  @override
  String get image => 'Image';

  @override
  String get blog => 'Blog';

  @override
  String get podcast => 'Podcast';

  @override
  String get mixed => 'Mixed';

  @override
  String get deleteFilter => 'Delete Filter';

  @override
  String deleteFilterConfirm(String name) {
    return 'Are you sure you want to delete \"$name\"?';
  }

  @override
  String get delete => 'Delete';

  @override
  String get pleaseEnterFilterName => 'Please enter a filter name.';

  @override
  String failedToSaveFilter(String error) {
    return 'Failed to save filter: $error';
  }

  @override
  String get ok => 'OK';

  @override
  String get somethingWentWrong => 'Something went wrong';

  @override
  String get tryAgain => 'Try Again';

  @override
  String get noInternetConnection => 'No internet connection';

  @override
  String get checkYourConnection => 'Check your connection and try again';

  @override
  String get failedToLoadFeed => 'Failed to load feed';

  @override
  String get failedToParseContent => 'Failed to parse content';

  @override
  String get feedFormatNotSupported => 'The feed format may not be supported';

  @override
  String get retry => 'Retry';

  @override
  String get noArticlesYet => 'No articles yet';

  @override
  String get pullDownToRefresh => 'Pull down to refresh or add a new feed';

  @override
  String get noFeedsYet => 'No feeds yet';

  @override
  String get addFeedToGetStarted => 'Add your first RSS feed to get started';

  @override
  String get noTaggedItems => 'No tagged items';

  @override
  String get tagArticlesToFindHere => 'Tag articles to find them here';

  @override
  String get feedSettings => 'Feed Settings';

  @override
  String get defaultViewer => 'DEFAULT VIEWER';

  @override
  String get articleViewer => 'Article';

  @override
  String get readerView => 'Reader View';

  @override
  String get readerSuggestion =>
      'This feed often provides only summaries. Auto Reader View requests the full article from the publisher when you open it.';

  @override
  String get enableReader => 'Enable for this feed';

  @override
  String get ignoreReader => 'Don’t suggest again';

  @override
  String get autoReaderView => 'Auto Reader View';

  @override
  String get moveTo => 'Move to Folder';

  @override
  String get noFolder => 'No Folder';

  @override
  String get unsubscribe => 'Unsubscribe';

  @override
  String unsubscribeConfirm(String name) {
    return 'Are you sure you want to unsubscribe from \"$name\"? All articles from this feed will be deleted.';
  }

  @override
  String get rename => 'Rename';

  @override
  String get create => 'Create';

  @override
  String get folderName => 'Folder name';

  @override
  String get tagName => 'Tag name';

  @override
  String get renameFolder => 'Rename Folder';

  @override
  String get deleteFolder => 'Delete Folder';

  @override
  String deleteFolderConfirm(String name) {
    return 'Delete \"$name\"? Feeds in this folder will be moved to the root level.';
  }

  @override
  String get renameTag => 'Rename Tag';

  @override
  String get deleteTag => 'Delete Tag';

  @override
  String deleteTagConfirm(String name) {
    return 'Delete \"$name\"? All tag associations will be removed.';
  }

  @override
  String get refreshFeed => 'Refresh';

  @override
  String get accounts => 'Accounts';

  @override
  String get syncAccounts => 'Sync Accounts';

  @override
  String get syncAccountsDesc => 'Manage sync service accounts';

  @override
  String get addAccount => 'Add Account';

  @override
  String get noSyncAccounts => 'No sync accounts configured';

  @override
  String get timelineSettingsTitle => 'Timeline';

  @override
  String get sortOrderSection => 'SORT ORDER';

  @override
  String get behaviorSection => 'BEHAVIOR';

  @override
  String get contentExpirySection => 'CONTENT EXPIRY';

  @override
  String get groupByFeed => 'Group by Feed';

  @override
  String get groupByFeedDesc => 'Group articles by their source feed';

  @override
  String get showFolderIcons => 'Show Folder Icons';

  @override
  String get showFolderIconsDesc => 'Draw a folder icon next to folder names';

  @override
  String get podcastPlayback => 'Podcast Playback';

  @override
  String get playbackSpeedDefault => 'Default Playback Speed';

  @override
  String get skipForward => 'Skip Forward';

  @override
  String get skipBackward => 'Skip Backward';

  @override
  String get contentExpiryHint =>
      'Articles older than the selected period will be hidden from timelines. They can still be found via search.';

  @override
  String get oneWeek => '1 Week';

  @override
  String get twoWeeks => '2 Weeks';

  @override
  String get oneMonth => '1 Month';

  @override
  String get threeMonths => '3 Months';

  @override
  String get sixMonths => '6 Months';

  @override
  String get failedToLoadSettings => 'Failed to load settings';

  @override
  String get deleteAccount => 'Delete Account';

  @override
  String deleteAccountConfirm(String serviceName, String detail) {
    return 'Are you sure you want to delete the $serviceName account ($detail)? This action cannot be undone.';
  }

  @override
  String get active => 'Active';

  @override
  String lastSynced(String time) {
    return 'Last synced: $time';
  }

  @override
  String get neverSynced => 'Never synced';

  @override
  String get thirdPartyServices => 'Third-Party Services';

  @override
  String get selfHostedServices => 'Self-Hosted Services';

  @override
  String get feedbinDesc => 'Email & password';

  @override
  String get feedlyDesc => 'Sign in with your account';

  @override
  String get inoreaderDesc => 'Sign in with your account';

  @override
  String get freshRssDesc => 'Server URL, username & password';

  @override
  String get readerDesc => 'Google Reader API for Miniflux and other services';

  @override
  String get readerFolderHint =>
      'Move a subscription into this folder to sync it to the server.';

  @override
  String signInWith(String service) {
    return 'Sign in with $service';
  }

  @override
  String signInDesc(String service) {
    return 'Sign in to your $service account to sync your subscriptions and reading progress.';
  }

  @override
  String get serverUrl => 'Server URL';

  @override
  String get serverUrlHint => 'https://reader.example.com';

  @override
  String get username => 'Username';

  @override
  String get email => 'Email';

  @override
  String get password => 'Password';

  @override
  String get signIn => 'Sign In';

  @override
  String get fieldRequired => 'This field is required';

  @override
  String get invalidServerUrl =>
      'Please enter a valid URL starting with http:// or https://';

  @override
  String oauthNotConfigured(String service) {
    return 'OAuth sign-in for $service is not yet configured. Please use a service that supports username & password login.';
  }

  @override
  String get comingSoon => 'Coming soon';

  @override
  String get editAccount => 'Edit Account';

  @override
  String get saveChanges => 'Save Changes';

  @override
  String get accountUpdated => 'Account updated successfully';

  @override
  String get verifyingCredentials => 'Verifying credentials…';

  @override
  String get loginSuccess => 'Signed in. Syncing subscriptions…';

  @override
  String get accountVerificationFailed =>
      'Couldn’t sign in. Check your connection and account details.';

  @override
  String get syncSubscriptions => 'Syncing subscriptions and articles…';

  @override
  String syncProcessed(int processed, int total) {
    return 'Processed $processed of $total items';
  }

  @override
  String get syncCanLeave => 'You can return home while sync continues.';

  @override
  String get firstSyncFailed =>
      'Account saved. Initial sync incomplete. Tap refresh to retry.';

  @override
  String get authenticationFailed =>
      'Authentication failed. Please check your credentials.';

  @override
  String get star => 'Star';

  @override
  String get unstar => 'Unstar';

  @override
  String get markRead => 'Mark Read';

  @override
  String get markUnread => 'Mark Unread';

  @override
  String get markAllAsRead => 'Mark All as Read';

  @override
  String get historyCleanup => 'Article History';

  @override
  String get cleanupNow => 'Clean Up Articles';

  @override
  String get allTime => 'All time';

  @override
  String get includeUnread => 'Include unread articles';

  @override
  String get compactAfterCleanup => 'Compact database after cleanup';

  @override
  String get historyProtection =>
      'Read articles are cleaned by default; choose a time range and whether to include unread. Keeps favorites, tags, notes and highlights, later reading, progress, media and the narration queue. Skips accounts with pending changes.';

  @override
  String get autoRetention => 'Keep Read Articles';

  @override
  String get retentionHint =>
      'At startup, remove eligible read articles for the current account only.';

  @override
  String get keepForever => 'Forever';

  @override
  String retentionConfirm(int days) {
    return 'At startup, remove eligible read articles older than $days days and their history.';
  }

  @override
  String pruneCount(int count) {
    return 'Remove $count articles and their reading history from this device?';
  }

  @override
  String get localRetentionWarning =>
      'Local RSS feeds may no longer offer these articles. This cannot be undone.';

  @override
  String get serverRetentionWarning =>
      'Only local copies are removed. Server content is kept.';

  @override
  String prunedCount(int count) {
    return 'Removed $count articles';
  }

  @override
  String get noOldArticles => 'No eligible articles or changes still pending';

  @override
  String get pruneFailed => 'Could not clean up articles. Try again later.';

  @override
  String get syncMaintenance => 'Sync Maintenance';

  @override
  String get rebuildReader => 'Rebuild Local Sync Data';

  @override
  String get rebuildReaderHint =>
      'Send pending changes for this account, then fetch folders, feeds, the latest 1,000 items, unread items and favorites. Keeps notes, progress and settings. Requires a connection.';

  @override
  String get rebuildDone => 'Local sync data rebuilt';

  @override
  String get rebuildFailed =>
      'Rebuild incomplete. Check your connection, pending changes and local records for removed feeds.';

  @override
  String get syncing => 'Syncing...';

  @override
  String get syncNow => 'Sync Now';

  @override
  String get logout => 'Log Out';

  @override
  String logoutConfirm(String serviceName) {
    return 'Are you sure you want to log out of $serviceName?';
  }

  @override
  String get syncStatus => 'Sync Status';

  @override
  String get syncIdle => 'Idle';

  @override
  String get syncError => 'Sync Error';

  @override
  String get sync => 'Sync';

  @override
  String get scrollToTop => 'Scroll to Top';

  @override
  String get showReadArticles => 'Show Read Articles';

  @override
  String get loadingMore => 'Loading more...';

  @override
  String get failedToLoadArticles => 'Failed to load articles';

  @override
  String get failedToLoadArticle => 'Failed to load article';

  @override
  String get timelineAll => 'All';

  @override
  String get timelineArticles => 'Articles';

  @override
  String get timelineFeed => 'Feed';

  @override
  String get timelineFolder => 'Folder';

  @override
  String get timelineTag => 'Tag';

  @override
  String get timelineFilter => 'Filter';

  @override
  String get refreshComplete => 'Refresh complete';

  @override
  String get refreshFailed => 'Refresh failed';

  @override
  String opmlImportSuccess(int count) {
    return 'Imported $count feed(s)';
  }

  @override
  String get opmlImportFailed => 'Import failed';

  @override
  String get opmlExportFailed => 'Export failed';

  @override
  String get notifications => 'Notifications';

  @override
  String get notificationsDesc => 'Show notifications for new articles';

  @override
  String timelineUpdates(int count) {
    return '$count new items';
  }

  @override
  String get keepPosition => 'Stay here';

  @override
  String get jumpToLatest => 'Jump to latest';

  @override
  String get last24Hours => 'Last 24 Hours';

  @override
  String get readingHistory => 'Reading History';

  @override
  String get noReadingHistory => 'No reading history yet';

  @override
  String get clearReadingHistory => 'Clear Reading History';

  @override
  String get clearHistoryConfirm =>
      'Clear this account’s history? Read status, favorites and reading progress will be kept.';

  @override
  String get readAbove => 'Mark above as read';

  @override
  String get readBelow => 'Mark below as read';

  @override
  String confirmReadRange(String title, int count) {
    return 'Mark $count unread items as read, excluding the current item “$title”?';
  }

  @override
  String get collapsePlayer => 'Collapse player';

  @override
  String get pauseEpisode => 'Pause episode';

  @override
  String get stopEpisode => 'Stop playback';

  @override
  String get showSettings => 'Show settings';

  @override
  String get showSpeed => 'Playback speed';

  @override
  String get showDefault => 'Use global speed';

  @override
  String get skipIntro => 'Skip intro';

  @override
  String get skipOutro => 'Skip outro';

  @override
  String get resumeRewind => 'Rewind on resume';

  @override
  String get autoQueue => 'Queue new episodes automatically';

  @override
  String get showSaveFailed => 'Could not update show settings';

  @override
  String get sleepTimer => 'Sleep Timer';

  @override
  String get sleepChapter => 'End of chapter';

  @override
  String get sleepEpisode => 'End of episode';

  @override
  String get sleepCancel => 'Cancel timer';

  @override
  String get episodeQueue => 'Play Queue';

  @override
  String get playNext => 'Play next';

  @override
  String get playLast => 'Add to end';

  @override
  String get queueEmpty => 'No episodes queued';

  @override
  String get clearQueue => 'Clear queue';

  @override
  String get clearQueueConfirm =>
      'Clear the queue? The current episode will keep playing.';

  @override
  String get removeQueued => 'Remove from queue';

  @override
  String get reorderEpisode => 'Drag to reorder';

  @override
  String get queueFailed => 'Could not update the queue';

  @override
  String get queued => 'Added to queue';

  @override
  String get playedEpisode => 'Played';

  @override
  String get autoDownload => 'Auto-download on Wi-Fi';

  @override
  String keepLatest(int count) {
    return 'Latest $count episodes';
  }

  @override
  String get skipSilence => 'Skip silence';

  @override
  String get enhanceVoice => 'Enhance speech';

  @override
  String get levelVolume => 'Level volume';

  @override
  String get cleanPlayed => 'Remove auto-downloads after playback';

  @override
  String get keepDownload => 'Keep this download';

  @override
  String get offlineAvailable => 'Available offline';

  @override
  String get downloadEpisode => 'Download episode';

  @override
  String get pauseDownload => 'Pause download';

  @override
  String get resumeDownload => 'Resume download';

  @override
  String get cancelDownload => 'Cancel download';

  @override
  String get deleteDownload => 'Remove download';

  @override
  String get downloadFailed => 'Download failed. Tap to retry.';

  @override
  String get storageFull => 'Not enough space. Free up storage and retry.';

  @override
  String get playEpisode => 'Play episode';

  @override
  String episodeRemaining(String time) {
    return '$time left';
  }

  @override
  String get resumeListening => 'Continue Listening';

  @override
  String get resumeReading => 'Continue Reading';

  @override
  String get dismissListening => 'Dismiss this episode';

  @override
  String get dismissReading => 'Dismiss this article';

  @override
  String get listeningList => 'In-progress episodes';

  @override
  String get readingList => 'In-progress articles';

  @override
  String get dismissAllResume => 'Dismiss all';

  @override
  String get shortReads => '5 min or less';

  @override
  String get longReads => '15 min or more';

  @override
  String get anyReadLength => 'Any read time';

  @override
  String get unread => 'Unread';

  @override
  String get moreActions => 'More actions';

  @override
  String get onlyUnreadFeeds => 'Unread feeds only';

  @override
  String get showAllFeeds => 'Show all feeds';

  @override
  String get noUnreadFeeds => 'All subscriptions are caught up';

  @override
  String get noUnreadArticles => 'No unread articles';

  @override
  String get expandFolder => 'Expand folder';

  @override
  String get collapseFolder => 'Collapse folder';

  @override
  String get nextArticle => 'Next article';

  @override
  String get endOfTimeline => 'You’ve reached the end of this timeline';

  @override
  String get openOriginal => 'Open original';

  @override
  String get markingAsRead => 'Marking as read…';

  @override
  String get markedAsRead => 'Marked as read';

  @override
  String markAsReadInTimeline(String title) {
    return 'Mark all articles in “$title” as read?';
  }

  @override
  String get nextArticleFailed => 'Could not open the next article';

  @override
  String get markReadFailed => 'Could not mark articles as read';

  @override
  String readingMinutes(int minutes) {
    return '$minutes min read';
  }

  @override
  String get playMedia => 'Play media';

  @override
  String get readSyncPending => 'Marked as read. Sync pending.';

  @override
  String get narrationStartNotFound =>
      'Could not start narration here. Select a sentence in the article body.';
}
