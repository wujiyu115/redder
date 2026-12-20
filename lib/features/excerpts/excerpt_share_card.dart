import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

Future<Uint8List> renderExcerptShareCard({
  required String title,
  required String source,
  required String quote,
  required String note,
}) async {
  const size = Size(1080, 1350);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFF8F3E9));

  void drawText(String value, double x, double y, double width, double fontSize,
      {bool bold = false, Color color = const Color(0xFF202124)}) {
    final paragraph = TextPainter(
      text: TextSpan(
          text: value,
          style: TextStyle(
              color: color,
              fontSize: fontSize,
              height: 1.35,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w400)),
      textDirection: TextDirection.ltr,
      maxLines: 12,
    )..layout(maxWidth: width);
    paragraph.paint(canvas, Offset(x, y));
  }

  drawText('REDder', 72, 74, 900, 28,
      bold: true, color: const Color(0xFF9B5C2E));
  drawText(title, 72, 150, 936, 44, bold: true);
  drawText(source, 72, 250, 936, 25, color: const Color(0xFF6E6E6E));
  drawText('“$quote”', 72, 360, 936, 42, bold: true);
  if (note.trim().isNotEmpty) {
    drawText(note.trim(), 72, 760, 936, 30, color: const Color(0xFF555555));
  }
  drawText('reeder', 72, 1240, 936, 22, color: const Color(0xFF888888));

  final image = await recorder.endRecording().toImage(
        size.width.toInt(),
        size.height.toInt(),
      );
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}
