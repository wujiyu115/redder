import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/app_icon_service.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_toast.dart';
import 'settings_list.dart';

/// App-icon picker shown on the theme settings page.
class AppIconSection extends StatefulWidget {
  const AppIconSection({super.key});

  @override
  State<AppIconSection> createState() => _AppIconSectionState();
}

class _AppIconSectionState extends State<AppIconSection> {
  AppIcon _current = AppIcon.standard;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    AppIconService.current().then((icon) {
      if (mounted) setState(() => _current = icon);
    });
  }

  Future<void> _select(AppIcon icon) async {
    if (_busy || icon == _current) return;
    setState(() => _busy = true);
    final applied = await AppIconService.select(icon);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (applied) _current = icon;
    });
    if (!applied) {
      ReederToast.show(
        context,
        _text(context, '无法切换应用图标', 'Unable to change app icon'),
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    return SettingsSection(
      title: _text(context, '应用图标', 'App Icon'),
      children: [
        for (final icon in AppIcon.values)
          Semantics(
            selected: icon == _current,
            button: true,
            child: ReederListTile(
              title: _label(context, icon),
              leading: _AppIconPreview(colors: _colors(icon)),
              trailing: icon == _current
                  ? Text('✓', style: theme.typography.button)
                  : null,
              disabled: _busy,
              showSeparator: icon != AppIcon.values.last,
              onTap: () => _select(icon),
            ),
          ),
      ],
    );
  }
}

String _text(BuildContext context, String zh, String en) =>
    Localizations.maybeLocaleOf(context)?.languageCode == 'zh' ? zh : en;

String _label(BuildContext context, AppIcon icon) => switch (icon) {
      AppIcon.standard => _text(context, '默认', 'Default'),
      AppIcon.sunset => _text(context, '暖阳', 'Sunset'),
      AppIcon.forest => _text(context, '森林', 'Forest'),
    };

List<Color> _colors(AppIcon icon) => switch (icon) {
      AppIcon.standard => const [Color(0xFF3B9BFF), Color(0xFF0A6CFF)],
      AppIcon.sunset => const [Color(0xFFFF9E3B), Color(0xFFEE4B2B)],
      AppIcon.forest => const [Color(0xFF3BD9A0), Color(0xFF0A9C6C)],
    };

class _AppIconPreview extends StatelessWidget {
  const _AppIconPreview({required this.colors});

  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppDimensions.radiusM),
      child: SizedBox(
        width: 38,
        height: 38,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: colors,
            ),
          ),
          child: const CustomPaint(painter: _IconMarkPainter()),
        ),
      ),
    );
  }
}

/// Draws the same RSS mark as assets/icon/app_icon.svg over the colourway.
class _IconMarkPainter extends CustomPainter {
  const _IconMarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final mark = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.074
      ..strokeCap = StrokeCap.round;
    final base = Offset(size.width * 0.352, size.height * 0.648);
    canvas.drawArc(
      Rect.fromCircle(center: base, radius: size.width * 0.309),
      -math.pi / 2,
      math.pi / 2,
      false,
      mark,
    );
    canvas.drawArc(
      Rect.fromCircle(center: base, radius: size.width * 0.164),
      -math.pi / 2,
      math.pi / 2,
      false,
      mark,
    );
    canvas.drawCircle(
      base,
      size.width * 0.061,
      Paint()..color = const Color(0xFFFFFFFF),
    );
  }

  @override
  bool shouldRepaint(covariant _IconMarkPainter oldDelegate) => false;
}
