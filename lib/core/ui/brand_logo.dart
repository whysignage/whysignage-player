import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

enum BrandLogoVariant { icon, full }

/// Displays the official WhySignage SVG brand mark or icon, with optional custom white-label URL override.
class WhySignageBrandLogo extends StatelessWidget {
  final BrandLogoVariant variant;
  final bool dark;
  final double? width;
  final double? height;
  final double borderRadius;
  final String? customLogoUrl;

  const WhySignageBrandLogo({
    super.key,
    this.variant = BrandLogoVariant.icon,
    this.dark = true,
    this.width,
    this.height,
    this.borderRadius = 12,
    this.customLogoUrl,
  });

  String get _assetPath {
    final kind = variant == BrandLogoVariant.full ? 'logo' : 'icon';
    final tone = dark ? 'dark' : 'light';
    return 'assets/brand/whysignage-$kind-$tone.svg';
  }

  @override
  Widget build(BuildContext context) {
    final svgFallback = SvgPicture.asset(
      _assetPath,
      width: width,
      height: height,
      fit: BoxFit.contain,
      semanticsLabel: 'WhySignage',
    );

    final trimmedUrl = customLogoUrl?.trim() ?? '';
    final Widget inner = trimmedUrl.isNotEmpty
        ? Image.network(
            trimmedUrl,
            width: width,
            height: height,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => svgFallback,
          )
        : svgFallback;

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: inner,
    );
  }
}
