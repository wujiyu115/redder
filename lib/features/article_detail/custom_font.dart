import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

class CustomFontRegistry {
  static const family = 'reeder-custom-font';
  static bool loaded = false;

  static Future<String?> pickAndLoad() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['ttf', 'otf'],
      withData: true,
    );
    if (result == null || result.files.single.bytes == null) return null;
    final file = result.files.single;
    final dir = await getApplicationSupportDirectory();
    final target = File('${dir.path}/reading-font.${file.extension ?? 'ttf'}');
    await target.writeAsBytes(file.bytes!, flush: true);
    final loader = FontLoader(CustomFontRegistry.family)
      ..addFont(Future.value(ByteData.sublistView(file.bytes!)));
    await loader.load();
    loaded = true;
    return target.path;
  }
}
