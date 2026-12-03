import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Content of the "AI Recommendation" box on the dashboard.
///
/// Two views, each loaded on demand from the `ai-recommendations` Supabase
/// Edge Function:
/// * Restock suggestions based on the store's own order history.
/// * Bestselling furniture in Philippine online stores, with images.
class AiRecommendationPanel extends StatefulWidget {
  const AiRecommendationPanel({super.key});

  @override
  State<AiRecommendationPanel> createState() => _AiRecommendationPanelState();
}

enum _AiView { restock, trending }

class _AiRecommendationPanelState extends State<AiRecommendationPanel> {
  static const Color _ink = Color(0xFF2C2221);
  static const Color _darkBrown = Color(0xFF6D4C41);
  static const Color _bronze = Color(0xFFC68B59);
  static const Color _sage = Color(0xFF438A5E);
  static const Color _mutedRed = Color(0xFFD9534F);
  static const Color _mutedOrange = Color(0xFFF0AD4E);
  static const Color _softFill = Color(0xFFFBF9F7);
  static const Color _mutedText = Color(0xFF7A6865);

  final SupabaseClient _supabase = Supabase.instance.client;

  _AiView _view = _AiView.restock;

  bool _restockLoading = false;
  String? _restockError;
  Map<String, dynamic>? _restockData;

  bool _trendingLoading = false;
  String? _trendingError;
  Map<String, dynamic>? _trendingData;

  Future<Map<String, dynamic>> _invoke(String action) async {
    try {
      final response = await _supabase.functions.invoke(
        'ai-recommendations',
        body: {'action': action},
      );
      final data = response.data;
      if (data is Map<String, dynamic>) return data;
      throw Exception('Unexpected response from the server.');
    } on FunctionException catch (error) {
      final details = error.details;
      if (details is Map && details['error'] is String) {
        throw Exception(details['error']);
      }
      throw Exception('The recommendation service is unavailable (${error.status}).');
    }
  }

  /// "2026-09-29" -> "Sep 29, 2026", matching the dates elsewhere on the dashboard.
  String? _formatShortDate(String? isoDate) {
    final date = isoDate == null ? null : DateTime.tryParse(isoDate);
    if (date == null) return null;
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${months[date.month - 1]} ${date.day}, ${date.year}';
  }

  String _errorText(Object error) =>
      error.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');

  Future<void> _generateRestock() async {
    setState(() {
      _restockLoading = true;
      _restockError = null;
    });
    try {
      final data = await _invoke('restock');
      if (!mounted) return;
      setState(() => _restockData = data);
    } catch (error) {
      if (!mounted) return;
      setState(() => _restockError = _errorText(error));
    } finally {
      if (mounted) setState(() => _restockLoading = false);
    }
  }

  Future<void> _generateTrending() async {
    setState(() {
      _trendingLoading = true;
      _trendingError = null;
    });
    try {
      final data = await _invoke('trending');
      if (!mounted) return;
      setState(() => _trendingData = data);
    } catch (error) {
      if (!mounted) return;
      setState(() => _trendingError = _errorText(error));
    } finally {
      if (mounted) setState(() => _trendingLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _buildViewChip(
              view: _AiView.restock,
              label: 'Restock suggestions',
              icon: Icons.inventory_2_outlined,
            ),
            _buildViewChip(
              view: _AiView.trending,
              label: 'Bestsellers online',
              icon: Icons.trending_up_rounded,
            ),
          ],
        ),
        const SizedBox(height: 20),
        if (_view == _AiView.restock) _buildRestockView() else _buildTrendingView(),
      ],
    );
  }

  Widget _buildViewChip({
    required _AiView view,
    required String label,
    required IconData icon,
  }) {
    final selected = _view == view;
    return ChoiceChip(
      selected: selected,
      onSelected: (_) => setState(() => _view = view),
      showCheckmark: false,
      avatar: Icon(icon, size: 18, color: selected ? Colors.white : _darkBrown),
      label: Text(label),
      labelStyle: TextStyle(
        color: selected ? Colors.white : _darkBrown,
        fontWeight: FontWeight.w600,
      ),
      selectedColor: _darkBrown,
      backgroundColor: _softFill,
      side: BorderSide(color: selected ? _darkBrown : const Color(0xFFE8DFDA)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    );
  }

  Widget _buildActionRow({
    required String description,
    required bool loading,
    required bool hasData,
    required VoidCallback onPressed,
  }) {
    final button = FilledButton.icon(
      onPressed: loading ? null : onPressed,
      icon: loading
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
            )
          : const Icon(Icons.auto_awesome_rounded, size: 18),
      label: Text(loading ? 'Generating…' : (hasData ? 'Regenerate' : 'Generate')),
      style: FilledButton.styleFrom(
        backgroundColor: _darkBrown,
        disabledBackgroundColor: _darkBrown.withValues(alpha: 0.6),
        disabledForegroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );

    final text = Text(
      description,
      style: const TextStyle(color: _mutedText, fontSize: 13, height: 1.4),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 560) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [text, const SizedBox(height: 12), button],
          );
        }
        return Row(
          children: [
            Expanded(child: text),
            const SizedBox(width: 16),
            button,
          ],
        );
      },
    );
  }

  Widget _buildMessageBox({
    required IconData icon,
    required String message,
    Color iconColor = const Color(0xFFB5A6A1),
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 30),
      decoration: BoxDecoration(
        color: _softFill,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Icon(icon, color: iconColor, size: 32),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: _mutedText,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingBox(String message) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 34),
      decoration: BoxDecoration(
        color: _softFill,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          const SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 2.5, color: _bronze),
          ),
          const SizedBox(height: 14),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: _mutedText, fontSize: 13),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Restock suggestions
  // ---------------------------------------------------------------------------

  Widget _buildRestockView() {
    final data = _restockData;
    final recommendations =
        (data?['recommendations'] as List?)?.whereType<Map>().toList() ?? const [];

    Widget body;
    if (_restockLoading) {
      body = _buildLoadingBox('Analyzing your order history…');
    } else if (_restockError != null) {
      body = _buildMessageBox(
        icon: Icons.error_outline_rounded,
        iconColor: _mutedRed,
        message: _restockError!,
      );
    } else if (data == null) {
      body = _buildMessageBox(
        icon: Icons.inventory_2_outlined,
        message: 'Press Generate to see which products to restock.',
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (recommendations.isEmpty)
            _buildMessageBox(
              icon: Icons.check_circle_outline_rounded,
              iconColor: _sage,
              message: 'Nothing needs restocking right now.',
            )
          else
            for (final item in recommendations) _buildRestockItem(item),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildActionRow(
          description:
              'Looks at how fast each product and color sells in your order slips '
              'and how much stock is left, then suggests what to restock first.',
          loading: _restockLoading,
          hasData: data != null,
          onPressed: _generateRestock,
        ),
        const SizedBox(height: 18),
        body,
      ],
    );
  }

  Widget _buildRestockItem(Map item) {
    final priority = (item['priority'] as String? ?? 'low').toLowerCase();
    final priorityColor = switch (priority) {
      'high' => _mutedRed,
      'medium' => _mutedOrange,
      _ => _sage,
    };
    final priorityLabel = switch (priority) {
      'high' => 'High priority',
      'medium' => 'Medium priority',
      _ => 'Low priority',
    };

    final name = item['furniture_name'] as String? ?? 'Unknown product';
    final color = item['color'] as String? ?? '';
    final category = item['category'] as String? ?? '';
    final stock = item['current_stock'];
    final sold30 = item['units_sold_last_30_days'];
    final daysLeft = item['estimated_days_of_stock_left'];
    final qty = item['suggested_restock_qty'];
    final lastSold = _formatShortDate(item['last_sold_on'] as String?);

    final stats = <String>[
      'Stock: $stock',
      'Sold last 30 days: $sold30',
      if (stock == 0)
        'Out of stock'
      else if (daysLeft != null)
        '~$daysLeft days left',
      if (sold30 == 0 && lastSold != null) 'Last sold $lastSold',
    ];

    final qtyBadge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: _darkBrown.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          Text(
            '+$qty',
            style: const TextStyle(
              color: _darkBrown,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          const Text(
            'restock',
            style: TextStyle(color: _mutedText, fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );

    // Name at the top, figures at the bottom, so the text spans the height of the restock badge.
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              color.isEmpty ? name : '$name – $color',
              style: const TextStyle(
                color: _ink,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: priorityColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                priorityLabel,
                style: TextStyle(
                  color: priorityColor,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (item['is_fast_seller'] == true)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _bronze.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.bolt_rounded, size: 13, color: _bronze),
                    SizedBox(width: 2),
                    Text(
                      'Fast seller',
                      style: TextStyle(
                        color: _bronze,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            [if (category.isNotEmpty) category, ...stats].join('  ·  '),
            style: TextStyle(color: Colors.grey.shade700, fontSize: 13),
          ),
        ),
      ],
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _softFill,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 16, 16, 16),
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth < 420) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [details, const SizedBox(height: 12), qtyBadge],
                  );
                }
                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: details),
                      const SizedBox(width: 16),
                      Center(child: qtyBadge),
                    ],
                  ),
                );
              },
            ),
          ),
          // Solid priority strip down the left edge, clipped by the card's rounded corners.
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 6,
            child: ColoredBox(color: priorityColor),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Bestselling furniture online
  // ---------------------------------------------------------------------------

  Widget _buildTrendingView() {
    final data = _trendingData;
    final categories =
        (data?['categories'] as List?)?.whereType<Map>().toList() ?? const [];

    Widget body;
    if (_trendingLoading) {
      body = _buildLoadingBox('Searching online stores…');
    } else if (_trendingError != null) {
      body = _buildMessageBox(
        icon: Icons.error_outline_rounded,
        iconColor: _mutedRed,
        message: _trendingError!,
      );
    } else if (data == null) {
      body = _buildMessageBox(
        icon: Icons.storefront_outlined,
        message: 'Press Generate to see popular furniture in online stores.',
      );
    } else if (categories.every((c) => ((c['products'] as List?) ?? const []).isEmpty)) {
      body = _buildMessageBox(
        icon: Icons.search_off_rounded,
        message: 'No products were found online. Try again later.',
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < categories.length; i++) ...[
            if (i > 0)
              const Padding(
                padding: EdgeInsets.only(bottom: 22),
                child: Divider(height: 1, thickness: 1, color: Color(0xFFE8DFDA)),
              ),
            _buildTrendingCategory(categories[i]),
          ],
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildActionRow(
          description:
              'Popular furniture in Philippine online stores for each of your '
              'categories, ranked by number of customer reviews.',
          loading: _trendingLoading,
          hasData: data != null,
          onPressed: _generateTrending,
        ),
        const SizedBox(height: 18),
        body,
      ],
    );
  }

  Widget _buildTrendingCategory(Map category) {
    final name = category['category'] as String? ?? '';
    final products = (category['products'] as List?)?.whereType<Map>().toList() ?? const [];
    final error = category['error'] as String?;

    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name,
            style: const TextStyle(color: _ink, fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          if (products.isEmpty)
            Text(
              error ?? 'No products found for this category.',
              style: const TextStyle(color: _mutedText, fontSize: 12),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                const spacing = 14.0;
                final columns = constraints.maxWidth >= 900
                    ? 4
                    : constraints.maxWidth >= 600
                        ? 3
                        : constraints.maxWidth >= 380
                            ? 2
                            : 1;
                final width =
                    (constraints.maxWidth - spacing * (columns - 1)) / columns;
                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: [
                    for (final product in products)
                      SizedBox(width: width, child: _buildProductCard(product)),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildProductCard(Map product) {
    final title = product['title'] as String? ?? '';
    final store = product['store'] as String? ?? 'Unknown store';
    final price = product['price'] as String?;
    final rating = product['rating'];
    final reviews = product['reviews'];
    final image = product['image'] as String?;

    return Container(
      decoration: BoxDecoration(
        color: _softFill,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFEFE8E4)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: Container(
              color: Colors.white,
              padding: const EdgeInsets.all(10),
              child: image == null
                  ? const Icon(Icons.chair_outlined, color: Color(0xFFB5A6A1), size: 40)
                  : Image.network(
                      image,
                      fit: BoxFit.contain,
                      // Store images often lack CORS headers; let Flutter web fall back to an <img> element.
                      webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                      errorBuilder: (context, error, stackTrace) => const Icon(
                        Icons.broken_image_outlined,
                        color: Color(0xFFB5A6A1),
                        size: 40,
                      ),
                    ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Always reserve two lines for the name so every card is the same height.
                SizedBox(
                  height: (MediaQuery.textScalerOf(context).scale(13) * 1.3 * 2).ceilToDouble(),
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    strutStyle: const StrutStyle(
                      fontSize: 13,
                      height: 1.3,
                      forceStrutHeight: true,
                    ),
                    style: const TextStyle(
                      color: _ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.3,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.storefront_outlined, size: 14, color: _darkBrown),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        store,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: _darkBrown,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    if (price != null)
                      Expanded(
                        child: Text(
                          price,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: _ink,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      )
                    else
                      const Spacer(),
                    if (rating != null) ...[
                      const Icon(Icons.star_rounded, size: 15, color: _mutedOrange),
                      const SizedBox(width: 2),
                      Text(
                        reviews != null ? '$rating ($reviews)' : '$rating',
                        style: const TextStyle(color: _mutedText, fontSize: 11),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
