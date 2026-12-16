import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import 'narration.dart';

// No account headers, request logging, retries or redirects to another recipient.
final translationClientProvider = Provider.autoDispose((ref) {
  const timeout = Duration(seconds: 20);
  final client = Dio(BaseOptions(
      connectTimeout: timeout,
      receiveTimeout: timeout,
      sendTimeout: timeout,
      followRedirects: false));
  ref.onDispose(() => client.close(force: true));
  return client;
});

class BilingualPage extends ConsumerStatefulWidget {
  const BilingualPage(
      {super.key, required this.content, required this.account});
  final String content;
  final int? account;
  @override
  ConsumerState<BilingualPage> createState() => _BilingualPageState();
}

class _BilingualPageState extends ConsumerState<BilingualPage> {
  late final paragraphs = articleParagraphs(widget.content);
  final translations = <String>[];
  final cancel = CancelToken();
  String address = '';
  String target = 'zh';
  bool started = false;
  bool failed = false;

  Uri? get endpoint {
    final uri = Uri.tryParse(address);
    if (uri == null ||
        !uri.isScheme('https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.hasQuery) {
      return null;
    }
    return uri;
  }

  Future<void> translate() async {
    final uri = endpoint;
    if (started ||
        uri == null ||
        ref.read(accountSwitchProvider) != widget.account) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => started = true);
    final client = ref.read(translationClientProvider);
    try {
      while (translations.length < paragraphs.length && !cancel.isCancelled) {
        final batch = paragraphs.skip(translations.length).take(8).toList();
        final response = await client.postUri(uri,
            data: {
              'q': batch,
              'source': 'auto',
              'target': target,
              'format': 'text',
            },
            cancelToken: cancel);
        if (!mounted ||
            cancel.isCancelled ||
            ref.read(accountSwitchProvider) != widget.account) {
          return;
        }
        final result = response.data['translatedText'];
        if (result is! List ||
            result.length != batch.length ||
            result.any((s) => s is! String || s.trim().isEmpty)) {
          throw const FormatException();
        }
        setState(() => translations.addAll(result.cast<String>()));
      }
    } catch (_) {
      if (mounted && !cancel.isCancelled) setState(() => failed = true);
    }
  }

  @override
  void dispose() {
    cancel.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final theme = ReederTheme.of(context);
    ref.watch(translationClientProvider);
    ref.listen(accountSwitchProvider, (_, account) {
      if (widget.account != account) {
        cancel.cancel();
        Navigator.of(context).removeRoute(ModalRoute.of(context)!);
      }
    });
    return PopScope(
        onPopInvokedWithResult: (popped, _) {
          if (popped) cancel.cancel();
        },
        child: ReederScaffold(
          navBar: ReederNavBar(
              title: t.bilingual,
              showBackButton: true,
              onBack: () => Navigator.of(context).pop()),
          body: ListView.builder(
              padding: const EdgeInsets.all(20),
              itemCount: paragraphs.length + 1,
              itemBuilder: (_, index) {
                if (index == 0) {
                  if (failed) {
                    return Text(t.translationFailed,
                        style: theme.typography.summary);
                  }
                  if (started) {
                    return translations.length < paragraphs.length
                        ? const CupertinoActivityIndicator()
                        : const SizedBox.shrink();
                  }
                  return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(t.translationConsent,
                            style: theme.typography.summary),
                        const SizedBox(height: 12),
                        CupertinoTextField(
                            placeholder: 'https://…/translate',
                            keyboardType: TextInputType.url,
                            autocorrect: false,
                            enableSuggestions: false,
                            onChanged: (s) =>
                                setState(() => address = s.trim())),
                        const SizedBox(height: 12),
                        CupertinoSlidingSegmentedControl<String>(
                            groupValue: target,
                            children: const {
                              'zh': Text('中文'),
                              'en': Text('English')
                            },
                            onValueChanged: (s) {
                              if (s != null) setState(() => target = s);
                            }),
                        ReederButton.text(
                            label: t.translateNow,
                            onPressed: endpoint == null || paragraphs.isEmpty
                                ? null
                                : translate),
                      ]);
                }
                final i = index - 1;
                return Padding(
                    padding: const EdgeInsets.only(top: 18),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(paragraphs[i], style: theme.typography.body),
                          if (i < translations.length)
                            Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(translations[i],
                                    style: theme.typography.body
                                        .copyWith(color: theme.accentColor))),
                        ]));
              }),
        ));
  }
}
