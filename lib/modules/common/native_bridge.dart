import 'package:flutter/services.dart';

/// 与 Android 原生层的桥接：前台保活服务、精确定时、电池优化白名单。
class NativeBridge {
  static const MethodChannel _channel = MethodChannel('cn.fuckzju.app/native');

  static Future<void> startForeground(String title, String text) async {
    try {
      await _channel.invokeMethod('startForeground', {
        'title': title,
        'text': text,
      });
    } catch (_) {}
  }

  static Future<void> updateForeground(String title, String text) async {
    try {
      await _channel.invokeMethod('updateForeground', {
        'title': title,
        'text': text,
      });
    } catch (_) {}
  }

  static Future<void> stopForeground() async {
    try {
      await _channel.invokeMethod('stopForeground');
    } catch (_) {}
  }

  static Future<bool> requestIgnoreBatteryOptimization() async {
    try {
      final ok = await _channel.invokeMethod<bool>('requestIgnoreBatteryOptimization');
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isIgnoringBatteryOptimization() async {
    try {
      final ok = await _channel.invokeMethod<bool>('isIgnoringBatteryOptimization');
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 打开原生 WebView 完成智慧树网页登录（可手动过滑块/异地校验），
  /// 返回抓取到的 Cookie；用户取消时返回 null。
  static Future<Map<String, String>?> zhsWebLogin({
    String username = '',
    String password = '',
  }) async {
    try {
      final res = await _channel.invokeMethod<Object?>('zhsWebLogin', {
        'username': username,
        'password': password,
      });
      if (res is! Map) return null;
      return {
        for (final e in res.entries) '${e.key}': '${e.value}',
      };
    } on PlatformException catch (e) {
      throw Exception(e.message ?? '无法打开网页登录');
    } on MissingPluginException {
      throw Exception('当前平台不支持网页登录');
    }
  }
}
