import 'package:audioplayers/audioplayers.dart';

enum AppSound {
  scanSuccess('sounds/scan_success.wav'),
  scanError('sounds/scan_error.wav'),
  saleComplete('sounds/sale_complete.wav'),
  orderDelivered('sounds/order_delivered.wav'),
  itemCreated('sounds/item_created.wav'),
  notification('sounds/notification.wav');

  const AppSound(this.asset);
  final String asset;
}

class AppSoundService {
  AppSoundService._();
  static final AudioPlayer _player = AudioPlayer();

  static Future<void> play(AppSound sound) async {
    try {
      await _player.stop();
      await _player.play(AssetSource(sound.asset), volume: 0.62);
    } catch (_) {
      // Audio is non-critical and must never interrupt an operation.
    }
  }
}
