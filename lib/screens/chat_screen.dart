import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/chat_message.dart';
import '../models/app_settings.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../widgets/message_bubble.dart';
import '../widgets/typing_indicator.dart';
import '../services/backend_service.dart';
import '../services/conversation_sync_service.dart';
import '../services/myket_purchase_service.dart';
import 'auth_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final StorageService _storage = StorageService();
  final ApiService _api = ApiService();
  final ConversationSyncService _conversationSync = ConversationSyncService();
  String? _activeConversationId;

  List<ChatMessage> _messages = [];
  AppSettings _settings = AppSettings();
  bool _isLoading = false;
  bool _isInitialized = false;
  bool _isPro = false;
  bool _isPurchasingPro = false;
  String _selectedModel = 'openrouter/free';
  List<Map<String, dynamic>> _availableModels = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final settings = await _storage.loadSettings();
    final history = await _storage.loadChatHistory();
    var initialHistory = history;
    String? activeConversationId;
    try {
      final synced = await _conversationSync.loadLatestConversation();
      if (synced != null) {
        initialHistory = synced.messages;
        activeConversationId = synced.id;
      }
    } catch (_) {
      // Keep local history available if the network is temporarily offline.
    }
    final remoteSettings = await BackendService.loadRemoteSettings(settings);
    var isPro = false;
    try {
      final user = Supabase.instance.client.auth.currentUser;
      if (user != null) {
        final profile = await Supabase.instance.client.from('profiles').select('plan_code,plan_expires_at').eq('id', user.id).maybeSingle();
        final plan = (profile?['plan_code'] ?? 'free').toString().toLowerCase();
        final expiry = profile?['plan_expires_at'];
        isPro = plan == 'owner' || (plan == 'pro' && (expiry == null || DateTime.tryParse(expiry.toString())?.isAfter(DateTime.now()) == true));
      }
    } catch (_) {}
    List<Map<String, dynamic>> models = [];
    try {
      final rows = await Supabase.instance.client
          .from('ai_models')
          .select('model_id,display_name,provider,requires_pro,is_active')
          .eq('is_active', true)
          .order('sort_order');
      models = (rows as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
    } catch (_) {
      // Keep a safe fallback if the model catalog is temporarily unavailable.
    }
    if (models.isEmpty) {
      models = [
        {'model_id': 'openrouter/free', 'display_name': 'OpenRouter Free', 'provider': 'openrouter', 'requires_pro': false},
      ];
    }
    final savedModel = remoteSettings.model.isNotEmpty
        ? remoteSettings.model
        : 'openrouter/free';
    await _storage.saveSettings(remoteSettings);
    if (!mounted) return;
    setState(() {
      _settings = remoteSettings;
      _messages = initialHistory;
      _activeConversationId = activeConversationId;
      _availableModels = models;
      _isPro = isPro;
      _selectedModel = models.any((m) => m['model_id'] == savedModel && (isPro || m['requires_pro'] != true))
          ? savedModel
          : (models.firstWhere((m) => m['requires_pro'] != true, orElse: () => models.first)['model_id'] as String);
      _isInitialized = true;
    });
    _scrollToBottom();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _sendMessage() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _isLoading) return;

    final userMsg = ChatMessage(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      role: 'user',
      content: text,
      timestamp: DateTime.now(),
    );

    setState(() {
      _messages.add(userMsg);
      _isLoading = true;
      _controller.clear();
    });
    _scrollToBottom();
    await _storage.saveChatHistory(_messages);

    // Share this conversation with the Web and Windows clients.
    try {
      if (_activeConversationId == null) {
        _activeConversationId = await _conversationSync.createConversation(
          title: text,
          initialMessages: _messages,
        );
      } else {
        await _conversationSync.appendMessage(_activeConversationId!, userMsg);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('ذخیره ابری موقتاً انجام نشد؛ گفتگو روی همین دستگاه ادامه پیدا می‌کند.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }

    try {
      final selected = _availableModels.firstWhere(
        (m) => m['model_id'] == _selectedModel,
        orElse: () => {'provider': 'openrouter'},
      );
      final providerId = (selected['provider'] ?? 'openrouter').toString();
      final providerKey = await _storage.getProviderApiKey(providerId);
      final reply = await _api.sendMessage(
        history: _messages.sublist(0, _messages.length - 1),
        userMessage: text,
        model: _selectedModel,
        providerId: providerId,
        providerApiKey: providerKey,
        conversationId: _activeConversationId,
      );

      final aiMsg = ChatMessage(
        id: (DateTime.now().millisecondsSinceEpoch + 1).toString(),
        role: 'assistant',
        content: reply,
        timestamp: DateTime.now(),
      );

      setState(() {
        _messages.add(aiMsg);
        _isLoading = false;
      });
      await _storage.saveChatHistory(_messages);
      if (_activeConversationId != null) {
        try {
          await _conversationSync.appendMessage(_activeConversationId!, aiMsg);
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('پاسخ ذخیره شد، اما همگام‌سازی ابری آن ناموفق بود.')),
            );
          }
        }
      }
    } catch (e) {
      setState(() => _isLoading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: Colors.red.shade800,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    }
    _scrollToBottom();
  }

  Future<void> _startNewConversation() async {
    setState(() {
      _messages = [];
      _activeConversationId = null;
    });
    await _storage.clearChatHistory();
    _scrollToBottom();
  }

  Future<void> _pickDesktopTextFile() async {
    if (!Platform.isWindows) return;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['txt', 'md', 'csv', 'json'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.single;
      final bytes = file.bytes;
      if (bytes == null) {
        throw Exception('خواندن فایل انتخاب‌شده ممکن نشد.');
      }
      final content = utf8.decode(bytes, allowMalformed: true);
      if (content.length > 20000) {
        throw Exception('حداکثر ۲۰ هزار نویسه از هر فایل قابل ارسال است.');
      }
      final existing = _controller.text.trim();
      _controller.text = [
        if (existing.isNotEmpty) existing,
        'محتوای فایل انتخاب‌شده (' + file.name + '):',
        content,
      ].join('\n\n');
      _controller.selection = TextSelection.collapsed(
        offset: _controller.text.length,
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
        );
      }
    }
  }

  Future<void> _searchMessages() async {
    final controller = TextEditingController();
    final query = await showDialog<String>(
      context: context,
      builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
        backgroundColor: const Color(0xFF111D30),
        title: const Text('جست‌وجو در گفتگو', style: TextStyle(color: Colors.white)),
        content: TextField(controller: controller, autofocus: true, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(hintText: 'عبارت موردنظر را بنویسید', hintStyle: TextStyle(color: Colors.white54)), onSubmitted: (v) => Navigator.pop(ctx, v.trim())),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('انصراف')), TextButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('جست‌وجو'))],
      )),
    );
    controller.dispose();
    if (query == null || query.isEmpty || !mounted) return;
    final matches = _messages.where((m) => m.content.toLowerCase().contains(query.toLowerCase())).toList();
    await showDialog<void>(context: context, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
      backgroundColor: const Color(0xFF111D30),
      title: Text('نتایج جست‌وجو (${matches.length})', style: const TextStyle(color: Colors.white)),
      content: SizedBox(width: double.maxFinite, child: matches.isEmpty
        ? const Text('موردی پیدا نشد.', style: TextStyle(color: Colors.white70))
        : ListView.separated(shrinkWrap: true, itemCount: matches.length, separatorBuilder: (_, __) => const Divider(color: Colors.white12), itemBuilder: (_, i) => ListTile(dense: true, title: Text(matches[i].role == 'user' ? 'پیام شما' : 'پاسخ وارنیکس', style: const TextStyle(color: Colors.white70, fontSize: 12)), subtitle: Text(matches[i].content, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white))))),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('بستن'))],
    )));
  }

  String _conversationText() => _messages.map((m) => '${m.role == 'user' ? 'شما' : _settings.aiName}:\n${m.content}').join('\n\n');

  Future<void> _copyFullConversation() async {
    if (_messages.isEmpty) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('گفتگویی برای کپی وجود ندارد'))); return; }
    await Clipboard.setData(ClipboardData(text: _conversationText()));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('کل گفتگو کپی شد')));
  }

  Future<void> _shareConversation() async {
    if (_messages.isEmpty) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('گفتگویی برای اشتراک‌گذاری وجود ندارد'))); return; }
    await Share.share(_conversationText(), subject: 'گفتگو با وارنیکس');
  }
  Future<void> _clearHistory() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF111D30),
        title: const Text('پاک کردن تاریخچه', style: TextStyle(color: Colors.white)),
        content: const Text(
          'آیا مطمئن هستید که می‌خواهید تمام پیام‌ها پاک شوند؟',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('انصراف'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('پاک کردن', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (confirm == true) {
      await _storage.clearChatHistory();
      try {
        await _conversationSync.clearAllConversations();
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تاریخچه محلی پاک شد، اما حذف نسخه ابری ناموفق بود.')),
          );
        }
      }
      setState(() {
        _messages = [];
        _activeConversationId = null;
      });
    }
  }

  Future<void> _openLink(String url, String emptyMsg) async {
    if (url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(emptyMsg), behavior: SnackBarBehavior.floating),
      );
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('لینک نامعتبر است'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  String _selectedModelLabel() {
    final selected = _availableModels.firstWhere(
      (model) => model['model_id'] == _selectedModel,
      orElse: () => {'display_name': 'پیش‌فرض', 'provider': ''},
    );
    final name = (selected['display_name'] ?? _selectedModel).toString();
    return selected['provider'] == 'gapgpt' ? 'GapGPT · $name' : name;
  }

  Future<void> _chooseModel() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF111A2B),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'انتخاب مدل هوش مصنوعی',
                  style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _availableModels.length,
                    separatorBuilder: (_, __) => const Divider(color: Colors.white12, height: 1),
                    itemBuilder: (context, index) {
                      final model = _availableModels[index];
                      final provider = (model['provider'] ?? 'openrouter').toString();
                      final providerLabel = provider == 'gapgpt'
                          ? 'GapGPT'
                          : provider == 'openrouter'
                              ? 'مدل وارنیکس'
                              : provider.toUpperCase();
                      final requiresPro = model['requires_pro'] == true;
                      final locked = requiresPro && !_isPro;
                      final selected = model['model_id'] == _selectedModel;
                      final title = (model['display_name'] ?? model['model_id'] ?? 'مدل').toString();
                      return ListTile(
                        enabled: !locked,
                        leading: CircleAvatar(
                          backgroundColor: provider == 'gapgpt'
                              ? const Color(0xFF167C70)
                              : const Color(0xFF536FE0),
                          child: Icon(
                            provider == 'gapgpt' ? Icons.bolt_rounded : Icons.auto_awesome,
                            color: Colors.white,
                          ),
                        ),
                        title: Text(
                          title,
                          style: TextStyle(
                            color: locked ? Colors.white38 : Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          '$providerLabel · ${requiresPro ? 'حرفه‌ای' : 'رایگان'}',
                          style: TextStyle(color: locked ? Colors.white30 : Colors.white60, fontSize: 12),
                        ),
                        trailing: locked
                            ? const Icon(Icons.lock_outline, color: Colors.white38)
                            : selected
                                ? const Icon(Icons.check_circle, color: Colors.greenAccent)
                                : const Icon(Icons.circle_outlined, color: Colors.white38),
                        onTap: locked
                            ? null
                            : () {
                                setState(() => _selectedModel = model['model_id'].toString());
                                Navigator.pop(ctx);
                              },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showProDialog() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF111D30),
          title: const Text('نسخه حرفه‌ای وارنیکس'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _isPro ? 'اشتراک حرفه‌ای حساب شما فعال است.' : '۳۰ روز دسترسی حرفه‌ای، بدون تمدید خودکار',
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 14),
              const ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.notes_rounded, color: Color(0xFF75B9FF)),
                title: Text('پاسخ‌های طولانی‌تر تا ۸۱۹۲ توکن'),
              ),
              const ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.attach_file_rounded, color: Color(0xFF75B9FF)),
                title: Text('تا ۳۰ تصویر و ۲۰ فایل ورودی در روز'),
              ),
              const ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.image_outlined, color: Color(0xFF75B9FF)),
                title: Text('تا ۲۰ تصویر تولیدی در روز؛ فایل تا ۲۰ مگابایت'),
              ),
              const SizedBox(height: 8),
              Text(
                'قیمت: ${_settings.paymentAmount} · مدت: ۳۰ روز',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              if (!Platform.isAndroid)
                const Padding(
                  padding: EdgeInsets.only(top: 10),
                  child: Text(
                    'خرید از مایکت فقط در نسخه اندروید و روی دستگاه دارای مایکت انجام می‌شود.',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ),
              if (_isPurchasingPro) ...[
                const SizedBox(height: 14),
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                const Text('در حال بررسی امن رسید خرید…', style: TextStyle(fontSize: 12)),
              ],
            ],
          ),
          actions: [
            TextButton.icon(
              onPressed: _isPurchasingPro
                  ? null
                  : () async {
                      setState(() => _isPurchasingPro = true);
                      try {
                        final recovered = await MyketPurchaseService.recoverPendingProPurchase();
                        if (!mounted) return;
                        if (recovered == null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('خرید نیمه‌تمامی در مایکت پیدا نشد.')),
                          );
                        } else {
                          await _loadData();
                          if (!mounted) return;
                          Navigator.pop(dialogContext);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('خرید قبلی بررسی و اشتراک فعال شد.')),
                          );
                        }
                      } catch (error) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
                          );
                        }
                      } finally {
                        if (mounted) setState(() => _isPurchasingPro = false);
                      }
                    },
              icon: const Icon(Icons.restore),
              label: const Text('بررسی خرید قبلی'),
            ),
            TextButton(
              onPressed: _isPurchasingPro ? null : () => Navigator.pop(dialogContext),
              child: const Text('بستن'),
            ),
            FilledButton.icon(
              onPressed: (!Platform.isAndroid || _isPurchasingPro)
                  ? null
                  : () async {
                      setState(() => _isPurchasingPro = true);
                      try {
                        final result = await MyketPurchaseService.purchasePro30Days();
                        await _loadData();
                        if (!mounted) return;
                        Navigator.pop(dialogContext);
                        final message = result['consumed'] == true
                            ? 'اشتراک حرفه‌ای با موفقیت فعال شد.'
                            : 'اشتراک فعال شد؛ رسید خرید برای تکمیل مصرف دوباره بررسی می‌شود.';
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(message)),
                        );
                      } catch (error) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(error.toString().replaceFirst('Exception: ', '')),
                              backgroundColor: Colors.red.shade800,
                            ),
                          );
                        }
                      } finally {
                        if (mounted) setState(() => _isPurchasingPro = false);
                      }
                    },
              icon: const Icon(Icons.workspace_premium),
              label: Text(_isPro ? 'تمدید ۳۰ روزه با مایکت' : 'خرید ۳۰ روزه با مایکت'),
            ),
          ],
        ),
      ),
    );
  }

  void _showMenu() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0E1B2D),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 12),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 16),
                ListTile(
                  leading: const Icon(Icons.workspace_premium, color: Color(0xFF75B9FF)),
                  title: const Text('نسخه حرفه‌ای · ۳۰ روزه', style: TextStyle(color: Colors.white)),
                  subtitle: Text(_isPro ? 'اشتراک فعال است' : 'پرداخت امن از طریق مایکت', style: const TextStyle(color: Colors.white54)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showProDialog();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.add_comment_outlined, color: Color(0xFF75B9FF)),
                  title: const Text('گفت‌وگوی جدید', style: TextStyle(color: Colors.white)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _startNewConversation();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.campaign, color: Color(0xFF75B9FF)),
                  title: const Text('کانال ما', style: TextStyle(color: Colors.white)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openLink(
                      _settings.rubikaChannelLink,
                      'لینک کانال روبیکا تنظیم نشده است.',
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.payment, color: Color(0xFF75B9FF)),
                  title: Text(
                    'پرداخت (${_settings.paymentAmount})',
                    style: const TextStyle(color: Colors.white),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openLink(
                      _settings.paymentLink,
                      'لینک پرداخت تنظیم نشده است.',
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.star_rate, color: Color(0xFF75B9FF)),
                  title: const Text('امتیاز به وارنیکس', style: TextStyle(color: Colors.white)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openLink(
                      _settings.myketLink,
                      'به‌زودی در مایکت',
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.rate_review, color: Color(0xFF75B9FF)),
                  title: const Text('ثبت نظر در مایکت', style: TextStyle(color: Colors.white)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openLink(
                      _settings.myketLink,
                      'به‌زودی در مایکت',
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.search, color: Color(0xFF75B9FF)),
                  title: const Text('جست‌وجو در گفتگو', style: TextStyle(color: Colors.white)),
                  onTap: () { Navigator.pop(ctx); _searchMessages(); },
                ),
                ListTile(
                  leading: const Icon(Icons.copy_all, color: Color(0xFF75B9FF)),
                  title: const Text('کپی کل گفتگو', style: TextStyle(color: Colors.white)),
                  onTap: () { Navigator.pop(ctx); _copyFullConversation(); },
                ),
                ListTile(
                  leading: const Icon(Icons.share, color: Color(0xFF75B9FF)),
                  title: const Text('اشتراک‌گذاری گفتگو', style: TextStyle(color: Colors.white)),
                  onTap: () { Navigator.pop(ctx); _shareConversation(); },
                ),
                ListTile(
                  leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
                  title: const Text('پاک کردن تاریخچه', style: TextStyle(color: Colors.white)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _clearHistory();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.sync, color: Color(0xFF75B9FF)),
                  title: const Text('دریافت تنظیمات جدید', style: TextStyle(color: Colors.white)),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await _loadData();
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('تنظیمات از سرور به‌روزرسانی شد')),
                      );
                    }
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.logout, color: Colors.orangeAccent),
                  title: const Text('خروج از حساب کاربری', style: TextStyle(color: Colors.white)),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await Supabase.instance.client.auth.signOut();
                    if (!mounted) return;
                    Navigator.of(context).pushAndRemoveUntil(
                      MaterialPageRoute(builder: (_) => const AuthScreen()),
                      (route) => false,
                    );
                  },
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_isInitialized) {
      return const Scaffold(
        backgroundColor: Color(0xFF091321),
        body: Center(
          child: CircularProgressIndicator(color: Color(0xFF258BFF)),
        ),
      );
    }

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFF091321),
        appBar: AppBar(
          backgroundColor: const Color(0xFF111D30),
          elevation: 0,
          title: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    colors: [Color(0xFF258BFF), Color(0xFF3C98FF)],
                  ),
                ),
                child: const Icon(Icons.auto_awesome, size: 18, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _settings.aiName,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                  Text(
                    _isLoading ? 'در حال پاسخ‌گویی...' : 'مدل: ${_selectedModelLabel()}',
                    style: TextStyle(
                      fontSize: 12,
                      color: _isLoading
                          ? const Color(0xFF75B9FF)
                          : Colors.greenAccent.withOpacity(0.8),
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            IconButton(icon: const Icon(Icons.tune, color: Colors.white70), tooltip: 'انتخاب مدل', onPressed: _chooseModel),
            IconButton(
              icon: const Icon(Icons.more_vert, color: Colors.white70),
              onPressed: _showMenu,
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: _messages.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.chat_bubble_outline,
                            size: 64,
                            color: Colors.white.withOpacity(0.15),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'سلام! من ${_settings.aiName} هستم.\nچطور می‌تونم کمکتون کنم؟',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.5),
                              fontSize: 16,
                              height: 1.5,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.only(top: 12, bottom: 8),
                      itemCount: _messages.length + (_isLoading ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (_isLoading && index == _messages.length) {
                          return const TypingIndicator();
                        }
                        final msg = _messages[index];
                        return MessageBubble(
                          message: msg,
                          isUser: msg.role == 'user',
                        );
                      },
                    ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              decoration: BoxDecoration(
                color: const Color(0xFF111D30),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.3),
                    blurRadius: 10,
                    offset: const Offset(0, -2),
                  ),
                ],
              ),
              child: SafeArea(
                top: false,
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF172941),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: const Color(0xFF29435F)),
                        ),
                        child: TextField(
                          controller: _controller,
                          style: const TextStyle(color: Colors.white, fontSize: 15),
                          maxLines: 4,
                          minLines: 1,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _sendMessage(),
                          decoration: InputDecoration(
                            hintText: 'پیام خود را بنویسید...',
                            hintStyle: TextStyle(
                              color: Colors.white.withOpacity(0.35),
                            ),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 12,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (Platform.isWindows)
                      IconButton(
                        tooltip: 'انتخاب فایل متنی از کامپیوتر',
                        onPressed: _isLoading ? null : _pickDesktopTextFile,
                        icon: const Icon(Icons.attach_file, color: Color(0xFF75B9FF)),
                      ),
                    const SizedBox(width: 10),
                    GestureDetector(
                      onTap: _isLoading ? null : _sendMessage,
                      child: Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: _isLoading
                              ? null
                              : const LinearGradient(
                                  colors: [Color(0xFF258BFF), Color(0xFF3C98FF)],
                                ),
                          color: _isLoading ? Colors.grey.shade700 : null,
                        ),
                        child: Icon(
                          _isLoading ? Icons.hourglass_top : Icons.send_rounded,
                          color: Colors.white,
                          size: 22,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }
}
