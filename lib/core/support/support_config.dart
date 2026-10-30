enum SupportDistribution { googlePlay, direct }

enum SupportItem { tip50, tip300, tip1000 }

final class SupportConfig {
  const SupportConfig({
    this.distribution = SupportDistribution.googlePlay,
    this.tip50ProductId = '',
    this.tip300ProductId = '',
    this.tip1000ProductId = '',
    this.ecpayUrl = '',
    this.coffeeUrl = '',
    this.playEcpayAllowed = false,
    this.playCoffeeAllowed = false,
  });

  factory SupportConfig.fromEnvironment() => const SupportConfig(
    distribution: String.fromEnvironment('SUPPORT_DISTRIBUTION') == 'direct'
        ? SupportDistribution.direct
        : SupportDistribution.googlePlay,
    tip50ProductId: String.fromEnvironment(
      'SUPPORT_TIP_50_PRODUCT_ID',
      defaultValue: 'support_tip_50',
    ),
    tip300ProductId: String.fromEnvironment(
      'SUPPORT_TIP_300_PRODUCT_ID',
      defaultValue: 'support_tip_300',
    ),
    tip1000ProductId: String.fromEnvironment(
      'SUPPORT_TIP_1000_PRODUCT_ID',
      defaultValue: 'support_tip_1000',
    ),
    ecpayUrl: String.fromEnvironment('SUPPORT_ECPAY_URL'),
    coffeeUrl: String.fromEnvironment('SUPPORT_COFFEE_URL'),
    playEcpayAllowed: bool.fromEnvironment('SUPPORT_PLAY_ECPAY_ALLOWED'),
    playCoffeeAllowed: bool.fromEnvironment('SUPPORT_PLAY_COFFEE_ALLOWED'),
  );

  final SupportDistribution distribution;
  final String tip50ProductId, tip300ProductId, tip1000ProductId;
  final String ecpayUrl, coffeeUrl;
  String idFor(SupportItem item) => switch (item) {
    SupportItem.tip50 => tip50ProductId,
    SupportItem.tip300 => tip300ProductId,
    SupportItem.tip1000 => tip1000ProductId,
  };
  bool get validProducts {
    final ids = SupportItem.values.map(idFor).where((id) => id.isNotEmpty);
    return ids.length == ids.toSet().length;
  }

  final bool playEcpayAllowed, playCoffeeAllowed;
  bool get showPlay => distribution == SupportDistribution.googlePlay;
  bool get showEcpay => !showPlay || playEcpayAllowed;
  bool get showCoffee => !showPlay || playCoffeeAllowed;

  Uri? get ecpayUri => _paymentUri(ecpayUrl, 'ecpay.com.tw');
  Uri? get coffeeUri => _paymentUri(coffeeUrl, 'buymeacoffee.com');

  static Uri? _paymentUri(String value, String domain) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        (uri.hasPort && uri.port != 443) ||
        !(uri.host == domain || uri.host.endsWith('.$domain')) ||
        uri.path.isEmpty ||
        uri.path == '/') {
      return null;
    }
    return uri;
  }
}
