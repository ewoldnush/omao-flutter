import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/unity_message.dart';

void main() {
  test('core.platform.unity-message.roundtrips-json', () {
    const message = UnityMessage(
      type: FlutterToUnityMessages.bluetoothState,
      data: {'connected': true, 'intensity': 66},
    );

    final restored = UnityMessage.fromJson(message.toJson());

    expect(restored, message);
    expect(restored.type, FlutterToUnityMessages.bluetoothState);
    expect(restored.data, {'connected': true, 'intensity': 66});
  });
}
