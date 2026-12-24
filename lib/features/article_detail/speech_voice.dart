import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/database/app_database.dart';

class SpeechVoice {
  const SpeechVoice(this.name, this.locale, this.gender, {this.system});
  final String name, locale, gender;
  final Map<String, String>? system;
  bool get online => system == null;
  String get id =>
      online ? 'edge:$name' : 'system:$locale:${system!['identifier'] ?? name}';
  bool get chinese => !locale.startsWith('en-');
  bool get mandarin => const {
        'zh-cn',
        'zh-hans-cn',
        'cmn-cn',
        'cmn-hans-cn',
        'zh-hans'
      }.contains(locale.toLowerCase());
  bool get cantonese => locale == 'zh-HK' || locale.startsWith('yue');
  String get displayName {
    if (!online) return name;
    final short = name.split('-').last.replaceFirst(RegExp('Neural\$'), '');
    const names = {
      'Xiaoxiao': '晓晓',
      'Xiaoyi': '晓伊',
      'Yunjian': '云健',
      'Yunxi': '云希',
      'Yunxia': '云夏',
      'Yunyang': '云扬',
      'Xiaobei': '晓北',
      'Xiaoni': '晓妮',
      'HsiaoChen': '曉臻',
      'HsiaoYu': '曉雨',
      'YunJhe': '雲哲',
      'HiuGaai': '曉佳',
      'HiuMaan': '曉曼',
      'WanLung': '雲龍'
    };
    return names[short] ?? short;
  }

  static const xiaoxiao =
      SpeechVoice('zh-CN-XiaoxiaoNeural', 'zh-CN', 'female');
  static const jenny = SpeechVoice('en-US-JennyNeural', 'en-US', 'female');
  static bool supported(String locale) =>
      const ['zh-', 'cmn-', 'yue-', 'en-'].any(locale.startsWith);

  static List<SpeechVoice> fromSystem(List voices) {
    final result = <String, SpeechVoice>{};
    for (final v in voices.whereType<Map>()) {
      final name = v['name'];
      final locale = v['locale'];
      if (name is! String ||
          locale is! String ||
          '${v['features']}'.split('\t').contains('notInstalled') ||
          const {'1', 'true'}.contains('${v['network_required']}')) {
        continue;
      }
      final tag = locale.replaceAll('_', '-');
      if (!supported(tag)) continue;
      final voice =
          SpeechVoice(name, tag, '${v['gender']}'.toLowerCase(), system: {
        'name': name,
        'locale': locale,
        if (v['identifier'] is String && v['identifier'] != '')
          'identifier': v['identifier'] as String,
      });
      result[voice.id] = voice;
    }
    return result.values.toList();
  }
}

// Store per-account reading preferences alongside other local display options.
class VoicePreferences {
  VoicePreferences(this.scope);
  final int scope;
  bool online = false;
  double speed = 1;
  final favorites = <String>{};
  final _choices = <String, String>{};
  static const _prefix = 'narration:';
  // Older versions store numeric queue IDs under the same prefix.
  static const _preferences = '$_prefix{%';

  static Future<VoicePreferences> load(int scope) async {
    final prefs = VoicePreferences(scope);
    if (!AppDatabase.isInitialized) return prefs;
    final db = AppDatabase.instance;
    final row = await (db.select(db.homeEntries)
          ..where((e) => e.scope.equals(scope) & e.name.like(_preferences)))
        .getSingleOrNull();
    if (row == null) return prefs;
    final data = jsonDecode(row.name.substring(_prefix.length)) as Map;
    prefs.online = data['online'] == true;
    prefs.speed = (data['speed'] as num).toDouble().clamp(.5, 2);
    prefs.favorites.addAll((data['favorites'] as List).cast<String>());
    prefs._choices.addAll((data['choices'] as Map).cast<String, String>());
    return prefs;
  }

  Future<void> save() async {
    if (!AppDatabase.isInitialized) return;
    final db = AppDatabase.instance;
    final value = jsonEncode({
      'online': online,
      'speed': speed,
      'favorites': favorites.toList(),
      'choices': _choices
    });
    await db.transaction(() async {
      await (db.delete(db.homeEntries)
            ..where((e) => e.scope.equals(scope) & e.name.like(_preferences)))
          .go();
      await db.into(db.homeEntries).insert(
          HomeEntriesCompanion.insert(scope: scope, name: '$_prefix$value'));
    });
  }

  void select(SpeechVoice voice) {
    _choices[voice.chinese ? 'zh' : 'en'] = voice.id;
    if (!voice.online) {
      _choices[voice.chinese ? 'localZh' : 'localEn'] = voice.id;
    }
  }

  bool prefersSystem(bool chinese) =>
      !online ||
      (_choices[chinese ? 'zh' : 'en']?.startsWith('system:') ?? false);

  SpeechVoice? resolve(bool chinese, List<SpeechVoice> local,
      {bool offline = false}) {
    final chosen = _choices[chinese ? 'zh' : 'en'];
    if (online && !offline) {
      if (chosen != null && chosen.startsWith('edge:')) {
        final name = chosen.substring(5);
        return SpeechVoice(name, name.substring(0, name.lastIndexOf('-')), '');
      }
      final selected = local.where((v) => v.id == chosen).firstOrNull;
      if (selected != null) return selected;
      return chinese ? SpeechVoice.xiaoxiao : SpeechVoice.jenny;
    }
    final localId = _choices[chinese ? 'localZh' : 'localEn'];
    final selected = local.where((v) => v.id == localId).firstOrNull;
    if (selected != null) return selected;
    // Cantonese and regional voices are available only by explicit selection.
    final candidates = local.where((v) => chinese ? v.mandarin : !v.chinese);
    return candidates
            .where((v) => v.locale == (chinese ? 'zh-CN' : 'en-US'))
            .firstOrNull ??
        candidates.firstOrNull;
  }
}
