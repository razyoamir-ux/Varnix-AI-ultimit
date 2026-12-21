import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class MyketBillingService {
  static const MethodChannel _channel =
      MethodChannel('com.varnix.ai.ultimateplus/myket');

  static Future<void> initialize() async {
    await _channel.invokeMethod<Map<dynamic, dynamic>>('initialize');
  }

  static Future<bool> _verifyReceipt(Map<dynamic, dynamic>? receipt) async {
    if (receipt == null || receipt['active'] != true) return false;

    final originalJson = receipt['originalJson']?.toString() ?? '';
    final signature = receipt['signature']?.toString() ?? '';
    if (originalJson.isEmpty || signature.isEmpty) {
      throw StateError('رسید امضاشده مایکت از دستگاه دریافت نشد.');
    }

    final response = await Supabase.instance.client.functions.invoke(
      'myket-verify-v2',
      body: {
        'action': 'verify',
        'original_json': originalJson,
        'signature': signature,
      },
    );
    final data = response.data;
    if (response.status < 200 || response.status >= 300 ||
        data is! Map || data['error'] != null) {
      final message = data is Map
          ? data['error']?.toString()
          : null;
      throw StateError(message ?? 'اعتبارسنجی خرید در سرور ناموفق بود.');
    }
    if (data['verified'] == true) {
      final purchaseToken = receipt['purchaseToken']?.toString() ?? '';
      if (purchaseToken.isEmpty) {
        throw StateError('شناسه خرید برای نهایی‌کردن تراکنش موجود نیست.');
      }
      final consumed = await _channel.invokeMethod<bool>(
        'consumePurchase',
        {'purchaseToken': purchaseToken},
      );
      if (consumed != true) {
        throw StateError('خرید تأیید شد، اما نهایی‌سازی آن در مایکت انجام نشد. دوباره بازیابی را بزن.');
      }
    }
    return data['verified'] == true && data['active'] == true;
  }

  static Future<bool> isProfessionalActive() async {
    final response = await _channel
        .invokeMethod<Map<dynamic, dynamic>>('queryPendingPurchase');
    return _verifyReceipt(response);
  }

  static Future<bool> purchase30DayPass() async {
    final session = await Supabase.instance.client.functions.invoke(
      'myket-verify-v2',
      body: {'action': 'create'},
    );
    final sessionData = session.data;
    if (session.status < 200 || session.status >= 300 ||
        sessionData is! Map ||
        sessionData['developer_payload'] is! String) {
      final message = sessionData is Map
          ? sessionData['error']?.toString()
          : null;
      throw StateError(message ?? 'ساخت درخواست امن خرید ناموفق بود.');
    }

    final payload = sessionData['developer_payload'] as String;
    final receipt = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'purchase30DayPass',
      {'developerPayload': payload},
    );
    return _verifyReceipt(receipt);
  }
}
