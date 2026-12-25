import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'settings_provider.dart';

/// Persisted shape of feed avatars in article lists.
enum AvatarStyle {
  rounded,
  circle,
  square;

  static AvatarStyle fromStored(String? value) => switch (value) {
        'circle' => AvatarStyle.circle,
        'square' => AvatarStyle.square,
        _ => AvatarStyle.rounded,
      };
}

/// Current avatar style from the persisted settings row.
final avatarStyleProvider = Provider<AvatarStyle>((ref) {
  return AvatarStyle.fromStored(
    ref.watch(settingsProvider).whenOrNull(data: (s) => s.avatarStyle),
  );
});
