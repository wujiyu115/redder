import 'package:flutter/services.dart';

/// Selectable launcher icons; the id is shared with Android and iOS.
enum AppIcon {
  standard('default'),
  sunset('sunset'),
  forest('forest');

  const AppIcon(this.id);
  final String id;
}

class AppIconService {
  static const channel = MethodChannel('reeder/app_icon');

  /// Reads the icon currently applied by the operating system.
  static Future<AppIcon> current() async {
    try {
      final id = await channel.invokeMethod<String>('getIcon');
      return AppIcon.values
          .firstWhere((icon) => icon.id == id, orElse: () => AppIcon.standard);
    } on MissingPluginException {
      return AppIcon.standard;
    } on PlatformException {
      return AppIcon.standard;
    }
  }

  /// Switches the launcher icon, returning false when the platform refuses.
  static Future<bool> select(AppIcon icon) async {
    try {
      await channel.invokeMethod<void>('setIcon', {'icon': icon.id});
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
