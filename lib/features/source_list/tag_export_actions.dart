import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/theme/app_theme.dart';
import '../../core/database/app_database.dart';
import '../../data/services/json_feed_auto_publish_service.dart';
import '../../data/services/json_feed_export_service.dart';
import '../../data/services/json_feed_publication_service.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_switch.dart';
import '../../shared/widgets/reeder_text_field.dart';
import '../../shared/widgets/reeder_toast.dart';
import 'source_list_controller.dart';

final jsonFeedExportServiceProvider =
    Provider<JsonFeedExportService>((ref) => JsonFeedExportService(
          tagRepository: ref.watch(tagRepositoryProvider),
          articleRepository: ref.watch(articleRepositoryProvider),
        ));

final jsonFeedPublicationServiceProvider =
    Provider<JsonFeedPublicationService>((ref) => JsonFeedPublicationService());

final jsonFeedAutoPublishServiceProvider =
    Provider<JsonFeedAutoPublishService>((ref) => JsonFeedAutoPublishService(
          tagRepository: ref.watch(tagRepositoryProvider),
          articleRepository: ref.watch(articleRepositoryProvider),
          exportService: ref.watch(jsonFeedExportServiceProvider),
          publicationService: ref.watch(jsonFeedPublicationServiceProvider),
        ));

/// Local bilingual labels for the new tag export UI until app.arb catches up.
String tagExportText(Locale locale, String zh, String en) =>
    locale.languageCode == 'zh' ? zh : en;

String tagExportLabel(BuildContext context, String zh, String en) =>
    tagExportText(Localizations.localeOf(context), zh, en);

bool _sameAccount(WidgetRef ref, int? accountId) {
  final state = ref.read(sourceListControllerProvider).valueOrNull;
  return state != null && state.accountId == accountId;
}

typedef TagFeedPublisher = Future<Uri> Function({
  required String directoryUrl,
  required String username,
  required String password,
});

/// Result of an explicit manual publish, including whether the user also
/// opted into automatic updates for this tag/target.
class TagFeedPublishResult {
  const TagFeedPublishResult({
    required this.uri,
    required this.enableAutoUpdate,
    required this.directoryUrl,
    required this.username,
    required this.password,
  });

  final Uri uri;
  final bool enableAutoUpdate;
  final String directoryUrl;
  final String username;
  final String password;
}

/// Exports a tag's feed to a temporary JSON file and opens the share sheet.
Future<void> shareTagJsonFeed(
  BuildContext context,
  WidgetRef ref, {
  required Tag tag,
  required int? accountId,
}) async {
  if (!_sameAccount(ref, accountId)) return;
  final locale = Localizations.localeOf(context);
  try {
    final feed =
        await ref.read(jsonFeedExportServiceProvider).exportTagAsJsonFeed(
              tagId: tag.id,
              accountId: accountId,
            );
    if (!context.mounted || !_sameAccount(ref, accountId)) return;
    final dir = await (await getTemporaryDirectory()).createTemp('tag-feed-');
    try {
      final file = File(
        '${dir.path}/${JsonFeedPublicationService.fileNameForTagId(tag.id)}',
      );
      await file.writeAsString(feed, flush: true);
      if (!context.mounted || !_sameAccount(ref, accountId)) return;
      final box = context.findRenderObject();
      await Share.shareXFiles(
        [XFile(file.path, mimeType: 'application/feed+json')],
        subject: tag.name,
        sharePositionOrigin:
            box is RenderBox ? box.localToGlobal(Offset.zero) & box.size : null,
      );
    } finally {
      await dir.delete(recursive: true);
    }
  } catch (error) {
    if (context.mounted) {
      ReederToast.show(
        context,
        '${tagExportText(locale, '导出失败', 'Export failed')}: $error',
        isError: true,
      );
    }
  }
}

/// Asks for a public HTTPS WebDAV directory, then publishes the tag feed there.
Future<void> publishTagJsonFeed(
  BuildContext context,
  WidgetRef ref, {
  required Tag tag,
  required int? accountId,
}) async {
  if (!_sameAccount(ref, accountId)) return;
  final locale = Localizations.localeOf(context);
  final exportService = ref.read(jsonFeedExportServiceProvider);
  final publicationService = ref.read(jsonFeedPublicationServiceProvider);
  final autoService = ref.read(jsonFeedAutoPublishServiceProvider);
  List<JsonFeedAutoPublishConfig> existingAutoUpdate = const [];
  try {
    existingAutoUpdate =
        await autoService.listForTag(accountId: accountId, tagId: tag.id);
  } catch (_) {
    // Secure storage unavailable: keep manual publishing usable.
  }
  if (!context.mounted || !_sameAccount(ref, accountId)) return;
  final existingConfig =
      existingAutoUpdate.isEmpty ? null : existingAutoUpdate.last;
  final fileName = existingConfig?.fileName ??
      JsonFeedPublicationService.fileNameForTagId(tag.id);

  String? lastPublishedHash;
  final published = await ReederDialog.show<TagFeedPublishResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PublishTagFeedDialog(
      tagName: tag.name,
      existingAutoUpdate: existingConfig,
      onDisableAutoUpdate: existingConfig == null
          ? null
          : () async {
              await autoService.disable(
                accountId: accountId,
                tagId: tag.id,
              );
              if (!context.mounted) return;
              ReederToast.show(
                context,
                tagExportText(
                  locale,
                  '已停用自动更新，已发布文件仍保留',
                  'Auto-update disabled; the published file remains',
                ),
                duration: const Duration(seconds: 4),
              );
            },
      onPublish: ({
        required directoryUrl,
        required username,
        required password,
      }) async {
        final feed = await exportService.exportTagAsJsonFeed(
          tagId: tag.id,
          accountId: accountId,
        );
        if (!context.mounted || !_sameAccount(ref, accountId)) {
          throw StateError(tagExportText(
            locale,
            '当前账户已切换，已取消发布',
            'Active account changed; publication cancelled',
          ));
        }
        final uri = await publicationService.publishTagFeed(
          feedJson: feed,
          directoryUrl: directoryUrl,
          fileName: fileName,
          username: username,
          password: password,
        );
        lastPublishedHash = sha256.convert(utf8.encode(feed)).toString();
        return uri;
      },
    ),
  );
  if (published == null || !context.mounted) return;
  if (!_sameAccount(ref, accountId)) return;

  if (published.enableAutoUpdate) {
    try {
      await autoService.enable(
        accountId: accountId,
        tagId: tag.id,
        directoryUrl: published.directoryUrl,
        fileName: fileName,
        username: published.username,
        password: published.password,
        lastPublishedHash: lastPublishedHash,
      );
    } catch (error) {
      if (context.mounted) {
        ReederToast.show(
          context,
          tagExportText(
            locale,
            '已发布，但开启自动更新失败：$error',
            'Published, but enabling auto-update failed: $error',
          ),
          isError: true,
          duration: const Duration(seconds: 4),
        );
      }
    }
  }

  if (!context.mounted) return;
  final publishedText = tagExportText(locale, '已发布：', 'Published: ');
  ReederToast.show(
    context,
    '$publishedText${published.uri}',
    duration: const Duration(seconds: 5),
    actionLabel: tagExportText(locale, '分享链接', 'Share link'),
    onAction: () {
      Share.share(published.uri.toString(), subject: tag.name);
    },
  );
}

/// Explicit publish dialog; auto-update must be switched on deliberately.
class PublishTagFeedDialog extends StatefulWidget {
  const PublishTagFeedDialog({
    super.key,
    required this.tagName,
    required this.onPublish,
    this.existingAutoUpdate,
    this.onDisableAutoUpdate,
  });

  final String tagName;
  final TagFeedPublisher onPublish;
  final JsonFeedAutoPublishConfig? existingAutoUpdate;
  final Future<void> Function()? onDisableAutoUpdate;

  @override
  State<PublishTagFeedDialog> createState() => _PublishTagFeedDialogState();
}

class _PublishTagFeedDialogState extends State<PublishTagFeedDialog> {
  final _directory = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _autoUpdate = false;
  String? _error;

  @override
  void dispose() {
    _directory.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final directoryUrl = _directory.text.trim();
    final username = _username.text.trim();
    final password = _password.text;
    try {
      final uri = await widget.onPublish(
        directoryUrl: directoryUrl,
        username: username,
        password: password,
      );
      if (!mounted) return;
      Navigator.of(context).pop(TagFeedPublishResult(
        uri: uri,
        enableAutoUpdate: _autoUpdate,
        directoryUrl: directoryUrl,
        username: username,
        password: password,
      ));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _disableAutoUpdate() async {
    if (_busy || widget.onDisableAutoUpdate == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onDisableAutoUpdate!();
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final locale = Localizations.localeOf(context);
    String text(String zh, String en) => tagExportText(locale, zh, en);
    return ReederDialog(
      title: text('发布到 WebDAV', 'Publish to WebDAV'),
      width: 320,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            text(
              '将“${widget.tagName}”的 JSON Feed 上传到你指定的公开目录。',
              'Upload the "${widget.tagName}" JSON Feed to a public directory you control.',
            ),
            style: theme.typography.caption,
          ),
          const SizedBox(height: AppDimensions.spacingM),
          ReederTextField(
            controller: _directory,
            readOnly: _busy,
            placeholder: text(
              'HTTPS WebDAV 目录地址',
              'HTTPS WebDAV directory URL',
            ),
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) {
              if (!_busy) _submit();
            },
          ),
          const SizedBox(height: AppDimensions.spacingS),
          ReederTextField(
            controller: _username,
            readOnly: _busy,
            placeholder: text('用户名（仅本次）', 'Username (this upload only)'),
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: AppDimensions.spacingS),
          ReederTextField(
            controller: _password,
            readOnly: _busy,
            placeholder: text('密码（仅本次）', 'Password (this upload only)'),
            obscureText: true,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) {
              if (!_busy) _submit();
            },
          ),
          const SizedBox(height: AppDimensions.spacingM),
          Row(
            children: [
              Expanded(
                child: Text(
                  text('发布后自动更新', 'Auto-update after publishing'),
                  style: theme.typography.caption,
                ),
              ),
              ReederSwitch(
                value: _autoUpdate,
                disabled: _busy,
                onChanged: (value) => setState(() => _autoUpdate = value),
              ),
            ],
          ),
          const SizedBox(height: AppDimensions.spacingS),
          Text(
            text(
              '开启后仅当标签内容变化时重新上传，失败会退避重试；本次 WebDAV 凭据只保存在系统安全存储中，停用时删除。',
              'When on, the feed is re-uploaded only when the tag changes and failures back off; these WebDAV credentials stay in secure storage and are deleted when disabled.',
            ),
            style: theme.typography.caption
                .copyWith(color: theme.secondaryTextColor),
          ),
          if (widget.existingAutoUpdate != null) ...[
            const SizedBox(height: AppDimensions.spacingM),
            Text(
              text(
                '自动更新已开启：${widget.existingAutoUpdate!.directoryUrl}',
                'Auto-update is on: ${widget.existingAutoUpdate!.directoryUrl}',
              ),
              style: theme.typography.caption
                  .copyWith(color: theme.secondaryTextColor),
            ),
            const SizedBox(height: AppDimensions.spacingS),
            ReederButton(
              label: text(
                '停用自动更新（已发布文件仍保留）',
                'Disable auto-update (published file remains)',
              ),
              variant: ReederButtonVariant.text,
              color: theme.destructiveColor,
              disabled: _busy,
              onPressed: widget.onDisableAutoUpdate == null
                  ? null
                  : _disableAutoUpdate,
            ),
          ],
          const SizedBox(height: AppDimensions.spacingM),
          Text(
            text(
              '发布后知道链接的人都能读取。不会使用或保存 WebDAV 备份凭据；重复发布会覆盖同名文件。',
              'Anyone with the link can read it. WebDAV backup credentials are not used or saved; republishing overwrites the same file.',
            ),
            style: theme.typography.caption
                .copyWith(color: theme.secondaryTextColor),
          ),
          if (_error != null) ...[
            const SizedBox(height: AppDimensions.spacingM),
            Text(
              _error!,
              style: theme.typography.caption
                  .copyWith(color: theme.destructiveColor),
            ),
          ],
        ],
      ),
      actions: [
        ReederDialogAction(
          label: text('取消', 'Cancel'),
          dismissOnTap: !_busy,
        ),
        if (widget.existingAutoUpdate != null &&
            widget.onDisableAutoUpdate != null)
          ReederDialogAction(
            label: text('停用自动更新', 'Disable auto-update'),
            isDestructive: true,
            dismissOnTap: false,
            onPressed: _busy ? null : _disableAutoUpdate,
          ),
        ReederDialogAction(
          label: _busy ? text('发布中…', 'Publishing…') : text('发布', 'Publish'),
          isDefault: true,
          dismissOnTap: false,
          onPressed: _busy ? null : _submit,
        ),
      ],
    );
  }
}
