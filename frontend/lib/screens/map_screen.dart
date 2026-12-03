import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:flutter/services.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../models/post.dart';
import '../ui/ar_view.dart';
import 'admin_dashboard.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../services/moderation_service.dart';
import '../theme/app_theme.dart';
import '../widgets/login_bottom_sheet.dart';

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

// ─── Radar Arc Painter ───────────────────────────────────────────────────────
class _RadarPainter extends CustomPainter {
  final double sweep;
  _RadarPainter(this.sweep);

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final r  = size.width / 2;

    // Outer ring
    canvas.drawCircle(Offset(cx, cy), r,
        Paint()..color = _PostColors.brand.withValues(alpha: 0.12)
               ..style = PaintingStyle.stroke
               ..strokeWidth = 1.0);
    // Inner ring
    canvas.drawCircle(Offset(cx, cy), r * 0.6,
        Paint()..color = _PostColors.brand.withValues(alpha: 0.08)
               ..style = PaintingStyle.stroke
               ..strokeWidth = 1.0);
    // Centre dot
    canvas.drawCircle(Offset(cx, cy), 3,
        Paint()..color = _PostColors.brand.withValues(alpha: 0.6));

    // Sweep arc gradient
    final sweepPaint = Paint()
      ..shader = SweepGradient(
        startAngle: sweep - 0.001,
        endAngle:   sweep + math.pi * 0.75,
        colors: [
          _PostColors.brand.withValues(alpha: 0.0),
          _PostColors.brand.withValues(alpha: 0.35),
        ],
        transform: GradientRotation(sweep),
      ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: r))
      ..style = PaintingStyle.fill;
    canvas.drawCircle(Offset(cx, cy), r, sweepPaint);

    // Sweep leading line
    canvas.drawLine(
      Offset(cx, cy),
      Offset(cx + r * math.cos(sweep), cy + r * math.sin(sweep)),
      Paint()..color = _PostColors.brand.withValues(alpha: 0.7)
             ..strokeWidth = 1.5
             ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_RadarPainter old) => old.sweep != sweep;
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
  Set<Marker> _markers = {};
  bool _locationGranted = false;
  BitmapDescriptor? _cachedSingleMarker;
  final Map<int, BitmapDescriptor> _cachedClusterMarkers = {};

  StreamSubscription<QuerySnapshot>? _postsSubscription;

  bool _isBooting = true;
  Timer? _bootTimer;
  int _bootTextIndex = 0;
  final List<String> _bootTexts = [
    "Initializing spatial grid...",
    "Acquiring satellite lock...",
    "Resolving architectural entities..."
  ];
  String _currentBootText = "Initializing spatial grid...";

  late final AnimationController _radarCtrl;
  late final AnimationController _bootTextCtrl;
  late final Animation<double> _bootTextOpacity;

  @override
  void initState() {
    super.initState();

    _radarCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat();

    _bootTextCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
      value: 1.0,
    );
    _bootTextOpacity = CurvedAnimation(parent: _bootTextCtrl, curve: Curves.easeInOut);

    _bootTimer = Timer.periodic(const Duration(milliseconds: 1600), (timer) {
      if (!mounted) return;
      _bootTextCtrl.reverse().then((_) {
        if (mounted) {
          setState(() {
            _bootTextIndex = (_bootTextIndex + 1) % _bootTexts.length;
            _currentBootText = _bootTexts[_bootTextIndex];
          });
          _bootTextCtrl.forward();
        }
      });
    });
    _requestPermissionsAndCenter();
  }

  @override
  void dispose() {
    _postsSubscription?.cancel();
    _bootTimer?.cancel();
    _radarCtrl.dispose();
    _bootTextCtrl.dispose();
    super.dispose();
  }

  Future<void> _requestPermissionsAndCenter() async {
    try {
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.always || permission == LocationPermission.whileInUse) {
        if (mounted) setState(() => _locationGranted = true);
        
        Position? cached = await Geolocator.getLastKnownPosition();
        if (cached != null) {
          _animateToPosition(cached);
          _fetchProperties(cached.latitude, cached.longitude);
        }

        Position precise = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
        );
        _animateToPosition(precise);
        _fetchProperties(precise.latitude, precise.longitude);
        
        if (mounted) {
          setState(() {
            _isBooting = false;
            _bootTimer?.cancel();
          });
        }
      } else {
        // Fallback fetch if permission denied
        _fetchProperties(_initialPosition.latitude, _initialPosition.longitude);
        if (mounted) {
          setState(() {
            _isBooting = false;
            _bootTimer?.cancel();
          });
        }
      }
    } catch (e) {
      print("Location permission or fetch failed: $e");
      _fetchProperties(_initialPosition.latitude, _initialPosition.longitude);
      if (mounted) {
        setState(() {
          _isBooting = false;
          _bootTimer?.cancel();
        });
      }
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
                                      opaque: false,
                                      pageBuilder: (_, _, _) => ArView(
                                        initialTargetLat: p.latitude,
                                        initialTargetLng: p.longitude,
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
                                       _fetchProperties(_initialPosition.latitude, _initialPosition.longitude);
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
                                   const SizedBox(width: 8),
                                   // ── Share ──────────────────────────
                                   TextButton.icon(
                                     onPressed: () {
                                       final caption = p.messageContent;
                                       final lat = p.latitude;
                                       final lng = p.longitude;
                                       final mapsUrl = 'https://maps.google.com/?q=$lat,$lng';
                                       SharePlus.instance.share(
                                         ShareParams(
                                           text: '📍 Found on Post Spatial: "$caption"\n\n$mapsUrl\n\nSee it in AR: https://get-post.co/scan',
                                         ),
                                       );
                                     },
                                     icon: const Icon(Icons.share_outlined,
                                       size: 16, color: Color(0xFF00E5FF)),
                                     label: const Text('Share',
                                       style: TextStyle(color: Color(0xFF00E5FF), fontSize: 12)),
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
    if (user != null && user.isAnonymous && AuthService().hasDroppedFreePost) {
      HapticFeedback.heavyImpact();
      _showLoginBottomSheet(context, isLimitReached: true);
      return;
    }

    try {
      String address = '${coord.latitude.toStringAsFixed(5)}, ${coord.longitude.toStringAsFixed(5)}';
      
      // Attempt semantic places resolution
      final placeDetails = await _apiService.getPlaceFromCoordinates(coord.latitude, coord.longitude);
      if (placeDetails != null && placeDetails['name'] != null && placeDetails['name']!.isNotEmpty) {
        address = placeDetails['name']!;
      } else {
        // Fallback to basic placemark if Places API fails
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
      
      HapticFeedback.vibrate();
      _showCreationBottomSheet(coord, address);
    } catch (e) {
      print("Geocoding/Places failed: $e");
      HapticFeedback.vibrate();
      _showCreationBottomSheet(coord, '${coord.latitude.toStringAsFixed(5)}, ${coord.longitude.toStringAsFixed(5)}');
    }
  }

  void _showCreationBottomSheet(LatLng coord, String address) {
    final currentUser = AuthService().currentUser;
    final bool isSignedIn = currentUser != null && !currentUser.isAnonymous;
    bool isPermanent = isSignedIn;
    String selectedPostType = 'pin';
    final String sheetClientPostId = ApiService.generateClientPostId();
    bool isSaving = false;
    bool isSaved = false;
    Post? createdPost;
    final messageController = TextEditingController();
    final List<String> ideas = [
      "Parked here",
      "Tailgate spot",
      "Must-order dish:",
      "Ask for...",
      "Hidden Gem",
      "Insider tip:",
      "Custom...",
    ];
    String? selectedIdea;

    HapticFeedback.selectionClick();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setModalState) {
            const String mapsApiKey = String.fromEnvironment('MAPS_API_KEY', defaultValue: '');
            final streetViewUrl = 'https://maps.googleapis.com/maps/api/streetview?size=600x400&location=${coord.latitude},${coord.longitude}&fov=90&pitch=0&key=$mapsApiKey';

            return Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                  // Drag handle
                  Center(
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 14),
                      width: 40, height: 4,
                      decoration: BoxDecoration(
                        color: const Color(0xFFDDE3EE),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  // Hero Image Area
                  SizedBox(
                    height: 220,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Builder(
                          builder: (context) {
                            return Image.network(
                              streetViewUrl,
                              fit: BoxFit.cover,
                              errorBuilder: (context, error, stackTrace) {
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
                        // Top scrim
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
                        // Bottom scrim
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
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  // Content with Padding
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Header row
                        Row(
                          children: [
                            Container(
                              width: 40, height: 40,
                              decoration: BoxDecoration(
                                color: const Color(0xFF4F8EF7).withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Icon(Icons.add_location_alt_rounded, color: Color(0xFF4F8EF7), size: 20),
                            ),
                            const SizedBox(width: 14),
                            const Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Drop a Post',
                                  style: TextStyle(color: Color(0xFF0D1220), fontSize: 18, fontWeight: FontWeight.w700)),
                                Text('Location acquired',
                                  style: TextStyle(color: Color(0xFF6B7A99), fontSize: 12)),
                              ],
                            ),
                          ],
                        ),
                  const SizedBox(height: 20),
                  // Address chip
                  if (address.isNotEmpty && address != 'Unknown Location')
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF4F6FB),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFDDE3EE)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.place_rounded, color: Color(0xFF4F8EF7), size: 16),
                          const SizedBox(width: 8),
                          Expanded(child: Text(address,
                            style: const TextStyle(color: Color(0xFF4A5568), fontSize: 13))),
                        ],
                      ),
                    )
                  else
                    const SizedBox.shrink(),
                  // Post Reason Dropdown
                  DropdownButtonFormField<String>(
                    initialValue: selectedIdea,
                    decoration: InputDecoration(
                      hintText: 'Select an idea...',
                      hintStyle: const TextStyle(color: Color(0xFF9CA8C0), fontSize: 14, fontWeight: FontWeight.w700),
                      filled: true,
                      fillColor: const Color(0xFFF4F6FB),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFFDDE3EE)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFFDDE3EE)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFF4F8EF7), width: 1.5),
                      ),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    ),
                    dropdownColor: Colors.white,
                    style: const TextStyle(color: Color(0xFF0D1220), fontSize: 16, fontWeight: FontWeight.w800),
                    icon: const Icon(Icons.keyboard_arrow_down, color: Color(0xFF4F8EF7)),
                    items: ideas.map((msg) => DropdownMenuItem(
                      value: msg,
                      child: Text(msg),
                    )).toList(),
                    onChanged: isSaved || isSaving ? null : (value) {
                      if (value != null) {
                        setModalState(() {
                          selectedIdea = value;
                          if (value != "Custom...") {
                            messageController.text = value;
                          }
                          if (value == "Parked here" || value == "Tailgate spot") {
                            selectedPostType = 'balloon';
                            isPermanent = false;
                          }
                        });
                      }
                    },
                  ),

                  const SizedBox(height: 12),
                  // Post Type Toggle: Ground Pin vs 15m Sky Balloon
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('📍 Ground Pin')),
                          selected: selectedPostType == 'pin',
                          onSelected: isSaved || isSaving
                              ? null
                              : (val) {
                                  if (val) setModalState(() => selectedPostType = 'pin');
                                },
                          selectedColor: const Color(0xFF1A8CFF),
                          backgroundColor: const Color(0xFFF4F6FB),
                          labelStyle: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: selectedPostType == 'pin'
                                ? Colors.white
                                : const Color(0xFF4A5568),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('🎈 Sky Balloon')),
                          selected: selectedPostType == 'balloon',
                          onSelected: isSaved || isSaving
                              ? null
                              : (val) {
                                  if (val) setModalState(() => selectedPostType = 'balloon');
                                },
                          selectedColor: const Color(0xFF1A8CFF),
                          backgroundColor: const Color(0xFFF4F6FB),
                          labelStyle: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: selectedPostType == 'balloon'
                                ? Colors.white
                                : const Color(0xFF4A5568),
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 10),
                  if (isSignedIn)
                    Row(
                      children: [
                        Expanded(
                          child: ChoiceChip(
                            label: const Center(child: Text('📌 Forever')),
                            selected: isPermanent,
                            onSelected: isSaved || isSaving
                                ? null
                                : (val) {
                                    if (val) setModalState(() => isPermanent = true);
                                  },
                            selectedColor: const Color(0xFF4F8EF7),
                            backgroundColor: const Color(0xFFF4F6FB),
                            labelStyle: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: isPermanent ? Colors.white : const Color(0xFF4A5568),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ChoiceChip(
                            label: const Center(child: Text('⚡ Today')),
                            selected: !isPermanent,
                            onSelected: isSaved || isSaving
                                ? null
                                : (val) {
                                    if (val) setModalState(() => isPermanent = false);
                                  },
                            selectedColor: const Color(0xFFD97706),
                            backgroundColor: const Color(0xFFF4F6FB),
                            labelStyle: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: !isPermanent ? Colors.white : const Color(0xFF4A5568),
                            ),
                          ),
                        ),
                      ],
                    ),
                  const SizedBox(height: 12),
                  // Message / Listing details field
                  TextField(
                    controller: messageController,
                    enabled: !isSaved && !isSaving,
                    maxLines: 3,
                    style: const TextStyle(color: Color(0xFF0D1220), fontSize: 16, fontWeight: FontWeight.w800),
                    decoration: InputDecoration(
                      hintText: 'What should people know here?',
                      hintStyle: const TextStyle(color: Color(0xFF9CA8C0), fontSize: 14, fontWeight: FontWeight.w700),
                      filled: true,
                      fillColor: const Color(0xFFF4F6FB),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFFDDE3EE)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFFDDE3EE)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFF4F8EF7), width: 1.5),
                      ),
                      contentPadding: const EdgeInsets.all(14),
                    ),
                  ),
                  const SizedBox(height: 18),
                  if (!isSaved)
                    GestureDetector(
                      onTap: isSaving ? null : () async {
                        if (messageController.text.trim().isEmpty) return;
                        setModalState(() => isSaving = true);
                        try {
                          final effectivePermanent = isSignedIn && isPermanent;
                          // RULE 1: Strictly terrain-relative altitude in meters!
                          final double postAltitude = selectedPostType == 'balloon'
                              ? AppSizes.balloonAltitude
                              : AppSizes.eyeLevelPinAltitude;
                          final newPost = Post(
                            latitude: coord.latitude,
                            longitude: coord.longitude,
                            messageContent: messageController.text.trim(),
                            creatorId: AuthService().currentUser?.uid ?? 'anonymous',
                            ownerId: AuthService().currentUser?.uid,
                            reach: 50,
                            visibilityType: '1-to-many',
                            isSafe: true,
                            altitude: postAltitude,
                            placeName: address,
                            postType: selectedPostType,
                            isPermanent: effectivePermanent,
                            anchorSurface: selectedPostType == 'balloon' ? 'terrain' : 'map',
                            expiresAt: effectivePermanent
                                ? Post.permanentSentinel
                                : DateTime.now().add(const Duration(hours: 24)),
                          );
                          createdPost = await _apiService.createPost(
                            newPost,
                            clientPostId: sheetClientPostId,
                          );
                          AuthService().hasDroppedFreePost = true;
                          setModalState(() { isSaved = true; isSaving = false; });

                          Future.delayed(const Duration(milliseconds: 1500), () {
                            if (mounted && Navigator.canPop(context)) {
                              Navigator.pop(context);

                              final user = AuthService().currentUser;
                              if (user != null && user.isAnonymous && createdPost?.id != null) {
                                _showSaveItToast(createdPost!.id!);
                              }
                            }
                          });
                        } catch (e) {
                          setModalState(() => isSaving = false);
                        }
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        padding: const EdgeInsets.symmetric(vertical: 17),
                        decoration: BoxDecoration(
                          gradient: isSaving
                            ? const LinearGradient(colors: [Color(0xFF2A3A5C), Color(0xFF2A3A5C)])
                            : const LinearGradient(colors: [Color(0xFF3A6FD8), Color(0xFF4F8EF7)]),
                          borderRadius: BorderRadius.circular(16),
                          boxShadow: isSaving ? [] : [
                            BoxShadow(
                              color: _PostColors.brand.withValues(alpha: 0.3),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Center(
                          child: isSaving
                            ? const SizedBox(width: 22, height: 22,
                                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                            : const Text('Drop Post',
                                style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
                        ),
                      ),
                    ),
                  if (isSaved && createdPost != null)
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.heavyImpact();
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          PageRouteBuilder(
                            opaque: false,
                            pageBuilder: (_, _, _) => ArView(
                              initialTargetLat: coord.latitude,
                              initialTargetLng: coord.longitude,
                              initialTargetName: createdPost!.messageContent.trim().isNotEmpty
                                  ? createdPost!.messageContent.trim()
                                  : address,
                            ),
                          ),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 17),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFF1E7C4A), Color(0xFF27AE60)],
                          ),
                          borderRadius: BorderRadius.circular(16),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF27AE60).withValues(alpha: 0.3),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.view_in_ar_rounded, color: Colors.white, size: 22),
                            SizedBox(width: 10),
                            Text('Reveal in AR',
                              style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                    ),
                      ],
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
    showPostLoginBottomSheet(context, isLimitReached: isLimitReached);
  }

  void _showAuthenticatedProfileSheet(BuildContext context) {
    final user = AuthService().currentUser;
    final displayName = user?.displayName ?? user?.email ?? 'Authenticated User';
    
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) {
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
          child: Container(
            height: MediaQuery.of(context).size.height * 0.75,
            decoration: const BoxDecoration(
              color: _PostColors.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            padding: const EdgeInsets.only(
              bottom: 24,
              left: 24,
              right: 24,
              top: 14,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.max,
              children: [
              Container(
                width: 40, height: 4,
                decoration: BoxDecoration(color: _PostColors.divider, borderRadius: BorderRadius.circular(2)),
              ),
              const SizedBox(height: 24),
              const Icon(Icons.account_circle_rounded, color: _PostColors.brand, size: 64),
              const SizedBox(height: 16),
              Text(
                displayName,
                style: const TextStyle(color: _PostColors.textPrimary, fontSize: 24, fontWeight: FontWeight.w800),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              const Text(
                'Identity Claimed',
                textAlign: TextAlign.center,
                style: TextStyle(color: _PostColors.brand, fontSize: 14, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _PostColors.brand.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _PostColors.brand.withValues(alpha: 0.3)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.info_outline_rounded, color: _PostColors.brand, size: 20),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Anonymous posts remain completely private. Posts dropped while logged in appear here.',
                        style: TextStyle(color: _PostColors.textSecondary, fontSize: 12, height: 1.4),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: StreamBuilder<QuerySnapshot>(
                  stream: FirebaseFirestore.instance
                      .collection('posts')
                      .where('owner_id', isEqualTo: user?.uid)
                      .snapshots(),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(child: CircularProgressIndicator(color: _PostColors.brand));
                    }
                    if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                      return const Center(
                        child: Text(
                          "You haven't dropped any persistent posts yet.",
                          textAlign: TextAlign.center,
                          style: TextStyle(color: _PostColors.textSecondary, fontSize: 16),
                        ),
                      );
                    }
                    
                    final docs = snapshot.data!.docs;
                    return ListView.builder(
                      itemCount: docs.length,
                      itemBuilder: (context, index) {
                        final doc = docs[index];
                        final data = doc.data() as Map<String, dynamic>;
                        final caption = data['caption'] ?? data['message_content'] ?? 'Untitled';
                        DateTime? expiresAt;
                        if (data['expires_at'] is Timestamp) {
                          expiresAt = (data['expires_at'] as Timestamp).toDate();
                        } else if (data['expires_at'] is String) {
                          expiresAt = DateTime.tryParse(data['expires_at']);
                        }
                        
                        final bool isPerm = data['is_permanent'] == true ||
                            (expiresAt != null && expiresAt.year >= 2090);
                        expiresAt ??= DateTime.now().add(const Duration(hours: 24));

                        String countdown;
                        if (isPerm) {
                          countdown = '📌 Forever';
                        } else {
                          final diff = expiresAt.difference(DateTime.now());
                          if (diff.isNegative) {
                            countdown = 'Expired';
                          } else if (diff.inHours >= 48) {
                            countdown = 'Active · ${diff.inDays}d left';
                          } else {
                            countdown = '⚡ Today · ${diff.inHours}h ${diff.inMinutes.remainder(60)}m left';
                          }
                        }

                        return Card(
                          color: _PostColors.surfaceAlt,
                          margin: const EdgeInsets.only(bottom: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            title: Text(
                              caption,
                              style: const TextStyle(color: _PostColors.textPrimary, fontWeight: FontWeight.bold),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              countdown,
                              style: const TextStyle(color: _PostColors.brand, fontSize: 12),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.edit_rounded, color: _PostColors.textSecondary),
                                  tooltip: 'Edit caption',
                                  onPressed: () {
                                    final TextEditingController controller = TextEditingController(text: caption);
                                    showDialog(
                                      context: context,
                                      builder: (dialogCtx) {
                                        return AlertDialog(
                                          backgroundColor: _PostColors.surface,
                                          title: const Text('Edit Post', style: TextStyle(color: _PostColors.textPrimary)),
                                          content: TextField(
                                            controller: controller,
                                            style: const TextStyle(color: _PostColors.textPrimary),
                                            decoration: const InputDecoration(
                                              hintText: 'Update your caption...',
                                              hintStyle: TextStyle(color: _PostColors.textSecondary),
                                            ),
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () => Navigator.pop(dialogCtx),
                                              child: const Text('Cancel', style: TextStyle(color: _PostColors.textSecondary)),
                                            ),
                                            TextButton(
                                              onPressed: () async {
                                                final newText = controller.text.trim();
                                                if (newText.isEmpty) return;
                                                final updated = await ApiService().updatePost(
                                                  doc.id,
                                                  caption: newText,
                                                );
                                                if (dialogCtx.mounted) Navigator.pop(dialogCtx);
                                                if (context.mounted) {
                                                  ScaffoldMessenger.of(context).showSnackBar(
                                                    SnackBar(
                                                      content: Text(
                                                        updated != null
                                                            ? 'Post updated'
                                                            : 'Could not update post. Try again.',
                                                      ),
                                                    ),
                                                  );
                                                }
                                              },
                                              child: const Text('Save', style: TextStyle(color: _PostColors.brand)),
                                            ),
                                          ],
                                        );
                                      },
                                    );
                                  },
                                ),
                                if (!isPerm)
                                  IconButton(
                                    icon: const Icon(Icons.push_pin_outlined, color: _PostColors.brand),
                                    tooltip: 'Pin permanently',
                                    onPressed: () async {
                                      final updated = await ApiService().updatePost(
                                        doc.id,
                                        isPermanent: true,
                                      );
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              updated != null
                                                  ? 'Post is now pinned permanently!'
                                                  : 'Could not update post.',
                                            ),
                                          ),
                                        );
                                      }
                                    },
                                  ),
                                IconButton(
                                  icon: const Icon(Icons.delete_rounded, color: Colors.redAccent),
                                  onPressed: () async {
                                    final postId = doc.id;
                                    final confirmed = await showDialog<bool>(
                                      context: context,
                                      builder: (ctx) => AlertDialog(
                                        backgroundColor: _PostColors.surface,
                                        title: const Text('Delete Post?', style: TextStyle(color: _PostColors.textPrimary)),
                                        content: const Text('This will permanently remove your post from the world.', style: TextStyle(color: _PostColors.textSecondary)),
                                        actions: [
                                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel', style: TextStyle(color: _PostColors.textSecondary))),
                                          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete', style: TextStyle(color: Colors.redAccent))),
                                        ],
                                      ),
                                    );
                                    if (confirmed != true || !context.mounted) return;
                                    final success = await ApiService().deletePost(postId);
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text(success ? 'Post deleted' : 'Could not delete post. Try again.')),
                                      );
                                    }
                                  },
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),
              // RBAC Admin Dashboard Button
              if (user != null)
                FutureBuilder<DocumentSnapshot>(
                  future: FirebaseFirestore.instance.collection('users').doc(user.uid).get(),
                  builder: (context, snapshot) {
                    if (snapshot.hasData && snapshot.data!.exists) {
                      final role = (snapshot.data!.data() as Map<String, dynamic>?)?['role'];
                      if (role == 'admin') {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 16.0),
                          child: SizedBox(
                            width: double.infinity,
                            height: 54,
                            child: ElevatedButton.icon(
                              onPressed: () {
                                Navigator.pop(context);
                                Navigator.push(context, MaterialPageRoute(builder: (_) => const AdminDashboardScreen()));
                              },
                              icon: const Icon(Icons.admin_panel_settings_rounded, color: Colors.white),
                              label: const Text('Admin Dashboard', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF1E2A40),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                              ),
                            ),
                          ),
                        );
                      }
                    }
                    return const SizedBox.shrink();
                  },
                ),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: ElevatedButton.icon(
                  onPressed: () async {
                    Navigator.pop(context);
                    await AuthService().signOut();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Logged out successfully')),
                      );
                    }
                  },
                  icon: const Icon(Icons.logout_rounded, color: Colors.white),
                  label: const Text('Sign Out', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.redAccent.withValues(alpha: 0.8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              // ── Delete Account ──────────────────────────────────────────
              TextButton(
                onPressed: () async {
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      backgroundColor: const Color(0xFF161B25),
                      title: const Text('Delete Account?',
                        style: TextStyle(color: Color(0xFFF0F4FF))),
                      content: const Text(
                        'This permanently deletes your account and all posts. This cannot be undone.',
                        style: TextStyle(color: Color(0xFF8896B0))),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('Cancel',
                            style: TextStyle(color: Color(0xFF8896B0)))),
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Delete Account',
                            style: TextStyle(color: Color(0xFFFF5252),
                              fontWeight: FontWeight.w700))),
                      ],
                    ),
                  );
                  if (confirmed == true) {
                    try {
                      await AuthService().deleteAccount();
                      if (context.mounted) {
                        Navigator.pop(context);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Account deleted.')));
                      }
                    } on Exception catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(
                            'Could not delete account. Please sign out and sign back in, then try again. ($e)')));
                      }
                    }
                  }
                },
                child: const Text(
                  'Delete Account',
                  style: TextStyle(
                    color: Color(0xFF4A607A),
                    fontSize: 13,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
            ],
          ),
        ),
        );
      },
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
      body: Stack(
        children: [
          GoogleMap(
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
            child: FloatingActionButton(
              heroTag: 'profileBtn',
              backgroundColor: _PostColors.surfaceAlt,
              onPressed: () {
                HapticFeedback.selectionClick();
                final user = AuthService().currentUser;
                if (user == null || user.isAnonymous) {
                  _showLoginBottomSheet(context);
                } else {
                  _showAuthenticatedProfileSheet(context);
                }
              },
              child: const Icon(
                Icons.person_rounded,
                color: _PostColors.textPrimary,
                size: 26,
              ),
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
                  opaque: false,
                  pageBuilder: (_, _, _) => const ArView(),
                ));
              },
              child: const Icon(
                Icons.view_in_ar_rounded,
                color: Colors.white,
                size: 26,
              ),
            ),
          ),
          IgnorePointer(
            ignoring: !_isBooting,
            child: AnimatedOpacity(
              opacity: _isBooting ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 900),
              curve: Curves.easeOut,
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xFF0A0D14), Color(0xFF0D1220)],
                  ),
                ),
                child: SafeArea(
                  child: Column(
                    children: [
                      const Spacer(flex: 2),
                      // Wordmark
                      const Text(
                        'POST',
                        style: TextStyle(
                          color: _PostColors.textPrimary,
                          fontSize: 28,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 10,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'SPATIAL',
                        style: TextStyle(
                          color: _PostColors.textSecondary,
                          fontSize: 11,
                          fontWeight: FontWeight.w400,
                          letterSpacing: 6,
                        ),
                      ),
                      const Spacer(),
                      // Radar
                      AnimatedBuilder(
                        animation: _radarCtrl,
                        builder: (_, _) => SizedBox(
                          width: 140,
                          height: 140,
                          child: CustomPaint(
                            painter: _RadarPainter(_radarCtrl.value * 2 * math.pi),
                          ),
                        ),
                      ),
                      const Spacer(),
                      // Animated micro-copy
                      FadeTransition(
                        opacity: _bootTextOpacity,
                        child: Text(
                          _currentBootText,
                          style: const TextStyle(
                            color: _PostColors.textSecondary,
                            fontSize: 13,
                            letterSpacing: 1.5,
                            fontWeight: FontWeight.w300,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      // Slim progress bar
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 64),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: AnimatedBuilder(
                            animation: _radarCtrl,
                            builder: (_, _) => LinearProgressIndicator(
                              value: null,
                              minHeight: 2,
                              backgroundColor: _PostColors.divider,
                              valueColor: AlwaysStoppedAnimation(_PostColors.brand),
                            ),
                          ),
                        ),
                      ),
                      const Spacer(flex: 2),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

