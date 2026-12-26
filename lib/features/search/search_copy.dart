import 'package:flutter/widgets.dart';

/// Search copy added after the l10n catalogs were last generated.
///
/// Keep this local until the catalogs are regenerated; move these strings
/// into `lib/l10n/*.arb` then.
String searchCopy(BuildContext context, {required String zh, required String en}) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;
