import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/post.dart';
import '../screens/admin_dashboard.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../services/moderation_service.dart';
import '../services/voice_dictation_service.dart';
import '../theme/app_theme.dart';
import 'post_brand_mark.dart';
import 'spot_qr_sheet.dart';

enum _CreatorPostFilter { all, forever, today, expired }

Future<void> showCreatorProfileSheet(
  BuildContext context, {
  void Function(Post post)? onFlyToSpot,
  void Function(Post post)? onRevealInAr,
  VoidCallback? onPostsChanged,
}) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => CreatorProfileSheet(
      parentContext: context,
      onFlyToSpot: onFlyToSpot,
      onRevealInAr: onRevealInAr,
      onPostsChanged: onPostsChanged,
    ),
  );
}

class CreatorProfileSheet extends StatefulWidget {
  final BuildContext parentContext;
  final void Function(Post post)? onFlyToSpot;
  final void Function(Post post)? onRevealInAr;
  final VoidCallback? onPostsChanged;

  const CreatorProfileSheet({
    super.key,
    required this.parentContext,
    this.onFlyToSpot,
    this.onRevealInAr,
    this.onPostsChanged,
  });

  @override
  State<CreatorProfileSheet> createState() => _CreatorProfileSheetState();
}

class _CreatorProfileSheetState extends State<CreatorProfileSheet> {
  _CreatorPostFilter _filter = _CreatorPostFilter.all;
  bool _handsFreeAutoPost = true;
  int _hiddenCount = 0;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final auto = await VoiceDictationService.isHandsFreeAutoPostEnabled();
    final hidden = await ModerationService().getHiddenPostIds();
    if (mounted) {
      setState(() {
        _handsFreeAutoPost = auto;
        _hiddenCount = hidden.length;
      });
    }
  }

  Future<void> _promptEditHandle(String currentName) async {
    final ctrl = TextEditingController(text: currentName);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF141C30),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text(
          'Edit Creator Name',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 32,
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
          decoration: InputDecoration(
            hintText: 'Your display name',
            hintStyle: const TextStyle(color: Color(0xFF64748B)),
            filled: true,
            fillColor: const Color(0xFF0B1222),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(color: Color(0xFF94A3B8))),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.ownPost,
              foregroundColor: Colors.white,
            ),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (saved != null && saved.isNotEmpty) {
      final ok = await AuthService().updateCreatorDisplayName(saved);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ok ? 'Creator name updated' : 'Could not update name')),
        );
        setState(() {});
      }
    }
  }

  Future<void> _showEditPostDialog(Post post) async {
    final postId = post.id;
    if (postId == null || postId.isEmpty) return;

    final captionCtrl = TextEditingController(text: post.messageContent);
    final urlCtrl = TextEditingController(text: post.actionUrl ?? '');
    String postType = post.postType == 'balloon' ? 'balloon' : 'pin';
    bool isPermanent = post.isPermanent;

    final updated = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            backgroundColor: const Color(0xFF121A2E),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: const Text(
              'Edit Spatial Note',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: captionCtrl,
                    maxLines: 2,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                    decoration: InputDecoration(
                      labelText: 'Note Caption',
                      labelStyle: const TextStyle(color: AppColors.accent),
                      filled: true,
                      fillColor: const Color(0xFF0B1222),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: urlCtrl,
                    keyboardType: TextInputType.url,
                    style: const TextStyle(color: Colors.white, fontSize: 13.5),
                    decoration: InputDecoration(
                      labelText: 'Custom Action Link (Optional)',
                      hintText: 'https://menu, event, or social link',
                      hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                      labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                      filled: true,
                      fillColor: const Color(0xFF0B1222),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('🏷️ Sticker')),
                          selected: postType == 'pin',
                          selectedColor: AppColors.ownPost,
                          backgroundColor: const Color(0xFF0B1222),
                          labelStyle: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                          onSelected: (v) {
                            if (v) setDialogState(() => postType = 'pin');
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('🎈 Balloon')),
                          selected: postType == 'balloon',
                          selectedColor: AppColors.ownPost,
                          backgroundColor: const Color(0xFF0B1222),
                          labelStyle: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                          onSelected: (v) {
                            if (v) setDialogState(() => postType = 'balloon');
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('📌 Forever')),
                          selected: isPermanent,
                          selectedColor: AppColors.ownPost,
                          backgroundColor: const Color(0xFF0B1222),
                          labelStyle: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                          onSelected: (v) {
                            if (v) setDialogState(() => isPermanent = true);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('⚡ 24h Today')),
                          selected: !isPermanent,
                          selectedColor: AppColors.liveAmber,
                          backgroundColor: const Color(0xFF0B1222),
                          labelStyle: TextStyle(
                            color: !isPermanent ? const Color(0xFF0B1222) : Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                          onSelected: (v) {
                            if (v) setDialogState(() => isPermanent = false);
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel', style: TextStyle(color: Color(0xFF94A3B8))),
              ),
              ElevatedButton(
                onPressed: () async {
                  final text = captionCtrl.text.trim();
                  if (text.isEmpty) return;
                  final res = await ApiService().updatePost(
                    postId,
                    caption: text,
                    actionUrl: urlCtrl.text.trim(),
                    postType: postType,
                    isPermanent: isPermanent,
                    expiresAt: isPermanent
                        ? Post.permanentSentinel
                        : DateTime.now().toUtc().add(const Duration(hours: 24)),
                  );
                  if (ctx.mounted) {
                    Navigator.pop(ctx, res != null);
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.ownPost,
                  foregroundColor: Colors.white,
                ),
                child: const Text('Save Changes'),
              ),
            ],
          );
        },
      ),
    );

    if (updated == true) {
      widget.onPostsChanged?.call();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Note updated')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = AuthService().currentUser;
    if (user == null) {
      return const SizedBox.shrink();
    }

    return Container(
      height: MediaQuery.of(context).size.height * 0.86,
      decoration: BoxDecoration(
        color: const Color(0xFF0D1322),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 12),
          Container(
            width: 42,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 14),

          // Creator Identity Header (reactive to users/{uid})
          StreamBuilder<DocumentSnapshot>(
            stream: FirebaseFirestore.instance.collection('users').doc(user.uid).snapshots(),
            builder: (context, userSnap) {
              final userDoc = userSnap.data?.data() as Map<String, dynamic>?;
              final friendlyName = AuthService.resolveFriendlyDisplayName(
                user: user,
                userDoc: userDoc,
              );
              final isAdmin = userDoc?['role'] == 'admin';

              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: AppColors.ownPost, width: 2),
                          ),
                          child: const PostBrandMark(size: 38),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      friendlyName,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 20,
                                        fontWeight: FontWeight.w800,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  InkWell(
                                    onTap: () => _promptEditHandle(friendlyName),
                                    borderRadius: BorderRadius.circular(12),
                                    child: const Padding(
                                      padding: EdgeInsets.all(4),
                                      child: Icon(
                                        Icons.edit_rounded,
                                        size: 16,
                                        color: AppColors.accent,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              Row(
                                children: [
                                  const Icon(Icons.verified_rounded, color: AppColors.ownPost, size: 14),
                                  const SizedBox(width: 4),
                                  Text(
                                    isAdmin ? 'Founder & Admin Command Center' : 'Creator Command Center',
                                    style: const TextStyle(
                                      color: AppColors.accent,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        if (isAdmin)
                          IconButton(
                            icon: const Icon(Icons.admin_panel_settings_rounded, color: Colors.white),
                            tooltip: 'Open Admin Console',
                            style: IconButton.styleFrom(
                              backgroundColor: AppColors.ownPost.withValues(alpha: 0.22),
                            ),
                            onPressed: () {
                              Navigator.pop(context);
                              Navigator.push(
                                widget.parentContext,
                                MaterialPageRoute(builder: (_) => const AdminDashboardScreen()),
                              );
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Wearable Hands-Free Voice Preference Bar
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white10),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.mic_rounded, color: AppColors.accent, size: 18),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Hands-Free 3s Voice Auto-Post',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          SizedBox(
                            height: 28,
                            child: Switch(
                              value: _handsFreeAutoPost,
                              activeThumbColor: Colors.white,
                              activeTrackColor: AppColors.ownPost,
                              onChanged: (val) async {
                                HapticFeedback.selectionClick();
                                await VoiceDictationService.setHandsFreeAutoPostEnabled(val);
                                if (mounted) setState(() => _handsFreeAutoPost = val);
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),

          const SizedBox(height: 12),

          // Live Creator Posts & Impact Scorecard
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('posts')
                  .where('owner_id', isEqualTo: user.uid)
                  .snapshots(),
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator(color: AppColors.ownPost));
                }

                final allPosts = (snap.data?.docs ?? const [])
                    .map((doc) {
                      final data = doc.data() as Map<String, dynamic>;
                      return Post.fromJson({...data, 'id': doc.id});
                    })
                    .toList()
                  ..sort((a, b) {
                    final ta = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
                    final tb = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
                    return tb.compareTo(ta);
                  });

                final activePosts = allPosts.where((p) => !p.isExpired).toList();
                final totalViews = allPosts.fold<int>(0, (acc, p) => acc + p.uniqueViews);
                final uniqueSpots = allPosts
                    .map((p) => (p.placeName != null && p.placeName!.trim().isNotEmpty)
                        ? p.placeName!.trim()
                        : '${p.latitude.toStringAsFixed(3)},${p.longitude.toStringAsFixed(3)}')
                    .toSet()
                    .length;

                final filtered = allPosts.where((p) {
                  switch (_filter) {
                    case _CreatorPostFilter.all:
                      return true;
                    case _CreatorPostFilter.forever:
                      return p.isPermanent && !p.isExpired;
                    case _CreatorPostFilter.today:
                      return !p.isPermanent && !p.isExpired;
                    case _CreatorPostFilter.expired:
                      return p.isExpired;
                  }
                }).toList();

                return Column(
                  children: [
                    // 3-Tile Live Impact Scorecard
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Row(
                        children: [
                          Expanded(
                            child: _ScoreTile(
                              value: '${activePosts.length}',
                              label: 'Active Notes',
                              accent: AppColors.ownPost,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _ScoreTile(
                              value: '$totalViews',
                              label: 'Total Views',
                              accent: AppColors.accent,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _ScoreTile(
                              value: '$uniqueSpots',
                              label: 'Spots Claimed',
                              accent: AppColors.liveAmber,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Filter Tabs
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Row(
                        children: [
                          _buildFilterChip(_CreatorPostFilter.all, 'All (${allPosts.length})'),
                          const SizedBox(width: 8),
                          _buildFilterChip(
                            _CreatorPostFilter.forever,
                            '📌 Forever (${allPosts.where((p) => p.isPermanent && !p.isExpired).length})',
                          ),
                          const SizedBox(width: 8),
                          _buildFilterChip(
                            _CreatorPostFilter.today,
                            '⚡ Today (${allPosts.where((p) => !p.isPermanent && !p.isExpired).length})',
                          ),
                          const SizedBox(width: 8),
                          _buildFilterChip(
                            _CreatorPostFilter.expired,
                            'Expired (${allPosts.where((p) => p.isExpired).length})',
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),

                    if (_hiddenCount > 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.visibility_off_outlined, size: 15, color: Color(0xFF94A3B8)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '$_hiddenCount hidden note${_hiddenCount == 1 ? '' : 's'} on this device',
                                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                                ),
                              ),
                              TextButton(
                                onPressed: () async {
                                  final messenger = ScaffoldMessenger.of(context);
                                  await ModerationService().unhideAllPosts();
                                  widget.onPostsChanged?.call();
                                  if (mounted) {
                                    setState(() => _hiddenCount = 0);
                                    messenger.showSnackBar(
                                      const SnackBar(content: Text('Restored hidden notes')),
                                    );
                                  }
                                },
                                child: const Text(
                                  'Unhide All',
                                  style: TextStyle(color: AppColors.accent, fontSize: 12, fontWeight: FontWeight.w700),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                    // Scrollable Post Command Cards
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(32),
                                child: Text(
                                  allPosts.isEmpty
                                      ? 'No notes dropped under your account yet.\nPoint your camera at any building to stick your first Forever note!'
                                      : 'No notes in this filter.',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Color(0xFF8896B0),
                                    fontSize: 14,
                                    height: 1.45,
                                  ),
                                ),
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                              itemCount: filtered.length,
                              itemBuilder: (context, idx) => _buildCreatorPostCard(filtered[idx]),
                            ),
                    ),
                  ],
                );
              },
            ),
          ),

          // Bottom Account Controls
          Container(
            padding: EdgeInsets.fromLTRB(
              20,
              10,
              20,
              MediaQuery.of(context).padding.bottom + 14,
            ),
            decoration: BoxDecoration(
              color: const Color(0xFF0A0F1C),
              border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
            ),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final parentCtx = widget.parentContext;
                      Navigator.pop(context);
                      await AuthService().signOut();
                      if (parentCtx.mounted) {
                        ScaffoldMessenger.of(parentCtx).showSnackBar(
                          const SnackBar(content: Text('Signed out')),
                        );
                      }
                    },
                    icon: const Icon(Icons.logout_rounded, size: 17),
                    label: const Text('Sign Out'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white70,
                      side: const BorderSide(color: Colors.white24),
                      minimumSize: const Size.fromHeight(44),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                TextButton(
                  onPressed: () => _confirmDeleteAccount(context),
                  child: const Text(
                    'Delete Account',
                    style: TextStyle(color: Color(0xFF64748B), fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(_CreatorPostFilter tab, String label) {
    final selected = _filter == tab;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) {
        HapticFeedback.selectionClick();
        setState(() => _filter = tab);
      },
      selectedColor: AppColors.ownPost,
      backgroundColor: Colors.white.withValues(alpha: 0.06),
      side: BorderSide(color: selected ? Colors.white54 : Colors.white12),
      labelStyle: TextStyle(
        color: selected ? Colors.white : const Color(0xFF94A3B8),
        fontSize: 12,
        fontWeight: FontWeight.w700,
      ),
    );
  }

  Widget _buildCreatorPostCard(Post post) {
    final postId = post.id ?? '';
    final expired = post.isExpired;
    final isPerm = post.isPermanent;
    final isBalloon = post.postType == 'balloon';
    final place = (post.placeName != null &&
            post.placeName!.trim().isNotEmpty &&
            post.placeName != 'Unknown Location')
        ? post.placeName!.trim()
        : '${post.latitude.toStringAsFixed(4)}, ${post.longitude.toStringAsFixed(4)}';

    String statusLabel;
    Color statusColor;
    if (expired) {
      statusLabel = 'Expired';
      statusColor = const Color(0xFF64748B);
    } else if (isPerm) {
      statusLabel = '📌 Forever';
      statusColor = AppColors.ownPost;
    } else {
      final rem = (post.expiresAt ?? DateTime.now()).difference(DateTime.now());
      final hrs = rem.inHours.clamp(0, 24);
      final mins = rem.inMinutes.remainder(60).clamp(0, 59);
      statusLabel = '⚡ ${hrs}h ${mins}m left';
      statusColor = AppColors.liveAmber;
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF151E34),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: expired
              ? Colors.white10
              : statusColor.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${isBalloon ? '🎈 Balloon' : '🏷️ Sticker'} · $statusLabel',
                  style: TextStyle(
                    color: expired ? Colors.white60 : statusColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const Spacer(),
              const Icon(Icons.visibility_outlined, size: 14, color: Color(0xFF94A3B8)),
              const SizedBox(width: 4),
              Text(
                '${post.uniqueViews}',
                style: const TextStyle(
                  color: Color(0xFFCBD5E1),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            post.messageContent,
            style: TextStyle(
              color: expired ? Colors.white60 : Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              const Icon(Icons.place_outlined, size: 13, color: Color(0xFF8896B0)),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  place,
                  style: const TextStyle(color: Color(0xFF8896B0), fontSize: 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (post.actionUrl != null && post.actionUrl!.trim().isNotEmpty)
                const Padding(
                  padding: EdgeInsets.only(left: 6),
                  child: Icon(Icons.link_rounded, size: 15, color: AppColors.accent),
                ),
            ],
          ),
          const SizedBox(height: 10),
          const Divider(color: Colors.white10, height: 1),
          const SizedBox(height: 8),

          // Creator Action Bar
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (widget.onFlyToSpot != null)
                _ActionPill(
                  icon: Icons.map_outlined,
                  label: 'Map',
                  onTap: () {
                    Navigator.pop(context);
                    widget.onFlyToSpot!(post);
                  },
                ),
              if (widget.onRevealInAr != null)
                _ActionPill(
                  icon: Icons.view_in_ar_rounded,
                  label: 'AR Guide',
                  onTap: () {
                    Navigator.pop(context);
                    widget.onRevealInAr!(post);
                  },
                ),
              _ActionPill(
                icon: Icons.qr_code_2_rounded,
                label: 'Spot QR',
                onTap: () => showSpotQrSheet(
                  context,
                  postId: postId,
                  caption: post.messageContent,
                  placeName: place,
                  isLive24h: !isPerm,
                ),
              ),
              _ActionPill(
                icon: Icons.edit_outlined,
                label: 'Edit',
                onTap: () => _showEditPostDialog(post),
              ),
              if (expired || !isPerm)
                _ActionPill(
                  icon: Icons.push_pin_rounded,
                  label: expired ? 'Re-Pin Forever' : 'Keep Forever',
                  highlightColor: AppColors.ownPost,
                  onTap: () async {
                    final res = await ApiService().updatePost(
                      postId,
                      isPermanent: true,
                      expiresAt: Post.permanentSentinel,
                    );
                    if (res != null) {
                      widget.onPostsChanged?.call();
                    }
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            res != null ? 'Pinned Forever!' : 'Could not update note.',
                          ),
                        ),
                      );
                    }
                  },
                ),
              if (expired)
                _ActionPill(
                  icon: Icons.bolt_rounded,
                  label: 'Relight 24h',
                  highlightColor: AppColors.liveAmber,
                  onTap: () async {
                    final res = await ApiService().updatePost(
                      postId,
                      isPermanent: false,
                      expiresAt: DateTime.now().toUtc().add(const Duration(hours: 24)),
                    );
                    if (res != null) {
                      widget.onPostsChanged?.call();
                    }
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            res != null ? 'Live again for 24 hours!' : 'Could not relight note.',
                          ),
                        ),
                      );
                    }
                  },
                ),
              _ActionPill(
                icon: Icons.delete_outline_rounded,
                label: 'Delete',
                highlightColor: Colors.redAccent,
                onTap: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      backgroundColor: const Color(0xFF141C30),
                      title: const Text('Delete Note?', style: TextStyle(color: Colors.white)),
                      content: const Text(
                        'This permanently removes this note from the building.',
                        style: TextStyle(color: Color(0xFF94A3B8)),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('Cancel', style: TextStyle(color: Color(0xFF94A3B8))),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Delete', style: TextStyle(color: Colors.redAccent)),
                        ),
                      ],
                    ),
                  );
                  if (ok != true) return;
                  final deleted = await ApiService().deletePost(postId);
                  if (deleted) {
                    widget.onPostsChanged?.call();
                  }
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(deleted ? 'Note deleted' : 'Could not delete note')),
                    );
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDeleteAccount(BuildContext sheetContext) async {
    final confirmed = await showDialog<bool>(
      context: sheetContext,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF141C30),
        title: const Text('Delete Account?', style: TextStyle(color: Colors.white)),
        content: const Text(
          'This permanently deletes your account and all anchored notes. This cannot be undone.',
          style: TextStyle(color: Color(0xFF94A3B8)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: Color(0xFF94A3B8))),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Delete Account',
              style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    final parentCtx = widget.parentContext;
    try {
      await AuthService().deleteAccount();
      widget.onPostsChanged?.call();
      if (sheetContext.mounted) Navigator.pop(sheetContext);
      if (parentCtx.mounted) {
        ScaffoldMessenger.of(parentCtx).showSnackBar(
          const SnackBar(content: Text('Account deleted.')),
        );
      }
    } on FirebaseAuthException catch (e) {
      if (sheetContext.mounted) {
        ScaffoldMessenger.of(sheetContext).showSnackBar(
          SnackBar(
            content: Text(
              e.message ?? 'Please sign out and sign back in right before deleting your account.',
            ),
          ),
        );
      }
    } catch (_) {
      if (sheetContext.mounted) {
        ScaffoldMessenger.of(sheetContext).showSnackBar(
          const SnackBar(
            content: Text('Please sign out and sign back in right before deleting your account.'),
          ),
        );
      }
    }
  }
}

class _ScoreTile extends StatelessWidget {
  final String value;
  final String label;
  final Color accent;

  const _ScoreTile({
    required this.value,
    required this.label,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.32)),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 19,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(
              color: Color(0xFF94A3B8),
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? highlightColor;
  final VoidCallback onTap;

  const _ActionPill({
    required this.icon,
    required this.label,
    this.highlightColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = highlightColor ?? Colors.white70;
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: (highlightColor ?? Colors.white).withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: c.withValues(alpha: 0.32)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13.5, color: c),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: highlightColor != null ? Colors.white : const Color(0xFFE2E8F0),
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
