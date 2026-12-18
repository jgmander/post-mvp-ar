import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:flutter/services.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../models/post.dart';
import '../ui/ar_view.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../services/moderation_service.dart';
import '../theme/app_theme.dart';
import '../widgets/creator_profile_sheet.dart';
import '../widgets/login_bottom_sheet.dart';
import '../widgets/magical_post_composer.dart';
import '../widgets/post_splash_overlay.dart';
import '../widgets/spot_qr_sheet.dart';

// ─── Brand Design Tokens ────────────────────────────────────────────────────
class _PostColors {
  static const bg         = Color(0xFF0D0F14);
  static const surface    = Color(0xFF161B25);
  static const surfaceAlt = Color(0xFF1E2433);
  static const brand      = Color(0xFF1A8CFF);
  static const brandDim   = Color(0xFF184B8C);
  static const accent     = Color(0xFFE8A838);
  static const textPrimary   = Color(0xFFF0F4FF);
  static const textSecondary = Color(0xFF8896B0);
  static const divider    = Color(0xFF252D3F);
}

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  _MapScreenState createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> with TickerProviderStateMixin {
  final ApiService _apiService = ApiService();
  GoogleMapController? _mapController;
  final LatLng _initialPosition = const LatLng(40.7251, -73.7055);
  double? _lastKnownLat;
  double? _lastKnownLng;
  Set<Marker> _markers = {};
  bool _locationGranted = false;
  BitmapDescriptor? _cachedSingleMarker;
  final Map<int, BitmapDescriptor> _cachedClusterMarkers = {};

  StreamSubscription<QuerySnapshot>? _postsSubscription;

  bool _isBooting = true;
  Timer? _bootCeilingTimer;

  @override
  void initState() {
    super.initState();
    // Never block the user on a slow GPS cold-fix for more than 2.2s
    _bootCeilingTimer = Timer(const Duration(milliseconds: 2200), () {
      if (mounted && _isBooting) {
        setState(() => _isBooting = false);
      }
    });
    _requestPermissionsAndCenter();
  }

  @override
  void dispose() {
    _postsSubscription?.cancel();
    _bootCeilingTimer?.cancel();
    super.dispose();
  }

  Future<void> _requestPermissionsAndCenter() async {
    final bootStart = DateTime.now();
    Future<void> dismissSplashAfterMinBeat() async {
      final elapsed = DateTime.now().difference(bootStart);
      const minBeat = Duration(milliseconds: 1450);
      if (elapsed < minBeat) {
        await Future.delayed(minBeat - elapsed);
      }
      if (mounted && _isBooting) {
        setState(() => _isBooting = false);
      }
    }

    try {
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.always || permission == LocationPermission.whileInUse) {
        if (mounted) setState(() => _locationGranted = true);

        Position? cached = await Geolocator.getLastKnownPosition();
        if (cached != null) {
          _lastKnownLat = cached.latitude;
          _lastKnownLng = cached.longitude;
          _animateToPosition(cached);
          _fetchProperties(cached.latitude, cached.longitude);
          // Dismiss splash immediately after crisp brand beat while precise GPS refines in background
          unawaited(dismissSplashAfterMinBeat());
        }

        Position precise = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
        );
        _lastKnownLat = precise.latitude;
        _lastKnownLng = precise.longitude;
        _animateToPosition(precise);
        _fetchProperties(precise.latitude, precise.longitude);
        await dismissSplashAfterMinBeat();
      } else {
        _lastKnownLat = _initialPosition.latitude;
        _lastKnownLng = _initialPosition.longitude;
        _fetchProperties(_initialPosition.latitude, _initialPosition.longitude);
        await dismissSplashAfterMinBeat();
      }
    } catch (e) {
      print('Location permission or fetch failed: $e');
      _lastKnownLat ??= _initialPosition.latitude;
      _lastKnownLng ??= _initialPosition.longitude;
      _fetchProperties(_lastKnownLat!, _lastKnownLng!);
      await dismissSplashAfterMinBeat();
    }
  }

  // ─── Social Pin & Cluster Markers (Signature Folded-Note 'P' Mark) ─────────
  Future<BitmapDescriptor> _buildSocialMarker() async {
    const double size = 54.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);

    final left = size * 0.13;
    final right = size * 0.87;
    final top = size * 0.08;
    final bottom = size * 0.78;
    final radius = size * 0.15;
    final fold = size * 0.24;

    final notePath = Path()
      ..moveTo(left + radius, top)
      ..lineTo(right - fold, top)
      ..lineTo(right, top + fold)
      ..lineTo(right, bottom - radius)
      ..quadraticBezierTo(right, bottom, right - radius, bottom)
      ..lineTo(size * 0.60, bottom)
      ..lineTo(size * 0.50, size * 0.95)
      ..lineTo(size * 0.40, bottom)
      ..lineTo(left + radius, bottom)
      ..quadraticBezierTo(left, bottom, left, bottom - radius)
      ..lineTo(left, top + radius)
      ..quadraticBezierTo(left, top, left + radius, top)
      ..close();

    canvas.drawShadow(notePath, Colors.black, 8.0, false);
    canvas.drawPath(notePath, Paint()..color = _PostColors.brand);
    canvas.drawPath(
      notePath,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..strokeJoin = StrokeJoin.round,
    );

    final flapPath = Path()
      ..moveTo(right - fold, top)
      ..lineTo(right - fold, top + fold * 0.78)
      ..quadraticBezierTo(right - fold, top + fold, right - fold * 0.78, top + fold)
      ..lineTo(right, top + fold)
      ..close();
    canvas.drawPath(flapPath, Paint()..color = Colors.white.withValues(alpha: 0.92));

    final pPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = size * 0.105
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final stemX = size * 0.36;
    final stemTop = size * 0.27;
    final stemBottom = size * 0.63;
    final bowlMidY = size * 0.46;
    final bowlRight = size * 0.57;
    final pPath = Path()
      ..moveTo(stemX, stemBottom)
      ..lineTo(stemX, stemTop)
      ..lineTo(bowlRight - (bowlMidY - stemTop) * 0.5, stemTop)
      ..arcToPoint(
        Offset(bowlRight - (bowlMidY - stemTop) * 0.5, bowlMidY),
        radius: Radius.circular((bowlMidY - stemTop) * 0.5),
        clockwise: true,
      )
      ..lineTo(stemX, bowlMidY);
    canvas.drawPath(pPath, pPaint);

    final img = await recorder.endRecording().toImage(size.toInt(), size.toInt());
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    return BitmapDescriptor.fromBytes(bytes!.buffer.asUint8List());
  }

  Future<BitmapDescriptor> _buildClusterMarker(int count) async {
    const double size = 48.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);

    canvas.drawShadow(Path()..addOval(Rect.fromLTWH(0,0,size,size)), Colors.black, 12.0, false);
    canvas.drawCircle(const Offset(size/2, size/2), size/2, Paint()..color = _PostColors.accent);
    
    final tp = TextPainter(
      text: TextSpan(text: '$count', style: const TextStyle(color: Color(0xFF0D1220), fontSize: 20, fontWeight: FontWeight.w800)),
      textDirection: TextDirection.ltr,
    );
    tp.layout();
    tp.paint(canvas, Offset((size - tp.width) / 2, (size - tp.height) / 2));

    final img = await recorder.endRecording().toImage(size.toInt(), size.toInt());
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    return BitmapDescriptor.fromBytes(bytes!.buffer.asUint8List());
  }

  void _animateToPosition(Position pos) {
    _mapController?.animateCamera(
      CameraUpdate.newCameraPosition(
        CameraPosition(
          target: LatLng(pos.latitude, pos.longitude),
          zoom: 19.5,
          tilt: 45.0,
          bearing: pos.heading >= 0.0 ? pos.heading : 0.0,
        ),
      ),
    );
  }

  Future<void> _fetchProperties(double lat, double lng) async {
    _postsSubscription?.cancel();
    _postsSubscription = FirebaseFirestore.instance
        .collection('posts')
        .where('is_flagged', isEqualTo: false)
        .snapshots()
        .listen((snapshot) async {
      try {
        final hiddenIds = await ModerationService().getHiddenPostIds();
        final posts = snapshot.docs
            .map((doc) {
              final data = doc.data();
              data['id'] = doc.id;
              return Post.fromJson(data);
            })
            .where((p) =>
                !p.isFlagged &&
                !p.isExpired &&
                !hiddenIds.contains(p.id ?? ''))
            .toList();

        Set<Marker> newMarkers = {};

        List<List<Post>> clusters = [];
        for (var p in posts) {
          bool clustered = false;
          for (var cluster in clusters) {
            final center = cluster.first;
            double distance = Geolocator.distanceBetween(
                center.latitude, center.longitude, p.latitude, p.longitude);
            if (distance <= 8.0) {
              cluster.add(p);
              clustered = true;
              break;
            }
          }
          if (!clustered) {
            clusters.add([p]);
          }
        }

        _cachedSingleMarker ??= await _buildSocialMarker();

        for (var cluster in clusters) {
          final centerPost = cluster.first;
          final centerLatLng = LatLng(centerPost.latitude, centerPost.longitude);

          BitmapDescriptor markerIcon;
          if (cluster.length > 1) {
            markerIcon = _cachedClusterMarkers[cluster.length] ??=
                await _buildClusterMarker(cluster.length);
          } else {
            markerIcon = _cachedSingleMarker!;
          }
          newMarkers.add(
            Marker(
              markerId: MarkerId(
                  centerPost.id ?? 'cluster_${centerPost.latitude}_${centerPost.longitude}'),
              position: centerLatLng,
              icon: markerIcon,
              anchor: const Offset(0.5, 1.0),
              onTap: () {
                _showPropertyBottomSheet(cluster);
              },
            ),
          );
        }

        if (mounted) {
          setState(() {
            _markers = newMarkers;
          });
        }
      } catch (e) {
        print("Failed to process property snapshot: $e");
      }
    });
  }

  // Hero gradient palettes for POC image variety
  static const _heroGradients = [
    [Color(0xFF1a2744), Color(0xFF0D2137)],
    [Color(0xFF1f2d1f), Color(0xFF091510)],
    [Color(0xFF2d1f1f), Color(0xFF100808)],
    [Color(0xFF2a1f35), Color(0xFF0d0810)],
  ];

  Widget _buildHeroImage(Post post) {
    const String mapsApiKey = String.fromEnvironment('MAPS_API_KEY', defaultValue: '');
    final streetViewUrl = 'https://maps.googleapis.com/maps/api/streetview?size=600x400&location=${post.latitude},${post.longitude}&fov=90&pitch=0&key=$mapsApiKey';

    return Stack(
      fit: StackFit.expand,
      children: [
        Builder(
          builder: (context) {
            debugPrint('STREET VIEW URL: $streetViewUrl');
            return Image.network(
              streetViewUrl,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) {
                debugPrint('Street View Load Failed: $error');
                return Container(
                  color: const Color(0xFF1E2D5E), // Premium dark navy fallback
                  child: GridPaper(
                    color: Colors.white.withOpacity(0.1),
                    divisions: 1,
                    subdivisions: 1,
                    interval: 28,
                  ),
                );
              },
            );
          },
        ),
        // Top scrim for badge legibility against bright sky
        Positioned(
          top: 0, left: 0, right: 0,
          child: Container(
            height: 80,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.black.withValues(alpha: 0.75), Colors.transparent],
              ),
            ),
          ),
        ),
        // Bottom scrim for pagination/structural legibility
        Positioned(
          bottom: 0, left: 0, right: 0,
          child: Container(
            height: 60,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [Colors.black.withValues(alpha: 0.75), Colors.transparent],
              ),
            ),
          ),
        ),
        // Status badge (Permanent vs 24h Live)
        Positioned(
          top: 14, left: 16,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: post.isLive24h ? const Color(0xFFD97706) : const Color(0xFF27AE60),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.circle, color: Colors.white, size: 6),
                const SizedBox(width: 5),
                Text(
                  post.isLive24h ? 'TODAY' : 'FOREVER',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.0,
                  ),
                ),
              ],
            ),
          ),
        ),
        // 3D Spatial badge
        Positioned(
          top: 14, right: 16,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: _PostColors.brand.withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(6),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.view_in_ar_rounded, color: Colors.white, size: 11),
                SizedBox(width: 4),
                Text('3D', style: TextStyle(
                  color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _statChip(String value, String label) => RichText(
    text: TextSpan(children: [
      TextSpan(text: value, style: const TextStyle(
        color: _PostColors.textPrimary, fontSize: 15, fontWeight: FontWeight.w700)),
      TextSpan(text: ' $label', style: const TextStyle(
        color: _PostColors.textSecondary, fontSize: 13, fontWeight: FontWeight.w400)),
    ]),
  );

  Widget _vDivider() => Container(
    margin: const EdgeInsets.symmetric(horizontal: 10),
    width: 1, height: 14,
    color: _PostColors.divider,
  );

  void _showPropertyBottomSheet(List<Post> cluster) {
    HapticFeedback.mediumImpact();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) {
        int currentPage = 0;
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setModalState) {
            final p = cluster[currentPage];
            final propertyData = {
              'id': p.id ?? '',
              'lat': p.latitude,
              'lng': p.longitude,
              'price': p.messageContent,
            };
            return FractionallySizedBox(
              heightFactor: 0.68,
              child: Container(
                decoration: const BoxDecoration(
                  color: _PostColors.surface,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                ),
                child: Column(
                  children: [
                    // ── Drag Handle ──────────────────────
                    Center(
                      child: Container(
                        margin: const EdgeInsets.only(top: 12, bottom: 6),
                        width: 40, height: 4,
                        decoration: BoxDecoration(
                          color: _PostColors.divider,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),

                    // ── Hero Carousel 40% ────────────────
                    Expanded(
                      flex: 40,
                      child: ClipRRect(
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
                        child: Stack(
                          children: [
                            PageView.builder(
                              itemCount: cluster.length,
                              onPageChanged: (i) => setModalState(() => currentPage = i),
                              itemBuilder: (_, i) => _buildHeroImage(cluster[i]),
                            ),
                            if (cluster.length > 1)
                              Positioned(
                                bottom: 10, left: 0, right: 0,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: List.generate(cluster.length, (i) =>
                                    AnimatedContainer(
                                      duration: const Duration(milliseconds: 250),
                                      margin: const EdgeInsets.symmetric(horizontal: 2.5),
                                      width: currentPage == i ? 18 : 5,
                                      height: 5,
                                      decoration: BoxDecoration(
                                        color: currentPage == i
                                            ? Colors.white
                                            : Colors.white.withValues(alpha: 0.4),
                                        borderRadius: BorderRadius.circular(3),
                                      ),
                                    )
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),

                    // ── Data Hierarchy 60% ───────────────
                    Expanded(
                      flex: 60,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Caption
                            Text(
                              p.messageContent,
                              style: const TextStyle(
                                color: _PostColors.textPrimary,
                                fontSize: 24,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.5,
                                height: 1.2,
                              ),
                            ),
                            const SizedBox(height: 10),
                            // Place / Address subtitle
                            Text(
                              (p.placeName != null &&
                                      p.placeName!.isNotEmpty &&
                                      p.placeName != 'Unknown Location')
                                  ? p.placeName!
                                  : '${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}',
                              style: const TextStyle(
                                color: _PostColors.textSecondary,
                                fontSize: 13, height: 1.4,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 5),
                            // Attribution
                            Row(
                              children: [
                                Container(
                                  width: 5, height: 5,
                                  decoration: const BoxDecoration(
                                    color: _PostColors.brand, shape: BoxShape.circle),
                                ),
                                const SizedBox(width: 6),
                                const Text(
                                  'Dropped by: Spatial Community',
                                  style: TextStyle(
                                    color: _PostColors.brand, fontSize: 11,
                                    fontWeight: FontWeight.w500, letterSpacing: 0.2),
                                ),
                              ],
                            ),
                            const Spacer(),
                            // ── AR CTA ───────────────────
                            Container(
                              margin: const EdgeInsets.only(bottom: 20),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                boxShadow: [
                                  BoxShadow(
                                    color: _PostColors.brand.withValues(alpha: 0.38),
                                    blurRadius: 24,
                                    offset: const Offset(0, 8),
                                  ),
                                ],
                              ),
                              child: GestureDetector(
                                onTap: () {
                                  HapticFeedback.heavyImpact();
                                  Navigator.pop(context);
                                  Navigator.push(
                                    context,
                                    PageRouteBuilder(
                                      opaque: true,
                                      pageBuilder: (_, _, _) => ArView(
                                        initialTargetLat: p.latitude,
                                        initialTargetLng: p.longitude,
                                        initialUserLat: _lastKnownLat,
                                        initialUserLng: _lastKnownLng,
                                        initialTargetName: p.messageContent.trim().isNotEmpty
                                            ? p.messageContent.trim()
                                            : ((p.placeName != null &&
                                                    p.placeName!.isNotEmpty &&
                                                    p.placeName != 'Unknown Location')
                                                ? p.placeName!
                                                : 'Saved Spot'),
                                      ),
                                    ),
                                  );
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: 18),
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [Color(0xFF3A6FD8), Color(0xFF5A9EFF)],
                                    ),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: const Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.view_in_ar_rounded, color: Colors.white, size: 24),
                                      SizedBox(width: 12),
                                      Text('View Post in AR',
                                        style: TextStyle(
                                          color: Colors.white, fontSize: 17,
                                          fontWeight: FontWeight.w700, letterSpacing: 0.3)),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                             // ── Report / Hide / Share ──────────────
                             Padding(
                               padding: const EdgeInsets.only(bottom: 12),
                               child: Row(
                                 mainAxisAlignment: MainAxisAlignment.center,
                                 children: [
                                   TextButton.icon(
                                     onPressed: () async {
                                       final postId = p.id ?? '';
                                       if (postId.isEmpty) return;
                                       await ModerationService().hidePost(postId);
                                       _fetchProperties(
                                         _lastKnownLat ?? _initialPosition.latitude,
                                         _lastKnownLng ?? _initialPosition.longitude,
                                       );
                                       if (context.mounted) {
                                         Navigator.pop(context);
                                         ScaffoldMessenger.of(context).showSnackBar(
                                           const SnackBar(content: Text('Post hidden.')));
                                       }
                                     },
                                     icon: const Icon(Icons.visibility_off_outlined,
                                       size: 16, color: Color(0xFF4A607A)),
                                     label: const Text('Hide',
                                       style: TextStyle(color: Color(0xFF4A607A), fontSize: 12)),
                                   ),
                                   const SizedBox(width: 4),
                                   TextButton.icon(
                                     onPressed: () {
                                       Navigator.pop(context);
                                       showSpotQrSheet(
                                         this.context,
                                         postId: p.id ?? '',
                                         caption: p.messageContent,
                                         placeName: p.placeName,
                                         isLive24h: p.isLive24h,
                                       );
                                     },
                                     icon: const Icon(Icons.qr_code_2_rounded,
                                       size: 16, color: AppColors.accent),
                                     label: const Text('QR',
                                       style: TextStyle(color: AppColors.accent, fontSize: 12)),
                                   ),
                                   const SizedBox(width: 4),
                                   // ── Share ──────────────────────────
                                   TextButton.icon(
                                     onPressed: () {
                                       final caption = p.messageContent;
                                       final scanUrl = (p.id != null && p.id!.isNotEmpty)
                                           ? 'https://get-post.co/scan?id=${p.id}'
                                           : 'https://get-post.co/scan';
                                       SharePlus.instance.share(
                                         ShareParams(
                                           text: '📍 Found on Post Spatial: "$caption"\n\nSee it in AR: $scanUrl',
                                         ),
                                       );
                                     },
                                     icon: const Icon(Icons.share_outlined,
                                       size: 16, color: AppColors.accent),
                                     label: const Text('Share',
                                       style: TextStyle(color: AppColors.accent, fontSize: 12)),
                                   ),
                                   const SizedBox(width: 8),
                                   TextButton.icon(
                                     onPressed: () async {
                                       final postId = p.id ?? '';
                                       if (postId.isEmpty) return;
                                       final confirmed = await showDialog<bool>(
                                         context: context,
                                         builder: (c) => AlertDialog(
                                           backgroundColor: const Color(0xFF161B25),
                                           title: const Text('Report post?',
                                             style: TextStyle(color: Color(0xFFF0F4FF))),
                                           content: const Text(
                                             'This post will be flagged for review.',
                                             style: TextStyle(color: Color(0xFF8896B0))),
                                           actions: [
                                             TextButton(
                                               onPressed: () => Navigator.pop(c, false),
                                               child: const Text('Cancel',
                                                 style: TextStyle(color: Color(0xFF8896B0)))),
                                             TextButton(
                                               onPressed: () => Navigator.pop(c, true),
                                               child: const Text('Report',
                                                 style: TextStyle(color: Color(0xFFFF5252)))),
                                           ],
                                         ),
                                       );
                                       if (confirmed == true && context.mounted) {
                                         await ModerationService().reportPost(postId);
                                         await ModerationService().hidePost(postId);
                                         _fetchProperties(_initialPosition.latitude, _initialPosition.longitude);
                                         if (context.mounted) {
                                           Navigator.pop(context);
                                           ScaffoldMessenger.of(context).showSnackBar(
                                             const SnackBar(content: Text('Post reported. Thank you.')));
                                         }
                                       }
                                     },
                                     icon: const Icon(Icons.flag_outlined,
                                       size: 16, color: Color(0xFFFF5252)),
                                     label: const Text('Report',
                                       style: TextStyle(color: Color(0xFFFF5252), fontSize: 12)),
                                   ),
                                 ],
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
          },
        );
      },
    );
  }

  Future<void> _handleMapTap(LatLng coord) async {
    final user = AuthService().currentUser;
    if (user != null && user.isAnonymous && AuthService().hasReachedGuestLimit) {
      HapticFeedback.heavyImpact();
      _showLoginBottomSheet(context, isLimitReached: true);
      return;
    }

    try {
      String address = '${coord.latitude.toStringAsFixed(5)}, ${coord.longitude.toStringAsFixed(5)}';
      String category = 'map';

      final placeDetails = await _apiService.getPlaceFromCoordinates(coord.latitude, coord.longitude);
      if (placeDetails != null && placeDetails['name'] != null && placeDetails['name']!.isNotEmpty) {
        address = placeDetails['name']!;
        category = placeDetails['category'] ?? 'building';
      } else {
        List<Placemark> placemarks = await placemarkFromCoordinates(coord.latitude, coord.longitude);
        if (placemarks.isNotEmpty) {
          Placemark place = placemarks.first;
          String foundAddress = [
            if (place.subThoroughfare?.isNotEmpty == true) place.subThoroughfare,
            if (place.thoroughfare?.isNotEmpty == true) place.thoroughfare,
            if (place.locality?.isNotEmpty == true) place.locality,
          ].whereType<String>().join(', ');
          if (foundAddress.isNotEmpty) {
            address = foundAddress;
          }
        }
      }

      HapticFeedback.selectionClick();
      _showCreationBottomSheet(coord, address, placeCategory: category);
    } catch (e) {
      print('Geocoding/Places failed: $e');
      HapticFeedback.selectionClick();
      _showCreationBottomSheet(coord, '${coord.latitude.toStringAsFixed(5)}, ${coord.longitude.toStringAsFixed(5)}');
    }
  }

  void _showCreationBottomSheet(LatLng coord, String address, {String placeCategory = 'building'}) {
    final currentUser = AuthService().currentUser;
    final bool isSignedIn = currentUser != null && !currentUser.isAnonymous;
    final String sheetClientPostId = ApiService.generateClientPostId();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return MagicalPostComposer(
          initialPlaceName: address,
          initialPlaceCategory: placeCategory,
          anchorSurface: 'building',
          lockSummary: '2D Map Spot',
          isOpenSkyMode: false,
          isSignedIn: isSignedIn,
          startWithVoice: false,
          onSubmit: (MagicalPostDraftResult draft) async {
            try {
              final effectivePermanent = isSignedIn && draft.isPermanent;
              // RULE 1: Strictly terrain-relative altitude in meters!
              final double postAltitude = draft.postType == 'balloon'
                  ? AppSizes.balloonAltitude
                  : AppSizes.eyeLevelPinAltitude;

              final newPost = Post(
                latitude: coord.latitude,
                longitude: coord.longitude,
                messageContent: draft.caption,
                creatorId: AuthService().currentUser?.uid ?? 'anonymous',
                ownerId: AuthService().currentUser?.uid,
                reach: 50,
                visibilityType: '1-to-many',
                isSafe: true,
                altitude: postAltitude,
                placeName: address,
                placeCategory: placeCategory,
                postType: draft.postType,
                isPermanent: effectivePermanent,
                anchorSurface: draft.postType == 'balloon' ? 'terrain' : 'building',
                expiresAt: effectivePermanent
                    ? Post.permanentSentinel
                    : DateTime.now().add(const Duration(hours: 24)),
              );

              final createdPost = await _apiService.createPost(
                newPost,
                clientPostId: sheetClientPostId,
              );

              final activeUser = AuthService().currentUser;
              if (activeUser != null && activeUser.isAnonymous) {
                await AuthService().recordGuestPostCreated(createdPost.id ?? sheetClientPostId);
              }

              _fetchProperties(coord.latitude, coord.longitude);

              if (sheetCtx.mounted) {
                Navigator.pop(sheetCtx);
              }
              if (!mounted) return;

              if (activeUser != null && activeUser.isAnonymous && createdPost.id != null) {
                _showSaveItToast(createdPost.id!);
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    behavior: SnackBarBehavior.floating,
                    backgroundColor: const Color(0xFF121A2E),
                    content: Text(
                      'Note anchored at $address',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                    ),
                    action: SnackBarAction(
                      label: 'Reveal in AR',
                      textColor: AppColors.accent,
                      onPressed: () {
                        Navigator.push(
                          context,
                          PageRouteBuilder(
                            opaque: true,
                            pageBuilder: (_, _, _) => ArView(
                              initialTargetLat: coord.latitude,
                              initialTargetLng: coord.longitude,
                              initialUserLat: _lastKnownLat,
                              initialUserLng: _lastKnownLng,
                              initialTargetName: createdPost.messageContent,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                );
              }
            } catch (e) {
              final friendlyMsg = e is PostApiException
                  ? e.message
                  : 'Could not drop post right now. Please try again.';
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(friendlyMsg),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              }
            }
          },
        );
      },
    );
  }

  void _showSaveItToast(String createdPostId) {
    final messenger = ScaffoldMessenger.of(context);
    final rootCtx = Navigator.of(context, rootNavigator: true).context;
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 7),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.only(
          bottom: 120,
          left: 20,
          right: 20,
        ),
        dismissDirection: DismissDirection.down,
        backgroundColor: const Color(0xFF0D1220),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFF252D3F), width: 1),
        ),
        content: const Text(
          'Live for Today! Want this tip pinned Forever?',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
        ),
        action: SnackBarAction(
          label: 'Keep Forever',
          textColor: const Color(0xFF00E5FF),
          onPressed: () {
            messenger.hideCurrentSnackBar();
            if (rootCtx.mounted) {
              showPostLoginBottomSheet(
                rootCtx,
                pendingPostIdToClaim: createdPostId,
              );
            }
          },
        ),
      ),
    );
  }

  void _showLoginBottomSheet(BuildContext context, {bool isLimitReached = false}) {
    showPostLoginBottomSheet(
      context,
      isLimitReached: isLimitReached,
      onPostClaimed: () => _fetchProperties(
        _lastKnownLat ?? _initialPosition.latitude,
        _lastKnownLng ?? _initialPosition.longitude,
      ),
    );
  }

  void _showAuthenticatedProfileSheet(BuildContext context) {
    showCreatorProfileSheet(
      context,
      onFlyToSpot: (post) {
        _lastKnownLat = post.latitude;
        _lastKnownLng = post.longitude;
        _mapController?.animateCamera(
          CameraUpdate.newCameraPosition(
            CameraPosition(
              target: LatLng(post.latitude, post.longitude),
              zoom: 19.5,
              tilt: 45.0,
            ),
          ),
        );
        _fetchProperties(post.latitude, post.longitude);
      },
      onRevealInAr: (post) {
        Navigator.push(
          context,
          PageRouteBuilder(
            opaque: true,
            pageBuilder: (_, _, _) => ArView(
              initialTargetLat: post.latitude,
              initialTargetLng: post.longitude,
              initialUserLat: _lastKnownLat,
              initialUserLng: _lastKnownLng,
              initialTargetName: post.messageContent,
            ),
          ),
        );
      },
      onPostsChanged: () => _fetchProperties(
        _lastKnownLat ?? _initialPosition.latitude,
        _lastKnownLng ?? _initialPosition.longitude,
      ),
    );
  }

  // Building-safe dark map style.
  // CRITICAL: The old style used {"elementType":"geometry"} globally, which
  // flattened all 3D building meshes to #212121 — identical to road surface.
  // This version surgically styles each featureType and explicitly gives
  // landscape.man_made (buildings) a distinct elevated color so extruded
  // meshes are visually separate from ground plane at tilt: 45.0.
  static const String _kDarkMapStyle = '''
  [
    {"elementType":"labels.icon","stylers":[{"visibility":"off"}]},
    {"elementType":"labels.text.fill","stylers":[{"color":"#8896B0"}]},
    {"elementType":"labels.text.stroke","stylers":[{"color":"#0D0F14"}]},
    {"featureType":"administrative","elementType":"geometry.stroke","stylers":[{"color":"#252D3F"}]},
    {"featureType":"landscape","elementType":"geometry.fill","stylers":[{"color":"#161B25"}]},
    {"featureType":"landscape.man_made","elementType":"geometry.fill","stylers":[{"color":"#1E2A40"}]},
    {"featureType":"landscape.man_made","elementType":"geometry.stroke","stylers":[{"color":"#2A3A5C"},{"weight":"0.5"}]},
    {"featureType":"poi","elementType":"geometry.fill","stylers":[{"color":"#111827"}]},
    {"featureType":"poi.park","elementType":"geometry.fill","stylers":[{"color":"#0f1f1a"}]},
    {"featureType":"road","elementType":"geometry.fill","stylers":[{"color":"#1E2433"}]},
    {"featureType":"road","elementType":"geometry.stroke","stylers":[{"color":"#252D3F"}]},
    {"featureType":"road.arterial","elementType":"geometry.fill","stylers":[{"color":"#252D3F"}]},
    {"featureType":"road.highway","elementType":"geometry.fill","stylers":[{"color":"#2C3650"}]},
    {"featureType":"road.highway","elementType":"geometry.stroke","stylers":[{"color":"#3A4A6A"}]},
    {"featureType":"transit","elementType":"geometry.fill","stylers":[{"color":"#111827"}]},
    {"featureType":"water","elementType":"geometry.fill","stylers":[{"color":"#040810"}]},
    {"featureType":"water","elementType":"labels.text.fill","stylers":[{"color":"#252D3F"}]}
  ]
  ''';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          ExcludeFocus(
            excluding: true,
            child: GoogleMap(
              initialCameraPosition: CameraPosition(target: _initialPosition, zoom: 19.5, tilt: 45.0),
              markers: _markers,
              onTap: _handleMapTap,
              myLocationEnabled: _locationGranted,
              myLocationButtonEnabled: false,
              zoomControlsEnabled: false,
              buildingsEnabled: true,
              mapType: MapType.normal,
              mapId: Platform.isIOS
                  ? null
                  : const String.fromEnvironment('MAP_ID', defaultValue: ''),
              onMapCreated: (controller) {
                _mapController = controller;
              },
            ),
          ),
          Positioned(
            bottom: 100,
            right: 16,
            child: FloatingActionButton(
              heroTag: 'myLocationBtn',
              backgroundColor: Colors.white,
              onPressed: () async {
                HapticFeedback.lightImpact();
                try {
                  Position pos = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high);
                  _mapController?.animateCamera(
                    CameraUpdate.newCameraPosition(
                      CameraPosition(
                        target: LatLng(pos.latitude, pos.longitude),
                        zoom: 19.5,
                        tilt: 45.0,
                      ),
                    ),
                  );
                } catch (e) {
                  debugPrint('Error fetching location: $e');
                }
              },
              child: const Icon(
                Icons.my_location,
                color: Color(0xFF0D1220), // Dark charcoal
                size: 26,
              ),
            ),
          ),
          Positioned(
            bottom: 240,
            right: 16,
            child: StreamBuilder(
              stream: AuthService().authStateChanges,
              builder: (context, _) {
                final signedIn =
                    AuthService().currentUser != null && !AuthService().currentUser!.isAnonymous;
                return FloatingActionButton(
                  heroTag: 'profileBtn',
                  backgroundColor: _PostColors.surfaceAlt,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                      color: signedIn ? _PostColors.brand : Colors.white12,
                      width: signedIn ? 2.0 : 1.0,
                    ),
                  ),
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    final user = AuthService().currentUser;
                    if (user == null || user.isAnonymous) {
                      _showLoginBottomSheet(context);
                    } else {
                      _showAuthenticatedProfileSheet(context);
                    }
                  },
                  child: Icon(
                    signedIn ? Icons.verified_user_rounded : Icons.person_rounded,
                    color: signedIn ? _PostColors.brand : _PostColors.textPrimary,
                    size: 26,
                  ),
                );
              },
            ),
          ),
          Positioned(
            bottom: 170,
            right: 16,
            child: FloatingActionButton(
              heroTag: 'arToggleBtn',
              backgroundColor: _PostColors.brand,
              onPressed: () {
                HapticFeedback.heavyImpact();
                Navigator.push(context, PageRouteBuilder(
                  opaque: true,
                  pageBuilder: (_, _, _) => ArView(
                    initialUserLat: _lastKnownLat,
                    initialUserLng: _lastKnownLng,
                  ),
                ));
              },
              child: const Icon(
                Icons.view_in_ar_rounded,
                color: Colors.white,
                size: 26,
              ),
            ),
          ),
          PostSplashOverlay(isVisible: _isBooting),
        ],
      ),
    );
  }
}

