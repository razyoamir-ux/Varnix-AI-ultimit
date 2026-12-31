import 'package:myket_iap/myket_iap.dart';
import 'package:myket_iap/util/iab_result.dart';
import 'package:myket_iap/util/purchase.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class MyketPurchaseService {
  MyketPurchaseService._();

  static const String productId = 'varnix_pro_30days';
  static const String _rsaKey = String.fromEnvironment('MYKET_RSA_KEY');
  static bool _initialized = false;

  static Future<void> _initialize() async {
    if (_initialized) return;
    if (_rsaKey.trim().isEmpty) {
      throw Exception(
        'کلید عمومی مایکت هنوز برای نسخه اندروید تنظیم نشده است. '
        'مدیر برنامه باید MYKET_RSA_KEY را در تنظیمات ساخت و Supabase ثبت کند.',
      );
    }
    final result = await MyketIAP.init(
      rsaKey: _rsaKey,
      enableDebugLogging: false,
    );
    if (result == null || !result.isSuccess()) {
      throw Exception(result?.mMessage ?? 'اتصال به سرویس پرداخت مایکت برقرار نشد.');
    }
    _initialized = true;
  }

  static Map<String, dynamic> _asMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    throw Exception('پاسخ سرویس پرداخت قابل خواندن نیست.');
  }

  static Future<Map<String, dynamic>> purchasePro30Days() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null || user.emailConfirmedAt == null) {
      throw Exception('برای خرید نسخه حرفه‌ای ابتدا وارد حساب تأییدشده شو.');
    }

    await _initialize();

    final created = await Supabase.instance.client.functions.invoke(
      'myket-verify-v2',
      body: {'action': 'create'},
    );
    final createdData = _asMap(created.data);
    final developerPayload = (createdData['developer_payload'] ?? '').toString();
    if (developerPayload.isEmpty) {
      throw Exception('ساخت درخواست امن خرید ناموفق بود.');
    }

    final flow = await MyketIAP.launchPurchaseFlow(
      sku: productId,
      payload: developerPayload,
    );
    final IabResult? flowResult = flow[MyketIAP.RESULT] as IabResult?;
    final Purchase? purchase = flow[MyketIAP.PURCHASE] as Purchase?;
    if (flowResult == null || !flowResult.isSuccess()) {
      final message = flowResult?.mMessage ?? 'خرید توسط مایکت تکمیل نشد.';
      throw Exception(message);
    }
    if (purchase == null ||
        purchase.mSku != productId ||
        purchase.mPurchaseState != 0) {
      throw Exception('رسید خرید مایکت معتبر یا کامل نیست.');
    }
    final receiptPayload = purchase.mDeveloperPayload ?? '';
    if (receiptPayload.isNotEmpty && receiptPayload != developerPayload) {
      throw Exception('شناسه امنیتی رسید با درخواست خرید مطابقت ندارد.');
    }
    return _verifyAndConsume(purchase);
  }

  static Future<Map<String, dynamic>> _verifyAndConsume(Purchase purchase) async {
    final verified = await Supabase.instance.client.functions.invoke(
      'myket-verify-v2',
      body: {
        'action': 'verify',
        'original_json': purchase.mOriginalJson,
        'signature': purchase.mSignature,
      },
    );
    final verifiedData = _asMap(verified.data);
    if (verifiedData['verified'] != true || verifiedData['active'] != true) {
      throw Exception(
        (verifiedData['message'] ?? verifiedData['error'] ??
                'خرید تأیید نشد؛ اشتراک فعال نشد.')
            .toString(),
      );
    }

    bool consumed = false;
    String consumeMessage = '';
    try {
      final consumeResponse = await MyketIAP.consume(purchase: purchase);
      final IabResult? consumeResult =
          consumeResponse[MyketIAP.RESULT] as IabResult?;
      consumed = consumeResult?.isSuccess() == true;
      if (!consumed) consumeMessage = consumeResult?.mMessage ?? 'مصرف رسید تکمیل نشد.';
    } catch (error) {
      consumeMessage = error.toString();
    }
    return {
      'verified': true,
      'active': true,
      'expires_at': verifiedData['expires_at'],
      'consumed': consumed,
      'consume_message': consumeMessage,
    };
  }

  static Future<Map<String, dynamic>?> recoverPendingProPurchase() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null || user.emailConfirmedAt == null) {
      throw Exception('برای بررسی خرید قبلی ابتدا وارد حساب تأییدشده شو.');
    }
    await _initialize();
    final response = await MyketIAP.queryInventory(
      querySkuDetails: false,
      skus: [productId],
    );
    final IabResult? result = response[MyketIAP.RESULT] as IabResult?;
    if (result == null || !result.isSuccess()) {
      throw Exception(result?.mMessage ?? 'بررسی خریدهای قبلی مایکت ناموفق بود.');
    }
    final inventory = response[MyketIAP.INVENTORY];
    final Purchase? purchase = inventory?.mPurchaseMap?[productId] as Purchase?;
    if (purchase == null) return null;
    return _verifyAndConsume(purchase);
  }
}
