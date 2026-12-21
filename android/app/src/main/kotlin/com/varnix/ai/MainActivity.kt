package com.varnix.ai.ultimateplus

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import ir.myket.billingclient.IabHelper
import ir.myket.billingclient.util.IabResult
import ir.myket.billingclient.util.Purchase

class MainActivity : FlutterActivity() {
    private val channelName = "com.varnix.ai.ultimateplus/myket"
    private val productSku = "varnix_pro_30days"
    private var billingHelper: IabHelper? = null
    private var setupInProgress = false
    private val pendingPurchases = mutableMapOf<String, Purchase>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "initialize" -> initializeBilling(result)
                    "queryPendingPurchase" -> queryPendingPurchase(result)
                    "purchase30DayPass" -> {
                        val payload = call.argument<String>("developerPayload").orEmpty()
                        purchase30DayPass(payload, result)
                    }
                    "consumePurchase" -> {
                        val token = call.argument<String>("purchaseToken").orEmpty()
                        consumePurchase(token, result)
                    }
                    "dispose" -> {
                        billingHelper?.dispose()
                        billingHelper = null
                        pendingPurchases.clear()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun initializeBilling(result: MethodChannel.Result) {
        if (billingHelper != null) {
            result.success(mapOf("ready" to true))
            return
        }
        if (setupInProgress) {
            result.error("BILLING_BUSY", "اتصال به مایکت در حال آماده‌سازی است.", null)
            return
        }
        val publicKey = BuildConfig.MYKET_RSA_KEY
        if (publicKey.isBlank()) {
            result.error("MISSING_RSA_KEY", "کلید عمومی مایکت در تنظیمات ساخت APK قرار نگرفته است.", null)
            return
        }
        setupInProgress = true
        val helper = IabHelper(this, publicKey)
        helper.enableDebugLogging(BuildConfig.DEBUG, "VarnixMyket")
        billingHelper = helper
        helper.startSetup { setupResult: IabResult ->
            setupInProgress = false
            if (setupResult.isSuccess()) {
                result.success(mapOf("ready" to true))
            } else {
                billingHelper?.dispose()
                billingHelper = null
                result.error("MYKET_SETUP_FAILED", setupResult.message, null)
            }
        }
    }

    private fun purchaseReceipt(purchase: Purchase): Map<String, Any?> {
        val token = purchase.getToken()
        pendingPurchases[token] = purchase
        return mapOf(
            "active" to (purchase.getPurchaseState() == 0),
            "sku" to purchase.getSku(),
            "orderId" to purchase.getOrderId(),
            "purchaseTime" to purchase.getPurchaseTime(),
            "originalJson" to purchase.getOriginalJson(),
            "signature" to purchase.getSignature(),
            "purchaseToken" to token
        )
    }

    private fun queryPendingPurchase(result: MethodChannel.Result) {
        val helper = billingHelper
        if (helper == null) {
            result.error("BILLING_NOT_READY", "ابتدا اتصال مایکت را برقرار کنید.", null)
            return
        }
        helper.queryInventoryAsync(true, listOf(productSku)) { queryResult, inventory ->
            if (!queryResult.isSuccess() || inventory == null) {
                result.error("MYKET_QUERY_FAILED", queryResult.message, null)
                return@queryInventoryAsync
            }
            val purchase = inventory.getPurchase(productSku)
            if (purchase == null || purchase.getPurchaseState() != 0) {
                result.success(mapOf("active" to false, "sku" to productSku))
                return@queryInventoryAsync
            }
            result.success(purchaseReceipt(purchase))
        }
    }

    private fun purchase30DayPass(payload: String, result: MethodChannel.Result) {
        val helper = billingHelper
        if (helper == null) {
            result.error("BILLING_NOT_READY", "اتصال مایکت آماده نیست.", null)
            return
        }
        if (payload.isBlank() || payload.length > 128) {
            result.error("INVALID_PURCHASE_PAYLOAD", "شناسه امن خرید معتبر نیست.", null)
            return
        }
        helper.launchPurchaseFlow(
            this,
            productSku,
            { purchaseResult, purchase ->
                if (!purchaseResult.isSuccess() || purchase == null) {
                    result.error("PURCHASE_FAILED", purchaseResult.message, null)
                    return@launchPurchaseFlow
                }
                val valid = purchase.getSku() == productSku &&
                    purchase.getPurchaseState() == 0 &&
                    purchase.getDeveloperPayload() == payload
                if (!valid) {
                    result.error("PURCHASE_INVALID", "تأیید اولیه خرید مایکت ناموفق بود.", null)
                    return@launchPurchaseFlow
                }
                result.success(purchaseReceipt(purchase))
            },
            payload
        )
    }

    private fun consumePurchase(purchaseToken: String, result: MethodChannel.Result) {
        val helper = billingHelper
        if (helper == null) {
            result.error("BILLING_NOT_READY", "اتصال مایکت آماده نیست.", null)
            return
        }
        if (purchaseToken.isBlank() || purchaseToken.length > 512) {
            result.error("INVALID_PURCHASE_TOKEN", "شناسه خرید معتبر نیست.", null)
            return
        }

        val cached = pendingPurchases[purchaseToken]
        if (cached != null) {
            consumeOwnedPurchase(helper, cached, result)
            return
        }

        // If the app was closed before consumption, reload the owned purchase
        // and retry only after the server has verified its signed receipt.
        helper.queryInventoryAsync(false, listOf(productSku)) { queryResult, inventory ->
            if (!queryResult.isSuccess() || inventory == null) {
                result.error("MYKET_QUERY_FAILED", queryResult.message, null)
                return@queryInventoryAsync
            }
            val purchase = inventory.getPurchase(productSku)
            if (purchase == null || purchase.getToken() != purchaseToken) {
                result.error("PURCHASE_NOT_FOUND", "خرید تأییدنشده‌ای برای نهایی‌سازی پیدا نشد.", null)
                return@queryInventoryAsync
            }
            pendingPurchases[purchaseToken] = purchase
            consumeOwnedPurchase(helper, purchase, result)
        }
    }

    private fun consumeOwnedPurchase(
        helper: IabHelper,
        purchase: Purchase,
        result: MethodChannel.Result
    ) {
        helper.consumeAsync(purchase) { consumedPurchase, consumeResult ->
            if (consumeResult.isSuccess()) {
                pendingPurchases.remove(purchase.getToken())
                result.success(true)
            } else {
                result.error("CONSUME_FAILED", consumeResult.message, null)
            }
        }
    }

    override fun onDestroy() {
        billingHelper?.dispose()
        billingHelper = null
        pendingPurchases.clear()
        super.onDestroy()
    }
}
