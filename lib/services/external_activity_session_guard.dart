import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Protects the current route while eShokFix awaits an external Android
/// activity started by one of its own workflows (document picker, print
/// sheet or installer). It does not protect ordinary app backgrounding.
class ExternalActivitySessionGuard {
  static const MethodChannel _channel = MethodChannel(
    'com.eshokfix.mobile/session_lifecycle',
  );
  static int _activeOperations = 0;
  static Future<void>? _nativeStart;
  static Future<void> _nativeQueue = Future<void>.value();

  static bool get isActive => _activeOperations > 0;

  static Future<void> _queueNativeState(bool active) {
    final next = _nativeQueue.then((_) async {
      try {
        await _channel.invokeMethod<void>('setExternalActivityActive', {
          'active': active,
        });
      } on MissingPluginException {
        // Unit tests and non-Android embedders have no native lifecycle channel.
      } on PlatformException {
        // The in-memory guard still protects the current Flutter session.
      }
    });
    _nativeQueue = next.catchError((_) {});
    return next;
  }

  static void enter() {
    _activeOperations++;
    if (_activeOperations == 1) {
      _nativeStart = _queueNativeState(true);
    }
  }

  static void leave() {
    if (_activeOperations == 0) return;
    _activeOperations--;
    if (_activeOperations == 0) {
      _nativeStart = null;
      unawaited(_queueNativeState(false));
    }
  }

  static Future<bool> launchAndWaitForResume(
    Future<bool> Function() action,
  ) async {
    enter();
    final resumed = Completer<void>();
    final observer = _ExternalActivityResumeObserver(() {
      if (!resumed.isCompleted) resumed.complete();
    });
    WidgetsBinding.instance.addObserver(observer);
    try {
      await _nativeStart;
      final launched = await action();
      if (launched) await resumed.future;
      return launched;
    } finally {
      WidgetsBinding.instance.removeObserver(observer);
      leave();
    }
  }

  static Future<T> run<T>(Future<T> Function() action) async {
    enter();
    try {
      await _nativeStart;
      return await action();
    } finally {
      leave();
    }
  }
}

class _ExternalActivityResumeObserver extends WidgetsBindingObserver {
  _ExternalActivityResumeObserver(this.onResume);
  final VoidCallback onResume;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) onResume();
  }
}
