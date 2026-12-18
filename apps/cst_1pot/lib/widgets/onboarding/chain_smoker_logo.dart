import 'package:flutter/material.dart';

import '../../chain_smoker_brand.dart';

/// Official Chain Smoker logo (onboarding, About, success screens).
class ChainSmokerLogo extends StatelessWidget {
  const ChainSmokerLogo({super.key, this.height = 120, this.width});

  final double height;
  final double? width;

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      ChainSmokerBrand.logoAsset,
      height: height,
      width: width,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.high,
      errorBuilder: (_, __, ___) => _FallbackLogo(height: height),
    );
  }
}

class _FallbackLogo extends StatelessWidget {
  const _FallbackLogo({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) {
    final w = height * 0.55;
    return SizedBox(
      height: height,
      width: w,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Container(
            width: w * 0.7,
            height: height * 0.22,
            decoration: BoxDecoration(
              color: const Color(0xFF3A3A3C),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: const Color(0xFF5A5A5E)),
            ),
          ),
          const SizedBox(height: 6),
          Container(
            width: w,
            height: height * 0.55,
            decoration: BoxDecoration(
              color: const Color(0xFF1C1C1E),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF5A5A5E), width: 2),
            ),
            child: const Center(
              child: Icon(Icons.local_fire_department, color: Color(0xFF32ADE6), size: 36),
            ),
          ),
        ],
      ),
    );
  }
}
