import 'dart:io';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

enum BrandLogoVariant { icon, full }

/// Displays the official WhySignage SVG brand mark or icon, with optional custom white-label URL or offline File override.
class WhySignageBrandLogo extends StatelessWidget {
  final BrandLogoVariant variant;
  final bool dark;
  final double? width;
  final double? height;
  final double borderRadius;
  final String? customLogoUrl;
  final File? customLogoFile;

  const WhySignageBrandLogo({
    super.key,
    this.variant = BrandLogoVariant.icon,
    this.dark = true,
    this.width,
    this.height,
    this.borderRadius = 12,
    this.customLogoUrl,
    this.customLogoFile,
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
    final Widget inner;
    if (customLogoFile != null && customLogoFile!.existsSync()) {
      if (customLogoFile!.path.toLowerCase().endsWith('.svg')) {
        inner = SvgPicture.file(
          customLogoFile!,
          width: width,
          height: height,
          fit: BoxFit.contain,
          placeholderBuilder: (_) => svgFallback,
        );
      } else {
        inner = Image.file(
          customLogoFile!,
          width: width,
          height: height,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => svgFallback,
        );
      }
    } else if (trimmedUrl.isNotEmpty) {
      if (trimmedUrl.toLowerCase().split('?').first.endsWith('.svg')) {
        inner = SvgPicture.network(
          trimmedUrl,
          width: width,
          height: height,
          fit: BoxFit.contain,
          placeholderBuilder: (_) => svgFallback,
        );
      } else {
        inner = Image.network(
          trimmedUrl,
          width: width,
          height: height,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => svgFallback,
        );
      }
    } else {
      inner = svgFallback;
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: inner,
    );
  }
}
