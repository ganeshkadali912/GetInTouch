import 'package:flutter/material.dart';
import 'package:getintouch/profile_details.dart';
import 'package:getintouch/user_profile.dart';
import 'package:getintouch/flows/global_flows_page.dart';
import 'package:getintouch/vibe_creation_page.dart';
import 'package:getintouch/posts/create_post_page.dart';
import 'package:getintouch/flows/flow_creation_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:getintouch/main.dart';
import 'package:getintouch/moments/create_moment_screen.dart';
import 'package:getintouch/moments/moment_viewer.dart';
import 'package:video_player/video_player.dart';
import 'package:chewie/chewie.dart';
import 'package:getintouch/home.dart';
import 'package:getintouch/login.dart';
import 'package:getintouch/search.dart';

import 'package:getintouch/about_us_page.dart';
import 'package:getintouch/create_group_page.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';

const String _defaultProfileImageAsset = 'assets/default_profile_pic.png';

final supabase = Supabase.instance.client;

class MomentsScreen extends StatefulWidget {
  const MomentsScreen({super.key});

  @override
  State<MomentsScreen> createState() => _MomentsScreenState();
}

class _MomentsScreenState extends State<MomentsScreen> {
  List<dynamic> _moments = [];
  List<dynamic> _posts = [];
  bool _isLoading = true;
  String? _currentUserId;
  String? _currentUserProfileUrl;
  int _selectedTab = 1;
  bool _hasNewNotifications = false;
  int _newNotificationCount = 0;
  Map<String, dynamic>? _currentUser;

  Set<String> _viewedMomentIds = {};
  Set<String> _likedFlowIds = {};

  final Map<String, GlobalKey> _videoKeys = {};
  final Map<String, VideoPlayerController> _videoControllers = {};
  String? _currentlyPlayingId;

  @override
  void initState() {
    super.initState();
    _currentUserId = supabase.auth.currentUser?.id;
    _fetchUser();
    _fetchData();
    _fetchLikedFlows();
  }

  Future<void> _fetchUser() async {
    final userId = supabase.auth.currentUser?.id;
    if (userId == null) return;
    final userRes =
        await supabase.from('users').select().eq('id', userId).single();
    setState(() {
      _currentUser = userRes;
    });
  }

  @override
  void dispose() {
    for (final controller in _videoControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  // Helper to initialize video controller
  Future<void> _initVideoController(String id, String url) async {
    if (_videoControllers.containsKey(id)) return;
    final controller = VideoPlayerController.networkUrl(Uri.parse(url));
    await controller.initialize();
    _videoControllers[id] = controller;
  }

  // Helper to play/pause based on visibility
  void _handleVisibility(String id, bool visible) {
    if (!_videoControllers.containsKey(id)) return;
    if (visible) {
      if (_currentlyPlayingId != null && _currentlyPlayingId != id) {
        _videoControllers[_currentlyPlayingId!]?.pause();
      }
      _videoControllers[id]?.play();
      _currentlyPlayingId = id;
    } else {
      _videoControllers[id]?.pause();
    }
  }

  Future<void> _fetchData() async {
    setState(() => _isLoading = true);

    // --- Load from Cache First ---
    final prefs = await SharedPreferences.getInstance();
    final cachedData = prefs.getString('moments_cache');
    if (cachedData != null) {
      try {
        final decoded = jsonDecode(cachedData) as Map<String, dynamic>;
        setState(() {
          _moments = decoded['moments'] ?? [];
          _posts = decoded['posts'] ?? [];
          _currentUserProfileUrl = decoded['profileUrl'] ?? '';
          _isLoading = false;
        });
      } catch (e) {
        // Ignore cache errors, proceed to fetch from network
      }
    }

    try {
      final followingResponse = await supabase
          .from('follows')
          .select('followed_user_id')
          .eq('follower_user_id', _currentUserId!);

      final List<String> followedUserIds =
          (followingResponse as List<dynamic>)
              .map((e) => e['followed_user_id'] as String)
              .toList();

      final List<String> targetUserIds = [...followedUserIds, _currentUserId!];

      final momentsResponse = await supabase
          .from('moments')
          .select(
            '*, users!user_id(id, getintouch_id, display_name, profile_url)',
          )
          .inFilter('user_id', targetUserIds)
          .gt('expires_at', DateTime.now().toUtc().toIso8601String())
          .order('created_at', ascending: false);

      final flowsResponse = await supabase
          .from('flows')
          .select(
            '*, users!user_id(id, getintouch_id, display_name, profile_url), flow_likes(id, user_id), flow_comments(id), views_count',
          )
          .inFilter('user_id', targetUserIds)
          .order('created_at', ascending: false);

      final postsResponse = await supabase
          .from('posts')
          .select(
            '*, users!user_id(id, getintouch_id, display_name, profile_url), post_likes(id, user_id), post_comments(id), views_count, photo_url, caption, created_at',
          )
          .inFilter('user_id', targetUserIds)
          .order('created_at', ascending: false);

      final userResponse =
          await supabase
              .from('users')
              .select('profile_url')
              .eq('id', _currentUserId ?? '')
              .single();

      final viewsResponse = await supabase
          .from('moment_views')
          .select('moment_id')
          .eq('user_id', _currentUserId ?? '');

      _viewedMomentIds =
          (viewsResponse as List).map((e) => e['moment_id'].toString()).toSet();

      final List<dynamic> combinedPosts = [
        ...(flowsResponse as List<dynamic>).map((e) => {...e, 'type': 'flow'}),
        ...(postsResponse as List<dynamic>).map((e) => {...e, 'type': 'post'}),
      ];
      combinedPosts.sort(
        (a, b) => DateTime.parse(
          b['created_at'],
        ).compareTo(DateTime.parse(a['created_at'])),
      );

      setState(() {
        _moments = momentsResponse as List<dynamic>;
        _posts = combinedPosts;
        _currentUserProfileUrl = userResponse['profile_url'] ?? '';
        _isLoading = false;
      });

      // After successful fetch, cache the data:
      await prefs.setString(
        'moments_cache',
        jsonEncode({
          'moments': _moments,
          'posts': _posts,
          'profileUrl': _currentUserProfileUrl,
        }),
      );
    } catch (e) {
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error loading data: $e')));
    }
  }

  Future<void> _fetchLikedFlows() async {
    if (_currentUserId == null) return;
    final likes = await supabase
        .from('flow_likes')
        .select('flow_id')
        .eq('user_id', _currentUserId!);
    setState(() {
      _likedFlowIds =
          (likes as List).map((e) => e['flow_id'].toString()).toSet();
    });
  }

  Future<void> _toggleLike(String id, int postIndex, String type) async {
    if (type == 'flow') {
      if (_likedFlowIds.contains(id)) {
        await supabase.from('flow_likes').delete().match({
          'flow_id': id,
          'user_id': _currentUserId ?? '',
        });
        setState(() {
          _likedFlowIds.remove(id);
          _posts[postIndex]['flow_likes'] =
              (_posts[postIndex]['flow_likes'] as List)..removeLast();
        });
      } else {
        await supabase.from('flow_likes').insert({
          'flow_id': id,
          'user_id': _currentUserId,
        });
        setState(() {
          _likedFlowIds.add(id);
          (_posts[postIndex]['flow_likes'] as List).add({
            'id': 'temp',
            'user_id': _currentUserId,
          });
        });
      }
    } else if (type == 'post') {
      final postLikes = (_posts[postIndex]['post_likes'] as List?) ?? [];
      final alreadyLiked = postLikes.any(
        (like) => like['user_id'] == _currentUserId,
      );
      if (alreadyLiked) {
        await supabase.from('post_likes').delete().match({
          'post_id': id,
          'user_id': _currentUserId ?? '',
        });
        setState(() {
          (_posts[postIndex]['post_likes'] as List).removeWhere(
            (like) => like['user_id'] == _currentUserId,
          );
        });
      } else {
        await supabase.from('post_likes').insert({
          'post_id': id,
          'user_id': _currentUserId,
        });
        setState(() {
          (_posts[postIndex]['post_likes'] as List).add({
            'user_id': _currentUserId,
          });
        });
      }
    }
  }

  Future<void> _incrementViewCount(String type, String id) async {
    final table = type == 'flow' ? 'flows' : 'posts';

    // Use the RPC to increment views_count atomically
    await supabase.rpc(
      'increment_views_count',
      params: {'row_id': id, 'table_name': table},
    );

    // Optionally update local state for instant UI feedback
    setState(() {
      final postIndex = _posts.indexWhere((p) => p['id'].toString() == id);
      if (postIndex != -1) {
        _posts[postIndex]['views_count'] =
            (_posts[postIndex]['views_count'] ?? 0) + 1;
      }
    });
  }

  void _showCommentsSheet(String id, String type) async {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder:
          (context) =>
              CommentsSheet(id: id, currentUserId: _currentUserId!, type: type),
    );
  }

  AppBar _buildTopBar() {
    final String profileUrl = _currentUser?['profile_url'] as String? ?? '';

    return AppBar(
      backgroundColor: AppColors.primary,
      elevation: 0,
      automaticallyImplyLeading: false,
      leading: IconButton(
        icon: const Icon(Icons.menu, color: Colors.white),
        onPressed: () => _showCustomMenuDrawer(context),
      ),
      title: const Text(
        "GetInTouch",
        style: TextStyle(
          fontFamily: "Montserrat",
          fontWeight: FontWeight.bold,
          fontSize: 22,
          color: Colors.white,
        ),
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.search, color: Colors.white),
          onPressed: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const SearchPage()),
            );
          },
        ),
        Stack(
          children: [
            IconButton(
              icon: Icon(
                Icons.favorite,
                color: _hasNewNotifications ? Colors.red : Colors.white,
              ),
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder:
                        (context) => NotificationsPage(
                          onViewed: () {
                            setState(() {
                              _hasNewNotifications = false;
                              _newNotificationCount = 0;
                            });
                          },
                          onCount: (int count) {
                            setState(() {
                              _newNotificationCount = count;
                              _hasNewNotifications = count > 0;
                            });
                          },
                        ),
                  ),
                );
              },
            ),
            if (_hasNewNotifications && _newNotificationCount > 0)
              Positioned(
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.red,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$_newNotificationCount',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
          ],
        ),
        GestureDetector(
          onTap: () {
            if (_currentUser != null) {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder:
                      (context) => UserProfilePage(
                        userId: supabase.auth.currentUser!.id,
                      ),
                ),
              );
            } else {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('User data not loaded yet.')),
              );
            }
          },
          child: Padding(
            padding: const EdgeInsets.only(right: 10.0),
            child: CircleAvatar(
              backgroundColor: AppColors.surface,
              backgroundImage:
                  profileUrl.isNotEmpty
                      ? CachedNetworkImageProvider(profileUrl)
                      : const AssetImage(_defaultProfileImageAsset)
                          as ImageProvider,
              radius: 18,
            ),
          ),
        ),
      ],
    );
  }

  void _showCustomMenuDrawer(BuildContext context) {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (context) {
        final String profileUrl = _currentUser?['profile_url'] as String? ?? '';
        return Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: 0.55,
            heightFactor: 1,
            child: Material(
              color: AppColors.surface,
              elevation: 16,
              borderRadius: const BorderRadius.only(
                topRight: Radius.circular(32),
                bottomRight: Radius.circular(32),
              ),
              child: SafeArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 32,
                        horizontal: 24,
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 28,
                            backgroundColor: AppColors.primary,
                            backgroundImage:
                                profileUrl.isNotEmpty
                                    ? CachedNetworkImageProvider(profileUrl)
                                    : const AssetImage(
                                          _defaultProfileImageAsset,
                                        )
                                        as ImageProvider,
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Text(
                              _currentUser?['display_name'] ?? 'User',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 18,
                                color: AppColors.textPrimary,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(),
                    _buildMenuOption(
                      icon: Icons.group_add,
                      text: 'Create Group',
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => const CreateGroupPage(),
                          ),
                        );
                      },
                    ),
                    _buildMenuOption(
                      icon: Icons.settings,
                      text: 'Settings',
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder:
                                (context) => ProfileDetailsPage(
                                  userId: supabase.auth.currentUser!.id,
                                  currentUser: _currentUser,
                                ),
                          ),
                        ).then((_) => _fetchUser());
                      },
                    ),
                    _buildMenuOption(
                      icon: Icons.info_outline,
                      text: 'About Us',
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => const AboutUsPage(),
                          ),
                        );
                      },
                    ),
                    const Spacer(),
                    _buildMenuOption(
                      icon: Icons.logout,
                      text: 'Log Out',
                      color: Colors.red,
                      onTap: () async {
                        Navigator.pop(context);
                        final bool? confirmLogout = await showDialog<bool>(
                          context: context,
                          builder: (BuildContext dialogContext) {
                            return AlertDialog(
                              title: const Text('Confirm Logout'),
                              content: const Text(
                                'Are you sure you want to log out?',
                              ),
                              actions: <Widget>[
                                TextButton(
                                  onPressed:
                                      () => Navigator.of(
                                        dialogContext,
                                      ).pop(false),
                                  child: const Text('Cancel'),
                                ),
                                TextButton(
                                  onPressed:
                                      () =>
                                          Navigator.of(dialogContext).pop(true),
                                  child: const Text('Log Out'),
                                ),
                              ],
                            );
                          },
                        );
                        if (confirmLogout == true) {
                          await supabase.auth.signOut();
                          if (mounted) {
                            Navigator.pushAndRemoveUntil(
                              context,
                              MaterialPageRoute(
                                builder: (context) => const LoginPage(),
                              ),
                              (Route<dynamic> route) => false,
                            );
                          }
                        }
                      },
                    ),
                    const SizedBox(height: 32),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildMenuOption({
    required IconData icon,
    required String text,
    required VoidCallback onTap,
    Color? color,
  }) {
    return ListTile(
      leading: Icon(icon, color: color ?? AppColors.primary, size: 28),
      title: Text(
        text,
        style: TextStyle(
          color: color ?? AppColors.textPrimary,
          fontSize: 17,
          fontWeight: FontWeight.w500,
        ),
      ),
      onTap: onTap,
      hoverColor: AppColors.primary.withOpacity(0.08),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );
  }

  Widget _buildBottomNavBar() {
    return BottomNavigationBar(
      type: BottomNavigationBarType.fixed,
      backgroundColor: AppColors.primary,
      currentIndex: _selectedTab,
      selectedItemColor: AppColors.secondary,
      unselectedItemColor: AppColors.accent,
      onTap: (idx) async {
        if (idx == 2) {
          _showAddPopupMenu();
        } else if (idx == 0) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (context) => const HomePage()),
          );
        } else if (idx == 3) {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => const GlobalFlowsPage()),
          );
        } else {
          setState(() => _selectedTab = idx);
        }
      },
      items: const [
        BottomNavigationBarItem(icon: Icon(Icons.chat), label: "Chats"),
        BottomNavigationBarItem(icon: Icon(Icons.camera_alt), label: "Moments"),
        BottomNavigationBarItem(
          icon: Icon(Icons.add_circle_outline),
          label: "Add",
        ),

        BottomNavigationBarItem(icon: Icon(Icons.movie), label: "Flows"),
      ],
    );
  }

  void _showAddPopupMenu() async {
    final result = await showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildAddOption(
                icon: Icons.mood,
                text: 'Add Vibe',
                onTap: () async {
                  Navigator.pop(context, 'vibe');
                },
              ),
              _buildAddOption(
                icon: Icons.camera_alt,
                text: 'Add Moment',
                onTap: () async {
                  Navigator.pop(context, 'moments');
                },
              ),
              _buildAddOption(
                icon: Icons.movie,
                text: 'Add Flow',
                onTap: () async {
                  Navigator.pop(context, 'flows');
                },
              ),
              _buildAddOption(
                icon: Icons.photo_library,
                text: 'Add Post',
                onTap: () async {
                  Navigator.pop(context, 'post');
                },
              ),
            ],
          ),
        );
      },
    );

    if (result == 'vibe') {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder:
              (context) => VibeCreationPage(
                userId: supabase.auth.currentUser!.id,
                initialVibe: null,
              ),
        ),
      );
      _fetchData();
    } else if (result == 'moments') {
      final bool? momentCreated = await Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const CreateMomentScreen()),
      );
      if (momentCreated == true) {
        _fetchData();
      }
    } else if (result == 'flows') {
      final bool? flowCreated = await Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const FlowCreationPage()),
      );
      if (flowCreated == true) {
        _fetchData();
      }
    } else if (result == 'post') {
      final bool? postCreated = await Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const CreatePostPage()),
      );
      if (postCreated == true) {
        _fetchData();
      }
    }
  }

  Widget _buildAddOption({
    required IconData icon,
    required String text,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12.0),
        child: Row(
          children: [
            Icon(icon, color: AppColors.accent, size: 28),
            const SizedBox(width: 16),
            Text(
              text,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Build a unique list of moments by user (excluding "your moment" at index 0)
    final List<dynamic> uniqueMoments = [];
    final Set<String> seenUserIds = {};
    for (final moment in _moments) {
      final userId = moment['users']?['id'] ?? moment['user_id'];
      if (!seenUserIds.contains(userId) && userId != _currentUserId) {
        uniqueMoments.add(moment);
        seenUserIds.add(userId);
      }
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: _buildTopBar(),
      body:
          _isLoading
              ? const Center(
                child: CircularProgressIndicator(color: AppColors.secondary),
              )
              : RefreshIndicator(
                onRefresh: _fetchData,
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 110,
                        child: ListView.builder(
                          scrollDirection: Axis.horizontal,
                          itemCount:
                              1 + uniqueMoments.length, // 1 for "your moment"
                          itemBuilder: (context, index) {
                            if (index == 0) {
                              final myMomentIndex = _moments.indexWhere(
                                (m) =>
                                    (m['users']?['id'] ?? m['user_id']) ==
                                    _currentUserId,
                              );
                              final hasMyMoment = myMomentIndex != -1;

                              final String userProfileUrl =
                                  hasMyMoment
                                      ? (_moments[myMomentIndex]['users']?['profile_url'] ??
                                          '')
                                      : (_currentUserProfileUrl ?? '');

                              final String? myMomentId =
                                  hasMyMoment
                                      ? _moments[myMomentIndex]['id'].toString()
                                      : null;
                              final bool isViewed =
                                  myMomentId != null &&
                                  _viewedMomentIds.contains(myMomentId);

                              return GestureDetector(
                                onTap: () async {
                                  if (hasMyMoment) {
                                    final deleted = await Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder:
                                            (_) => MomentViewer(
                                              moments: _moments,
                                              initialIndex: myMomentIndex,
                                            ),
                                      ),
                                    );
                                    if (deleted == true) _fetchData();
                                  } else {
                                    final created = await Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder:
                                            (_) => const CreateMomentScreen(),
                                      ),
                                    );
                                    if (created == true) _fetchData();
                                  }
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 10,
                                  ),
                                  child: Column(
                                    children: [
                                      Stack(
                                        alignment: Alignment.center,
                                        children: [
                                          if (hasMyMoment)
                                            Container(
                                              width: 62,
                                              height: 62,
                                              decoration: BoxDecoration(
                                                shape: BoxShape.circle,
                                                gradient:
                                                    isViewed
                                                        ? null
                                                        : LinearGradient(
                                                          colors: [
                                                            AppColors.secondary,
                                                            AppColors.secondary,
                                                          ],
                                                          begin:
                                                              Alignment.topLeft,
                                                          end:
                                                              Alignment
                                                                  .bottomRight,
                                                        ),
                                                color:
                                                    isViewed
                                                        ? Colors.grey[300]
                                                        : null,
                                              ),
                                              child: Center(
                                                child: CircleAvatar(
                                                  radius: 28,
                                                  backgroundColor: Colors.white,
                                                  child: CircleAvatar(
                                                    radius: 25,
                                                    backgroundImage:
                                                        userProfileUrl
                                                                .isNotEmpty
                                                            ? NetworkImage(
                                                              userProfileUrl,
                                                            )
                                                            : const AssetImage(
                                                                  'assets/default_profile_pic.png',
                                                                )
                                                                as ImageProvider,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          if (!hasMyMoment)
                                            CircleAvatar(
                                              radius: 28,
                                              backgroundColor: Colors.white,
                                              backgroundImage:
                                                  userProfileUrl.isNotEmpty
                                                      ? NetworkImage(
                                                        userProfileUrl,
                                                      )
                                                      : const AssetImage(
                                                            'assets/default_profile_pic.png',
                                                          )
                                                          as ImageProvider,
                                            ),
                                          if (!hasMyMoment)
                                            const Positioned(
                                              bottom: 0,
                                              right: 0,
                                              child: CircleAvatar(
                                                radius: 10,
                                                backgroundColor:
                                                    AppColors.secondary,
                                                child: Icon(
                                                  Icons.add,
                                                  size: 16,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      SizedBox(
                                        width: 70,
                                        child: Text(
                                          "Your moment",
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: AppColors.textPrimary,
                                            fontWeight: FontWeight.w500,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            } else {
                              final moment = uniqueMoments[index - 1];
                              final user =
                                  moment['users'] as Map<String, dynamic>?;
                              final String getInTouchId =
                                  user?['getintouch_id'] ?? 'Unknown';
                              final String userProfileUrl =
                                  user?['profile_url'] ?? '';
                              final String userId =
                                  user?['id'] ?? moment['user_id'];

                              // Find all moments for this user
                              final userMoments =
                                  _moments.where((m) {
                                    final uid =
                                        m['users']?['id'] ?? m['user_id'];
                                    return uid == userId;
                                  }).toList();

                              // Check if all moments for this user are viewed
                              final bool allSeen = userMoments.every(
                                (m) => _viewedMomentIds.contains(
                                  m['id'].toString(),
                                ),
                              );

                              return GestureDetector(
                                onTap: () async {
                                  // Show all moments for this user
                                  final result = await Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder:
                                          (_) => MomentViewer(
                                            moments: userMoments,
                                            initialIndex: 0,
                                          ),
                                    ),
                                  );
                                  if (result == true) _fetchData();
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 10,
                                  ),
                                  child: Column(
                                    children: [
                                      Stack(
                                        alignment: Alignment.center,
                                        children: [
                                          Container(
                                            width: 62,
                                            height: 62,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              gradient:
                                                  allSeen
                                                      ? null
                                                      : LinearGradient(
                                                        colors: [
                                                          Colors.orange,
                                                          Colors.purple,
                                                        ],
                                                        begin:
                                                            Alignment.topLeft,
                                                        end:
                                                            Alignment
                                                                .bottomRight,
                                                      ),
                                              color:
                                                  allSeen
                                                      ? Colors.grey[300]
                                                      : null,
                                            ),
                                          ),
                                          CircleAvatar(
                                            radius: 28,
                                            backgroundColor: Colors.white,
                                            child: CircleAvatar(
                                              radius: 25,
                                              backgroundImage:
                                                  userProfileUrl.isNotEmpty
                                                      ? NetworkImage(
                                                        userProfileUrl,
                                                      )
                                                      : const AssetImage(
                                                            'assets/default_profile_pic.png',
                                                          )
                                                          as ImageProvider,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      SizedBox(
                                        width: 70,
                                        child: Text(
                                          getInTouchId,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: AppColors.textPrimary,
                                            fontWeight: FontWeight.w500,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }
                          },
                        ),
                      ),
                    ),
                    const SliverToBoxAdapter(
                      child: Divider(height: 1, thickness: 0.5),
                    ),
                    SliverList(
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final post = _posts[index];
                        final user = post['users'] as Map<String, dynamic>?;
                        final String getInTouchId =
                            user?['getintouch_id'] ?? 'Unknown';
                        final String userProfileUrl =
                            user?['profile_url'] ?? '';
                        final String caption = post['caption'] ?? '';
                        final String mediaUrl =
                            post['type'] == 'post'
                                ? post['photo_url'] ?? ''
                                : post['video_url'] ?? '';
                        final DateTime createdAt = DateTime.parse(
                          post['created_at'],
                        );
                        final bool isVideo =
                            post['type'] == 'flow' &&
                            (mediaUrl.contains('.mp4') ||
                                mediaUrl.contains('.mov'));
                        final String flowId = post['id'].toString();
                        final bool isLikedByCurrentUser =
                            post['type'] == 'post'
                                ? ((post['post_likes'] as List?) ?? []).any(
                                  (like) => like['user_id'] == _currentUserId,
                                )
                                : _likedFlowIds.contains(flowId);
                        final int likesCount =
                            (post['type'] == 'post'
                                ? (post['post_likes'] as List?)?.length ?? 0
                                : (post['flow_likes'] as List).length);
                        final int commentsCount =
                            (post['type'] == 'post'
                                ? (post['post_comments'] as List?)?.length ?? 0
                                : (post['flow_comments'] as List).length);

                        final int viewCount = post['views_count'] ?? 0;

                        // Assign a key for each video
                        if (isVideo && !_videoKeys.containsKey(flowId)) {
                          _videoKeys[flowId] = GlobalKey();
                        }

                        Widget mediaWidget;
                        if (isVideo) {
                          mediaWidget = FutureBuilder(
                            future: _initVideoController(flowId, mediaUrl),
                            builder: (context, snapshot) {
                              if (snapshot.connectionState !=
                                  ConnectionState.done) {
                                return Container(
                                  height: 400,
                                  color: AppColors.background,
                                  alignment: Alignment.center,
                                  child: CircularProgressIndicator(
                                    color: AppColors.secondary,
                                  ),
                                );
                              }
                              final controller = _videoControllers[flowId]!;
                              return VisibilityDetector(
                                key: _videoKeys[flowId]!,
                                onVisibilityChanged: (info) {
                                  final visible = info.visibleFraction > 0.5;
                                  _handleVisibility(flowId, visible);
                                },
                                child: AspectRatio(
                                  aspectRatio: controller.value.aspectRatio,
                                  child: VideoPlayer(controller),
                                ),
                              );
                            },
                          );
                        } else if (mediaUrl.isNotEmpty) {
                          mediaWidget = Image.network(
                            mediaUrl,
                            fit: BoxFit.cover,
                            width: double.infinity,
                            height: 400,
                            loadingBuilder: (context, child, loadingProgress) {
                              if (loadingProgress == null) return child;
                              return Container(
                                height: 400,
                                color: AppColors.background,
                                alignment: Alignment.center,
                                child: CircularProgressIndicator(
                                  value:
                                      loadingProgress.expectedTotalBytes != null
                                          ? loadingProgress
                                                  .cumulativeBytesLoaded /
                                              loadingProgress
                                                  .expectedTotalBytes!
                                          : null,
                                  color: AppColors.secondary,
                                ),
                              );
                            },
                            errorBuilder:
                                (context, error, stackTrace) => Container(
                                  height: 400,
                                  color: AppColors.surface,
                                  alignment: Alignment.center,
                                  child: const Icon(
                                    Icons.broken_image,
                                    size: 50,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                          );
                        } else {
                          mediaWidget = const SizedBox.shrink();
                        }

                        return Card(
                          margin: const EdgeInsets.symmetric(
                            horizontal: 0,
                            vertical: 0,
                          ),
                          color: AppColors.background,
                          elevation: 0,
                          shape: const RoundedRectangleBorder(),
                          child: GestureDetector(
                            onTap: () async {
                              await _incrementViewCount(
                                post['type'],
                                post['id'].toString(),
                              );
                              setState(() {
                                post['views_count'] =
                                    (post['views_count'] ?? 0) + 1;
                              });
                            },
                            onDoubleTap: () {
                              _toggleLike(flowId, index, post['type']);
                            },
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ListTile(
                                  leading: CircleAvatar(
                                    backgroundImage:
                                        userProfileUrl.isNotEmpty
                                            ? NetworkImage(userProfileUrl)
                                            : const AssetImage(
                                                  'assets/default_profile_pic.png',
                                                )
                                                as ImageProvider,
                                  ),
                                  title: Text(
                                    getInTouchId,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  trailing:
                                      user?['id'] == _currentUserId
                                          ? IconButton(
                                            icon: const Icon(
                                              Icons.delete,
                                              color: Colors.red,
                                            ),
                                            onPressed: () async {
                                              final confirm = await showDialog<
                                                bool
                                              >(
                                                context: context,
                                                builder:
                                                    (ctx) => AlertDialog(
                                                      title: const Text(
                                                        'Delete Flow',
                                                      ),
                                                      content: const Text(
                                                        'Are you sure you want to delete this flow?',
                                                      ),
                                                      actions: [
                                                        TextButton(
                                                          onPressed:
                                                              () =>
                                                                  Navigator.of(
                                                                    ctx,
                                                                  ).pop(false),
                                                          child: const Text(
                                                            'Cancel',
                                                          ),
                                                        ),
                                                        TextButton(
                                                          onPressed:
                                                              () =>
                                                                  Navigator.of(
                                                                    ctx,
                                                                  ).pop(true),
                                                          child: const Text(
                                                            'Delete',
                                                            style: TextStyle(
                                                              color: Colors.red,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                              );
                                              if (confirm == true) {
                                                await supabase
                                                    .from('flows')
                                                    .delete()
                                                    .eq('id', flowId);
                                                setState(() {
                                                  _posts.removeAt(index);
                                                });
                                                ScaffoldMessenger.of(
                                                  context,
                                                ).showSnackBar(
                                                  const SnackBar(
                                                    content: Text(
                                                      'Flow deleted',
                                                    ),
                                                  ),
                                                );
                                              }
                                            },
                                          )
                                          : null,
                                  onTap: () {
                                    if (user?['id'] != null) {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder:
                                              (context) => UserProfilePage(
                                                userId: user!['id'] as String,
                                              ),
                                        ),
                                      );
                                    }
                                  },
                                ),
                                if (mediaUrl.isNotEmpty) mediaWidget,
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  child: Row(
                                    children: [
                                      IconButton(
                                        icon: Icon(
                                          isLikedByCurrentUser
                                              ? Icons.favorite
                                              : Icons.favorite_border,
                                          color:
                                              isLikedByCurrentUser
                                                  ? Colors.red
                                                  : AppColors.textPrimary,
                                        ),
                                        onPressed:
                                            () => _toggleLike(
                                              flowId,
                                              index,
                                              post['type'],
                                            ),
                                      ),
                                      const SizedBox(width: 4),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.mode_comment_outlined,
                                        ),
                                        onPressed:
                                            () => _showCommentsSheet(
                                              flowId,
                                              post['type'],
                                            ),
                                      ),
                                      const SizedBox(width: 12),
                                      Row(
                                        children: [
                                          const Icon(
                                            Icons.remove_red_eye,
                                            size: 18,
                                            color: AppColors.textSecondary,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            '$viewCount views',
                                            style: const TextStyle(
                                              color: AppColors.textSecondary,
                                              fontSize: 13,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                  ),
                                  child: Text(
                                    '$likesCount likes',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                ),
                                if (caption.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 4,
                                    ),
                                    child: RichText(
                                      text: TextSpan(
                                        children: [
                                          TextSpan(
                                            text: getInTouchId,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              color: AppColors.textPrimary,
                                            ),
                                          ),
                                          const TextSpan(text: '  '),
                                          TextSpan(
                                            text: caption,
                                            style: const TextStyle(
                                              color: AppColors.textPrimary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 2,
                                  ),
                                  child: Text(
                                    '${createdAt.toLocal()}',
                                    style: const TextStyle(
                                      color: AppColors.textSecondary,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                                if (commentsCount > 0)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 2,
                                    ),
                                    child: GestureDetector(
                                      onTap:
                                          () => _showCommentsSheet(
                                            flowId,
                                            post['type'],
                                          ),
                                      child: Text(
                                        'View all $commentsCount comments',
                                        style: const TextStyle(
                                          color: AppColors.textSecondary,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                  ),
                                const SizedBox(height: 8),
                              ],
                            ),
                          ),
                        );
                      }, childCount: _posts.length),
                    ),
                  ],
                ),
              ),
      floatingActionButton: FloatingActionButton(
        onPressed: () async {
          final bool? momentCreated = await Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => const CreateMomentScreen()),
          );
          if (momentCreated == true) {
            _fetchData();
          }
        },
        backgroundColor: AppColors.secondary,
        child: const Icon(Icons.add_a_photo, color: Colors.white),
      ),
      bottomNavigationBar: _buildBottomNavBar(),
    );
  }
}

class MomentVideoPlayer extends StatefulWidget {
  final String videoUrl;
  const MomentVideoPlayer({super.key, required this.videoUrl});

  @override
  State<MomentVideoPlayer> createState() => _MomentVideoPlayerState();
}

class _MomentVideoPlayerState extends State<MomentVideoPlayer> {
  late VideoPlayerController _videoPlayerController;
  ChewieController? _chewieController;
  bool _isInitialized = false;

  @override
  void initState() {
    super.initState();
    _initializePlayer();
  }

  Future<void> _initializePlayer() async {
    _videoPlayerController = VideoPlayerController.networkUrl(
      Uri.parse(widget.videoUrl),
    );
    await Future.wait([_videoPlayerController.initialize()]);
    _chewieController = ChewieController(
      videoPlayerController: _videoPlayerController,
      autoPlay: false,
      looping: false,
      aspectRatio: _videoPlayerController.value.aspectRatio,
      showControlsOnInitialize: false,
      errorBuilder: (context, errorMessage) {
        return Center(
          child: Text(
            errorMessage,
            style: const TextStyle(color: AppColors.textSecondary),
          ),
        );
      },
    );
    setState(() {
      _isInitialized = true;
    });
  }

  @override
  void dispose() {
    _videoPlayerController.dispose();
    _chewieController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _isInitialized && _chewieController != null
        ? AspectRatio(
          aspectRatio: _chewieController!.aspectRatio ?? 16 / 9,
          child: Chewie(controller: _chewieController!),
        )
        : Container(
          height: 250,
          color: AppColors.background,
          alignment: Alignment.center,
          child: const CircularProgressIndicator(color: AppColors.secondary),
        );
  }
}

class CommentsSheet extends StatefulWidget {
  final String id; // Can be flowId or postId
  final String currentUserId;
  final String type; // 'flow' or 'post'
  const CommentsSheet({
    super.key,
    required this.id,
    required this.currentUserId,
    required this.type,
  });

  @override
  State<CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<CommentsSheet> {
  List<dynamic> _comments = [];
  final TextEditingController _controller = TextEditingController();
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _fetchComments();
  }

  Future<void> _fetchComments() async {
    setState(() => _loading = true);
    final table = widget.type == 'flow' ? 'flow_comments' : 'post_comments';
    final idField = widget.type == 'flow' ? 'flow_id' : 'post_id';
    final res = await supabase
        .from(table)
        .select(
          '*, users!user_id(id, getintouch_id, display_name, profile_url)',
        )
        .eq(idField, widget.id)
        .order('created_at', ascending: true);
    setState(() {
      _comments = res as List;
      _loading = false;
    });
  }

  Future<void> _addComment() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    final table = widget.type == 'flow' ? 'flow_comments' : 'post_comments';
    final idField = widget.type == 'flow' ? 'flow_id' : 'post_id';
    await supabase.from(table).insert({
      idField: widget.id,
      'user_id': widget.currentUserId,
      'content': text,
    });
    _controller.clear();
    _fetchComments();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(
          children: [
            const SizedBox(height: 8),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey[400],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child:
                  _loading
                      ? const Center(child: CircularProgressIndicator())
                      : ListView.builder(
                        itemCount: _comments.length,
                        itemBuilder: (context, idx) {
                          final comment = _comments[idx];
                          final user =
                              comment['users'] as Map<String, dynamic>?;
                          return ListTile(
                            leading: CircleAvatar(
                              backgroundImage:
                                  user?['profile_url'] != null &&
                                          user!['profile_url'].isNotEmpty
                                      ? NetworkImage(user['profile_url'])
                                      : const AssetImage(
                                            'assets/default_profile_pic.png',
                                          )
                                          as ImageProvider,
                            ),
                            title: Text(
                              user?['getintouch_id'] ?? 'Unknown',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            subtitle: Text(comment['content'] ?? ''),
                          );
                        },
                      ),
            ),
            Padding(
              padding: const EdgeInsets.all(8.0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      decoration: const InputDecoration(
                        hintText: "Add a comment...",
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.send),
                    onPressed: _addComment,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
