import 'package:flutter/services.dart';

enum AppSound {
  scanSuccess('scan_success'),
  scanError('scan_error'),
  saleComplete('sale_complete'),
  orderDelivered('order_delivered'),
  itemCreated('item_created'),
  notification('notification');

  const AppSound(this.asset);
  final String asset;
}

class AppSoundService {
  AppSoundService._();

  static const MethodChannel _channel =
      MethodChannel('com.eshokfix.mobile/app_sounds');

  static Future<void> play(AppSound sound) async {
    try {
      await _channel.invokeMethod<void>('play', {'sound': sound.asset});
    } catch (_) {
      // Audio is non-critical and must never interrupt an operation.
    }
  }
}
