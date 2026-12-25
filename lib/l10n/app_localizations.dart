import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
      : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh')
  ];

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'Reeder'**
  String get appTitle;

  /// No description provided for @loading.
  ///
  /// In en, this message translates to:
  /// **'Loading...'**
  String get loading;

  /// No description provided for @error.
  ///
  /// In en, this message translates to:
  /// **'Error'**
  String get error;

  /// No description provided for @errorWithMessage.
  ///
  /// In en, this message translates to:
  /// **'Error: {message}'**
  String errorWithMessage(String message);

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// No description provided for @appearanceAndReading.
  ///
  /// In en, this message translates to:
  /// **'Appearance & Reading'**
  String get appearanceAndReading;

  /// No description provided for @accountsAndData.
  ///
  /// In en, this message translates to:
  /// **'Accounts & Data'**
  String get accountsAndData;

  /// No description provided for @resetSettingsMessage.
  ///
  /// In en, this message translates to:
  /// **'Restore default preferences? Your accounts, subscriptions and articles will be kept.'**
  String get resetSettingsMessage;

  /// No description provided for @dataCleared.
  ///
  /// In en, this message translates to:
  /// **'Local data cleared'**
  String get dataCleared;

  /// No description provided for @appearance.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get appearance;

  /// No description provided for @theme.
  ///
  /// In en, this message translates to:
  /// **'Theme'**
  String get theme;

  /// No description provided for @compactMode.
  ///
  /// In en, this message translates to:
  /// **'Compact Mode'**
  String get compactMode;

  /// No description provided for @compactModeDesc.
  ///
  /// In en, this message translates to:
  /// **'Show articles without thumbnails'**
  String get compactModeDesc;

  /// No description provided for @showThumbnails.
  ///
  /// In en, this message translates to:
  /// **'Show Thumbnails'**
  String get showThumbnails;

  /// No description provided for @showFeedIcons.
  ///
  /// In en, this message translates to:
  /// **'Show Feed Icons'**
  String get showFeedIcons;

  /// No description provided for @bilingual.
  ///
  /// In en, this message translates to:
  /// **'Bilingual reading'**
  String get bilingual;

  /// No description provided for @translationConsent.
  ///
  /// In en, this message translates to:
  /// **'Enter a trusted LibreTranslate-compatible endpoint. With your consent, this article’s paragraphs will be sent to that service without notes or account details. Closing stops further requests. Sent text cannot be recalled.'**
  String get translationConsent;

  /// No description provided for @translateNow.
  ///
  /// In en, this message translates to:
  /// **'Agree and translate'**
  String get translateNow;

  /// No description provided for @translationFailed.
  ///
  /// In en, this message translates to:
  /// **'Translation incomplete. You can keep reading the original.'**
  String get translationFailed;

  /// No description provided for @readingTools.
  ///
  /// In en, this message translates to:
  /// **'Tools'**
  String get readingTools;

  /// No description provided for @readingLayout.
  ///
  /// In en, this message translates to:
  /// **'Reading layout'**
  String get readingLayout;

  /// No description provided for @layoutPresets.
  ///
  /// In en, this message translates to:
  /// **'News|Comfort|Book'**
  String get layoutPresets;

  /// No description provided for @layoutPapers.
  ///
  /// In en, this message translates to:
  /// **'Follow app|White|Warm|Green|Gray|Night|OLED'**
  String get layoutPapers;

  /// No description provided for @layoutGap.
  ///
  /// In en, this message translates to:
  /// **'Paragraph gap'**
  String get layoutGap;

  /// No description provided for @layoutMargin.
  ///
  /// In en, this message translates to:
  /// **'Side margins'**
  String get layoutMargin;

  /// No description provided for @layoutWidth.
  ///
  /// In en, this message translates to:
  /// **'Maximum width'**
  String get layoutWidth;

  /// No description provided for @layoutSpacing.
  ///
  /// In en, this message translates to:
  /// **'Letter spacing'**
  String get layoutSpacing;

  /// No description provided for @layoutMore.
  ///
  /// In en, this message translates to:
  /// **'More layout options'**
  String get layoutMore;

  /// No description provided for @layoutBold.
  ///
  /// In en, this message translates to:
  /// **'Bold body text'**
  String get layoutBold;

  /// No description provided for @layoutIndent.
  ///
  /// In en, this message translates to:
  /// **'Indent Chinese paragraphs'**
  String get layoutIndent;

  /// No description provided for @layoutJustify.
  ///
  /// In en, this message translates to:
  /// **'Justify Chinese paragraphs'**
  String get layoutJustify;

  /// No description provided for @layoutSerif.
  ///
  /// In en, this message translates to:
  /// **'Serif font'**
  String get layoutSerif;

  /// No description provided for @layoutCover.
  ///
  /// In en, this message translates to:
  /// **'Show feed cover after introduction'**
  String get layoutCover;

  /// No description provided for @layoutProgress.
  ///
  /// In en, this message translates to:
  /// **'Hide|Bar|Time & %'**
  String get layoutProgress;

  /// No description provided for @layoutReset.
  ///
  /// In en, this message translates to:
  /// **'Reset this preset'**
  String get layoutReset;

  /// No description provided for @layoutDone.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get layoutDone;

  /// No description provided for @layoutFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save reading layout'**
  String get layoutFailed;

  /// No description provided for @copyCode.
  ///
  /// In en, this message translates to:
  /// **'Copy code'**
  String get copyCode;

  /// No description provided for @codeCopied.
  ///
  /// In en, this message translates to:
  /// **'Code copied'**
  String get codeCopied;

  /// No description provided for @layoutTime.
  ///
  /// In en, this message translates to:
  /// **'About {minutes} min left'**
  String layoutTime(int minutes);

  /// No description provided for @readAloud.
  ///
  /// In en, this message translates to:
  /// **'Read aloud'**
  String get readAloud;

  /// No description provided for @stopReading.
  ///
  /// In en, this message translates to:
  /// **'Stop reading'**
  String get stopReading;

  /// No description provided for @pauseNarration.
  ///
  /// In en, this message translates to:
  /// **'Pause narration'**
  String get pauseNarration;

  /// No description provided for @resumeNarration.
  ///
  /// In en, this message translates to:
  /// **'Resume narration'**
  String get resumeNarration;

  /// No description provided for @previousParagraph.
  ///
  /// In en, this message translates to:
  /// **'Previous paragraph'**
  String get previousParagraph;

  /// No description provided for @nextParagraph.
  ///
  /// In en, this message translates to:
  /// **'Next paragraph'**
  String get nextParagraph;

  /// No description provided for @narrationSpeed.
  ///
  /// In en, this message translates to:
  /// **'Reading speed'**
  String get narrationSpeed;

  /// No description provided for @returnToNarration.
  ///
  /// In en, this message translates to:
  /// **'Back to narration'**
  String get returnToNarration;

  /// No description provided for @mandarinVoice.
  ///
  /// In en, this message translates to:
  /// **'Mandarin'**
  String get mandarinVoice;

  /// No description provided for @chooseVoice.
  ///
  /// In en, this message translates to:
  /// **'Choose a voice'**
  String get chooseVoice;

  /// No description provided for @voiceEngine.
  ///
  /// In en, this message translates to:
  /// **'Speech engine'**
  String get voiceEngine;

  /// No description provided for @voiceLanguage.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get voiceLanguage;

  /// No description provided for @chineseVoice.
  ///
  /// In en, this message translates to:
  /// **'Chinese'**
  String get chineseVoice;

  /// No description provided for @cantoneseVoice.
  ///
  /// In en, this message translates to:
  /// **'Cantonese'**
  String get cantoneseVoice;

  /// No description provided for @filterVoices.
  ///
  /// In en, this message translates to:
  /// **'Search voices'**
  String get filterVoices;

  /// No description provided for @femaleVoice.
  ///
  /// In en, this message translates to:
  /// **'Female'**
  String get femaleVoice;

  /// No description provided for @maleVoice.
  ///
  /// In en, this message translates to:
  /// **'Male'**
  String get maleVoice;

  /// No description provided for @voiceFavorites.
  ///
  /// In en, this message translates to:
  /// **'Favorites'**
  String get voiceFavorites;

  /// No description provided for @previewVoice.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get previewVoice;

  /// No description provided for @stopPreview.
  ///
  /// In en, this message translates to:
  /// **'Stop preview'**
  String get stopPreview;

  /// No description provided for @onlineVoices.
  ///
  /// In en, this message translates to:
  /// **'Online voices (experimental)'**
  String get onlineVoices;

  /// No description provided for @voiceConsent.
  ///
  /// In en, this message translates to:
  /// **'Edge TTS sends the current sentence and up to 5 more to Microsoft. Previews use a fixed sample. Private notes and account details are excluded. Played audio is cached on this device and can be cleared in storage settings. If Edge is unavailable, Reeder uses system voices. No paid services are used.'**
  String get voiceConsent;

  /// No description provided for @enableOnline.
  ///
  /// In en, this message translates to:
  /// **'Enable online voices'**
  String get enableOnline;

  /// No description provided for @offlineOnly.
  ///
  /// In en, this message translates to:
  /// **'Use system voices only'**
  String get offlineOnly;

  /// No description provided for @speechFallback.
  ///
  /// In en, this message translates to:
  /// **'This voice is unavailable. Switched to a backup voice.'**
  String get speechFallback;

  /// No description provided for @voiceLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load online voices'**
  String get voiceLoadFailed;

  /// No description provided for @previewFailed.
  ///
  /// In en, this message translates to:
  /// **'Preview failed. Try another voice.'**
  String get previewFailed;

  /// No description provided for @voiceSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save voice settings. Please try again.'**
  String get voiceSaveFailed;

  /// No description provided for @voiceSelectionHint.
  ///
  /// In en, this message translates to:
  /// **'Choose separate voices for Chinese and English.'**
  String get voiceSelectionHint;

  /// No description provided for @voiceSampleZh.
  ///
  /// In en, this message translates to:
  /// **'你好，欢迎使用朗读功能。选一个喜欢的声音，享受阅读时光。'**
  String get voiceSampleZh;

  /// No description provided for @voiceSampleEn.
  ///
  /// In en, this message translates to:
  /// **'Welcome to Reeder. Choose a voice you like and enjoy your reading.'**
  String get voiceSampleEn;

  /// No description provided for @englishVoice.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get englishVoice;

  /// No description provided for @mandarinUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Mandarin voice unavailable. Download a Simplified Chinese voice in system settings.'**
  String get mandarinUnavailable;

  /// No description provided for @voiceUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Cannot read aloud. Check system voices.'**
  String get voiceUnavailable;

  /// No description provided for @readFromHere.
  ///
  /// In en, this message translates to:
  /// **'Read from here'**
  String get readFromHere;

  /// No description provided for @articleOutline.
  ///
  /// In en, this message translates to:
  /// **'Article outline'**
  String get articleOutline;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @readingStats.
  ///
  /// In en, this message translates to:
  /// **'Reading stats'**
  String get readingStats;

  /// No description provided for @autoScroll.
  ///
  /// In en, this message translates to:
  /// **'Auto-scroll'**
  String get autoScroll;

  /// No description provided for @slowerScroll.
  ///
  /// In en, this message translates to:
  /// **'Scroll slower'**
  String get slowerScroll;

  /// No description provided for @fasterScroll.
  ///
  /// In en, this message translates to:
  /// **'Scroll faster'**
  String get fasterScroll;

  /// No description provided for @pauseScroll.
  ///
  /// In en, this message translates to:
  /// **'Pause scrolling'**
  String get pauseScroll;

  /// No description provided for @resumeScroll.
  ///
  /// In en, this message translates to:
  /// **'Resume scrolling'**
  String get resumeScroll;

  /// No description provided for @stopScroll.
  ///
  /// In en, this message translates to:
  /// **'Stop auto-scroll'**
  String get stopScroll;

  /// No description provided for @scrollEnd.
  ///
  /// In en, this message translates to:
  /// **'End of article'**
  String get scrollEnd;

  /// No description provided for @statsWeek.
  ///
  /// In en, this message translates to:
  /// **'Week'**
  String get statsWeek;

  /// No description provided for @statsMonth.
  ///
  /// In en, this message translates to:
  /// **'Month'**
  String get statsMonth;

  /// No description provided for @statsYear.
  ///
  /// In en, this message translates to:
  /// **'Year'**
  String get statsYear;

  /// No description provided for @statsPrevious.
  ///
  /// In en, this message translates to:
  /// **'Previous period'**
  String get statsPrevious;

  /// No description provided for @statsNext.
  ///
  /// In en, this message translates to:
  /// **'Next period'**
  String get statsNext;

  /// No description provided for @statsAverage.
  ///
  /// In en, this message translates to:
  /// **'Daily avg. {time}'**
  String statsAverage(Object time);

  /// No description provided for @statsActiveDays.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 reading day} other{{count} reading days}}'**
  String statsActiveDays(num count);

  /// No description provided for @statsActivity.
  ///
  /// In en, this message translates to:
  /// **'Reading calendar'**
  String get statsActivity;

  /// No description provided for @statsLess.
  ///
  /// In en, this message translates to:
  /// **'Less'**
  String get statsLess;

  /// No description provided for @statsMore.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get statsMore;

  /// No description provided for @statsHours.
  ///
  /// In en, this message translates to:
  /// **'{hours} hr {minutes} min'**
  String statsHours(Object hours, Object minutes);

  /// No description provided for @statsMinutes.
  ///
  /// In en, this message translates to:
  /// **'{minutes} min'**
  String statsMinutes(Object minutes);

  /// No description provided for @statsSeconds.
  ///
  /// In en, this message translates to:
  /// **'{seconds} sec'**
  String statsSeconds(Object seconds);

  /// No description provided for @statsHint.
  ///
  /// In en, this message translates to:
  /// **'Time spent viewing articles in the foreground on this account, including auto-scroll. See Reading & listening for podcasts.'**
  String get statsHint;

  /// No description provided for @usageStats.
  ///
  /// In en, this message translates to:
  /// **'Reading & listening'**
  String get usageStats;

  /// No description provided for @byDay.
  ///
  /// In en, this message translates to:
  /// **'Day'**
  String get byDay;

  /// No description provided for @byWeek.
  ///
  /// In en, this message translates to:
  /// **'Week'**
  String get byWeek;

  /// No description provided for @listening.
  ///
  /// In en, this message translates to:
  /// **'Listening'**
  String get listening;

  /// No description provided for @clearUsageHint.
  ///
  /// In en, this message translates to:
  /// **'Clear this account’s statistics? History, favorites and progress will stay.'**
  String get clearUsageHint;

  /// No description provided for @reading.
  ///
  /// In en, this message translates to:
  /// **'Reading'**
  String get reading;

  /// No description provided for @fontSizeAndLineHeight.
  ///
  /// In en, this message translates to:
  /// **'Font Size & Line Height'**
  String get fontSizeAndLineHeight;

  /// No description provided for @fontSizeAndLineHeightDesc.
  ///
  /// In en, this message translates to:
  /// **'Customize reading experience'**
  String get fontSizeAndLineHeightDesc;

  /// No description provided for @bionicReading.
  ///
  /// In en, this message translates to:
  /// **'Bionic Reading'**
  String get bionicReading;

  /// No description provided for @bionicReadingDesc.
  ///
  /// In en, this message translates to:
  /// **'Bold the beginning of words for faster reading'**
  String get bionicReadingDesc;

  /// No description provided for @exitFullscreen.
  ///
  /// In en, this message translates to:
  /// **'Exit fullscreen'**
  String get exitFullscreen;

  /// No description provided for @fullscreenReading.
  ///
  /// In en, this message translates to:
  /// **'Fullscreen Reading'**
  String get fullscreenReading;

  /// No description provided for @fullscreenReadingDesc.
  ///
  /// In en, this message translates to:
  /// **'Open articles in a distraction-free fullscreen view by default'**
  String get fullscreenReadingDesc;

  /// No description provided for @markAsReadOnScroll.
  ///
  /// In en, this message translates to:
  /// **'Mark as Read on Scroll'**
  String get markAsReadOnScroll;

  /// No description provided for @markAsReadOnScrollDesc.
  ///
  /// In en, this message translates to:
  /// **'Automatically mark articles as read when scrolled past'**
  String get markAsReadOnScrollDesc;

  /// No description provided for @swipeActions.
  ///
  /// In en, this message translates to:
  /// **'Swipe actions'**
  String get swipeActions;

  /// No description provided for @swipeLeftAction.
  ///
  /// In en, this message translates to:
  /// **'Swipe left'**
  String get swipeLeftAction;

  /// No description provided for @swipeRightAction.
  ///
  /// In en, this message translates to:
  /// **'Swipe right'**
  String get swipeRightAction;

  /// No description provided for @swipeLeftLongAction.
  ///
  /// In en, this message translates to:
  /// **'Long swipe left'**
  String get swipeLeftLongAction;

  /// No description provided for @swipeRightLongAction.
  ///
  /// In en, this message translates to:
  /// **'Long swipe right'**
  String get swipeRightLongAction;

  /// No description provided for @swipeActionNone.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get swipeActionNone;

  /// No description provided for @swipeActionRead.
  ///
  /// In en, this message translates to:
  /// **'Toggle read state'**
  String get swipeActionRead;

  /// No description provided for @swipeActionStar.
  ///
  /// In en, this message translates to:
  /// **'Toggle favorite'**
  String get swipeActionStar;

  /// No description provided for @swipeActionLater.
  ///
  /// In en, this message translates to:
  /// **'Read later'**
  String get swipeActionLater;

  /// No description provided for @swipeActionDone.
  ///
  /// In en, this message translates to:
  /// **'Swipe action completed'**
  String get swipeActionDone;

  /// No description provided for @undo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get undo;

  /// No description provided for @saveOffline.
  ///
  /// In en, this message translates to:
  /// **'Save offline'**
  String get saveOffline;

  /// No description provided for @offlineRetryImages.
  ///
  /// In en, this message translates to:
  /// **'Retry missing images'**
  String get offlineRetryImages;

  /// No description provided for @offlinePartial.
  ///
  /// In en, this message translates to:
  /// **'Text saved. Some images are missing.'**
  String get offlinePartial;

  /// No description provided for @offlineTextOnly.
  ///
  /// In en, this message translates to:
  /// **'Text saved offline'**
  String get offlineTextOnly;

  /// No description provided for @offlineImagesDisabled.
  ///
  /// In en, this message translates to:
  /// **'Text saved. Image caching is off.'**
  String get offlineImagesDisabled;

  /// No description provided for @offlineSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t save article offline'**
  String get offlineSaveFailed;

  /// No description provided for @addNarrationQueue.
  ///
  /// In en, this message translates to:
  /// **'Add to narration queue'**
  String get addNarrationQueue;

  /// No description provided for @narrationQueue.
  ///
  /// In en, this message translates to:
  /// **'Narration queue'**
  String get narrationQueue;

  /// No description provided for @narrationQueueEmpty.
  ///
  /// In en, this message translates to:
  /// **'Narration queue is empty'**
  String get narrationQueueEmpty;

  /// No description provided for @clearNarrationQueue.
  ///
  /// In en, this message translates to:
  /// **'Clear narration queue'**
  String get clearNarrationQueue;

  /// No description provided for @reportCompleted.
  ///
  /// In en, this message translates to:
  /// **'Completed articles'**
  String get reportCompleted;

  /// No description provided for @reportCompletionRate.
  ///
  /// In en, this message translates to:
  /// **'Completion rate'**
  String get reportCompletionRate;

  /// No description provided for @reportWords.
  ///
  /// In en, this message translates to:
  /// **'Words read'**
  String get reportWords;

  /// No description provided for @reportActiveDays.
  ///
  /// In en, this message translates to:
  /// **'Consecutive reading days'**
  String get reportActiveDays;

  /// No description provided for @reportTopFeed.
  ///
  /// In en, this message translates to:
  /// **'Top source'**
  String get reportTopFeed;

  /// No description provided for @reportFeedRanking.
  ///
  /// In en, this message translates to:
  /// **'Feed ranking'**
  String get reportFeedRanking;

  /// No description provided for @reportByHour.
  ///
  /// In en, this message translates to:
  /// **'Reading by time of day'**
  String get reportByHour;

  /// No description provided for @hideReadArticles.
  ///
  /// In en, this message translates to:
  /// **'Hide Read Articles'**
  String get hideReadArticles;

  /// No description provided for @hideReadArticlesDesc.
  ///
  /// In en, this message translates to:
  /// **'Remove articles from the timeline once they are read'**
  String get hideReadArticlesDesc;

  /// No description provided for @sortOrder.
  ///
  /// In en, this message translates to:
  /// **'Sort Order'**
  String get sortOrder;

  /// No description provided for @newestFirst.
  ///
  /// In en, this message translates to:
  /// **'Newest First'**
  String get newestFirst;

  /// No description provided for @oldestFirst.
  ///
  /// In en, this message translates to:
  /// **'Oldest First'**
  String get oldestFirst;

  /// No description provided for @timeline.
  ///
  /// In en, this message translates to:
  /// **'Timeline'**
  String get timeline;

  /// No description provided for @timelineDesc.
  ///
  /// In en, this message translates to:
  /// **'Sort order, grouping, content expiry'**
  String get timelineDesc;

  /// No description provided for @data.
  ///
  /// In en, this message translates to:
  /// **'Data'**
  String get data;

  /// No description provided for @dataAndStorage.
  ///
  /// In en, this message translates to:
  /// **'Data & Storage'**
  String get dataAndStorage;

  /// No description provided for @dataAndStorageDesc.
  ///
  /// In en, this message translates to:
  /// **'Cache, refresh, import/export'**
  String get dataAndStorageDesc;

  /// No description provided for @feedHealth.
  ///
  /// In en, this message translates to:
  /// **'Feed health'**
  String get feedHealth;

  /// No description provided for @feedHealthHealthy.
  ///
  /// In en, this message translates to:
  /// **'Recently synced'**
  String get feedHealthHealthy;

  /// No description provided for @feedHealthStale.
  ///
  /// In en, this message translates to:
  /// **'Not fetched recently'**
  String get feedHealthStale;

  /// No description provided for @feedHealthNoData.
  ///
  /// In en, this message translates to:
  /// **'Not enough data'**
  String get feedHealthNoData;

  /// No description provided for @feedHealthFetched.
  ///
  /// In en, this message translates to:
  /// **'Last fetched'**
  String get feedHealthFetched;

  /// No description provided for @feedHealthFailing.
  ///
  /// In en, this message translates to:
  /// **'Repeated fetch failures'**
  String get feedHealthFailing;

  /// No description provided for @feedHealthLowReading.
  ///
  /// In en, this message translates to:
  /// **'High volume, low read rate'**
  String get feedHealthLowReading;

  /// No description provided for @feedHealthFailureCount.
  ///
  /// In en, this message translates to:
  /// **'{count} consecutive failures'**
  String feedHealthFailureCount(int count);

  /// No description provided for @feedHealthReadRate.
  ///
  /// In en, this message translates to:
  /// **'Read rate {percent}%'**
  String feedHealthReadRate(int percent);

  /// No description provided for @dailyReview.
  ///
  /// In en, this message translates to:
  /// **'Daily review'**
  String get dailyReview;

  /// No description provided for @dailyReviewEmpty.
  ///
  /// In en, this message translates to:
  /// **'No new highlights or notes today'**
  String get dailyReviewEmpty;

  /// No description provided for @readingFocus.
  ///
  /// In en, this message translates to:
  /// **'Reading ruler'**
  String get readingFocus;

  /// No description provided for @shareExcerptCard.
  ///
  /// In en, this message translates to:
  /// **'Share excerpt card'**
  String get shareExcerptCard;

  /// No description provided for @customFont.
  ///
  /// In en, this message translates to:
  /// **'Custom font'**
  String get customFont;

  /// No description provided for @customFontHint.
  ///
  /// In en, this message translates to:
  /// **'Import a TTF or OTF font'**
  String get customFontHint;

  /// No description provided for @customFontSelected.
  ///
  /// In en, this message translates to:
  /// **'Custom font selected'**
  String get customFontSelected;

  /// No description provided for @about.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get about;

  /// No description provided for @aboutReeder.
  ///
  /// In en, this message translates to:
  /// **'About Reeder'**
  String get aboutReeder;

  /// No description provided for @resetAllSettings.
  ///
  /// In en, this message translates to:
  /// **'Reset All Settings'**
  String get resetAllSettings;

  /// No description provided for @reset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get reset;

  /// No description provided for @themeLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get themeLight;

  /// No description provided for @themeLightDesc.
  ///
  /// In en, this message translates to:
  /// **'Clean white background'**
  String get themeLightDesc;

  /// No description provided for @themeDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get themeDark;

  /// No description provided for @themeDarkDesc.
  ///
  /// In en, this message translates to:
  /// **'Easy on the eyes'**
  String get themeDarkDesc;

  /// No description provided for @themeOled.
  ///
  /// In en, this message translates to:
  /// **'OLED Black'**
  String get themeOled;

  /// No description provided for @themeOledDesc.
  ///
  /// In en, this message translates to:
  /// **'True black for OLED displays'**
  String get themeOledDesc;

  /// No description provided for @themeDarkLight.
  ///
  /// In en, this message translates to:
  /// **'Dark Light'**
  String get themeDarkLight;

  /// No description provided for @themeDarkLightDesc.
  ///
  /// In en, this message translates to:
  /// **'Dark list, light reading view'**
  String get themeDarkLightDesc;

  /// No description provided for @themeSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get themeSystem;

  /// No description provided for @themeSystemDesc.
  ///
  /// In en, this message translates to:
  /// **'Follow system appearance'**
  String get themeSystemDesc;

  /// No description provided for @automatic.
  ///
  /// In en, this message translates to:
  /// **'Automatic'**
  String get automatic;

  /// No description provided for @fontSize.
  ///
  /// In en, this message translates to:
  /// **'Font Size'**
  String get fontSize;

  /// No description provided for @lineHeight.
  ///
  /// In en, this message translates to:
  /// **'Line Height'**
  String get lineHeight;

  /// No description provided for @preview.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get preview;

  /// No description provided for @previewText.
  ///
  /// In en, this message translates to:
  /// **'The quick brown fox jumps over the lazy dog. This is a preview of how your articles will look with the current font size and line height settings. Adjust the sliders above to find your preferred reading experience.'**
  String get previewText;

  /// No description provided for @refresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get refresh;

  /// No description provided for @autoRefresh.
  ///
  /// In en, this message translates to:
  /// **'Auto-Refresh'**
  String get autoRefresh;

  /// No description provided for @autoRefreshInterval.
  ///
  /// In en, this message translates to:
  /// **'Auto-Refresh Interval'**
  String get autoRefreshInterval;

  /// No description provided for @content.
  ///
  /// In en, this message translates to:
  /// **'Content'**
  String get content;

  /// No description provided for @contentExpiry.
  ///
  /// In en, this message translates to:
  /// **'Content Expiry'**
  String get contentExpiry;

  /// No description provided for @contentExpiryDesc.
  ///
  /// In en, this message translates to:
  /// **'Automatically hide old articles'**
  String get contentExpiryDesc;

  /// No description provided for @wifiPrefetch.
  ///
  /// In en, this message translates to:
  /// **'Preload over Wi-Fi'**
  String get wifiPrefetch;

  /// No description provided for @wifiPrefetchHint.
  ///
  /// In en, this message translates to:
  /// **'Fetch text from original sites and cache images if enabled. Prioritize Later, favorites and pinned feeds.'**
  String get wifiPrefetchHint;

  /// No description provided for @prefetchCount.
  ///
  /// In en, this message translates to:
  /// **'{count} articles'**
  String prefetchCount(int count);

  /// No description provided for @storageUsage.
  ///
  /// In en, this message translates to:
  /// **'Storage usage'**
  String get storageUsage;

  /// No description provided for @storageTotal.
  ///
  /// In en, this message translates to:
  /// **'Total {size}'**
  String storageTotal(String size);

  /// No description provided for @storageScope.
  ///
  /// In en, this message translates to:
  /// **'Images, temporary exports and the database are shared. Podcasts, preloaded text and speech audio are for this account only.'**
  String get storageScope;

  /// No description provided for @clearCache.
  ///
  /// In en, this message translates to:
  /// **'Clear cache'**
  String get clearCache;

  /// No description provided for @clearCacheHint.
  ///
  /// In en, this message translates to:
  /// **'Choose what to remove. Keep feeds, favorites, notes and progress.'**
  String get clearCacheHint;

  /// No description provided for @cacheEstimate.
  ///
  /// In en, this message translates to:
  /// **'About {size} selected. The database can reuse text storage before space is returned to the device.'**
  String cacheEstimate(String size);

  /// No description provided for @cacheCleared.
  ///
  /// In en, this message translates to:
  /// **'Selected items cleared'**
  String get cacheCleared;

  /// No description provided for @cacheEmpty.
  ///
  /// In en, this message translates to:
  /// **'No cache to clear'**
  String get cacheEmpty;

  /// No description provided for @cacheUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Some items could not be measured and were excluded.'**
  String get cacheUnavailable;

  /// No description provided for @speechStorage.
  ///
  /// In en, this message translates to:
  /// **'Speech audio cache'**
  String get speechStorage;

  /// No description provided for @temporaryExports.
  ///
  /// In en, this message translates to:
  /// **'Temporary exports'**
  String get temporaryExports;

  /// No description provided for @autoEpisodes.
  ///
  /// In en, this message translates to:
  /// **'Automatic downloads'**
  String get autoEpisodes;

  /// No description provided for @manualEpisodes.
  ///
  /// In en, this message translates to:
  /// **'Manual and kept downloads'**
  String get manualEpisodes;

  /// No description provided for @removeManualEpisodes.
  ///
  /// In en, this message translates to:
  /// **'Remove selected caches and manually downloaded or kept episodes? Downloads may not be available again. Starred, playing and downloading episodes will be kept.'**
  String get removeManualEpisodes;

  /// No description provided for @cacheSelectionHint.
  ///
  /// In en, this message translates to:
  /// **'Images and temporary exports older than a day are shared. Text, speech audio and podcasts are for this account. Starred, playing and downloading episodes are kept.'**
  String get cacheSelectionHint;

  /// No description provided for @imageStorage.
  ///
  /// In en, this message translates to:
  /// **'Shared image cache'**
  String get imageStorage;

  /// No description provided for @articleStorage.
  ///
  /// In en, this message translates to:
  /// **'Preloaded text'**
  String get articleStorage;

  /// No description provided for @databaseStorage.
  ///
  /// In en, this message translates to:
  /// **'Database, including preloaded text'**
  String get databaseStorage;

  /// No description provided for @compactDatabase.
  ///
  /// In en, this message translates to:
  /// **'Compact database'**
  String get compactDatabase;

  /// No description provided for @clearPodcastFiles.
  ///
  /// In en, this message translates to:
  /// **'Remove this account’s automatic downloads? Keep manual downloads, saved and starred episodes, active transfers, the current episode and listening progress. Automatic downloads may resume on Wi-Fi.'**
  String get clearPodcastFiles;

  /// No description provided for @clearImageFiles.
  ///
  /// In en, this message translates to:
  /// **'Remove cached images for all accounts on this device? They can be downloaded again. Articles and podcast downloads will stay.'**
  String get clearImageFiles;

  /// No description provided for @clearArticleFiles.
  ///
  /// In en, this message translates to:
  /// **'Remove this account’s preloaded text? RSS content, notes, favorites and reading positions will stay. Preloading may resume on Wi-Fi.'**
  String get clearArticleFiles;

  /// No description provided for @reusableSpace.
  ///
  /// In en, this message translates to:
  /// **'About {size} reusable. No need to compact yet.'**
  String reusableSpace(Object size);

  /// No description provided for @compactionRecommended.
  ///
  /// In en, this message translates to:
  /// **'About {size} reusable. Tap to compact.'**
  String compactionRecommended(Object size);

  /// No description provided for @compactDatabaseHint.
  ///
  /// In en, this message translates to:
  /// **'Clean up old articles or compact the shared database. Cleanup keeps favorites, tags, notes, later reading, progress and the narration queue by default; choose a time range and whether to include unread. Compaction only reclaims free space.'**
  String get compactDatabaseHint;

  /// No description provided for @cacheImages.
  ///
  /// In en, this message translates to:
  /// **'Cache Images'**
  String get cacheImages;

  /// No description provided for @cacheImagesDesc.
  ///
  /// In en, this message translates to:
  /// **'Save images for offline reading'**
  String get cacheImagesDesc;

  /// No description provided for @cacheLimit.
  ///
  /// In en, this message translates to:
  /// **'Cache Limit'**
  String get cacheLimit;

  /// No description provided for @cacheLimitDesc.
  ///
  /// In en, this message translates to:
  /// **'Maximum disk space used by cached images'**
  String get cacheLimitDesc;

  /// No description provided for @importExport.
  ///
  /// In en, this message translates to:
  /// **'Import / Export'**
  String get importExport;

  /// No description provided for @importOpml.
  ///
  /// In en, this message translates to:
  /// **'Import OPML'**
  String get importOpml;

  /// No description provided for @importOpmlDesc.
  ///
  /// In en, this message translates to:
  /// **'Import subscriptions from an OPML file'**
  String get importOpmlDesc;

  /// No description provided for @webDavBackup.
  ///
  /// In en, this message translates to:
  /// **'WebDAV backup'**
  String get webDavBackup;

  /// No description provided for @webDavBackupDesc.
  ///
  /// In en, this message translates to:
  /// **'Back up reading data and progress'**
  String get webDavBackupDesc;

  /// No description provided for @webDavConnection.
  ///
  /// In en, this message translates to:
  /// **'WebDAV connection'**
  String get webDavConnection;

  /// No description provided for @webDavUrl.
  ///
  /// In en, this message translates to:
  /// **'WebDAV URL'**
  String get webDavUrl;

  /// No description provided for @webDavUsername.
  ///
  /// In en, this message translates to:
  /// **'Username (optional)'**
  String get webDavUsername;

  /// No description provided for @webDavPassword.
  ///
  /// In en, this message translates to:
  /// **'Password (optional)'**
  String get webDavPassword;

  /// No description provided for @webDavActions.
  ///
  /// In en, this message translates to:
  /// **'Backup and restore'**
  String get webDavActions;

  /// No description provided for @webDavBackupNow.
  ///
  /// In en, this message translates to:
  /// **'Back up now'**
  String get webDavBackupNow;

  /// No description provided for @webDavBackupHint.
  ///
  /// In en, this message translates to:
  /// **'Upload the current account and local data'**
  String get webDavBackupHint;

  /// No description provided for @webDavRestore.
  ///
  /// In en, this message translates to:
  /// **'Restore backup'**
  String get webDavRestore;

  /// No description provided for @webDavRestoreHint.
  ///
  /// In en, this message translates to:
  /// **'Replace the current account and local data'**
  String get webDavRestoreHint;

  /// No description provided for @webDavRestoreConfirm.
  ///
  /// In en, this message translates to:
  /// **'Restoring will replace the current account and local reading data. Continue?'**
  String get webDavRestoreConfirm;

  /// No description provided for @webDavPrivacy.
  ///
  /// In en, this message translates to:
  /// **'The backup excludes the WebDAV password, sync queue, and image/audio caches. Use HTTPS WebDAV. Article content and private notes are stored as JSON on the server.'**
  String get webDavPrivacy;

  /// No description provided for @webDavInvalidUrl.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid WebDAV URL'**
  String get webDavInvalidUrl;

  /// No description provided for @webDavDone.
  ///
  /// In en, this message translates to:
  /// **'WebDAV operation completed'**
  String get webDavDone;

  /// No description provided for @webDavReadingSync.
  ///
  /// In en, this message translates to:
  /// **'Reading position sync'**
  String get webDavReadingSync;

  /// No description provided for @webDavReadingSyncDesc.
  ///
  /// In en, this message translates to:
  /// **'Off by default. Requires an account with a username and HTTPS. Only article hashes, progress, view mode and timestamps are shared.'**
  String get webDavReadingSyncDesc;

  /// No description provided for @webDavReadingSyncNow.
  ///
  /// In en, this message translates to:
  /// **'Merge reading positions'**
  String get webDavReadingSyncNow;

  /// No description provided for @webDavReadingSyncHint.
  ///
  /// In en, this message translates to:
  /// **'Two-way merge with WebDAV, keeping the newer position'**
  String get webDavReadingSyncHint;

  /// No description provided for @incomingShareSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved to Later'**
  String get incomingShareSaved;

  /// No description provided for @exportOpml.
  ///
  /// In en, this message translates to:
  /// **'Export OPML'**
  String get exportOpml;

  /// No description provided for @exportOpmlDesc.
  ///
  /// In en, this message translates to:
  /// **'Export all subscriptions as OPML 2.0'**
  String get exportOpmlDesc;

  /// No description provided for @dangerZone.
  ///
  /// In en, this message translates to:
  /// **'Danger Zone'**
  String get dangerZone;

  /// No description provided for @clearAllData.
  ///
  /// In en, this message translates to:
  /// **'Clear All Data'**
  String get clearAllData;

  /// No description provided for @clearAllDataDesc.
  ///
  /// In en, this message translates to:
  /// **'Remove accounts, content, caches and settings on this device. Keep server data.'**
  String get clearAllDataDesc;

  /// No description provided for @clear.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get clear;

  /// No description provided for @clearAllDataConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Clear All Data'**
  String get clearAllDataConfirmTitle;

  /// No description provided for @clearAllDataConfirmMessage.
  ///
  /// In en, this message translates to:
  /// **'This will remove accounts from this device and permanently delete local feeds, articles, tags, pins, reading progress, listening progress, play queue, podcast downloads, excerpts and notes, reading and listening statistics, reading history, unsynced changes, shared image caches, temporary exports and settings. Server data is kept. This cannot be undone.'**
  String get clearAllDataConfirmMessage;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @clearAll.
  ///
  /// In en, this message translates to:
  /// **'Clear All'**
  String get clearAll;

  /// No description provided for @manual.
  ///
  /// In en, this message translates to:
  /// **'Manual'**
  String get manual;

  /// No description provided for @refreshIntervalMin.
  ///
  /// In en, this message translates to:
  /// **'{minutes}min'**
  String refreshIntervalMin(int minutes);

  /// No description provided for @refreshIntervalHour.
  ///
  /// In en, this message translates to:
  /// **'{hours}h'**
  String refreshIntervalHour(int hours);

  /// No description provided for @never.
  ///
  /// In en, this message translates to:
  /// **'Never'**
  String get never;

  /// No description provided for @dayCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 day} other{{count} days}}'**
  String dayCount(int count);

  /// No description provided for @monthCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 month} other{{count} months}}'**
  String monthCount(int count);

  /// No description provided for @yearCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 year} other{{count} years}}'**
  String yearCount(int count);

  /// No description provided for @version.
  ///
  /// In en, this message translates to:
  /// **'Version {version}'**
  String version(String version);

  /// No description provided for @appDescription.
  ///
  /// In en, this message translates to:
  /// **'A beautiful RSS reader built with Flutter'**
  String get appDescription;

  /// No description provided for @links.
  ///
  /// In en, this message translates to:
  /// **'Links'**
  String get links;

  /// No description provided for @privacyPolicy.
  ///
  /// In en, this message translates to:
  /// **'Privacy Policy'**
  String get privacyPolicy;

  /// No description provided for @termsOfService.
  ///
  /// In en, this message translates to:
  /// **'Terms of Service'**
  String get termsOfService;

  /// No description provided for @sourceCode.
  ///
  /// In en, this message translates to:
  /// **'Source Code'**
  String get sourceCode;

  /// No description provided for @viewOnGithub.
  ///
  /// In en, this message translates to:
  /// **'View on GitHub'**
  String get viewOnGithub;

  /// No description provided for @acknowledgments.
  ///
  /// In en, this message translates to:
  /// **'Acknowledgments'**
  String get acknowledgments;

  /// No description provided for @flutter.
  ///
  /// In en, this message translates to:
  /// **'Flutter'**
  String get flutter;

  /// No description provided for @flutterDesc.
  ///
  /// In en, this message translates to:
  /// **'UI framework by Google'**
  String get flutterDesc;

  /// No description provided for @riverpod.
  ///
  /// In en, this message translates to:
  /// **'Riverpod'**
  String get riverpod;

  /// No description provided for @riverpodDesc.
  ///
  /// In en, this message translates to:
  /// **'State management'**
  String get riverpodDesc;

  /// No description provided for @isar.
  ///
  /// In en, this message translates to:
  /// **'Isar'**
  String get isar;

  /// No description provided for @isarDesc.
  ///
  /// In en, this message translates to:
  /// **'Local database'**
  String get isarDesc;

  /// No description provided for @drift.
  ///
  /// In en, this message translates to:
  /// **'Drift'**
  String get drift;

  /// No description provided for @driftDesc.
  ///
  /// In en, this message translates to:
  /// **'Reactive SQLite database'**
  String get driftDesc;

  /// No description provided for @openSourceLicenses.
  ///
  /// In en, this message translates to:
  /// **'Open Source Licenses'**
  String get openSourceLicenses;

  /// No description provided for @madeWithFlutter.
  ///
  /// In en, this message translates to:
  /// **'Made with ❤ using Flutter'**
  String get madeWithFlutter;

  /// No description provided for @home.
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get home;

  /// No description provided for @all.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get all;

  /// No description provided for @articles.
  ///
  /// In en, this message translates to:
  /// **'Articles'**
  String get articles;

  /// No description provided for @podcasts.
  ///
  /// In en, this message translates to:
  /// **'Podcasts'**
  String get podcasts;

  /// No description provided for @videos.
  ///
  /// In en, this message translates to:
  /// **'Videos'**
  String get videos;

  /// No description provided for @feeds.
  ///
  /// In en, this message translates to:
  /// **'Feeds'**
  String get feeds;

  /// No description provided for @tags.
  ///
  /// In en, this message translates to:
  /// **'Tags'**
  String get tags;

  /// No description provided for @newFolder.
  ///
  /// In en, this message translates to:
  /// **'New Folder'**
  String get newFolder;

  /// No description provided for @newTag.
  ///
  /// In en, this message translates to:
  /// **'New Tag'**
  String get newTag;

  /// No description provided for @newFilter.
  ///
  /// In en, this message translates to:
  /// **'New Filter'**
  String get newFilter;

  /// No description provided for @filters.
  ///
  /// In en, this message translates to:
  /// **'Filters'**
  String get filters;

  /// No description provided for @pinned.
  ///
  /// In en, this message translates to:
  /// **'Pinned'**
  String get pinned;

  /// No description provided for @pinToHome.
  ///
  /// In en, this message translates to:
  /// **'Pin to Home'**
  String get pinToHome;

  /// No description provided for @unpin.
  ///
  /// In en, this message translates to:
  /// **'Unpin'**
  String get unpin;

  /// No description provided for @hideHomeCounts.
  ///
  /// In en, this message translates to:
  /// **'Hide counts'**
  String get hideHomeCounts;

  /// No description provided for @showHomeCounts.
  ///
  /// In en, this message translates to:
  /// **'Show counts'**
  String get showHomeCounts;

  /// No description provided for @homeSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t save home layout'**
  String get homeSaveFailed;

  /// No description provided for @addFeed.
  ///
  /// In en, this message translates to:
  /// **'Add Feed'**
  String get addFeed;

  /// No description provided for @enterFeedUrl.
  ///
  /// In en, this message translates to:
  /// **'Enter feed or website URL'**
  String get enterFeedUrl;

  /// No description provided for @searching.
  ///
  /// In en, this message translates to:
  /// **'Searching...'**
  String get searching;

  /// No description provided for @foundFeeds.
  ///
  /// In en, this message translates to:
  /// **'Found {count} feed(s):'**
  String foundFeeds(int count);

  /// No description provided for @pleaseEnterUrl.
  ///
  /// In en, this message translates to:
  /// **'Please enter a URL'**
  String get pleaseEnterUrl;

  /// No description provided for @noFeedsFound.
  ///
  /// In en, this message translates to:
  /// **'No feeds found at this URL'**
  String get noFeedsFound;

  /// No description provided for @errorDiscoveringFeeds.
  ///
  /// In en, this message translates to:
  /// **'Error discovering feeds: {error}'**
  String errorDiscoveringFeeds(String error);

  /// No description provided for @discoverFeeds.
  ///
  /// In en, this message translates to:
  /// **'Discover Feeds'**
  String get discoverFeeds;

  /// No description provided for @feedItemsInfo.
  ///
  /// In en, this message translates to:
  /// **'{count} items · {type}'**
  String feedItemsInfo(int count, String type);

  /// No description provided for @later.
  ///
  /// In en, this message translates to:
  /// **'Later'**
  String get later;

  /// No description provided for @bookmark.
  ///
  /// In en, this message translates to:
  /// **'Bookmark'**
  String get bookmark;

  /// No description provided for @favorite.
  ///
  /// In en, this message translates to:
  /// **'Favorite'**
  String get favorite;

  /// No description provided for @share.
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get share;

  /// No description provided for @browser.
  ///
  /// In en, this message translates to:
  /// **'Browser'**
  String get browser;

  /// No description provided for @browserSlowLoading.
  ///
  /// In en, this message translates to:
  /// **'This page is taking longer to load'**
  String get browserSlowLoading;

  /// No description provided for @browserPageLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load the page'**
  String get browserPageLoadFailed;

  /// No description provided for @openInExternalBrowser.
  ///
  /// In en, this message translates to:
  /// **'Open in External Browser'**
  String get openInExternalBrowser;

  /// No description provided for @browserExternalOpenFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open an external browser'**
  String get browserExternalOpenFailed;

  /// No description provided for @search.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get search;

  /// No description provided for @highlightText.
  ///
  /// In en, this message translates to:
  /// **'Highlight'**
  String get highlightText;

  /// No description provided for @transcript.
  ///
  /// In en, this message translates to:
  /// **'Transcript'**
  String get transcript;

  /// No description provided for @noTranscript.
  ///
  /// In en, this message translates to:
  /// **'Transcript unavailable'**
  String get noTranscript;

  /// No description provided for @addTimestamp.
  ///
  /// In en, this message translates to:
  /// **'Save timestamp'**
  String get addTimestamp;

  /// No description provided for @privateNote.
  ///
  /// In en, this message translates to:
  /// **'Private note'**
  String get privateNote;

  /// No description provided for @privateNotes.
  ///
  /// In en, this message translates to:
  /// **'Private notes'**
  String get privateNotes;

  /// No description provided for @editPrivateNote.
  ///
  /// In en, this message translates to:
  /// **'Edit note'**
  String get editPrivateNote;

  /// No description provided for @removePrivateNote.
  ///
  /// In en, this message translates to:
  /// **'Delete this note? Your highlight or podcast timestamp and tags will be kept.'**
  String get removePrivateNote;

  /// No description provided for @noPrivateNotes.
  ///
  /// In en, this message translates to:
  /// **'No private notes yet. Select text in an article or tap the bookmark in the podcast player to add a note.'**
  String get noPrivateNotes;

  /// No description provided for @exportNotes.
  ///
  /// In en, this message translates to:
  /// **'Export ({count})'**
  String exportNotes(int count);

  /// No description provided for @editExcerpt.
  ///
  /// In en, this message translates to:
  /// **'Edit excerpt'**
  String get editExcerpt;

  /// No description provided for @excerptLabels.
  ///
  /// In en, this message translates to:
  /// **'Tags, separated by commas'**
  String get excerptLabels;

  /// No description provided for @exportMarkdown.
  ///
  /// In en, this message translates to:
  /// **'Export results as Markdown'**
  String get exportMarkdown;

  /// No description provided for @excerptUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The original is unavailable. Your excerpt and note are still here.'**
  String get excerptUnavailable;

  /// No description provided for @myExcerpts.
  ///
  /// In en, this message translates to:
  /// **'My excerpts'**
  String get myExcerpts;

  /// No description provided for @removeExcerpt.
  ///
  /// In en, this message translates to:
  /// **'Delete this excerpt and note? The original stays unchanged.'**
  String get removeExcerpt;

  /// No description provided for @findInArticle.
  ///
  /// In en, this message translates to:
  /// **'Find in article'**
  String get findInArticle;

  /// No description provided for @previousHit.
  ///
  /// In en, this message translates to:
  /// **'Previous match'**
  String get previousHit;

  /// No description provided for @nextHit.
  ///
  /// In en, this message translates to:
  /// **'Next match'**
  String get nextHit;

  /// No description provided for @noArticleHit.
  ///
  /// In en, this message translates to:
  /// **'No match in the current text'**
  String get noArticleHit;

  /// No description provided for @searchArticles.
  ///
  /// In en, this message translates to:
  /// **'Search articles...'**
  String get searchArticles;

  /// No description provided for @searchYourArticles.
  ///
  /// In en, this message translates to:
  /// **'Search your articles'**
  String get searchYourArticles;

  /// No description provided for @searchByTitleContentAuthor.
  ///
  /// In en, this message translates to:
  /// **'Search titles, summaries and saved text.'**
  String get searchByTitleContentAuthor;

  /// No description provided for @sourceCount.
  ///
  /// In en, this message translates to:
  /// **'{count} sources'**
  String sourceCount(int count);

  /// No description provided for @smartLists.
  ///
  /// In en, this message translates to:
  /// **'Smart Lists'**
  String get smartLists;

  /// No description provided for @manageSmartLists.
  ///
  /// In en, this message translates to:
  /// **'Manage smart lists'**
  String get manageSmartLists;

  /// No description provided for @deepReads.
  ///
  /// In en, this message translates to:
  /// **'Deep reading'**
  String get deepReads;

  /// No description provided for @resumeList.
  ///
  /// In en, this message translates to:
  /// **'Continue reading or listening'**
  String get resumeList;

  /// No description provided for @commuteList.
  ///
  /// In en, this message translates to:
  /// **'Commute podcasts'**
  String get commuteList;

  /// No description provided for @weekendList.
  ///
  /// In en, this message translates to:
  /// **'Weekend reads'**
  String get weekendList;

  /// No description provided for @recentFavorites.
  ///
  /// In en, this message translates to:
  /// **'Favorites from the last 7 days'**
  String get recentFavorites;

  /// No description provided for @saveSearch.
  ///
  /// In en, this message translates to:
  /// **'Save search'**
  String get saveSearch;

  /// No description provided for @thisWeek.
  ///
  /// In en, this message translates to:
  /// **'This week'**
  String get thisWeek;

  /// No description provided for @searchScope.
  ///
  /// In en, this message translates to:
  /// **'Search in'**
  String get searchScope;

  /// No description provided for @searchTitle.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get searchTitle;

  /// No description provided for @searchSummary.
  ///
  /// In en, this message translates to:
  /// **'Summary'**
  String get searchSummary;

  /// No description provided for @searchContent.
  ///
  /// In en, this message translates to:
  /// **'Saved text'**
  String get searchContent;

  /// No description provided for @searchFolder.
  ///
  /// In en, this message translates to:
  /// **'Folder'**
  String get searchFolder;

  /// No description provided for @searchDates.
  ///
  /// In en, this message translates to:
  /// **'Published within'**
  String get searchDates;

  /// No description provided for @searchFilters.
  ///
  /// In en, this message translates to:
  /// **'Search filters'**
  String get searchFilters;

  /// No description provided for @noResultsFound.
  ///
  /// In en, this message translates to:
  /// **'No results found'**
  String get noResultsFound;

  /// No description provided for @tryDifferentKeywords.
  ///
  /// In en, this message translates to:
  /// **'Try different keywords.'**
  String get tryDifferentKeywords;

  /// No description provided for @searchError.
  ///
  /// In en, this message translates to:
  /// **'Search error: {error}'**
  String searchError(String error);

  /// No description provided for @unknownEpisode.
  ///
  /// In en, this message translates to:
  /// **'Unknown Episode'**
  String get unknownEpisode;

  /// No description provided for @nowPlaying.
  ///
  /// In en, this message translates to:
  /// **'Now Playing'**
  String get nowPlaying;

  /// No description provided for @noEpisodePlaying.
  ///
  /// In en, this message translates to:
  /// **'No episode playing'**
  String get noEpisodePlaying;

  /// No description provided for @chapters.
  ///
  /// In en, this message translates to:
  /// **'CHAPTERS'**
  String get chapters;

  /// No description provided for @video.
  ///
  /// In en, this message translates to:
  /// **'Video'**
  String get video;

  /// No description provided for @failedToPlayVideo.
  ///
  /// In en, this message translates to:
  /// **'Failed to play video'**
  String get failedToPlayVideo;

  /// No description provided for @unableToPlayVideo.
  ///
  /// In en, this message translates to:
  /// **'Unable to play video'**
  String get unableToPlayVideo;

  /// No description provided for @loadingVideo.
  ///
  /// In en, this message translates to:
  /// **'Loading video...'**
  String get loadingVideo;

  /// No description provided for @editFilter.
  ///
  /// In en, this message translates to:
  /// **'Edit Filter'**
  String get editFilter;

  /// No description provided for @newFilterTitle.
  ///
  /// In en, this message translates to:
  /// **'New Filter'**
  String get newFilterTitle;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @name.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get name;

  /// No description provided for @filterName.
  ///
  /// In en, this message translates to:
  /// **'Filter name'**
  String get filterName;

  /// No description provided for @includeKeywords.
  ///
  /// In en, this message translates to:
  /// **'Include Keywords'**
  String get includeKeywords;

  /// No description provided for @includeKeywordsDesc.
  ///
  /// In en, this message translates to:
  /// **'Items must contain at least one of these keywords.'**
  String get includeKeywordsDesc;

  /// No description provided for @excludeKeywords.
  ///
  /// In en, this message translates to:
  /// **'Exclude Keywords'**
  String get excludeKeywords;

  /// No description provided for @excludeKeywordsDesc.
  ///
  /// In en, this message translates to:
  /// **'Items containing any of these keywords will be filtered out.'**
  String get excludeKeywordsDesc;

  /// No description provided for @contentTypes.
  ///
  /// In en, this message translates to:
  /// **'Content Types'**
  String get contentTypes;

  /// No description provided for @contentTypesDesc.
  ///
  /// In en, this message translates to:
  /// **'Leave empty to include all content types.'**
  String get contentTypesDesc;

  /// No description provided for @feedTypes.
  ///
  /// In en, this message translates to:
  /// **'Feed Types'**
  String get feedTypes;

  /// No description provided for @feedTypesDesc.
  ///
  /// In en, this message translates to:
  /// **'Leave empty to include all feed types.'**
  String get feedTypesDesc;

  /// No description provided for @options.
  ///
  /// In en, this message translates to:
  /// **'Options'**
  String get options;

  /// No description provided for @matchWholeWords.
  ///
  /// In en, this message translates to:
  /// **'Match Whole Words'**
  String get matchWholeWords;

  /// No description provided for @matchWholeWordsDesc.
  ///
  /// In en, this message translates to:
  /// **'Only match complete words, not partial matches.'**
  String get matchWholeWordsDesc;

  /// No description provided for @addKeyword.
  ///
  /// In en, this message translates to:
  /// **'Add keyword...'**
  String get addKeyword;

  /// No description provided for @article.
  ///
  /// In en, this message translates to:
  /// **'Article'**
  String get article;

  /// No description provided for @audio.
  ///
  /// In en, this message translates to:
  /// **'Audio'**
  String get audio;

  /// No description provided for @image.
  ///
  /// In en, this message translates to:
  /// **'Image'**
  String get image;

  /// No description provided for @blog.
  ///
  /// In en, this message translates to:
  /// **'Blog'**
  String get blog;

  /// No description provided for @podcast.
  ///
  /// In en, this message translates to:
  /// **'Podcast'**
  String get podcast;

  /// No description provided for @mixed.
  ///
  /// In en, this message translates to:
  /// **'Mixed'**
  String get mixed;

  /// No description provided for @deleteFilter.
  ///
  /// In en, this message translates to:
  /// **'Delete Filter'**
  String get deleteFilter;

  /// No description provided for @deleteFilterConfirm.
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to delete \"{name}\"?'**
  String deleteFilterConfirm(String name);

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @pleaseEnterFilterName.
  ///
  /// In en, this message translates to:
  /// **'Please enter a filter name.'**
  String get pleaseEnterFilterName;

  /// No description provided for @failedToSaveFilter.
  ///
  /// In en, this message translates to:
  /// **'Failed to save filter: {error}'**
  String failedToSaveFilter(String error);

  /// No description provided for @ok.
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get ok;

  /// No description provided for @somethingWentWrong.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong'**
  String get somethingWentWrong;

  /// No description provided for @tryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try Again'**
  String get tryAgain;

  /// No description provided for @noInternetConnection.
  ///
  /// In en, this message translates to:
  /// **'No internet connection'**
  String get noInternetConnection;

  /// No description provided for @checkYourConnection.
  ///
  /// In en, this message translates to:
  /// **'Check your connection and try again'**
  String get checkYourConnection;

  /// No description provided for @failedToLoadFeed.
  ///
  /// In en, this message translates to:
  /// **'Failed to load feed'**
  String get failedToLoadFeed;

  /// No description provided for @failedToParseContent.
  ///
  /// In en, this message translates to:
  /// **'Failed to parse content'**
  String get failedToParseContent;

  /// No description provided for @feedFormatNotSupported.
  ///
  /// In en, this message translates to:
  /// **'The feed format may not be supported'**
  String get feedFormatNotSupported;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// No description provided for @noArticlesYet.
  ///
  /// In en, this message translates to:
  /// **'No articles yet'**
  String get noArticlesYet;

  /// No description provided for @pullDownToRefresh.
  ///
  /// In en, this message translates to:
  /// **'Pull down to refresh or add a new feed'**
  String get pullDownToRefresh;

  /// No description provided for @noFeedsYet.
  ///
  /// In en, this message translates to:
  /// **'No feeds yet'**
  String get noFeedsYet;

  /// No description provided for @addFeedToGetStarted.
  ///
  /// In en, this message translates to:
  /// **'Add your first RSS feed to get started'**
  String get addFeedToGetStarted;

  /// No description provided for @noTaggedItems.
  ///
  /// In en, this message translates to:
  /// **'No tagged items'**
  String get noTaggedItems;

  /// No description provided for @tagArticlesToFindHere.
  ///
  /// In en, this message translates to:
  /// **'Tag articles to find them here'**
  String get tagArticlesToFindHere;

  /// No description provided for @feedSettings.
  ///
  /// In en, this message translates to:
  /// **'Feed Settings'**
  String get feedSettings;

  /// No description provided for @defaultViewer.
  ///
  /// In en, this message translates to:
  /// **'DEFAULT VIEWER'**
  String get defaultViewer;

  /// No description provided for @articleViewer.
  ///
  /// In en, this message translates to:
  /// **'Article'**
  String get articleViewer;

  /// No description provided for @readerView.
  ///
  /// In en, this message translates to:
  /// **'Reader View'**
  String get readerView;

  /// No description provided for @readerSuggestion.
  ///
  /// In en, this message translates to:
  /// **'This feed often provides only summaries. Auto Reader View requests the full article from the publisher when you open it.'**
  String get readerSuggestion;

  /// No description provided for @enableReader.
  ///
  /// In en, this message translates to:
  /// **'Enable for this feed'**
  String get enableReader;

  /// No description provided for @ignoreReader.
  ///
  /// In en, this message translates to:
  /// **'Don’t suggest again'**
  String get ignoreReader;

  /// No description provided for @autoReaderView.
  ///
  /// In en, this message translates to:
  /// **'Auto Reader View'**
  String get autoReaderView;

  /// No description provided for @moveTo.
  ///
  /// In en, this message translates to:
  /// **'Move to Folder'**
  String get moveTo;

  /// No description provided for @noFolder.
  ///
  /// In en, this message translates to:
  /// **'No Folder'**
  String get noFolder;

  /// No description provided for @unsubscribe.
  ///
  /// In en, this message translates to:
  /// **'Unsubscribe'**
  String get unsubscribe;

  /// No description provided for @unsubscribeConfirm.
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to unsubscribe from \"{name}\"? All articles from this feed will be deleted.'**
  String unsubscribeConfirm(String name);

  /// No description provided for @rename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get rename;

  /// No description provided for @create.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get create;

  /// No description provided for @folderName.
  ///
  /// In en, this message translates to:
  /// **'Folder name'**
  String get folderName;

  /// No description provided for @tagName.
  ///
  /// In en, this message translates to:
  /// **'Tag name'**
  String get tagName;

  /// No description provided for @renameFolder.
  ///
  /// In en, this message translates to:
  /// **'Rename Folder'**
  String get renameFolder;

  /// No description provided for @deleteFolder.
  ///
  /// In en, this message translates to:
  /// **'Delete Folder'**
  String get deleteFolder;

  /// No description provided for @deleteFolderConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete \"{name}\"? Feeds in this folder will be moved to the root level.'**
  String deleteFolderConfirm(String name);

  /// No description provided for @renameTag.
  ///
  /// In en, this message translates to:
  /// **'Rename Tag'**
  String get renameTag;

  /// No description provided for @deleteTag.
  ///
  /// In en, this message translates to:
  /// **'Delete Tag'**
  String get deleteTag;

  /// No description provided for @deleteTagConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete \"{name}\"? All tag associations will be removed.'**
  String deleteTagConfirm(String name);

  /// No description provided for @refreshFeed.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get refreshFeed;

  /// No description provided for @accounts.
  ///
  /// In en, this message translates to:
  /// **'Accounts'**
  String get accounts;

  /// No description provided for @syncAccounts.
  ///
  /// In en, this message translates to:
  /// **'Sync Accounts'**
  String get syncAccounts;

  /// No description provided for @syncAccountsDesc.
  ///
  /// In en, this message translates to:
  /// **'Manage sync service accounts'**
  String get syncAccountsDesc;

  /// No description provided for @addAccount.
  ///
  /// In en, this message translates to:
  /// **'Add Account'**
  String get addAccount;

  /// No description provided for @noSyncAccounts.
  ///
  /// In en, this message translates to:
  /// **'No sync accounts configured'**
  String get noSyncAccounts;

  /// No description provided for @timelineSettingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Timeline'**
  String get timelineSettingsTitle;

  /// No description provided for @sortOrderSection.
  ///
  /// In en, this message translates to:
  /// **'SORT ORDER'**
  String get sortOrderSection;

  /// No description provided for @behaviorSection.
  ///
  /// In en, this message translates to:
  /// **'BEHAVIOR'**
  String get behaviorSection;

  /// No description provided for @contentExpirySection.
  ///
  /// In en, this message translates to:
  /// **'CONTENT EXPIRY'**
  String get contentExpirySection;

  /// No description provided for @groupByFeed.
  ///
  /// In en, this message translates to:
  /// **'Group by Feed'**
  String get groupByFeed;

  /// No description provided for @groupByFeedDesc.
  ///
  /// In en, this message translates to:
  /// **'Group articles by their source feed'**
  String get groupByFeedDesc;

  /// No description provided for @showFolderIcons.
  ///
  /// In en, this message translates to:
  /// **'Show Folder Icons'**
  String get showFolderIcons;

  /// No description provided for @showFolderIconsDesc.
  ///
  /// In en, this message translates to:
  /// **'Draw a folder icon next to folder names'**
  String get showFolderIconsDesc;

  /// No description provided for @podcastPlayback.
  ///
  /// In en, this message translates to:
  /// **'Podcast Playback'**
  String get podcastPlayback;

  /// No description provided for @playbackSpeedDefault.
  ///
  /// In en, this message translates to:
  /// **'Default Playback Speed'**
  String get playbackSpeedDefault;

  /// No description provided for @skipForward.
  ///
  /// In en, this message translates to:
  /// **'Skip Forward'**
  String get skipForward;

  /// No description provided for @skipBackward.
  ///
  /// In en, this message translates to:
  /// **'Skip Backward'**
  String get skipBackward;

  /// No description provided for @contentExpiryHint.
  ///
  /// In en, this message translates to:
  /// **'Articles older than the selected period will be hidden from timelines. They can still be found via search.'**
  String get contentExpiryHint;

  /// No description provided for @oneWeek.
  ///
  /// In en, this message translates to:
  /// **'1 Week'**
  String get oneWeek;

  /// No description provided for @twoWeeks.
  ///
  /// In en, this message translates to:
  /// **'2 Weeks'**
  String get twoWeeks;

  /// No description provided for @oneMonth.
  ///
  /// In en, this message translates to:
  /// **'1 Month'**
  String get oneMonth;

  /// No description provided for @threeMonths.
  ///
  /// In en, this message translates to:
  /// **'3 Months'**
  String get threeMonths;

  /// No description provided for @sixMonths.
  ///
  /// In en, this message translates to:
  /// **'6 Months'**
  String get sixMonths;

  /// No description provided for @failedToLoadSettings.
  ///
  /// In en, this message translates to:
  /// **'Failed to load settings'**
  String get failedToLoadSettings;

  /// No description provided for @deleteAccount.
  ///
  /// In en, this message translates to:
  /// **'Delete Account'**
  String get deleteAccount;

  /// No description provided for @deleteAccountConfirm.
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to delete the {serviceName} account ({detail})? This action cannot be undone.'**
  String deleteAccountConfirm(String serviceName, String detail);

  /// No description provided for @active.
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get active;

  /// No description provided for @lastSynced.
  ///
  /// In en, this message translates to:
  /// **'Last synced: {time}'**
  String lastSynced(String time);

  /// No description provided for @neverSynced.
  ///
  /// In en, this message translates to:
  /// **'Never synced'**
  String get neverSynced;

  /// No description provided for @thirdPartyServices.
  ///
  /// In en, this message translates to:
  /// **'Third-Party Services'**
  String get thirdPartyServices;

  /// No description provided for @selfHostedServices.
  ///
  /// In en, this message translates to:
  /// **'Self-Hosted Services'**
  String get selfHostedServices;

  /// No description provided for @feedbinDesc.
  ///
  /// In en, this message translates to:
  /// **'Email & password'**
  String get feedbinDesc;

  /// No description provided for @feedlyDesc.
  ///
  /// In en, this message translates to:
  /// **'Sign in with your account'**
  String get feedlyDesc;

  /// No description provided for @inoreaderDesc.
  ///
  /// In en, this message translates to:
  /// **'Sign in with your account'**
  String get inoreaderDesc;

  /// No description provided for @freshRssDesc.
  ///
  /// In en, this message translates to:
  /// **'Server URL, username & password'**
  String get freshRssDesc;

  /// No description provided for @readerDesc.
  ///
  /// In en, this message translates to:
  /// **'Google Reader API for Miniflux and other services'**
  String get readerDesc;

  /// No description provided for @readerFolderHint.
  ///
  /// In en, this message translates to:
  /// **'Move a subscription into this folder to sync it to the server.'**
  String get readerFolderHint;

  /// No description provided for @signInWith.
  ///
  /// In en, this message translates to:
  /// **'Sign in with {service}'**
  String signInWith(String service);

  /// No description provided for @signInDesc.
  ///
  /// In en, this message translates to:
  /// **'Sign in to your {service} account to sync your subscriptions and reading progress.'**
  String signInDesc(String service);

  /// No description provided for @serverUrl.
  ///
  /// In en, this message translates to:
  /// **'Server URL'**
  String get serverUrl;

  /// No description provided for @serverUrlHint.
  ///
  /// In en, this message translates to:
  /// **'https://reader.example.com'**
  String get serverUrlHint;

  /// No description provided for @username.
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get username;

  /// No description provided for @email.
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get email;

  /// No description provided for @password.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get password;

  /// No description provided for @signIn.
  ///
  /// In en, this message translates to:
  /// **'Sign In'**
  String get signIn;

  /// No description provided for @fieldRequired.
  ///
  /// In en, this message translates to:
  /// **'This field is required'**
  String get fieldRequired;

  /// No description provided for @invalidServerUrl.
  ///
  /// In en, this message translates to:
  /// **'Please enter a valid URL starting with http:// or https://'**
  String get invalidServerUrl;

  /// No description provided for @oauthNotConfigured.
  ///
  /// In en, this message translates to:
  /// **'OAuth sign-in for {service} is not yet configured. Please use a service that supports username & password login.'**
  String oauthNotConfigured(String service);

  /// No description provided for @comingSoon.
  ///
  /// In en, this message translates to:
  /// **'Coming soon'**
  String get comingSoon;

  /// No description provided for @editAccount.
  ///
  /// In en, this message translates to:
  /// **'Edit Account'**
  String get editAccount;

  /// No description provided for @saveChanges.
  ///
  /// In en, this message translates to:
  /// **'Save Changes'**
  String get saveChanges;

  /// No description provided for @accountUpdated.
  ///
  /// In en, this message translates to:
  /// **'Account updated successfully'**
  String get accountUpdated;

  /// No description provided for @verifyingCredentials.
  ///
  /// In en, this message translates to:
  /// **'Verifying credentials…'**
  String get verifyingCredentials;

  /// No description provided for @loginSuccess.
  ///
  /// In en, this message translates to:
  /// **'Signed in. Syncing subscriptions…'**
  String get loginSuccess;

  /// No description provided for @accountVerificationFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t sign in. Check your connection and account details.'**
  String get accountVerificationFailed;

  /// No description provided for @syncSubscriptions.
  ///
  /// In en, this message translates to:
  /// **'Syncing subscriptions and articles…'**
  String get syncSubscriptions;

  /// No description provided for @syncProcessed.
  ///
  /// In en, this message translates to:
  /// **'Processed {processed} of {total} items'**
  String syncProcessed(int processed, int total);

  /// No description provided for @syncCanLeave.
  ///
  /// In en, this message translates to:
  /// **'You can return home while sync continues.'**
  String get syncCanLeave;

  /// No description provided for @firstSyncFailed.
  ///
  /// In en, this message translates to:
  /// **'Account saved. Initial sync incomplete. Tap refresh to retry.'**
  String get firstSyncFailed;

  /// No description provided for @authenticationFailed.
  ///
  /// In en, this message translates to:
  /// **'Authentication failed. Please check your credentials.'**
  String get authenticationFailed;

  /// No description provided for @star.
  ///
  /// In en, this message translates to:
  /// **'Star'**
  String get star;

  /// No description provided for @unstar.
  ///
  /// In en, this message translates to:
  /// **'Unstar'**
  String get unstar;

  /// No description provided for @markRead.
  ///
  /// In en, this message translates to:
  /// **'Mark Read'**
  String get markRead;

  /// No description provided for @markUnread.
  ///
  /// In en, this message translates to:
  /// **'Mark Unread'**
  String get markUnread;

  /// No description provided for @markAllAsRead.
  ///
  /// In en, this message translates to:
  /// **'Mark All as Read'**
  String get markAllAsRead;

  /// No description provided for @historyCleanup.
  ///
  /// In en, this message translates to:
  /// **'Article History'**
  String get historyCleanup;

  /// No description provided for @cleanupNow.
  ///
  /// In en, this message translates to:
  /// **'Clean Up Articles'**
  String get cleanupNow;

  /// No description provided for @allTime.
  ///
  /// In en, this message translates to:
  /// **'All time'**
  String get allTime;

  /// No description provided for @includeUnread.
  ///
  /// In en, this message translates to:
  /// **'Include unread articles'**
  String get includeUnread;

  /// No description provided for @compactAfterCleanup.
  ///
  /// In en, this message translates to:
  /// **'Compact database after cleanup'**
  String get compactAfterCleanup;

  /// No description provided for @historyProtection.
  ///
  /// In en, this message translates to:
  /// **'Read articles are cleaned by default; choose a time range and whether to include unread. Keeps favorites, tags, notes and highlights, later reading, progress, media and the narration queue. Skips accounts with pending changes.'**
  String get historyProtection;

  /// No description provided for @autoRetention.
  ///
  /// In en, this message translates to:
  /// **'Keep Read Articles'**
  String get autoRetention;

  /// No description provided for @retentionHint.
  ///
  /// In en, this message translates to:
  /// **'At startup, remove eligible read articles for the current account only.'**
  String get retentionHint;

  /// No description provided for @keepForever.
  ///
  /// In en, this message translates to:
  /// **'Forever'**
  String get keepForever;

  /// No description provided for @retentionConfirm.
  ///
  /// In en, this message translates to:
  /// **'At startup, remove eligible read articles older than {days} days and their history.'**
  String retentionConfirm(int days);

  /// No description provided for @pruneCount.
  ///
  /// In en, this message translates to:
  /// **'Remove {count} articles and their reading history from this device?'**
  String pruneCount(int count);

  /// No description provided for @localRetentionWarning.
  ///
  /// In en, this message translates to:
  /// **'Local RSS feeds may no longer offer these articles. This cannot be undone.'**
  String get localRetentionWarning;

  /// No description provided for @serverRetentionWarning.
  ///
  /// In en, this message translates to:
  /// **'Only local copies are removed. Server content is kept.'**
  String get serverRetentionWarning;

  /// No description provided for @prunedCount.
  ///
  /// In en, this message translates to:
  /// **'Removed {count} articles'**
  String prunedCount(int count);

  /// No description provided for @noOldArticles.
  ///
  /// In en, this message translates to:
  /// **'No eligible articles or changes still pending'**
  String get noOldArticles;

  /// No description provided for @pruneFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not clean up articles. Try again later.'**
  String get pruneFailed;

  /// No description provided for @syncMaintenance.
  ///
  /// In en, this message translates to:
  /// **'Sync Maintenance'**
  String get syncMaintenance;

  /// No description provided for @rebuildReader.
  ///
  /// In en, this message translates to:
  /// **'Rebuild Local Sync Data'**
  String get rebuildReader;

  /// No description provided for @rebuildReaderHint.
  ///
  /// In en, this message translates to:
  /// **'Send pending changes for this account, then fetch folders, feeds, the latest 1,000 items, unread items and favorites. Keeps notes, progress and settings. Requires a connection.'**
  String get rebuildReaderHint;

  /// No description provided for @rebuildDone.
  ///
  /// In en, this message translates to:
  /// **'Local sync data rebuilt'**
  String get rebuildDone;

  /// No description provided for @rebuildFailed.
  ///
  /// In en, this message translates to:
  /// **'Rebuild incomplete. Check your connection, pending changes and local records for removed feeds.'**
  String get rebuildFailed;

  /// No description provided for @syncing.
  ///
  /// In en, this message translates to:
  /// **'Syncing...'**
  String get syncing;

  /// No description provided for @syncNow.
  ///
  /// In en, this message translates to:
  /// **'Sync Now'**
  String get syncNow;

  /// No description provided for @logout.
  ///
  /// In en, this message translates to:
  /// **'Log Out'**
  String get logout;

  /// No description provided for @logoutConfirm.
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to log out of {serviceName}?'**
  String logoutConfirm(String serviceName);

  /// No description provided for @syncStatus.
  ///
  /// In en, this message translates to:
  /// **'Sync Status'**
  String get syncStatus;

  /// No description provided for @syncIdle.
  ///
  /// In en, this message translates to:
  /// **'Idle'**
  String get syncIdle;

  /// No description provided for @syncError.
  ///
  /// In en, this message translates to:
  /// **'Sync Error'**
  String get syncError;

  /// No description provided for @sync.
  ///
  /// In en, this message translates to:
  /// **'Sync'**
  String get sync;

  /// No description provided for @scrollToTop.
  ///
  /// In en, this message translates to:
  /// **'Scroll to Top'**
  String get scrollToTop;

  /// No description provided for @showReadArticles.
  ///
  /// In en, this message translates to:
  /// **'Show Read Articles'**
  String get showReadArticles;

  /// No description provided for @loadingMore.
  ///
  /// In en, this message translates to:
  /// **'Loading more...'**
  String get loadingMore;

  /// No description provided for @failedToLoadArticles.
  ///
  /// In en, this message translates to:
  /// **'Failed to load articles'**
  String get failedToLoadArticles;

  /// No description provided for @failedToLoadArticle.
  ///
  /// In en, this message translates to:
  /// **'Failed to load article'**
  String get failedToLoadArticle;

  /// No description provided for @timelineAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get timelineAll;

  /// No description provided for @timelineArticles.
  ///
  /// In en, this message translates to:
  /// **'Articles'**
  String get timelineArticles;

  /// No description provided for @timelineFeed.
  ///
  /// In en, this message translates to:
  /// **'Feed'**
  String get timelineFeed;

  /// No description provided for @timelineFolder.
  ///
  /// In en, this message translates to:
  /// **'Folder'**
  String get timelineFolder;

  /// No description provided for @timelineTag.
  ///
  /// In en, this message translates to:
  /// **'Tag'**
  String get timelineTag;

  /// No description provided for @timelineFilter.
  ///
  /// In en, this message translates to:
  /// **'Filter'**
  String get timelineFilter;

  /// No description provided for @refreshComplete.
  ///
  /// In en, this message translates to:
  /// **'Refresh complete'**
  String get refreshComplete;

  /// No description provided for @refreshFailed.
  ///
  /// In en, this message translates to:
  /// **'Refresh failed'**
  String get refreshFailed;

  /// No description provided for @opmlImportSuccess.
  ///
  /// In en, this message translates to:
  /// **'Imported {count} feed(s)'**
  String opmlImportSuccess(int count);

  /// No description provided for @opmlImportFailed.
  ///
  /// In en, this message translates to:
  /// **'Import failed'**
  String get opmlImportFailed;

  /// No description provided for @opmlExportFailed.
  ///
  /// In en, this message translates to:
  /// **'Export failed'**
  String get opmlExportFailed;

  /// No description provided for @notifications.
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get notifications;

  /// No description provided for @notificationsDesc.
  ///
  /// In en, this message translates to:
  /// **'Show notifications for new articles'**
  String get notificationsDesc;

  /// No description provided for @timelineUpdates.
  ///
  /// In en, this message translates to:
  /// **'{count} new items'**
  String timelineUpdates(int count);

  /// No description provided for @keepPosition.
  ///
  /// In en, this message translates to:
  /// **'Stay here'**
  String get keepPosition;

  /// No description provided for @jumpToLatest.
  ///
  /// In en, this message translates to:
  /// **'Jump to latest'**
  String get jumpToLatest;

  /// No description provided for @last24Hours.
  ///
  /// In en, this message translates to:
  /// **'Last 24 Hours'**
  String get last24Hours;

  /// No description provided for @readingHistory.
  ///
  /// In en, this message translates to:
  /// **'Reading History'**
  String get readingHistory;

  /// No description provided for @noReadingHistory.
  ///
  /// In en, this message translates to:
  /// **'No reading history yet'**
  String get noReadingHistory;

  /// No description provided for @clearReadingHistory.
  ///
  /// In en, this message translates to:
  /// **'Clear Reading History'**
  String get clearReadingHistory;

  /// No description provided for @clearHistoryConfirm.
  ///
  /// In en, this message translates to:
  /// **'Clear this account’s history? Read status, favorites and reading progress will be kept.'**
  String get clearHistoryConfirm;

  /// No description provided for @readAbove.
  ///
  /// In en, this message translates to:
  /// **'Mark above as read'**
  String get readAbove;

  /// No description provided for @readBelow.
  ///
  /// In en, this message translates to:
  /// **'Mark below as read'**
  String get readBelow;

  /// No description provided for @confirmReadRange.
  ///
  /// In en, this message translates to:
  /// **'Mark {count} unread items as read, excluding the current item “{title}”?'**
  String confirmReadRange(String title, int count);

  /// No description provided for @collapsePlayer.
  ///
  /// In en, this message translates to:
  /// **'Collapse player'**
  String get collapsePlayer;

  /// No description provided for @pauseEpisode.
  ///
  /// In en, this message translates to:
  /// **'Pause episode'**
  String get pauseEpisode;

  /// No description provided for @stopEpisode.
  ///
  /// In en, this message translates to:
  /// **'Stop playback'**
  String get stopEpisode;

  /// No description provided for @showSettings.
  ///
  /// In en, this message translates to:
  /// **'Show settings'**
  String get showSettings;

  /// No description provided for @showSpeed.
  ///
  /// In en, this message translates to:
  /// **'Playback speed'**
  String get showSpeed;

  /// No description provided for @showDefault.
  ///
  /// In en, this message translates to:
  /// **'Use global speed'**
  String get showDefault;

  /// No description provided for @skipIntro.
  ///
  /// In en, this message translates to:
  /// **'Skip intro'**
  String get skipIntro;

  /// No description provided for @skipOutro.
  ///
  /// In en, this message translates to:
  /// **'Skip outro'**
  String get skipOutro;

  /// No description provided for @resumeRewind.
  ///
  /// In en, this message translates to:
  /// **'Rewind on resume'**
  String get resumeRewind;

  /// No description provided for @autoQueue.
  ///
  /// In en, this message translates to:
  /// **'Queue new episodes automatically'**
  String get autoQueue;

  /// No description provided for @showSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not update show settings'**
  String get showSaveFailed;

  /// No description provided for @sleepTimer.
  ///
  /// In en, this message translates to:
  /// **'Sleep Timer'**
  String get sleepTimer;

  /// No description provided for @sleepChapter.
  ///
  /// In en, this message translates to:
  /// **'End of chapter'**
  String get sleepChapter;

  /// No description provided for @sleepEpisode.
  ///
  /// In en, this message translates to:
  /// **'End of episode'**
  String get sleepEpisode;

  /// No description provided for @sleepCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel timer'**
  String get sleepCancel;

  /// No description provided for @episodeQueue.
  ///
  /// In en, this message translates to:
  /// **'Play Queue'**
  String get episodeQueue;

  /// No description provided for @playNext.
  ///
  /// In en, this message translates to:
  /// **'Play next'**
  String get playNext;

  /// No description provided for @playLast.
  ///
  /// In en, this message translates to:
  /// **'Add to end'**
  String get playLast;

  /// No description provided for @queueEmpty.
  ///
  /// In en, this message translates to:
  /// **'No episodes queued'**
  String get queueEmpty;

  /// No description provided for @clearQueue.
  ///
  /// In en, this message translates to:
  /// **'Clear queue'**
  String get clearQueue;

  /// No description provided for @clearQueueConfirm.
  ///
  /// In en, this message translates to:
  /// **'Clear the queue? The current episode will keep playing.'**
  String get clearQueueConfirm;

  /// No description provided for @removeQueued.
  ///
  /// In en, this message translates to:
  /// **'Remove from queue'**
  String get removeQueued;

  /// No description provided for @reorderEpisode.
  ///
  /// In en, this message translates to:
  /// **'Drag to reorder'**
  String get reorderEpisode;

  /// No description provided for @queueFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not update the queue'**
  String get queueFailed;

  /// No description provided for @queued.
  ///
  /// In en, this message translates to:
  /// **'Added to queue'**
  String get queued;

  /// No description provided for @playedEpisode.
  ///
  /// In en, this message translates to:
  /// **'Played'**
  String get playedEpisode;

  /// No description provided for @autoDownload.
  ///
  /// In en, this message translates to:
  /// **'Auto-download on Wi-Fi'**
  String get autoDownload;

  /// No description provided for @keepLatest.
  ///
  /// In en, this message translates to:
  /// **'Latest {count} episodes'**
  String keepLatest(int count);

  /// No description provided for @skipSilence.
  ///
  /// In en, this message translates to:
  /// **'Skip silence'**
  String get skipSilence;

  /// No description provided for @enhanceVoice.
  ///
  /// In en, this message translates to:
  /// **'Enhance speech'**
  String get enhanceVoice;

  /// No description provided for @levelVolume.
  ///
  /// In en, this message translates to:
  /// **'Level volume'**
  String get levelVolume;

  /// No description provided for @cleanPlayed.
  ///
  /// In en, this message translates to:
  /// **'Remove auto-downloads after playback'**
  String get cleanPlayed;

  /// No description provided for @keepDownload.
  ///
  /// In en, this message translates to:
  /// **'Keep this download'**
  String get keepDownload;

  /// No description provided for @offlineAvailable.
  ///
  /// In en, this message translates to:
  /// **'Available offline'**
  String get offlineAvailable;

  /// No description provided for @downloadEpisode.
  ///
  /// In en, this message translates to:
  /// **'Download episode'**
  String get downloadEpisode;

  /// No description provided for @pauseDownload.
  ///
  /// In en, this message translates to:
  /// **'Pause download'**
  String get pauseDownload;

  /// No description provided for @resumeDownload.
  ///
  /// In en, this message translates to:
  /// **'Resume download'**
  String get resumeDownload;

  /// No description provided for @cancelDownload.
  ///
  /// In en, this message translates to:
  /// **'Cancel download'**
  String get cancelDownload;

  /// No description provided for @deleteDownload.
  ///
  /// In en, this message translates to:
  /// **'Remove download'**
  String get deleteDownload;

  /// No description provided for @downloadFailed.
  ///
  /// In en, this message translates to:
  /// **'Download failed. Tap to retry.'**
  String get downloadFailed;

  /// No description provided for @storageFull.
  ///
  /// In en, this message translates to:
  /// **'Not enough space. Free up storage and retry.'**
  String get storageFull;

  /// No description provided for @playEpisode.
  ///
  /// In en, this message translates to:
  /// **'Play episode'**
  String get playEpisode;

  /// No description provided for @episodeRemaining.
  ///
  /// In en, this message translates to:
  /// **'{time} left'**
  String episodeRemaining(String time);

  /// No description provided for @resumeListening.
  ///
  /// In en, this message translates to:
  /// **'Continue Listening'**
  String get resumeListening;

  /// No description provided for @resumeReading.
  ///
  /// In en, this message translates to:
  /// **'Continue Reading'**
  String get resumeReading;

  /// No description provided for @dismissListening.
  ///
  /// In en, this message translates to:
  /// **'Dismiss this episode'**
  String get dismissListening;

  /// No description provided for @dismissReading.
  ///
  /// In en, this message translates to:
  /// **'Dismiss this article'**
  String get dismissReading;

  /// No description provided for @listeningList.
  ///
  /// In en, this message translates to:
  /// **'In-progress episodes'**
  String get listeningList;

  /// No description provided for @readingList.
  ///
  /// In en, this message translates to:
  /// **'In-progress articles'**
  String get readingList;

  /// No description provided for @dismissAllResume.
  ///
  /// In en, this message translates to:
  /// **'Dismiss all'**
  String get dismissAllResume;

  /// No description provided for @shortReads.
  ///
  /// In en, this message translates to:
  /// **'5 min or less'**
  String get shortReads;

  /// No description provided for @longReads.
  ///
  /// In en, this message translates to:
  /// **'15 min or more'**
  String get longReads;

  /// No description provided for @anyReadLength.
  ///
  /// In en, this message translates to:
  /// **'Any read time'**
  String get anyReadLength;

  /// No description provided for @unread.
  ///
  /// In en, this message translates to:
  /// **'Unread'**
  String get unread;

  /// No description provided for @moreActions.
  ///
  /// In en, this message translates to:
  /// **'More actions'**
  String get moreActions;

  /// No description provided for @onlyUnreadFeeds.
  ///
  /// In en, this message translates to:
  /// **'Unread feeds only'**
  String get onlyUnreadFeeds;

  /// No description provided for @showAllFeeds.
  ///
  /// In en, this message translates to:
  /// **'Show all feeds'**
  String get showAllFeeds;

  /// No description provided for @noUnreadFeeds.
  ///
  /// In en, this message translates to:
  /// **'All subscriptions are caught up'**
  String get noUnreadFeeds;

  /// No description provided for @noUnreadArticles.
  ///
  /// In en, this message translates to:
  /// **'No unread articles'**
  String get noUnreadArticles;

  /// No description provided for @expandFolder.
  ///
  /// In en, this message translates to:
  /// **'Expand folder'**
  String get expandFolder;

  /// No description provided for @collapseFolder.
  ///
  /// In en, this message translates to:
  /// **'Collapse folder'**
  String get collapseFolder;

  /// No description provided for @nextArticle.
  ///
  /// In en, this message translates to:
  /// **'Next article'**
  String get nextArticle;

  /// No description provided for @endOfTimeline.
  ///
  /// In en, this message translates to:
  /// **'You’ve reached the end of this timeline'**
  String get endOfTimeline;

  /// No description provided for @openOriginal.
  ///
  /// In en, this message translates to:
  /// **'Open original'**
  String get openOriginal;

  /// No description provided for @markingAsRead.
  ///
  /// In en, this message translates to:
  /// **'Marking as read…'**
  String get markingAsRead;

  /// No description provided for @markedAsRead.
  ///
  /// In en, this message translates to:
  /// **'Marked as read'**
  String get markedAsRead;

  /// No description provided for @markAsReadInTimeline.
  ///
  /// In en, this message translates to:
  /// **'Mark all articles in “{title}” as read?'**
  String markAsReadInTimeline(String title);

  /// No description provided for @nextArticleFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not open the next article'**
  String get nextArticleFailed;

  /// No description provided for @markReadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not mark articles as read'**
  String get markReadFailed;

  /// No description provided for @readingMinutes.
  ///
  /// In en, this message translates to:
  /// **'{minutes} min read'**
  String readingMinutes(int minutes);

  /// No description provided for @playMedia.
  ///
  /// In en, this message translates to:
  /// **'Play media'**
  String get playMedia;

  /// No description provided for @readSyncPending.
  ///
  /// In en, this message translates to:
  /// **'Marked as read. Sync pending.'**
  String get readSyncPending;

  /// No description provided for @narrationStartNotFound.
  ///
  /// In en, this message translates to:
  /// **'Could not start narration here. Select a sentence in the article body.'**
  String get narrationStartNotFound;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
      'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
      'an issue with the localizations generation tool. Please file an issue '
      'on GitHub with a reproducible sample app and the gen-l10n configuration '
      'that was used.');
}
