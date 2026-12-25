import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/data/services/app_icon_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = AppIconService.channel;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('current reads the icon id from the platform', () async {
    messenger.setMockMethodCallHandler(
        channel, (call) async => call.method == 'getIcon' ? 'forest' : null);
    expect(await AppIconService.current(), AppIcon.forest);
  });

  test('current maps unknown ids and missing channels to the default icon',
      () async {
    messenger.setMockMethodCallHandler(
        channel, (call) async => call.method == 'getIcon' ? 'mystery' : null);
    expect(await AppIconService.current(), AppIcon.standard);

    messenger.setMockMethodCallHandler(channel, null);
    expect(await AppIconService.current(), AppIcon.standard);
  });

  test('select forwards the icon id and reports platform failures', () async {
    MethodCall? received;
    messenger.setMockMethodCallHandler(channel, (call) async {
      received = call;
      return null;
    });
    expect(await AppIconService.select(AppIcon.sunset), isTrue);
    expect(received?.method, 'setIcon');
    expect(received?.arguments, {'icon': 'sunset'});

    messenger.setMockMethodCallHandler(
        channel, (call) async => throw PlatformException(code: 'icon_error'));
    expect(await AppIconService.select(AppIcon.forest), isFalse);

    messenger.setMockMethodCallHandler(channel, null);
    expect(await AppIconService.select(AppIcon.forest), isFalse);
  });
}
