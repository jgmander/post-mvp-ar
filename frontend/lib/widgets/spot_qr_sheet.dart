import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import '../theme/app_theme.dart';
import 'post_brand_mark.dart';

Future<void> showSpotQrSheet(
  BuildContext context, {
  required String postId,
  required String caption,
  String? placeName,
  bool isLive24h = false,
}) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => SpotQrSheet(
      postId: postId,
      caption: caption,
      placeName: placeName,
      isLive24h: isLive24h,
    ),
  );
}

class SpotQrSheet extends StatelessWidget {
  final String postId;
  final String caption;
  final String? placeName;
  final bool isLive24h;

  const SpotQrSheet({
    super.key,
    required this.postId,
    required this.caption,
    this.placeName,
    this.isLive24h = false,
  });

  String get scanUrl =>
      postId.isNotEmpty ? 'https://get-post.co/scan?id=$postId' : 'https://get-post.co/scan';

  @override
  Widget build(BuildContext context) {
    final accent = isLive24h ? AppColors.liveAmber : AppColors.ownPost;
    final spotTitle = (placeName != null &&
            placeName!.trim().isNotEmpty &&
            placeName != 'Unknown Location')
        ? placeName!.trim()
        : 'Anchored Spot';

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0E1424),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 18),

          // Branded Vinyl Sticker Header
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              boxShadow: [
                BoxShadow(
                  color: accent.withValues(alpha: 0.35),
                  blurRadius: 18,
                ),
              ],
            ),
            child: Container(
              padding: const EdgeInsets.only(right: 14),
              decoration: BoxDecoration(
                color: const Color(0xFF0B1326),
                borderRadius: BorderRadius.circular(15),
                border: Border.all(color: accent, width: 1.4),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: const BorderRadius.horizontal(left: Radius.circular(13.5)),
                    ),
                    child: PostBrandMark(
                      size: 24,
                      fillColor: isLive24h ? const Color(0xFF0B1326) : AppColors.ownPost,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          spotTitle,
                          style: TextStyle(
                            color: accent,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          caption,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 18),

          // Offline-Generated Scannable QR Matrix Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(22),
              boxShadow: [
                BoxShadow(
                  color: AppColors.ownPost.withValues(alpha: 0.25),
                  blurRadius: 24,
                ),
              ],
            ),
            child: CustomPaint(
              size: const Size(206, 206),
              painter: _PostQrMatrixPainter(payload: scanUrl),
            ),
          ),

          const SizedBox(height: 12),
          const Text(
            'Point any phone camera to preview this spot & unlock Post Spatial',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xFF94A3B8),
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 18),

          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: scanUrl));
                    HapticFeedback.selectionClick();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Spot link copied to clipboard')),
                      );
                    }
                  },
                  icon: const Icon(Icons.link_rounded, size: 18),
                  label: const Text('Copy Link'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white24),
                    minimumSize: const Size.fromHeight(48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () {
                    SharePlus.instance.share(
                      ShareParams(
                        text: 'Found on Post Spatial at $spotTitle: "$caption"\n\nSee it in AR: $scanUrl',
                      ),
                    );
                  },
                  icon: const Icon(Icons.ios_share_rounded, size: 18),
                  label: const Text('Share Spot'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.ownPost,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Pure-Dart ISO/IEC 18004 Version 4-L (33x33, up to 78 UTF-8 bytes) QR Matrix Painter.
/// Requires zero third-party packages or network requests.
class _PostQrMatrixPainter extends CustomPainter {
  final String payload;
  late final List<List<bool>> _modules;

  _PostQrMatrixPainter({required this.payload}) {
    _modules = _encodeVersion4L(payload);
  }

  static List<List<bool>> _encodeVersion4L(String input) {
    const int size = 33;
    const int dataCodewords = 80;
    const int ecCodewords = 20;

    List<int> utf8Bytes = utf8.encode(input);
    if (utf8Bytes.length > 78) {
      utf8Bytes = utf8.encode('https://get-post.co/scan');
    }

    // 1. Assemble 80 data codewords (Byte mode 0100 + 8-bit length + bytes + terminator + pad)
    final bits = <int>[];
    void pushBits(int val, int count) {
      for (int i = count - 1; i >= 0; i--) {
        bits.add((val >> i) & 1);
      }
    }

    pushBits(0x4, 4);
    pushBits(utf8Bytes.length, 8);
    for (final b in utf8Bytes) {
      pushBits(b, 8);
    }
    final maxDataBits = dataCodewords * 8;
    final term = (maxDataBits - bits.length).clamp(0, 4);
    pushBits(0, term);
    while (bits.length % 8 != 0) {
      bits.add(0);
    }
    final data = <int>[];
    for (int i = 0; i < bits.length; i += 8) {
      int byte = 0;
      for (int j = 0; j < 8; j++) {
        byte = (byte << 1) | bits[i + j];
      }
      data.add(byte);
    }
    int padToggle = 0;
    while (data.length < dataCodewords) {
      data.add(padToggle == 0 ? 0xEC : 0x11);
      padToggle ^= 1;
    }

    // 2. Reed-Solomon GF(256) (poly 0x11D) generator of degree 20
    final exp = List<int>.filled(512, 0);
    final log = List<int>.filled(256, 0);
    int x = 1;
    for (int i = 0; i < 255; i++) {
      exp[i] = x;
      log[x] = i;
      x <<= 1;
      if ((x & 0x100) != 0) x ^= 0x11D;
    }
    for (int i = 255; i < 512; i++) {
      exp[i] = exp[i - 255];
    }
    int gfMul(int a, int b) => (a == 0 || b == 0) ? 0 : exp[log[a] + log[b]];

    var gen = <int>[1];
    for (int i = 0; i < ecCodewords; i++) {
      final next = List<int>.filled(gen.length + 1, 0);
      final root = exp[i];
      for (int j = 0; j < gen.length; j++) {
        next[j] ^= gen[j];
        next[j + 1] ^= gfMul(gen[j], root);
      }
      gen = next;
    }

    final ec = List<int>.filled(ecCodewords, 0);
    for (final b in data) {
      final factor = b ^ ec[0];
      for (int j = 0; j < ecCodewords - 1; j++) {
        ec[j] = ec[j + 1] ^ gfMul(gen[j + 1], factor);
      }
      ec[ecCodewords - 1] = gfMul(gen[ecCodewords], factor);
    }

    final streamBits = <int>[];
    for (final cw in [...data, ...ec]) {
      for (int i = 7; i >= 0; i--) {
        streamBits.add((cw >> i) & 1);
      }
    }
    for (int i = 0; i < 7; i++) {
      streamBits.add(0);
    }

    // 3. Matrix setup & function patterns
    final mat = List.generate(size, (_) => List<bool>.filled(size, false));
    final reserved = List.generate(size, (_) => List<bool>.filled(size, false));

    void setFunc(int r, int c, bool dark) {
      if (r >= 0 && r < size && c >= 0 && c < size) {
        mat[r][c] = dark;
        reserved[r][c] = true;
      }
    }

    void placeFinder(int r0, int c0) {
      for (int dr = -1; dr <= 7; dr++) {
        for (int dc = -1; dc <= 7; dc++) {
          final in7 = dr >= 0 && dr <= 6 && dc >= 0 && dc <= 6;
          final dark = in7 &&
              (dr == 0 ||
                  dr == 6 ||
                  dc == 0 ||
                  dc == 6 ||
                  (dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4));
          setFunc(r0 + dr, c0 + dc, dark);
        }
      }
    }

    placeFinder(0, 0);
    placeFinder(0, size - 7);
    placeFinder(size - 7, 0);

    // Alignment pattern at (26, 26)
    for (int dr = -2; dr <= 2; dr++) {
      for (int dc = -2; dc <= 2; dc++) {
        final dark = dr.abs() == 2 || dc.abs() == 2 || (dr == 0 && dc == 0);
        setFunc(26 + dr, 26 + dc, dark);
      }
    }

    // Timing patterns
    for (int i = 8; i < size - 8; i++) {
      if (!reserved[6][i]) setFunc(6, i, i.isEven);
      if (!reserved[i][6]) setFunc(i, 6, i.isEven);
    }

    // Dark module & reserve format cells
    setFunc(4 * 4 + 9, 8, true);
    for (int i = 0; i < 9; i++) {
      if (!reserved[8][i]) reserved[8][i] = true;
      if (!reserved[i][8]) reserved[i][8] = true;
    }
    for (int i = 0; i < 8; i++) {
      reserved[8][size - 1 - i] = true;
      reserved[size - 1 - i][8] = true;
    }

    // 4. Zig-zag bit placement with Mask 0 ((r + c) % 2 == 0)
    int bitIdx = 0;
    bool upward = true;
    for (int col = size - 1; col > 0; col -= 2) {
      if (col == 6) col--;
      for (int step = 0; step < size; step++) {
        final r = upward ? (size - 1 - step) : step;
        for (int dx = 0; dx < 2; dx++) {
          final c = col - dx;
          if (!reserved[r][c]) {
            bool dark = bitIdx < streamBits.length && streamBits[bitIdx] == 1;
            bitIdx++;
            if ((r + c) % 2 == 0) dark = !dark;
            mat[r][c] = dark;
          }
        }
      }
      upward = !upward;
    }

    // 5. Write BCH(15,5) format bits for Level L + Mask 0 (0x77C4)
    const int fmt = 0x77C4;
    bool fmtBit(int i) => ((fmt >> i) & 1) == 1;
    final tlRows = [8, 8, 8, 8, 8, 8, 8, 8, 7, 5, 4, 3, 2, 1, 0];
    final tlCols = [0, 1, 2, 3, 4, 5, 7, 8, 8, 8, 8, 8, 8, 8, 8];
    for (int i = 0; i < 15; i++) {
      mat[tlRows[i]][tlCols[i]] = fmtBit(14 - i);
    }
    for (int i = 0; i < 7; i++) {
      mat[size - 1 - i][8] = fmtBit(14 - i);
    }
    for (int i = 7; i < 15; i++) {
      mat[8][size - 15 + i] = fmtBit(14 - i);
    }

    return mat;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final n = _modules.length;
    final cell = size.width / n;
    final darkPaint = Paint()..color = const Color(0xFF0B1326);

    for (int r = 0; r < n; r++) {
      for (int c = 0; c < n; c++) {
        if (_modules[r][c]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(c * cell, r * cell, cell + 0.35, cell + 0.35),
              const Radius.circular(1.2),
            ),
            darkPaint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PostQrMatrixPainter oldDelegate) =>
      oldDelegate.payload != payload;
}
