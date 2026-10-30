import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/support/support_config.dart';
import '../../../infrastructure/engagement/emotion_backmail_service.dart';
import '../../../infrastructure/support/support_store.dart';

Future<bool> _openPayment(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

final class SupportAuthorScreen extends StatefulWidget {
  const SupportAuthorScreen({
    super.key,
    this.config,
    this.store,
    this.openPayment = _openPayment,
  });
  final SupportConfig? config;
  final SupportStore? store;
  final Future<bool> Function(Uri) openPayment;

  @override
  State<SupportAuthorScreen> createState() => _SupportAuthorScreenState();
}

final class _SupportAuthorScreenState extends State<SupportAuthorScreen> {
  late final config = widget.config ?? SupportConfig.fromEnvironment();
  late final store = widget.store ?? PlaySupportStore.instance;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    if (config.showPlay) {
      scheduleMicrotask(() {
        if (mounted) unawaited(store.initialize());
      });
    }
  }

  Future<void> _open(Uri uri, bool english) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      if (!await widget.openPayment(uri)) throw StateError('launch failed');
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              english
                  ? 'Unable to open the payment page. Please try again.'
                  : '無法開啟付款頁，請稍後重試。',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AppLanguage>(
    valueListenable: EmotionBackmailService.language,
    builder: (context, language, _) {
      final en = language == AppLanguage.english;
      return Scaffold(
        appBar: AppBar(title: Text(en ? 'Support the creator' : '支持作者')),
        body: SafeArea(
          child: ListenableBuilder(
            listenable: store,
            builder: (context, _) => ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const Icon(
                  Icons.favorite_outline,
                  size: 48,
                  color: Color(0xffff9eb7),
                ),
                const SizedBox(height: 16),
                Text(
                  en ? 'Keep Terpsichore dancing' : '讓 Terpsichore 繼續陪你跳舞',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text(
                  en
                      ? 'If this app helps your practice, you can support its development and maintenance. All practice tools remain available without a purchase.'
                      : '如果這個 App 對你的練習有幫助，歡迎支持開發與維護。不購買也能使用所有練習工具。',
                ),
                const SizedBox(height: 24),
                if (config.showPlay) ...[
                  Text(
                    en
                        ? 'Voluntary, one-time support with no digital rewards. No subscription; you can support again whenever you wish.'
                        : '自願的一次性支持，不提供數位回饋、不會自動續訂。你可以依自己的步調再次支持。',
                  ),
                  const SizedBox(height: 12),
                  if (store.status == SupportStoreStatus.purchased)
                    Text(
                      en
                          ? 'Thank you for being part of this journey.'
                          : '謝謝你，讓獨立開發的路上多了一位同行的人。',
                      key: const ValueKey('support-thanks'),
                    ),
                  if (store.status == SupportStoreStatus.pending)
                    Text(
                      en
                          ? 'Waiting for Google Play to complete payment…'
                          : '等待 Google Play 完成付款…',
                    ),
                  if (store.status == SupportStoreStatus.loading)
                    const LinearProgressIndicator(),
                  for (final item in SupportItem.values) _playCard(en, item),
                  if (store.status == SupportStoreStatus.unavailable ||
                      store.status == SupportStoreStatus.failed) ...[
                    Text(
                      en
                          ? 'Unable to complete the request. Please reconnect to Google Play.'
                          : '暫時無法完成要求，請重新連線 Google Play。',
                    ),
                    TextButton(
                      onPressed: store.retry,
                      child: Text(
                        en ? 'Retry Google Play' : '重新連線 Google Play',
                      ),
                    ),
                  ],
                ],
                if (config.showEcpay)
                  _externalCard(
                    title: en ? 'ECPay · Taiwan' : '綠界 ECPay・台灣',
                    icon: Icons.payments_outlined,
                    uri: config.ecpayUri,
                    en: en,
                  ),
                if (config.showCoffee)
                  _externalCard(
                    title: 'Buy Me a Coffee',
                    icon: Icons.coffee_outlined,
                    uri: config.coffeeUri,
                    en: en,
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _playCard(bool en, SupportItem item) {
    final price = store.priceFor(item);
    final ready =
        store.status == SupportStoreStatus.ready ||
        store.status == SupportStoreStatus.purchased;
    final title = switch (item) {
      SupportItem.tip50 =>
        en ? 'A cup of tea, a little encouragement' : '一杯茶，一份繼續開發的動力',
      SupportItem.tip300 => en ? 'Give the creator a boost' : '為作者加點油',
      SupportItem.tip1000 => en ? 'A warm-hearted supporter' : '成為開發路上的暖心後盾',
    };
    final description = switch (item) {
      SupportItem.tip50 =>
        en
            ? 'If Terpsichore helped your practice, a cup of tea brings warmth to the next day of development.'
            : '如果 Terpsichore 曾陪你找到一點進步，歡迎請作者喝杯茶。你的小小心意，是繼續開發的溫暖動力。',
      SupportItem.tip300 =>
        en
            ? 'Thank you for encouraging every fix, test and fresh attempt to make this app better.'
            : '每一次修改、測試與重新嘗試，都因為你的鼓勵多了一份力量。謝謝你支持背後那個努力把工具做好的人。',
      SupportItem.tip1000 =>
        en
            ? 'Your trust means a great deal. Thank you for helping this independent project grow. Please give only what feels comfortable.'
            : '這是一份很有分量的信任，謝謝你陪這個小小的獨立專案慢慢成長。請在自己輕鬆負擔的範圍內支持。',
    };
    return _card(
      children: [
        Icon(
          switch (item) {
            SupportItem.tip50 => Icons.local_cafe_outlined,
            SupportItem.tip300 => Icons.favorite_outline,
            SupportItem.tip1000 => Icons.volunteer_activism_outlined,
          },
          size: 36,
          color: const Color(0xffff9eb7),
        ),
        const SizedBox(height: 12),
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(description),
        const SizedBox(height: 12),
        FilledButton(
          key: ValueKey('support-${item.name}-buy'),
          onPressed: price != null && ready ? () => store.buy(item) : null,
          child: Text(
            price == null
                ? (en ? 'Unavailable' : '尚未開放')
                : (en ? 'Support · $price' : '支持・$price'),
          ),
        ),
        Text(
          'Google Play',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _externalCard({
    required String title,
    required IconData icon,
    required Uri? uri,
    required bool en,
  }) => _card(
    children: [
      Icon(icon, size: 32),
      const SizedBox(height: 8),
      Text(title, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      Text(
        en
            ? 'Voluntary support with no digital rewards. Payment opens on an external website.'
            : '自願打賞，不提供數位回饋。付款會開啟外部網站。',
      ),
      if (uri == null)
        Text(en ? 'This support option is not available yet.' : '此支持管道尚未開放。'),
      const SizedBox(height: 12),
      OutlinedButton.icon(
        onPressed: uri == null || _opening ? null : () => _open(uri, en),
        icon: const Icon(Icons.open_in_new),
        label: Text(en ? 'Open support page' : '前往支持頁面'),
      ),
    ],
  );

  Widget _card({required List<Widget> children}) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}
