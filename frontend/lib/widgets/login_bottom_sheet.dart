import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../screens/admin_dashboard.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';
import 'auth_collision_sheet.dart';
import 'post_brand_mark.dart';

Future<void> showPostLoginBottomSheet(
  BuildContext context, {
  bool isLimitReached = false,
  String? pendingPostIdToClaim,
  VoidCallback? onPostClaimed,
}) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => PostLoginBottomSheet(
      parentContext: context,
      isLimitReached: isLimitReached,
      pendingPostIdToClaim: pendingPostIdToClaim,
      onPostClaimed: onPostClaimed,
    ),
  );
}

class PostLoginBottomSheet extends StatefulWidget {
  final BuildContext parentContext;
  final bool isLimitReached;
  final String? pendingPostIdToClaim;
  final VoidCallback? onPostClaimed;

  const PostLoginBottomSheet({
    super.key,
    required this.parentContext,
    this.isLimitReached = false,
    this.pendingPostIdToClaim,
    this.onPostClaimed,
  });

  @override
  State<PostLoginBottomSheet> createState() => _PostLoginBottomSheetState();
}

class _PostLoginBottomSheetState extends State<PostLoginBottomSheet> {
  final TextEditingController _emailCtrl = TextEditingController();
  final TextEditingController _passCtrl = TextEditingController();
  bool _showEmailForm = false;
  int _adminTapCount = 0;
  bool _loading = false;
  String? _emailError;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<int> _claimSessionPosts(String? priorAnonUid) async {
    final claimed = await AuthService().claimRecentGuestPosts(
      priorAnonUid: priorAnonUid,
      explicitPostId: widget.pendingPostIdToClaim,
    );
    if (claimed > 0) {
      widget.onPostClaimed?.call();
    }
    return claimed;
  }

  Future<void> _handleOAuth(Future<void> Function() authAction, String providerLabel) async {
    final current = AuthService().currentUser;
    final priorAnonUid = (current != null && current.isAnonymous) ? current.uid : null;

    setState(() {
      _loading = true;
      _emailError = null;
    });

    try {
      await authAction();
      final claimed = await _claimSessionPosts(priorAnonUid);
      if (mounted) {
        Navigator.pop(context);
      }
      if (widget.parentContext.mounted) {
        final msg = claimed > 0
            ? 'Signed in with $providerLabel! Upgraded $claimed note${claimed == 1 ? '' : 's'} to Forever.'
            : 'Signed in with $providerLabel! Creator tools unlocked.';
        ScaffoldMessenger.of(widget.parentContext).showSnackBar(
          SnackBar(content: Text(msg)),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
      }
      if (e is FirebaseAuthException &&
          (e.code == 'account-exists-with-different-credential' ||
              e.code == 'email-already-in-use')) {
        final email = AuthService().lastCollisionEmail ?? '';
        if (email.isNotEmpty) {
          final providers = await AuthService().getProvidersForEmail(email);
          if (mounted) {
            Navigator.pop(context);
          }
          if (widget.parentContext.mounted) {
            showModalBottomSheet(
              context: widget.parentContext,
              backgroundColor: Colors.transparent,
              isScrollControlled: true,
              builder: (_) => AuthCollisionBottomSheet(
                email: email,
                availableProviders: providers,
              ),
            );
            return;
          }
        }
      }
      if (widget.parentContext.mounted) {
        ScaffoldMessenger.of(widget.parentContext).showSnackBar(
          const SnackBar(content: Text('Sign-in cancelled or interrupted.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isClaiming = widget.pendingPostIdToClaim != null;
    final guestCount = AuthService().guestPostsDropped;
    final title = widget.isLimitReached
        ? 'Unlock Unlimited Forever Stickers'
        : isClaiming
            ? 'Keep This Sticker Forever'
            : 'Unlock Your Creator Toolkit';
    final subtitle = widget.isLimitReached
        ? 'You have used your ${AuthService.maxGuestFreePosts} free Today guest notes. Sign in with 1 tap to stick Forever notes and manage your spots.'
        : isClaiming
            ? 'Sign in with 1 tap so this note never expires after 24 hours.'
            : (guestCount > 0
                ? 'Sign in to automatically keep your $guestCount recent guest note${guestCount == 1 ? '' : 's'} Forever and unlock creator tools.'
                : 'Sign in with 1 tap to stick permanent 3D notes and track real-world views.');

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0E1424),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
        left: 24,
        right: 24,
        top: 14,
      ),
      child: SingleChildScrollView(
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
            const SizedBox(height: 20),
            PostBrandMark(
              size: 46,
              glowColor: AppColors.ownPost.withValues(alpha: 0.55),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              style: const TextStyle(
                color: Color(0xFFF0F4FF),
                fontSize: 22,
                fontWeight: FontWeight.w800,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 13.5,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 18),

            // Signed-In Creator Perks Grid (clear benefit over anonymous mode)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.ownPost.withValues(alpha: 0.09),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.ownPost.withValues(alpha: 0.30)),
              ),
              child: const Column(
                children: [
                  _PerkRow(
                    icon: Icons.push_pin_rounded,
                    title: 'Forever Building Stickers',
                    detail: 'Keep notes anchored permanently instead of 24h',
                  ),
                  SizedBox(height: 10),
                  _PerkRow(
                    icon: Icons.visibility_rounded,
                    title: 'Real-World View Counts & Spot Map',
                    detail: 'See how many people discover your notes walking by',
                  ),
                  SizedBox(height: 10),
                  _PerkRow(
                    icon: Icons.qr_code_2_rounded,
                    title: 'Custom Links, Re-Activation & Spot QR Cards',
                    detail: 'Add menu or event links and share scannable spot QRs',
                  ),
                ],
              ),
            ),

            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton.icon(
                onPressed: _loading
                    ? null
                    : () => _handleOAuth(AuthService().signInWithApple, 'Apple'),
                icon: const Icon(Icons.apple_rounded, color: Colors.white, size: 26),
                label: const Text(
                  'Continue with Apple',
                  style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.black,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  side: const BorderSide(color: Colors.white24, width: 1),
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton.icon(
                onPressed: _loading
                    ? null
                    : () => _handleOAuth(AuthService().linkWithGoogle, 'Google'),
                icon: const Icon(Icons.g_mobiledata_rounded, color: Color(0xFF0E1424), size: 32),
                label: const Text(
                  'Continue with Google',
                  style: TextStyle(color: Color(0xFF0E1424), fontSize: 16, fontWeight: FontWeight.w800),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFF0F4FF),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
            ),
            const SizedBox(height: 10),

            if (!_showEmailForm)
              TextButton(
                onPressed: () => setState(() => _showEmailForm = true),
                child: const Text(
                  'Use email & password instead',
                  style: TextStyle(color: Color(0xFF8896B0), fontSize: 13),
                ),
              )
            else ...[
              const SizedBox(height: 6),
              TextField(
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                style: const TextStyle(color: Color(0xFFF0F4FF), fontSize: 14),
                decoration: InputDecoration(
                  hintText: 'Email',
                  hintStyle: const TextStyle(color: Color(0xFF64748B)),
                  filled: true,
                  fillColor: const Color(0xFF162038),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _passCtrl,
                obscureText: true,
                style: const TextStyle(color: Color(0xFFF0F4FF), fontSize: 14),
                decoration: InputDecoration(
                  hintText: 'Password',
                  hintStyle: const TextStyle(color: Color(0xFF64748B)),
                  filled: true,
                  fillColor: const Color(0xFF162038),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
              ),
              if (_emailError != null) ...[
                const SizedBox(height: 6),
                Text(_emailError!, style: const TextStyle(color: Color(0xFFFF5252), fontSize: 12)),
              ],
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: ElevatedButton(
                  onPressed: _loading
                      ? null
                      : () async {
                          final parentCtx = widget.parentContext;
                          final current = AuthService().currentUser;
                          final priorAnonUid =
                              (current != null && current.isAnonymous) ? current.uid : null;
                          setState(() {
                            _loading = true;
                            _emailError = null;
                          });
                          try {
                            await AuthService().signInWithEmailPassword(
                              _emailCtrl.text.trim(),
                              _passCtrl.text.trim(),
                            );
                            await _claimSessionPosts(priorAnonUid);
                            if (context.mounted) Navigator.pop(context);
                            if (parentCtx.mounted) {
                              ScaffoldMessenger.of(parentCtx).showSnackBar(
                                const SnackBar(content: Text('Signed in successfully!')),
                              );
                            }
                          } catch (_) {
                            if (mounted) {
                              setState(() {
                                _loading = false;
                                _emailError = 'Incorrect email or password.';
                              });
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.ownPost,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: _loading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Text(
                          'Sign in with email',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                        ),
                ),
              ),
            ],

            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () async {
                final parentCtx = widget.parentContext;
                _adminTapCount++;
                HapticFeedback.lightImpact();
                if (_adminTapCount >= 5) {
                  _adminTapCount = 0;
                  final user = AuthService().currentUser;
                  if (user != null) {
                    final doc = await FirebaseFirestore.instance
                        .collection('users')
                        .doc(user.uid)
                        .get();
                    if (doc.exists && doc.data()?['role'] == 'admin') {
                      if (context.mounted) Navigator.pop(context);
                      if (parentCtx.mounted) {
                        Navigator.push(
                          parentCtx,
                          MaterialPageRoute(builder: (_) => const AdminDashboardScreen()),
                        );
                      }
                    }
                  }
                }
              },
              child: const Padding(
                padding: EdgeInsets.only(top: 12, bottom: 4),
                child: Text('Post Spatial v1.1.2', style: TextStyle(color: Color(0xFF334155), fontSize: 11.5)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PerkRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String detail;

  const _PerkRow({
    required this.icon,
    required this.title,
    required this.detail,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: AppColors.ownPost.withValues(alpha: 0.22),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: AppColors.accent, size: 16),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                detail,
                style: const TextStyle(
                  color: Color(0xFF94A3B8),
                  fontSize: 11.5,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
