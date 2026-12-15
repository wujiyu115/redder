import 'package:flutter/widgets.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/reeder_section_header.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_option_tile.dart';
import '../../shared/widgets/reeder_switch.dart';

class SettingsList extends StatelessWidget {
  const SettingsList({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    return ColoredBox(
      color:
          theme.isDark ? theme.backgroundColor : theme.secondaryBackgroundColor,
      child: SafeArea(
        top: false,
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints:
                const BoxConstraints(maxWidth: AppDimensions.maxContentWidth),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
              children: children,
            ),
          ),
        ),
      ),
    );
  }
}

class SettingsPicker<T> extends StatelessWidget {
  const SettingsPicker(
      {super.key,
      required this.title,
      this.subtitle,
      required this.value,
      required this.options,
      required this.label,
      required this.onChanged,
      this.last = false});

  final String title;
  final String? subtitle;
  final T value;
  final List<T> options;
  final String Function(T) label;
  final ValueChanged<T> onChanged;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    return ReederListTile(
      title: title,
      subtitle: subtitle,
      trailing: Text(label(value), style: theme.typography.summary),
      showSeparator: !last,
      showDisclosure: true,
      onTap: () async {
        final selected = await ReederDialog.show<T>(
          context: context,
          builder: (ctx) => ReederDialog(
            title: title,
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final option in options)
                ReederOptionTile(
                  label: label(option),
                  isSelected: option == value,
                  onTap: () => Navigator.of(ctx).pop(option),
                ),
            ]),
          ),
        );
        if (context.mounted && selected != null && selected != value) {
          onChanged(selected);
        }
      },
    );
  }
}

class SettingsToggle extends StatelessWidget {
  const SettingsToggle(
      {super.key,
      required this.title,
      this.subtitle,
      required this.value,
      required this.onChanged,
      this.last = false});

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool last;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Semantics(
        toggled: value,
        enabled: onChanged != null,
        child: ReederListTile(
          title: title,
          subtitle: subtitle,
          disabled: onChanged == null,
          showSeparator: !last,
          onTap: () => onChanged?.call(!value),
          trailing: IgnorePointer(
              child: ReederSwitch(value: value, disabled: onChanged == null)),
        ),
      ),
    );
  }
}

class SettingsSection extends StatelessWidget {
  const SettingsSection({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null)
          ReederSectionHeader(
              title: title!, padding: const EdgeInsets.fromLTRB(12, 20, 12, 8))
        else
          const SizedBox(height: AppDimensions.spacingL),
        ClipRRect(
          borderRadius: BorderRadius.circular(AppDimensions.radius),
          child: ColoredBox(
            color: ReederTheme.of(context).cardBackgroundColor,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children),
          ),
        ),
      ],
    );
  }
}
