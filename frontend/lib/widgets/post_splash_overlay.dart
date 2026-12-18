import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'post_brand_mark.dart';

class PostSplashOverlay extends StatefulWidget {
  final bool isVisible;

  const PostSplashOverlay({
    super.key,
    required this.isVisible,
  });

  @override
  State<PostSplashOverlay> createState() => _PostSplashOverlayState();
}

class _PostSplashOverlayState extends State<PostSplashOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _sceneCtrl;

  @override
  void initState() {
    super.initState();
    _sceneCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();
  }

  @override
  void dispose() {
    _sceneCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !widget.isVisible,
      child: AnimatedOpacity(
        opacity: widget.isVisible ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 650),
        curve: Curves.easeOutCubic,
        child: Container(
          decoration: const BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, -0.15),
              radius: 1.05,
              colors: [
                Color(0xFF132242),
                Color(0xFF0B1222),
                Color(0xFF070B14),
              ],
            ),
          ),
          child: SafeArea(
            child: Column(
              children: [
                const Spacer(flex: 2),
                // Signature Brand Lockup
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    PostBrandMark(
                      size: 38,
                      glowColor: AppColors.ownPost.withValues(alpha: 0.55),
                    ),
                    const SizedBox(width: 12),
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'POST',
                          style: TextStyle(
                            color: Color(0xFFF0F4FF),
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 6,
                          ),
                        ),
                        Text(
                          'SPATIAL',
                          style: TextStyle(
                            color: AppColors.accent,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 4.5,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const Spacer(),

                // Animated 3D Architectural Facade + Vinyl Sticker Snap & Sky Balloon Scene
                AnimatedBuilder(
                  animation: _sceneCtrl,
                  builder: (context, _) {
                    final t = _sceneCtrl.value;
                    final snapCurve = Curves.easeOutBack.transform(
                      (t * 1.45).clamp(0.0, 1.0),
                    );
                    final balloonBob = math.sin(t * 2 * math.pi) * 6.0;
                    final tiltAngle = (1.0 - snapCurve) * 0.34;
                    final scale = 1.24 - (snapCurve * 0.24);

                    return SizedBox(
                      width: 280,
                      height: 220,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          // Isometric Building Facade Canvas
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _FacadeSilhouettePainter(progress: t),
                            ),
                          ),

                          // Floating Sky Balloon + Luminous Tether Above Roofline
                          Positioned(
                            top: 16 + balloonBob,
                            right: 42,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 26,
                                  height: 26,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: AppColors.ownPost,
                                    border: Border.all(color: Colors.white, width: 2.2),
                                    boxShadow: [
                                      BoxShadow(
                                        color: AppColors.accent.withValues(alpha: 0.65),
                                        blurRadius: 14,
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  width: 2.2,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.white,
                                        AppColors.ownPost.withValues(alpha: 0.2),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Die-Cut Electric Post Blue Vinyl Building Sticker Snapping onto Wall
                          Positioned(
                            left: 44,
                            top: 94,
                            child: Transform.scale(
                              scale: scale,
                              child: Transform(
                                alignment: Alignment.center,
                                transform: Matrix4.identity()
                                  ..setEntry(3, 2, 0.0018)
                                  ..rotateY(tiltAngle),
                                child: Container(
                                padding: const EdgeInsets.all(3),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(16),
                                  boxShadow: [
                                    BoxShadow(
                                      color: AppColors.ownPost.withValues(alpha: 0.55),
                                      blurRadius: 20,
                                      offset: Offset(0, 6 * (1.1 - snapCurve * 0.6)),
                                    ),
                                  ],
                                ),
                                child: Container(
                                  padding: const EdgeInsets.only(right: 12),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0B1326),
                                    borderRadius: BorderRadius.circular(13),
                                    border: Border.all(color: AppColors.ownPost, width: 1.4),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: AppColors.ownPost,
                                          borderRadius: BorderRadius.horizontal(
                                            left: Radius.circular(11.5),
                                          ),
                                        ),
                                        child: Padding(
                                          padding: EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 8,
                                          ),
                                          child: PostBrandMark(size: 22),
                                        ),
                                      ),
                                      SizedBox(width: 10),
                                      Text(
                                        'Best tacos right here',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),

                const Spacer(),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 32),
                  child: Text(
                    'Hidden notes stuck to real buildings',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Color(0xFFF0F4FF),
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 36),
                  child: Text(
                    'Point your camera at any wall to reveal what locals left, or speak to stick your own.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 13.5,
                      height: 1.4,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                SizedBox(
                  width: 120,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: const LinearProgressIndicator(
                      minHeight: 3,
                      backgroundColor: Color(0xFF1E293B),
                      valueColor: AlwaysStoppedAnimation<Color>(AppColors.ownPost),
                    ),
                  ),
                ),
                const Spacer(flex: 2),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FacadeSilhouettePainter extends CustomPainter {
  final double progress;
  const _FacadeSilhouettePainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = AppColors.ownPost.withValues(alpha: 0.38)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;

    final fill = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          const Color(0xFF1A8CFF).withValues(alpha: 0.16),
          const Color(0xFF0E172A).withValues(alpha: 0.65),
        ],
      ).createShader(Offset.zero & size);

    // Main angled storefront wall
    final mainWall = Path()
      ..moveTo(46, 54)
      ..lineTo(176, 36)
      ..lineTo(176, 188)
      ..lineTo(46, 174)
      ..close();
    canvas.drawPath(mainWall, fill);
    canvas.drawPath(mainWall, stroke);

    // Side return wall for 3D architectural depth
    final sideWall = Path()
      ..moveTo(176, 36)
      ..lineTo(232, 62)
      ..lineTo(232, 182)
      ..lineTo(176, 188)
      ..close();
    canvas.drawPath(
      sideWall,
      Paint()..color = const Color(0xFF0B1326).withValues(alpha: 0.85),
    );
    canvas.drawPath(sideWall, stroke);

    // Architectural window grid lines
    final winPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.10)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    for (int row = 0; row < 2; row++) {
      for (int col = 0; col < 3; col++) {
        final left = 64.0 + col * 34.0;
        final top = 62.0 + row * 46.0 - col * 3.0;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(left, top, 22, 26),
            const Radius.circular(4),
          ),
          winPaint,
        );
      }
    }

    // Subtle ground sidewalk perspective line
    canvas.drawLine(
      const Offset(18, 192),
      const Offset(256, 192),
      Paint()
        ..color = AppColors.accent.withValues(alpha: 0.28)
        ..strokeWidth = 1.4,
    );
  }

  @override
  bool shouldRepaint(covariant _FacadeSilhouettePainter oldDelegate) =>
      oldDelegate.progress != progress;
}
