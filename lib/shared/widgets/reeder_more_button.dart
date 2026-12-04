import 'package:flutter/cupertino.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../core/theme/app_theme.dart';
import 'reeder_button.dart';

/// A named menu trigger that reports its anchor to the existing popup menus.
class ReederMoreButton extends StatelessWidget {
  const ReederMoreButton({super.key, required this.onPressed, this.label});

  final ValueChanged<Offset> onPressed;
  final String? label;

  @override
  Widget build(BuildContext context) {
    return ReederButton.icon(
      label: label ?? AppLocalizations.of(context)!.moreActions,
      icon: Icon(CupertinoIcons.ellipsis,
          size: 20, color: ReederTheme.of(context).iconColor),
      onPressed: () {
        final box = context.findRenderObject()! as RenderBox;
        onPressed(box.localToGlobal(box.size.bottomRight(Offset.zero)));
      },
    );
  }
}
