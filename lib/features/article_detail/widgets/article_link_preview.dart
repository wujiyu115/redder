import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/constants/app_dimensions.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/reeder_button.dart';
import 'article_link_preview_fetch.dart';

/// Shows a link preview sheet with explicit open, copy and load actions.
///
/// The sheet stays local until the user taps load: nothing is fetched or
/// opened before that, and copy stays available offline.
Future<void> showArticleLinkPreview(
  BuildContext context, {
  required String url,
  String? title,
  Future<LinkPreviewCard> Function(String)? loadPreview,
}) async {
  final safeUrl = _visibleUrl(url);
  if (safeUrl.isEmpty) return;
  final theme = ReederTheme.of(context);
  final strings = _LinkPreviewStrings.of(context);
  await showCupertinoModalPopup<void>(
    context: context,
    builder: (_) => ReederTheme(
      data: theme,
      child: _LinkPreviewSheet(
        url: safeUrl,
        title: title,
        theme: theme,
        strings: strings,
        loadPreview: loadPreview ?? LinkPreviewFetcher().fetch,
      ),
    ),
  );
}

final _invisibleUrlCharacters = RegExp(
  r'[\u0000-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]',
);

String _visibleUrl(String url) =>
    url.trim().replaceAll(_invisibleUrlCharacters, '');

bool _canOpenUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  final scheme = uri.scheme.toLowerCase();
  return (scheme == 'http' || scheme == 'https') && uri.host.isNotEmpty;
}

Future<bool> _launchExternal(String url) async {
  if (!_canOpenUrl(url)) return false;
  try {
    return await launchUrl(Uri.parse(url),
        mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

class _LinkPreviewStrings {
  const _LinkPreviewStrings({
    required this.title,
    required this.close,
    required this.open,
    required this.copy,
    required this.cannotOpen,
    required this.openFailed,
    required this.loadPreview,
    required this.loadingPreview,
    required this.previewFailed,
  });

  final String title;
  final String close;
  final String open;
  final String copy;
  final String cannotOpen;
  final String openFailed;
  final String loadPreview;
  final String loadingPreview;
  final String previewFailed;

  static _LinkPreviewStrings of(BuildContext context) {
    final language = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    if (language.toLowerCase().startsWith('zh')) {
      return const _LinkPreviewStrings(
        title: '链接预览',
        close: '关闭',
        open: '打开链接',
        copy: '复制链接',
        cannotOpen: '此链接无法安全打开',
        openFailed: '无法打开链接',
        loadPreview: '加载网页预览',
        loadingPreview: '正在加载…',
        previewFailed: '无法加载网页预览',
      );
    }
    return const _LinkPreviewStrings(
      title: 'Link Preview',
      close: 'Close',
      open: 'Open Link',
      copy: 'Copy Link',
      cannotOpen: 'This link cannot be opened safely',
      openFailed: 'Could not open link',
      loadPreview: 'Load Web Preview',
      loadingPreview: 'Loading…',
      previewFailed: 'Could not load web preview',
    );
  }
}

class _LinkPreviewSheet extends StatefulWidget {
  const _LinkPreviewSheet({
    required this.url,
    required this.title,
    required this.theme,
    required this.strings,
    required this.loadPreview,
  });

  final String url;
  final String? title;
  final ReederThemeData theme;
  final _LinkPreviewStrings strings;
  final Future<LinkPreviewCard> Function(String) loadPreview;

  @override
  State<_LinkPreviewSheet> createState() => _LinkPreviewSheetState();
}

class _LinkPreviewSheetState extends State<_LinkPreviewSheet> {
  String? _openError;
  String? _previewError;
  bool _loadingPreview = false;
  LinkPreviewCard? _card;

  Future<void> _loadPreview() async {
    if (_loadingPreview) return;
    setState(() {
      _loadingPreview = true;
      _previewError = null;
    });
    LinkPreviewCard? card;
    try {
      card = await widget.loadPreview(widget.url);
    } catch (_) {
      // Keep the local preview and allow a retry.
    }
    if (!mounted) return;
    setState(() {
      _loadingPreview = false;
      _card = card;
      _previewError = card == null ? widget.strings.previewFailed : null;
    });
  }

  Future<void> _open() async {
    final opened = await _launchExternal(widget.url);
    if (!mounted) return;
    if (opened) {
      Navigator.of(context).pop();
    } else {
      setState(() => _openError = widget.strings.openFailed);
    }
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.url));
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final strings = widget.strings;
    final url = widget.url;
    final uri = Uri.tryParse(url);
    final host = uri?.host;
    final openable = _canOpenUrl(url);
    final linkTitle = widget.title?.trim();
    return Container(
      decoration: BoxDecoration(
        color: theme.cardBackgroundColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
      ),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .75,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        strings.title,
                        style: theme.typography.navBarTitle,
                      ),
                    ),
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(44, 32),
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(
                        strings.close,
                        style: theme.typography.button.copyWith(
                          color: theme.accentColor,
                        ),
                      ),
                    ),
                  ],
                ),
                if (linkTitle != null &&
                    linkTitle.isNotEmpty &&
                    linkTitle != url) ...[
                  const SizedBox(height: AppDimensions.spacingS),
                  Text(
                    linkTitle,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.body,
                  ),
                ],
                if (host != null && host.isNotEmpty) ...[
                  const SizedBox(height: AppDimensions.spacingS),
                  Text(
                    host,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.sectionHeader.copyWith(
                      color: theme.accentColor,
                    ),
                  ),
                ],
                const SizedBox(height: AppDimensions.spacingS),
                Text(
                  url,
                  style: theme.typography.summary.copyWith(
                    color: theme.secondaryTextColor,
                  ),
                ),
                if (!openable) ...[
                  const SizedBox(height: AppDimensions.spacingS),
                  Text(
                    strings.cannotOpen,
                    style: theme.typography.caption.copyWith(
                      color: theme.destructiveColor,
                    ),
                  ),
                ] else if (_openError case final error?) ...[
                  const SizedBox(height: AppDimensions.spacingS),
                  Text(
                    error,
                    style: theme.typography.caption.copyWith(
                      color: theme.destructiveColor,
                    ),
                  ),
                ],
                if (_card case final card?) ...[
                  const SizedBox(height: AppDimensions.spacingM),
                  _LinkPreviewCardView(card: card, theme: theme),
                ] else ...[
                  const SizedBox(height: AppDimensions.spacingM),
                  ReederButton(
                    variant: ReederButtonVariant.outlined,
                    label: _loadingPreview
                        ? strings.loadingPreview
                        : strings.loadPreview,
                    disabled: !openable || _loadingPreview,
                    onPressed:
                        openable && !_loadingPreview ? _loadPreview : null,
                  ),
                ],
                if (_previewError case final error?) ...[
                  const SizedBox(height: AppDimensions.spacingS),
                  Text(
                    error,
                    style: theme.typography.caption.copyWith(
                      color: theme.destructiveColor,
                    ),
                  ),
                ],
                const SizedBox(height: AppDimensions.spacing),
                Row(
                  children: [
                    Expanded(
                      child: ReederButton.filled(
                        label: strings.open,
                        disabled: !openable,
                        onPressed: openable ? _open : null,
                      ),
                    ),
                    const SizedBox(width: AppDimensions.spacingM),
                    Expanded(
                      child: ReederButton(
                        variant: ReederButtonVariant.outlined,
                        label: strings.copy,
                        onPressed: _copy,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LinkPreviewCardView extends StatelessWidget {
  const _LinkPreviewCardView({required this.card, required this.theme});

  final LinkPreviewCard card;
  final ReederThemeData theme;

  @override
  Widget build(BuildContext context) {
    final title = card.title;
    final summary = card.summary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (card.imageBytes case final bytes?) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(
              bytes,
              cacheWidth: 768,
              height: 160,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
          const SizedBox(height: AppDimensions.spacingS),
        ],
        if (title != null) ...[
          Text(title,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.typography.listTitle),
          const SizedBox(height: AppDimensions.spacingS),
        ],
        if (summary != null)
          Text(
            summary,
            maxLines: 5,
            overflow: TextOverflow.ellipsis,
            style: theme.typography.summary.copyWith(
              color: theme.secondaryTextColor,
            ),
          ),
      ],
    );
  }
}
