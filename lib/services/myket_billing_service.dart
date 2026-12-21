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

  static Future<bool> _hasServerEntitlement() async {
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;
    if (user == null) return false;

    final profile = await client
        .from('profiles')
        .select('role,plan_code,plan_expires_at')
        .eq('id', user.id)
        .maybeSingle();

    final role = (profile?['role'] ?? '').toString().toLowerCase();
    final plan = (profile?['plan_code'] ?? 'free').toString().toLowerCase();
    if (role == 'admin' || plan == 'owner') return true;

    final expiryValue = profile?['plan_expires_at'];
    final expiry = expiryValue == null
        ? null
        : DateTime.tryParse(expiryValue.toString());
    return plan == 'pro' && expiry != null && expiry.isAfter(DateTime.now());
  }

  static Future<bool> isProfessionalActive() async {
    // The database is authoritative: consumed Myket items are no longer in
    // the store inventory, but their server-side 30-day entitlement remains.
    if (await _hasServerEntitlement()) return true;

    final response = await _channel
        .invokeMethod<Map<dynamic, dynamic>>('queryPendingPurchase');
    await _verifyReceipt(response);
    return _hasServerEntitlement();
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
