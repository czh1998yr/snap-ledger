import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 「潮汐 · 水墨海境」东方艺术视觉规范
class InkPalette {
  const InkPalette._();

  static const Color paperTop = Color(0xFFF3EEE3);
  static const Color paperMid = Color(0xFFECE5D8);
  static const Color paperBottom = Color(0xFFE4DCCB);
  static const Color paperCard = Color(0xFFFFFDF9);
  static const Color paperCardBorder = Color(0xFFE2D9C8);
  static const Color paperInput = Color(0xFFEBE4D6);

  static const Color inkDeep = Color(0xFF172226);
  static const Color inkSlate = Color(0xFF264653);
  static const Color inkTeal = Color(0xFF2A6F7F);
  static const Color inkSage = Color(0xFF5E8B7E);
  static const Color inkMuted = Color(0xFF6B655B);
  static const Color inkFaint = Color(0xFFA0978B);
  static const Color inkRule = Color(0x21172226);
  static const Color inkRuleLight = Color(0x12172226);

  static const Color cinnabar = Color(0xFFB53322);
  static const Color cinnabarBright = Color(0xFFD94E3B);
  static const Color ochre = Color(0xFFB77B3A);

  /// 莫兰迪水墨色系，用于群岛气泡与分类墨点
  static const List<Color> islandColors = [
    Color(0xFF264653), // 黛青
    Color(0xFF2A6F7F), // 海碧
    Color(0xFFB53322), // 朱砂
    Color(0xFF5E8B7E), // 松烟绿
    Color(0xFFA6754B), // 赭石
    Color(0xFF4F5D75), // 远山灰蓝
    Color(0xFF7D5A50), // 紫檀
    Color(0xFF3A606E), // 沧浪
  ];

  static Color categoryInkColor(String categoryId, int fallbackIndex) {
    return switch (categoryId) {
      'food' => const Color(0xFF264653),
      'shopping' => const Color(0xFF2A6F7F),
      'transport' => const Color(0xFFB53322),
      'entertainment' => const Color(0xFF5E8B7E),
      'housing' => const Color(0xFFA6754B),
      'medical' => const Color(0xFF8C3B3B),
      'education' => const Color(0xFF3E5C76),
      'social' => const Color(0xFFB77B3A),
      'salary' => const Color(0xFF2E6F5E),
      'refund' => const Color(0xFF3B7A69),
      _ => islandColors[fallbackIndex % islandColors.length],
    };
  }

  static const Map<String, IconData> selectableCategoryIcons = {
    // 饮食饮品
    'food': Icons.restaurant_outlined,
    'coffee': Icons.coffee_outlined,
    'drink': Icons.local_bar_outlined,
    'bakery': Icons.bakery_dining_outlined,
    'fastfood': Icons.fastfood_outlined,
    'ramen': Icons.ramen_dining_outlined,
    'icecream': Icons.icecream_outlined,
    'cake': Icons.cake_outlined,
    'grocery': Icons.local_grocery_store_outlined,
    'lunch': Icons.lunch_dining_outlined,
    // 购物日用
    'shopping': Icons.shopping_bag_outlined,
    'cart': Icons.shopping_cart_outlined,
    'clothes': Icons.checkroom_outlined,
    'beauty': Icons.spa_outlined,
    'digital': Icons.devices_outlined,
    'phone': Icons.smartphone_outlined,
    'headphones': Icons.headphones_outlined,
    'watch': Icons.watch_outlined,
    'package': Icons.inventory_2_outlined,
    'store': Icons.storefront_outlined,
    // 交通出行
    'transport': Icons.directions_car_outlined,
    'subway': Icons.directions_subway_outlined,
    'bus': Icons.directions_bus_outlined,
    'taxi': Icons.local_taxi_outlined,
    'bike': Icons.pedal_bike_outlined,
    'fuel': Icons.local_gas_station_outlined,
    'parking': Icons.local_parking_outlined,
    'travel': Icons.flight_outlined,
    'train': Icons.train_outlined,
    'hotel': Icons.hotel_outlined,
    // 居家生活
    'housing': Icons.home_outlined,
    'electric': Icons.bolt_outlined,
    'water': Icons.water_drop_outlined,
    'wifi': Icons.wifi_outlined,
    'furniture': Icons.chair_outlined,
    'kitchen': Icons.kitchen_outlined,
    'repair': Icons.build_outlined,
    'clean': Icons.cleaning_services_outlined,
    'laundry': Icons.local_laundry_service_outlined,
    'plant': Icons.yard_outlined,
    // 文娱医疗与成长
    'entertainment': Icons.movie_filter_outlined,
    'game': Icons.sports_esports_outlined,
    'music': Icons.music_note_outlined,
    'camera': Icons.photo_camera_outlined,
    'sport': Icons.fitness_center_outlined,
    'outdoor': Icons.park_outlined,
    'medical': Icons.local_hospital_outlined,
    'medicine': Icons.medication_outlined,
    'education': Icons.menu_book_outlined,
    'school': Icons.school_outlined,
    // 家庭社交与收支
    'social': Icons.card_giftcard_outlined,
    'pet': Icons.pets_outlined,
    'baby': Icons.child_care_outlined,
    'love': Icons.favorite_border_rounded,
    'party': Icons.celebration_outlined,
    'work': Icons.work_outline_rounded,
    'salary': Icons.account_balance_wallet_outlined,
    'bonus': Icons.workspace_premium_outlined,
    'invest': Icons.trending_up_rounded,
    'savings': Icons.savings_outlined,
    'refund': Icons.replay_rounded,
    'other': Icons.receipt_long_outlined,
  };

  static const List<(String, List<(String, String)>)> categoryIconGroups = [
    (
      '饮食',
      [
        ('food', '餐饮'),
        ('coffee', '茶咖'),
        ('drink', '饮品'),
        ('bakery', '烘焙'),
        ('fastfood', '快餐'),
        ('ramen', '面食'),
        ('icecream', '零食'),
        ('cake', '蛋糕'),
        ('grocery', '生鲜'),
        ('lunch', '外卖'),
      ],
    ),
    (
      '购物',
      [
        ('shopping', '购物'),
        ('cart', '超市'),
        ('clothes', '服饰'),
        ('beauty', '美妆'),
        ('digital', '数码'),
        ('phone', '通讯'),
        ('headphones', '影音'),
        ('watch', '饰品'),
        ('package', '快递'),
        ('store', '百货'),
      ],
    ),
    (
      '出行',
      [
        ('transport', '汽车'),
        ('subway', '地铁'),
        ('bus', '公交'),
        ('taxi', '打车'),
        ('bike', '骑行'),
        ('fuel', '加油'),
        ('parking', '停车'),
        ('travel', '机票'),
        ('train', '高铁'),
        ('hotel', '酒店'),
      ],
    ),
    (
      '居家',
      [
        ('housing', '住房'),
        ('electric', '电费'),
        ('water', '水燃'),
        ('wifi', '宽带'),
        ('furniture', '家居'),
        ('kitchen', '家电'),
        ('repair', '维修'),
        ('clean', '保洁'),
        ('laundry', '洗衣'),
        ('plant', '绿植'),
      ],
    ),
    (
      '文娱医疗',
      [
        ('entertainment', '电影'),
        ('game', '游戏'),
        ('music', '演出'),
        ('camera', '摄影'),
        ('sport', '健身'),
        ('outdoor', '户外'),
        ('medical', '医疗'),
        ('medicine', '药品'),
        ('education', '学习'),
        ('school', '培训'),
      ],
    ),
    (
      '家庭收支',
      [
        ('social', '人情'),
        ('pet', '宠物'),
        ('baby', '育儿'),
        ('love', '约会'),
        ('party', '聚会'),
        ('work', '办公'),
        ('salary', '工资'),
        ('bonus', '奖金'),
        ('invest', '理财'),
        ('savings', '储蓄'),
        ('refund', '退款'),
        ('other', '其他'),
      ],
    ),
  ];

  static IconData categoryIcon(String categoryId, {String? iconKey}) {
    final key = (iconKey != null && iconKey.isNotEmpty) ? iconKey : categoryId;
    return selectableCategoryIcons[key] ?? Icons.receipt_long_outlined;
  }

  static Color resolveCategoryColor(
    String categoryId,
    int fallbackIndex, {
    String? colorHex,
  }) {
    if (colorHex != null && colorHex.isNotEmpty) {
      final cleaned = colorHex.replaceFirst('#', '').trim();
      final parsed = int.tryParse(
        cleaned.length == 6 ? 'FF$cleaned' : cleaned,
        radix: 16,
      );
      if (parsed != null &&
          (categoryId.startsWith('cat_') ||
              !const {
                '#FF6B35',
                '#E84393',
                '#0984E3',
                '#00B894',
                '#6C5CE7',
                '#D63031',
                '#00A8A8',
                '#F39C12',
                '#636E72',
                '#10B981',
                '#059669',
              }.contains(colorHex.toUpperCase()))) {
        return Color(parsed);
      }
    }
    return categoryInkColor(categoryId, fallbackIndex);
  }

  static const Map<String, IconData> selectablePaymentIcons = {
    'wechat': Icons.chat_bubble_outline_rounded,
    'alipay': Icons.account_balance_wallet_outlined,
    'credit_card': Icons.credit_card_outlined,
    'bank': Icons.account_balance_outlined,
    'apple_pay': Icons.contactless_outlined,
    'cash': Icons.payments_outlined,
    'qr': Icons.qr_code_2_rounded,
    'installment': Icons.shopping_cart_outlined,
    'savings': Icons.savings_outlined,
    'family': Icons.people_outline_rounded,
    'company': Icons.business_center_outlined,
    'gift': Icons.card_giftcard_outlined,
    'transit': Icons.directions_transit_outlined,
    'medical_card': Icons.local_hospital_outlined,
    'campus': Icons.school_outlined,
    'phone_pay': Icons.smartphone_outlined,
    'shield': Icons.verified_user_outlined,
    'crypto': Icons.currency_exchange_rounded,
  };

  static const List<(String, String)> paymentIconChoices = [
    ('credit_card', '信用卡'),
    ('bank', '银行卡'),
    ('wechat', '微信'),
    ('alipay', '支付宝'),
    ('apple_pay', '闪付'),
    ('cash', '现金'),
    ('qr', '扫码'),
    ('installment', '月付白条'),
    ('savings', '零钱通'),
    ('family', '亲情卡'),
    ('company', '报销卡'),
    ('gift', '礼品卡'),
    ('transit', '交通卡'),
    ('medical_card', '医保卡'),
    ('campus', '校园卡'),
    ('phone_pay', '手机付'),
    ('shield', '社保公积'),
    ('crypto', '外币兑换'),
  ];

  static String inferDefaultPaymentIconKey(String method) {
    if (method.contains('零钱通') || method.contains('余额宝') || method.contains('理财')) {
      return 'savings';
    }
    if (method.contains('微信')) return 'wechat';
    if (method.contains('支付宝') || method.contains('花呗') || method.contains('钱包')) {
      return 'alipay';
    }
    if (method.contains('Apple') || method.contains('闪付') || method.contains('NFC')) {
      return 'apple_pay';
    }
    if (method.contains('亲情') || method.contains('家庭')) return 'family';
    if (method.contains('报销') || method.contains('公司') || method.contains('公务')) {
      return 'company';
    }
    if (method.contains('医保')) return 'medical_card';
    if (method.contains('公交') || method.contains('地铁') || method.contains('交通')) {
      return 'transit';
    }
    if (method.contains('校园') || method.contains('饭卡')) return 'campus';
    if (method.contains('礼品') || method.contains('购物卡')) return 'gift';
    if (method.contains('信用')) return 'credit_card';
    if (method.contains('银行') || method.contains('储蓄')) return 'bank';
    if (method.contains('卡')) return 'credit_card';
    if (method.contains('白条') || method.contains('月付') || method.contains('分付')) {
      return 'installment';
    }
    return 'cash';
  }

  static IconData paymentMethodIcon(String method, {String? iconKey}) {
    if (iconKey != null &&
        iconKey.isNotEmpty &&
        selectablePaymentIcons.containsKey(iconKey)) {
      return selectablePaymentIcons[iconKey]!;
    }
    return selectablePaymentIcons[inferDefaultPaymentIconKey(method)] ??
        Icons.payments_outlined;
  }
}

/// 宣纸叠笺卡片：柔和象牙纸面浮于竹纸画布之上，清晰划分内容区块同时保持东方雅致。
class InkPaperSheet extends StatelessWidget {
  const InkPaperSheet({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.radius = 20,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: InkPalette.paperCard,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: InkPalette.paperCardBorder, width: 1),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF2B241A).withValues(alpha: 0.055),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: child,
    );
  }
}

/// 统一风格的水墨微图标徽章（替代单调圆点，一眼区分分类与功能项）
class InkIconBadge extends StatelessWidget {
  const InkIconBadge({
    super.key,
    required this.icon,
    required this.color,
    this.size = 38,
    this.iconSize = 18,
  });

  final IconData icon;
  final Color color;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(size * 0.34),
        border: Border.all(
          color: color.withValues(alpha: 0.18),
          width: 0.8,
        ),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize, color: color),
    );
  }
}

/// 清晰可辨的水墨表单输入框（柔暖纸底 + 明确细砂边框 + 聚焦墨青高亮）
class InkFormField extends StatelessWidget {
  const InkFormField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.obscure = false,
    this.keyboardType,
    this.maxLines = 1,
    this.prefixIcon,
    this.suffix,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final bool obscure;
  final TextInputType? keyboardType;
  final int maxLines;
  final IconData? prefixIcon;
  final Widget? suffix;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: inkSerif(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: InkPalette.inkSlate,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          obscureText: obscure,
          keyboardType: keyboardType,
          maxLines: obscure ? 1 : maxLines,
          onChanged: onChanged,
          style: inkSerif(fontSize: 14, color: InkPalette.inkDeep),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: inkSerif(fontSize: 12.5, color: InkPalette.inkFaint),
            filled: true,
            fillColor: const Color(0xFFF6F1E6),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            prefixIcon: prefixIcon == null
                ? null
                : Icon(prefixIcon, size: 18, color: InkPalette.inkMuted),
            suffixIcon: suffix,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(13),
              borderSide: const BorderSide(
                color: Color(0xFFD9CFBC),
                width: 1.0,
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(13),
              borderSide: const BorderSide(
                color: InkPalette.inkTeal,
                width: 1.5,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 统一风格的水墨二次确认底部轻弹层（用于左滑删账、删分类、删支付途径）
Future<bool> showInkConfirmSheet({
  required BuildContext context,
  required String title,
  required String message,
  String confirmLabel = '确认删除',
  String cancelLabel = '保留',
  bool destructive = true,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      return SafeArea(
        top: false,
        child: Center(
          heightFactor: 1.0,
          child: Container(
          constraints: const BoxConstraints(maxWidth: 448),
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          padding: const EdgeInsets.fromLTRB(22, 14, 22, 20),
          decoration: BoxDecoration(
            color: InkPalette.paperCard,
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: InkPalette.paperCardBorder),
            boxShadow: [
              BoxShadow(
                color: InkPalette.inkDeep.withValues(alpha: 0.16),
                blurRadius: 28,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 3.5,
                decoration: BoxDecoration(
                  color: InkPalette.inkFaint.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 16),
              InkIconBadge(
                icon: destructive
                    ? Icons.delete_outline_rounded
                    : Icons.help_outline_rounded,
                color: destructive ? InkPalette.cinnabar : InkPalette.inkSlate,
                size: 46,
                iconSize: 22,
              ),
              const SizedBox(height: 12),
              Text(
                title,
                style: inkSerif(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.0,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: inkSerif(
                  fontSize: 13,
                  color: InkPalette.inkMuted,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: InkPalette.inkSlate,
                        side: const BorderSide(color: Color(0xFFD5CBB8)),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(22),
                        ),
                      ),
                      child: Text(
                        cancelLabel,
                        style: inkSerif(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: InkPalette.inkSlate,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      style: FilledButton.styleFrom(
                        backgroundColor: destructive
                            ? InkPalette.cinnabar
                            : InkPalette.inkSlate,
                        foregroundColor: InkPalette.paperTop,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(22),
                        ),
                      ),
                      child: Text(
                        confirmLabel,
                        style: inkSerif(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: InkPalette.paperTop,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        ),
      );
    },
  );
  return result == true;
}

OverlayEntry? _activeInkToastEntry;

/// 灵动浮笺提示条：
/// - 主页（流水/海图/器用）优雅浮于底部水墨山峦与红日「记」正上方，避开顶部灵动岛与底部菜单
/// - 二级页面浮于底部安全区上方，输入法弹出时自动抬升至键盘上方
void showInkToast(
  BuildContext context,
  String message, {
  bool isError = false,
  Duration? duration,
  String? actionLabel,
  VoidCallback? onAction,
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  final isRootTab = ModalRoute.of(context)?.isFirst ?? true;

  _activeInkToastEntry?.remove();
  _activeInkToastEntry = null;

  late final OverlayEntry entry;
  void dismiss() {
    if (_activeInkToastEntry == entry) {
      _activeInkToastEntry = null;
    }
    if (entry.mounted) {
      entry.remove();
    }
  }

  entry = OverlayEntry(
    builder: (ctx) => _InkTopToastOverlay(
      message: message,
      isError: isError,
      aboveBottomNav: isRootTab,
      duration: duration ??
          (actionLabel != null
              ? const Duration(seconds: 4)
              : const Duration(milliseconds: 2600)),
      actionLabel: actionLabel,
      onAction: onAction,
      onDismiss: dismiss,
    ),
  );

  _activeInkToastEntry = entry;
  overlay.insert(entry);
}

class _InkTopToastOverlay extends StatefulWidget {
  const _InkTopToastOverlay({
    required this.message,
    required this.isError,
    required this.aboveBottomNav,
    required this.duration,
    required this.onDismiss,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final bool isError;
  final bool aboveBottomNav;
  final Duration duration;
  final VoidCallback onDismiss;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  State<_InkTopToastOverlay> createState() => _InkTopToastOverlayState();
}

class _InkTopToastOverlayState extends State<_InkTopToastOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;
  Timer? _autoDismissTimer;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      reverseDuration: const Duration(milliseconds: 180),
    );
    _fade = CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic);
    _slide = Tween<Offset>(
      begin: const Offset(0, 0.28),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic));
    _anim.forward();
    _autoDismissTimer = Timer(widget.duration, _close);
  }

  Future<void> _close() async {
    if (_closing || !mounted) return;
    _closing = true;
    _autoDismissTimer?.cancel();
    try {
      await _anim.reverse();
    } catch (_) {}
    widget.onDismiss();
  }

  @override
  void dispose() {
    _autoDismissTimer?.cancel();
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final bottomSafe = media.padding.bottom;
    final keyboardInset = media.viewInsets.bottom;
    final baseOffset =
        bottomSafe + (widget.aboveBottomNav ? 106.0 : 26.0);
    final bottomPos = math.max(baseOffset, keyboardInset + 18.0);

    return Positioned(
      bottom: bottomPos,
      left: 20,
      right: 20,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 416),
          child: SlideTransition(
            position: _slide,
            child: FadeTransition(
              opacity: _fade,
              child: GestureDetector(
                onTap: _close,
                onVerticalDragEnd: (details) {
                  if ((details.primaryVelocity ?? 0) > 80) {
                    _close();
                  }
                },
                child: Material(
                  color: Colors.transparent,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 15,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      color: InkPalette.inkDeep.withValues(alpha: 0.94),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: InkPalette.paperTop.withValues(alpha: 0.14),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: InkPalette.inkDeep.withValues(alpha: 0.22),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: widget.isError
                                ? InkPalette.cinnabar
                                : InkPalette.inkSage,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            widget.message,
                            style: inkSerif(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: InkPalette.paperTop,
                              height: 1.4,
                            ),
                          ),
                        ),
                        if (widget.actionLabel != null &&
                            widget.onAction != null) ...[
                          const SizedBox(width: 12),
                          GestureDetector(
                            onTap: () {
                              widget.onAction!.call();
                              _close();
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: InkPalette.paperTop
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                widget.actionLabel!,
                                style: inkSerif(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFFF4C095),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

TextStyle inkSerif({
  double fontSize = 14,
  FontWeight fontWeight = FontWeight.w500,
  Color color = InkPalette.inkDeep,
  double? letterSpacing,
  double? height,
  bool tabular = false,
}) {
  return TextStyle(
    fontFamilyFallback: const [
      'Songti SC',
      'Noto Serif SC',
      'STSong',
      'SimSun',
      'Georgia',
      'PingFang SC',
      'Microsoft YaHei',
    ],
    fontSize: fontSize,
    fontWeight: fontWeight,
    color: color,
    letterSpacing: letterSpacing,
    height: height,
    fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
  );
}

/// 宣纸留白画卷背景（宽屏自动呈现居中精致画卷，告别拉宽变形的表单感）
class InkPaperViewport extends StatelessWidget {
  const InkPaperViewport({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth > 540;
        final scrollCanvas = DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                InkPalette.paperTop,
                InkPalette.paperMid,
                InkPalette.paperBottom,
              ],
              stops: [0.0, 0.58, 1.0],
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 顶部淡淡青墨霞光与朱砂微晕
              const Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(painter: _PaperAtmospherePainter()),
                ),
              ),
              child,
            ],
          ),
        );

        if (!isWide) {
          return scrollCanvas;
        }

        // 电脑/平板宽屏：柔和素墨画案底色 + 居中 iPhone 黄金比例画卷
        return Container(
          decoration: const BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, -0.3),
              radius: 1.15,
              colors: [Color(0xFFE7E1D5), Color(0xFFD7D0C2)],
            ),
          ),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 448),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(32),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF172226).withValues(alpha: 0.16),
                  blurRadius: 44,
                  offset: const Offset(0, 18),
                ),
                BoxShadow(
                  color: Colors.white.withValues(alpha: 0.65),
                  blurRadius: 1,
                  spreadRadius: 1,
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(32),
              child: scrollCanvas,
            ),
          ),
        );
      },
    );
  }
}

class _PaperAtmospherePainter extends CustomPainter {
  const _PaperAtmospherePainter();

  @override
  void paint(Canvas canvas, Size size) {
    // 宣纸上方淡青云岚晕染
    final tealGlow = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.55, -0.82),
        radius: 0.9,
        colors: [
          InkPalette.inkTeal.withValues(alpha: 0.12),
          Colors.transparent,
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, tealGlow);

    // 右上角微不可察的暖朱砂霞晕
    final warmGlow = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.72, -0.88),
        radius: 0.65,
        colors: [
          InkPalette.cinnabar.withValues(alpha: 0.055),
          Colors.transparent,
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, warmGlow);

    // 极细腻手工宣纸纤维颗粒点
    final grainPaint = Paint()
      ..color = const Color(0xFF6B5842).withValues(alpha: 0.045);
    const step = 14.0;
    for (double y = 6; y < size.height; y += step) {
      final rowOffset = ((y ~/ step) % 2 == 0) ? 0.0 : step / 2;
      for (double x = 5 + rowOffset; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 0.7, grainPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PaperAtmospherePainter oldDelegate) => false;
}

/// 海先生亲笔手写草书落款「遇见海先生」（基于透明笔迹资源，支持墨色 / 朱砂无缝渲染）
class MrHaiSignatureWidget extends StatelessWidget {
  const MrHaiSignatureWidget({
    super.key,
    this.height = 28,
    this.color = InkPalette.inkDeep,
    this.showSealDot = false,
  });

  final double height;
  final Color color;
  final bool showSealDot;

  static const double _aspectRatio = 401 / 113;

  @override
  Widget build(BuildContext context) {
    final sig = Semantics(
      label: '遇见海先生',
      child: SizedBox(
        height: height,
        width: height * _aspectRatio,
        child: Image.asset(
          'assets/brand/signature_mrhai.png',
          fit: BoxFit.contain,
          color: color,
          colorBlendMode: BlendMode.srcIn,
          filterQuality: FilterQuality.high,
        ),
      ),
    );

    if (!showSealDot) return sig;

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        sig,
        const SizedBox(width: 4),
        Container(
          width: 5.5,
          height: 5.5,
          margin: const EdgeInsets.only(bottom: 4),
          decoration: const BoxDecoration(
            color: InkPalette.cinnabar,
            shape: BoxShape.circle,
          ),
        ),
      ],
    );
  }
}

/// 呼吸起伏的双层水墨海潮（预算潮位越高，浪峰越靠近岸边并逐渐染上微朱霞色）
class TidalInkWaveWidget extends StatefulWidget {
  const TidalInkWaveWidget({
    super.key,
    required this.budgetRatio,
    this.height = 84,
  });

  final double budgetRatio;
  final double height;

  @override
  State<TidalInkWaveWidget> createState() => _TidalInkWaveWidgetState();
}

class _TidalInkWaveWidgetState extends State<TidalInkWaveWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 9),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return CustomPaint(
            painter: _TidalInkWavePainter(
              phase: _controller.value * 2 * math.pi,
              budgetRatio: widget.budgetRatio.clamp(0.0, 1.2),
            ),
          );
        },
      ),
    );
  }
}

class _TidalInkWavePainter extends CustomPainter {
  _TidalInkWavePainter({
    required this.phase,
    required this.budgetRatio,
  });

  final double phase;
  final double budgetRatio;

  @override
  void paint(Canvas canvas, Size size) {
    final isHighTide = budgetRatio >= 0.85;
    final backTopColor = isHighTide
        ? InkPalette.cinnabar.withValues(alpha: 0.22)
        : InkPalette.inkSlate.withValues(alpha: 0.22);
    final frontTopColor = isHighTide
        ? Color.lerp(InkPalette.inkTeal, InkPalette.cinnabar, 0.45)!
            .withValues(alpha: 0.34)
        : InkPalette.inkTeal.withValues(alpha: 0.32);

    // 预算占比越高，潮面略微抬升
    final tideLift = (budgetRatio.clamp(0.0, 1.0) - 0.3) * 14.0;
    final baseY1 = (size.height * 0.36 - tideLift * 0.5).clamp(14.0, size.height * 0.55);
    final baseY2 = (size.height * 0.54 - tideLift * 0.4).clamp(24.0, size.height * 0.68);

    Path buildWave(double baseY, double amp, double freq, double shift) {
      final path = Path()..moveTo(0, size.height);
      for (double x = 0; x <= size.width; x += 6) {
        final t = (x / size.width) * 2 * math.pi * freq + shift;
        final y = baseY + math.sin(t) * amp + math.cos(t * 0.6) * (amp * 0.35);
        path.lineTo(x, y);
      }
      path
        ..lineTo(size.width, size.height)
        ..close();
      return path;
    }

    // 远层淡墨潮
    final backWave = buildWave(baseY1, 9.5, 1.15, phase);
    final backPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [backTopColor, InkPalette.paperMid.withValues(alpha: 0.0)],
      ).createShader(Offset.zero & size);
    canvas.drawPath(backWave, backPaint);

    // 近层青碧水墨潮
    final frontWave = buildWave(baseY2, 7.5, 1.45, -phase * 0.85 + 1.4);
    final frontPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [frontTopColor, InkPalette.paperMid.withValues(alpha: 0.96)],
      ).createShader(Offset.zero & size);
    canvas.drawPath(frontWave, frontPaint);

    // 浪尖极细笔触勾边
    final crestPath = Path();
    for (double x = 0; x <= size.width; x += 6) {
      final t = (x / size.width) * 2 * math.pi * 1.45 - phase * 0.85 + 1.4;
      final y = baseY2 + math.sin(t) * 7.5 + math.cos(t * 0.6) * 2.6;
      if (x == 0) {
        crestPath.moveTo(x, y);
      } else {
        crestPath.lineTo(x, y);
      }
    }
    canvas.drawPath(
      crestPath,
      Paint()
        ..color = (isHighTide ? InkPalette.cinnabar : InkPalette.inkSlate)
            .withValues(alpha: 0.32)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant _TidalInkWavePainter oldDelegate) =>
      oldDelegate.phase != phase || oldDelegate.budgetRatio != budgetRatio;
}

/// 底栏 A ·「远山黛影弧岸 + 海上红日「记」」
/// 彻底打破常规矩形/胶囊 TabBar：双层水墨山岸随选中页平滑移峰，右侧升起朱砂红日记账钮。
class InkMountainBottomNav extends StatelessWidget {
  const InkMountainBottomNav({
    super.key,
    required this.selectedIndex,
    required this.onSelectTab,
    required this.onTapAdd,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelectTab;
  final VoidCallback onTapAdd;

  static const _tabs = [
    (label: '流水', dy: 0.0),
    (label: '海图', dy: 4.0),
    (label: '器用', dy: 1.0),
  ];

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.of(context).padding.bottom;
    final targetCrest = switch (selectedIndex) {
      0 => 0.19,
      1 => 0.42,
      _ => 0.64,
    };

    return SizedBox(
      height: 102 + bottomPad,
      width: double.infinity,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 动态远山黛影双层弧岸
          Positioned.fill(
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(end: targetCrest),
              duration: const Duration(milliseconds: 480),
              curve: Curves.easeOutCubic,
              builder: (context, crest, _) {
                return CustomPaint(
                  painter: _InkMountainHorizonPainter(crestFraction: crest),
                );
              },
            ),
          ),

          // 左侧三枚山脊题签 + 右侧升起的海上朱砂红日「记」
          Positioned(
            left: 20,
            right: 20,
            bottom: 12 + bottomPad,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.start,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (var i = 0; i < _tabs.length; i++) ...[
                        if (i > 0) const SizedBox(width: 28),
                        _MountainTabItem(
                          label: _tabs[i].label,
                          selected: selectedIndex == i,
                          offsetY: _tabs[i].dy,
                          onTap: () => onSelectTab(i),
                        ),
                      ],
                    ],
                  ),
                ),
                // 海上红日「记」悬浮记账钮
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: GestureDetector(
                    onTap: onTapAdd,
                    child: Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const RadialGradient(
                          center: Alignment(-0.28, -0.32),
                          radius: 0.9,
                          colors: [
                            Color(0xFFE05540),
                            Color(0xFFB53322),
                            Color(0xFF982416),
                          ],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: InkPalette.cinnabar.withValues(alpha: 0.48),
                            blurRadius: 18,
                            offset: const Offset(0, 6),
                          ),
                          BoxShadow(
                            color: InkPalette.cinnabarBright.withValues(alpha: 0.18),
                            blurRadius: 0,
                            spreadRadius: 4,
                          ),
                        ],
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '记',
                        style: inkSerif(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: InkPalette.paperTop,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MountainTabItem extends StatelessWidget {
  const _MountainTabItem({
    required this.label,
    required this.selected,
    required this.offsetY,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final double offsetY;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Transform.translate(
        offset: Offset(0, offsetY),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 260),
                width: selected ? 6 : 0,
                height: selected ? 6 : 0,
                margin: const EdgeInsets.only(bottom: 5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFFE05A47),
                  boxShadow: selected
                      ? [
                          BoxShadow(
                            color: const Color(0xFFE05A47).withValues(alpha: 0.7),
                            blurRadius: 8,
                          ),
                        ]
                      : null,
                ),
              ),
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 220),
                style: inkSerif(
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                  letterSpacing: 3.2,
                  color: selected
                      ? InkPalette.paperTop
                      : InkPalette.paperTop.withValues(alpha: 0.50),
                ),
                child: Text(label),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InkMountainHorizonPainter extends CustomPainter {
  _InkMountainHorizonPainter({required this.crestFraction});

  final double crestFraction;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final crestX = w * crestFraction;

    // 远层雾青远山（随切换平滑滑峰）
    final backMtn = Path()
      ..moveTo(0, h * 0.50)
      ..quadraticBezierTo(crestX, h * 0.08, crestX + w * 0.30, h * 0.44)
      ..quadraticBezierTo(w * 0.84, h * 0.56, w, h * 0.36)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();

    canvas.drawPath(
      backMtn,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            InkPalette.inkTeal.withValues(alpha: 0.24),
            InkPalette.inkSlate.withValues(alpha: 0.50),
          ],
        ).createShader(Offset.zero & size),
    );

    // 中层微茫墨岭
    final midMtn = Path()
      ..moveTo(0, h * 0.56)
      ..cubicTo(
        w * 0.24,
        h * 0.34,
        w * 0.54,
        h * 0.54,
        w * 0.80,
        h * 0.34,
      )
      ..quadraticBezierTo(w * 0.92, h * 0.28, w, h * 0.40)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      midMtn,
      Paint()..color = const Color(0xFF213C47).withValues(alpha: 0.55),
    );

    // 近层深黛海岸线
    final frontShore = Path()
      ..moveTo(0, h * 0.46)
      ..cubicTo(
        w * 0.22,
        h * 0.25,
        w * 0.47,
        h * 0.50,
        w * 0.72,
        h * 0.32,
      )
      ..cubicTo(w * 0.85, h * 0.23, w * 0.94, h * 0.30, w, h * 0.40)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();

    canvas.drawPath(
      frontShore,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xF21E3640), Color(0xFC122128)],
        ).createShader(Offset.zero & size),
    );

    // 岸脊微弱月白高光线
    final rimPath = Path()
      ..moveTo(0, h * 0.46)
      ..cubicTo(
        w * 0.22,
        h * 0.25,
        w * 0.47,
        h * 0.50,
        w * 0.72,
        h * 0.32,
      )
      ..cubicTo(w * 0.85, h * 0.23, w * 0.94, h * 0.30, w, h * 0.40);
    canvas.drawPath(
      rimPath,
      Paint()
        ..color = InkPalette.paperTop.withValues(alpha: 0.22)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant _InkMountainHorizonPainter oldDelegate) =>
      oldDelegate.crestFraction != crestFraction;
}

/// 按钮内联水墨微旋等待指示器（用于 AI 重识、发送、批量识屏、拉取模型等异步动作）。
class InkAiSpinner extends StatelessWidget {
  const InkAiSpinner({
    super.key,
    this.size = 14,
    this.strokeWidth = 2.0,
    this.color = InkPalette.paperTop,
  });

  final double size;
  final double strokeWidth;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CircularProgressIndicator(
        strokeWidth: strokeWidth,
        valueColor: AlwaysStoppedAnimation<Color>(color),
      ),
    );
  }
}

/// 呼吸感三点水墨脉冲（纯 `RepaintBoundary` 局部动画，不触发父组件重建）。
class InkAiPulseDots extends StatefulWidget {
  const InkAiPulseDots({
    super.key,
    this.color = InkPalette.inkTeal,
    this.dotSize = 5.5,
  });

  final Color color;
  final double dotSize;

  @override
  State<InkAiPulseDots> createState() => _InkAiPulseDotsState();
}

class _InkAiPulseDotsState extends State<InkAiPulseDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(3, (index) {
              final phase = (_ctrl.value * 2 * math.pi) - (index * 0.9);
              final wave = (math.sin(phase) + 1) * 0.5;
              final scale = 0.68 + wave * 0.42;
              final alpha = 0.30 + wave * 0.70;
              return Padding(
                padding: EdgeInsets.only(left: index == 0 ? 0 : 4),
                child: Transform.scale(
                  scale: scale,
                  child: Container(
                    width: widget.dotSize,
                    height: widget.dotSize,
                    decoration: BoxDecoration(
                      color: widget.color.withValues(alpha: alpha),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              );
            }),
          );
        },
      ),
    );
  }
}

/// 全局统一「灵犀 AI 识别等待条」：宣纸柔光背景 + 呼吸脉冲墨点 + 可选分步流程与实时计时。
class InkAiLoadingBanner extends StatelessWidget {
  const InkAiLoadingBanner({
    super.key,
    required this.title,
    this.subtitle,
    this.compact = false,
    this.steps,
    this.activeStepIndex,
    this.progress,
    this.elapsed,
    this.modelTag,
  });

  final String title;
  final String? subtitle;
  final bool compact;
  final List<String>? steps;
  final int? activeStepIndex;
  final double? progress;
  final Duration? elapsed;
  final String? modelTag;

  String _formatElapsed(Duration d) {
    final tenths = d.inMilliseconds / 1000.0;
    return '${tenths.toStringAsFixed(1)}s';
  }

  @override
  Widget build(BuildContext context) {
    final cleanModel = modelTag?.trim() ?? '';
    final stepList = steps;
    final currentStep = activeStepIndex ?? 0;

    return RepaintBoundary(
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 11 : 13,
          vertical: compact ? 9 : 11,
        ),
        decoration: BoxDecoration(
          color: InkPalette.paperCard,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: InkPalette.inkTeal.withValues(alpha: 0.28),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const InkAiSpinner(
                  size: 14,
                  strokeWidth: 2,
                  color: InkPalette.inkTeal,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: inkSerif(
                      fontSize: compact ? 11.5 : 12.5,
                      fontWeight: FontWeight.w700,
                      color: InkPalette.inkSlate,
                    ),
                  ),
                ),
                if (cleanModel.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: InkPalette.inkTeal.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      cleanModel.length > 16
                          ? '${cleanModel.substring(0, 15)}…'
                          : cleanModel,
                      style: inkSerif(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: InkPalette.inkTeal,
                      ),
                    ),
                  ),
                ],
                if (elapsed != null) ...[
                  const SizedBox(width: 6),
                  Text(
                    _formatElapsed(elapsed!),
                    style: inkSerif(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: InkPalette.inkTeal,
                      tabular: true,
                    ),
                  ),
                ] else ...[
                  const SizedBox(width: 8),
                  const InkAiPulseDots(color: InkPalette.inkTeal, dotSize: 5),
                ],
              ],
            ),
            if (stepList != null && stepList.isNotEmpty) ...[
              const SizedBox(height: 7),
              Wrap(
                spacing: 6,
                runSpacing: 5,
                children: [
                  for (var i = 0; i < stepList.length; i++)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: i == currentStep
                            ? InkPalette.inkTeal.withValues(alpha: 0.14)
                            : i < currentStep
                                ? InkPalette.inkSage.withValues(alpha: 0.14)
                                : const Color(0xFFF3EDE0),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: i == currentStep
                              ? InkPalette.inkTeal.withValues(alpha: 0.45)
                              : Colors.transparent,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            i < currentStep
                                ? Icons.check_circle_rounded
                                : i == currentStep
                                    ? Icons.auto_awesome_rounded
                                    : Icons.radio_button_unchecked_rounded,
                            size: 11,
                            color: i < currentStep
                                ? InkPalette.inkSage
                                : i == currentStep
                                    ? InkPalette.inkTeal
                                    : InkPalette.inkFaint,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            stepList[i],
                            style: inkSerif(
                              fontSize: 10.5,
                              fontWeight: i <= currentStep
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: i <= currentStep
                                  ? InkPalette.inkSlate
                                  : InkPalette.inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
            if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(
                subtitle!,
                style: inkSerif(
                  fontSize: 11,
                  color: InkPalette.inkMuted,
                  height: 1.4,
                ),
              ),
            ],
            const SizedBox(height: 7),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress?.clamp(0.05, 1.0),
                minHeight: 2.8,
                color: InkPalette.inkTeal,
                backgroundColor: const Color(0xFFE7DFCF),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
