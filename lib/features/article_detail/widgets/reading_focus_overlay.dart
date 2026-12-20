import 'package:flutter/widgets.dart';

/// A low-contrast reading ruler that keeps the center band clear while
/// dimming the surrounding paragraphs. It is an overlay, so selection,
/// search, lazy loading and scroll physics remain unchanged.
class ReadingFocusOverlay extends StatelessWidget {
  const ReadingFocusOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Column(
        children: [
          const Expanded(child: ColoredBox(color: Color(0x26000000))),
          Container(
            height: 92,
            decoration: const BoxDecoration(
              border: Border.symmetric(
                horizontal: BorderSide(color: Color(0x55000000), width: 1),
              ),
            ),
          ),
          const Expanded(child: ColoredBox(color: Color(0x26000000))),
        ],
      ),
    );
  }
}
