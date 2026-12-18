import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  final ApiService _api = ApiService();
  bool _loading = true;
  Map<String, dynamic>? _overview;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final data = await _api.getAdminOverview();
    if (mounted) {
      setState(() {
        _overview = data;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        backgroundColor: Color(0xFF0B1222),
        body: Center(child: CircularProgressIndicator(color: AppColors.ownPost)),
      );
    }

    if (_overview == null) {
      return Scaffold(
        backgroundColor: const Color(0xFF0B1222),
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          iconTheme: const IconThemeData(color: Colors.white),
        ),
        body: const Center(
          child: Text(
            'Admin privileges required',
            style: TextStyle(
              color: Colors.redAccent,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      );
    }

    final users = List<Map<String, dynamic>>.from(
      (_overview!['users'] as List? ?? const []).map((e) => Map<String, dynamic>.from(e as Map)),
    );
    final flagged = List<Map<String, dynamic>>.from(
      (_overview!['flagged_posts'] as List? ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map)),
    );
    final arLogs = List<Map<String, dynamic>>.from(
      (_overview!['ar_logs'] as List? ?? const []).map((e) => Map<String, dynamic>.from(e as Map)),
    );

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: const Color(0xFF0B1222),
        appBar: AppBar(
          backgroundColor: const Color(0xFF121A2E),
          iconTheme: const IconThemeData(color: Colors.white),
          title: const Text(
            'Post Spatial Admin',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh_rounded),
              onPressed: _refresh,
              tooltip: 'Refresh',
            ),
          ],
          bottom: TabBar(
            indicatorColor: AppColors.ownPost,
            labelColor: Colors.white,
            unselectedLabelColor: const Color(0xFF8896B0),
            tabs: [
              Tab(text: 'Users (${users.length})'),
              Tab(text: 'Flagged (${flagged.length})'),
              Tab(text: 'AR Health (${arLogs.length})'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            // 1. Users Tab
            users.isEmpty
                ? const Center(
                    child: Text('No registered users yet', style: TextStyle(color: Color(0xFF8896B0))),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: users.length,
                    itemBuilder: (context, idx) {
                      final u = users[idx];
                      final name = (u['display_name'] as String?)?.isNotEmpty == true
                          ? u['display_name'] as String
                          : (u['email'] as String? ?? u['uid'] as String);
                      final isAdmin = u['role'] == 'admin';
                      return Card(
                        color: const Color(0xFF161F35),
                        margin: const EdgeInsets.only(bottom: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: isAdmin
                                ? AppColors.ownPost
                                : Colors.white.withValues(alpha: 0.10),
                            child: Icon(
                              isAdmin ? Icons.verified_user_rounded : Icons.person_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                          ),
                          title: Text(
                            name,
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            '${u['email'] ?? ''} · ${u['role']}',
                            style: const TextStyle(color: Color(0xFF8896B0), fontSize: 12),
                          ),
                        ),
                      );
                    },
                  ),

            // 2. Flagged Posts Moderation Queue (via Admin SDK backend)
            flagged.isEmpty
                ? const Center(
                    child: Text('Zero flagged posts in queue', style: TextStyle(color: Color(0xFF8896B0))),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: flagged.length,
                    itemBuilder: (context, idx) {
                      final item = flagged[idx];
                      final id = item['id'] as String;
                      return Card(
                        color: const Color(0xFF161F35),
                        margin: const EdgeInsets.only(bottom: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        child: ListTile(
                          title: Text(
                            item['caption'] as String? ?? 'Untitled',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            '${item['place_name'] ?? 'Unknown Spot'} · $id',
                            style: const TextStyle(color: Color(0xFF8896B0), fontSize: 12),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.check_circle_outline_rounded, color: Colors.greenAccent),
                                tooltip: 'Approve & unflag',
                                onPressed: () async {
                                  final ok = await _api.adminUnflagPost(id);
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(ok ? 'Post approved.' : 'Could not unflag post.'),
                                    ),
                                  );
                                  if (ok) _refresh();
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_rounded, color: Colors.redAccent),
                                tooltip: 'Delete permanently',
                                onPressed: () async {
                                  final ok = await _api.adminDeletePost(id);
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(ok ? 'Post deleted.' : 'Could not delete post.'),
                                    ),
                                  );
                                  if (ok) _refresh();
                                },
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),

            // 3. Field AR & Voice Diagnostics (`ar_logs`)
            arLogs.isEmpty
                ? const Center(
                    child: Text('Zero AR errors logged', style: TextStyle(color: Color(0xFF8896B0))),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: arLogs.length,
                    itemBuilder: (context, idx) {
                      final log = arLogs[idx];
                      final recov = log['recoverable'] == true;
                      return Card(
                        color: const Color(0xFF161F35),
                        margin: const EdgeInsets.only(bottom: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        child: ListTile(
                          leading: Icon(
                            recov ? Icons.warning_amber_rounded : Icons.error_outline_rounded,
                            color: recov ? AppColors.liveAmber : Colors.redAccent,
                          ),
                          title: Text(
                            '[${log['platform']}] ${log['stage']} · ${log['code']}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: Text(
                            '${log['message']}\nBuild: ${log['app_build']} · ${log['created_at'] ?? ''}',
                            style: const TextStyle(color: Color(0xFF8896B0), fontSize: 11.5),
                          ),
                          isThreeLine: true,
                        ),
                      );
                    },
                  ),
          ],
        ),
      ),
    );
  }
}
