import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/providers/account_provider.dart';
import '../../../shared/widgets/reeder_button.dart';
import '../../../shared/widgets/reeder_dialog.dart';
import '../../../shared/widgets/reeder_popup_menu.dart';
import '../../../shared/widgets/reeder_toast.dart';
import '../../podcast_player/podcast_controller.dart';
import '../edge_speech.dart';
import '../narration.dart';
import '../speech_voice.dart';

final onlineVoicesProvider =
    FutureProvider.autoDispose((ref) => EdgeSpeech.voices());

Future<void> showVoices(BuildContext context, WidgetRef ref) async {
  final player = ref.read(narrationProvider.notifier);
  final current = ref.read(narrationProvider);
  final resume = current != null && !current.paused;
  if (resume) player.togglePause();
  final theme = ReederTheme.of(context);
  final scope = ref.read(accountSwitchProvider) ?? 0;
  try {
    await showCupertinoModalPopup<void>(
        context: context,
        builder: (_) => ReederTheme(
            data: theme,
            child: _Voices(
                scope, current?.document.sentences[current.index].chinese)));
  } finally {
    await player.stopPreview();
    if (resume &&
        context.mounted &&
        ref.read(narrationProvider)?.document == current.document &&
        ref.read(narrationProvider)?.paused == true) {
      player.togglePause();
    }
  }
}

class _Voices extends ConsumerStatefulWidget {
  const _Voices(this.scope, this.chinese);
  final int scope;
  final bool? chinese;
  @override
  ConsumerState<_Voices> createState() => _VoicesState();
}

class _VoicesState extends ConsumerState<_Voices> {
  late final player = ref.read(narrationProvider.notifier);
  VoicePreferences? _prefs;
  List<SpeechVoice> _local = [];
  String _engine = 'all', _filter = 'all', _query = '';
  late String _language = widget.chinese == null
      ? 'all'
      : widget.chinese!
          ? 'zh'
          : 'en';
  String? _preview;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await VoicePreferences.load(widget.scope);
    final voices = await player.systemVoices();
    if (!mounted) return;
    setState(() {
      _prefs = prefs;
      _local = voices;
    });
  }

  bool get _active =>
      mounted && (ref.read(accountSwitchProvider) ?? 0) == widget.scope;

  Future<void> _save(void Function(VoicePreferences) change,
      {bool voice = true, bool close = false}) async {
    if (!_active || _saving) return;
    setState(() => _saving = true);
    try {
      final prefs = await VoicePreferences.load(widget.scope);
      if (!_active) return;
      change(prefs);
      await prefs.save();
      if (!_active) return;
      if (voice) {
        await player.stopPreview();
        if (!_active) return;
        player.changeVoice(prefs);
      }
      setState(() {
        if (voice) _preview = null;
        _prefs = prefs;
        if (!prefs.online) _engine = 'all';
      });
      if (mounted && close) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        ReederToast.show(context, AppLocalizations.of(context)!.voiceSaveFailed,
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggleOnline(bool enabled) async {
    if (enabled) {
      final t = AppLocalizations.of(context)!;
      final ok = await ReederDialog.show<bool>(
          context: context,
          builder: (_) => ReederDialog(
                  title: t.onlineVoices,
                  message: t.voiceConsent,
                  actions: [
                    ReederDialogAction(label: t.offlineOnly),
                    ReederDialogAction(
                        label: t.enableOnline, value: true, isDefault: true),
                  ]));
      if (ok != true) return;
    }
    await _save((prefs) => prefs.online = enabled);
  }

  Future<void> _listen(SpeechVoice voice) async {
    final stop = _preview == voice.id;
    setState(() => _preview = stop ? null : voice.id);
    await player.stopPreview();
    if (!mounted || stop || !_active || _preview != voice.id) return;
    final t = AppLocalizations.of(context)!;
    final ok = await player.preview(
        voice, voice.chinese ? t.voiceSampleZh : t.voiceSampleEn, () async {
      if (mounted && ref.exists(podcastControllerProvider)) {
        await ref.read(podcastControllerProvider.notifier).pauseForNarration();
      }
    });
    if (!mounted || !_active || _preview != voice.id) return;
    setState(() => _preview = null);
    if (!ok) ReederToast.show(context, t.previewFailed, isError: true);
  }

  Widget _menu(String title, String value, Map<String, String> options,
      ValueChanged<String> change) {
    final theme = ReederTheme.of(context);
    return Builder(
        builder: (button) => CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              onPressed: () async {
                final box = button.findRenderObject()! as RenderBox;
                final selected = await ReederPopupMenu.show(
                    context: context,
                    position: box.localToGlobal(Offset(0, box.size.height)),
                    width: 190,
                    items: [
                      for (final e in options.entries)
                        ReederPopupMenuItem(
                            id: e.key,
                            label: e.value,
                            icon: value == e.key
                                ? const Icon(CupertinoIcons.check_mark)
                                : null)
                    ]);
                if (mounted && selected != null) {
                  setState(() => change(selected));
                }
              },
              child: Row(children: [
                Expanded(child: Text(title, style: theme.typography.body)),
                Text(options[value]!, style: theme.typography.summary),
                Icon(CupertinoIcons.chevron_down,
                    size: 15, color: theme.secondaryTextColor)
              ]),
            ));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(accountSwitchProvider, (_, __) {
      if (!_active) Navigator.pop(context);
    });
    final t = AppLocalizations.of(context)!;
    final theme = ReederTheme.of(context);
    final prefs = _prefs;
    final remote =
        prefs?.online == true ? ref.watch(onlineVoicesProvider) : null;
    final media = MediaQuery.of(context);
    return Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: SizedBox(
          height: (media.size.height -
                  media.padding.top -
                  media.viewInsets.bottom) *
              .87,
          child: DecoratedBox(
            decoration: BoxDecoration(
                color: theme.backgroundColor,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(22))),
            child: SafeArea(
                top: false,
                child: Column(children: [
                  Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.only(top: 10),
                      decoration: BoxDecoration(
                          color: theme.tertiaryTextColor,
                          borderRadius: BorderRadius.circular(4))),
                  Row(children: [
                    ReederButton.icon(
                        label: t.cancel,
                        icon: const Icon(CupertinoIcons.chevron_down),
                        onPressed: () => Navigator.pop(context)),
                    Expanded(
                        child: Text(t.chooseVoice,
                            textAlign: TextAlign.center,
                            style: theme.typography.navBarTitle)),
                    const SizedBox(width: 44),
                  ]),
                  Expanded(
                      child: prefs == null
                          ? const Center(child: CupertinoActivityIndicator())
                          : ListView(
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 4),
                              children: [
                                  DecoratedBox(
                                      decoration: BoxDecoration(
                                          color: theme.secondaryBackgroundColor,
                                          borderRadius:
                                              BorderRadius.circular(14)),
                                      child: Column(children: [
                                        Padding(
                                            padding: const EdgeInsets.fromLTRB(
                                                12, 8, 10, 4),
                                            child: Row(children: [
                                              Expanded(
                                                  child: Text(t.onlineVoices,
                                                      style: theme
                                                          .typography.body)),
                                              CupertinoSwitch(
                                                  value: prefs.online,
                                                  onChanged: _saving
                                                      ? null
                                                      : _toggleOnline),
                                            ])),
                                        _menu(
                                            t.voiceEngine,
                                            _engine,
                                            {
                                              'all': t.all,
                                              if (prefs.online)
                                                'edge': 'Edge TTS',
                                              'system': 'System TTS'
                                            },
                                            (s) => _engine = s),
                                        _menu(
                                            t.voiceLanguage,
                                            _language,
                                            {
                                              'all': t.all,
                                              'zh': t.chineseVoice,
                                              'cn': t.mandarinVoice,
                                              'hk': t.cantoneseVoice,
                                              'en': t.englishVoice
                                            },
                                            (s) => _language = s),
                                      ])),
                                  const SizedBox(height: 12),
                                  CupertinoSearchTextField(
                                      placeholder: t.filterVoices,
                                      onChanged: (v) => setState(() =>
                                          _query = v.trim().toLowerCase())),
                                  const SizedBox(height: 10),
                                  CupertinoSlidingSegmentedControl<String>(
                                      groupValue: _filter,
                                      children: {
                                        for (final e in {
                                          'all': t.all,
                                          'female': t.femaleVoice,
                                          'male': t.maleVoice,
                                          'favorites': t.voiceFavorites
                                        }.entries)
                                          e.key: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              child: Text(e.value,
                                                  style:
                                                      theme.typography.summary))
                                      },
                                      onValueChanged: (s) {
                                        if (s != null) {
                                          setState(() => _filter = s);
                                        }
                                      }),
                                  Padding(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 10),
                                      child: Text(t.voiceSelectionHint,
                                          style: theme.typography.caption)),
                                  if (remote?.isLoading == true)
                                    const CupertinoActivityIndicator(),
                                  if (remote?.hasError == true)
                                    ReederButton.text(
                                        label:
                                            '${t.voiceLoadFailed} · ${t.retry}',
                                        onPressed: () => ref
                                            .invalidate(onlineVoicesProvider)),
                                  ..._rows(prefs, remote?.valueOrNull ?? [], t,
                                      theme),
                                ])),
                ])),
          ),
        ));
  }

  Iterable<Widget> _rows(VoicePreferences prefs, List<SpeechVoice> online,
      AppLocalizations t, ReederThemeData theme) sync* {
    final selected = {
      for (final zh in [true, false]) prefs.resolve(zh, _local)?.id
    };
    var any = false;
    for (final list in [online, _local]) {
      var header = false;
      for (final v in list) {
        if (_engine != 'all' && _engine != (v.online ? 'edge' : 'system')) {
          continue;
        }
        if (_language == 'zh' && !v.chinese ||
            _language == 'en' && v.chinese ||
            _language == 'cn' && !v.mandarin ||
            _language == 'hk' && !v.cantonese) {
          continue;
        }
        final favorite = prefs.favorites.contains(v.id);
        if (_filter == 'favorites'
            ? !favorite
            : _filter != 'all' && v.gender != _filter) {
          continue;
        }
        if (!'${v.name} ${v.displayName} ${v.locale}'
            .toLowerCase()
            .contains(_query)) {
          continue;
        }
        if (!header) {
          header = any = true;
          yield Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 4),
              child: Text(v.online ? 'Edge TTS' : 'System TTS',
                  style: theme.typography.sectionHeader));
        }
        final preview = _preview == v.id;
        final info = [
          v.locale,
          if (v.gender == 'female') t.femaleVoice,
          if (v.gender == 'male') t.maleVoice
        ].join(' · ');
        yield Container(
            key: ValueKey(v.id),
            decoration: BoxDecoration(
                border: Border(
                    bottom:
                        BorderSide(color: theme.separatorColor, width: .5))),
            child: Row(children: [
              ReederButton.icon(
                  label:
                      '${preview ? t.stopPreview : t.previewVoice} ${v.displayName}',
                  icon: Icon(preview
                      ? CupertinoIcons.stop_circle_fill
                      : CupertinoIcons.play_circle_fill),
                  onPressed: () => _listen(v)),
              Expanded(
                  child: CupertinoButton(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      onPressed: _saving
                          ? null
                          : () => _save((p) => p.select(v), close: true),
                      child: Row(children: [
                        Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              Text(v.displayName, style: theme.typography.body),
                              Text(info, style: theme.typography.caption),
                            ])),
                        if (selected.contains(v.id))
                          Icon(CupertinoIcons.check_mark,
                              color: theme.accentColor, size: 18)
                      ]))),
              ReederButton.icon(
                  label: '${t.favorite} ${v.displayName}',
                  icon: Icon(favorite
                      ? CupertinoIcons.heart_fill
                      : CupertinoIcons.heart),
                  onPressed: () => _save((p) {
                        if (!p.favorites.add(v.id)) p.favorites.remove(v.id);
                      }, voice: false)),
            ]));
      }
    }
    if (!any) {
      yield Padding(
          padding: const EdgeInsets.all(20),
          child: Text(t.noResultsFound,
              style: theme.typography.summary, textAlign: TextAlign.center));
    }
  }
}
