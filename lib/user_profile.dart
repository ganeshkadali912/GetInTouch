// lib/user_profile.dart
import 'package:flutter/material.dart';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player/video_player.dart';
import 'package:getintouch/main.dart'; // For AppColors
import 'package:getintouch/chat_page.dart'; // Import your chat page
import 'package:video_thumbnail/video_thumbnail.dart';
import 'dart:io';
import 'package:path_provider/path_provider.dart';

// Import your ProfileDetailsPage here
import 'package:getintouch/profile_details.dart';

class UserProfilePage extends StatefulWidget {
  final String userId; // The ID of the user whose profile is being viewed

  const UserProfilePage({super.key, required this.userId});

  @override
  _UserProfilePageState createState() => _UserProfilePageState();
}

class _UserProfilePageState extends State<UserProfilePage>
    with SingleTickerProviderStateMixin {
  final supabase = Supabase.instance.client;
  bool _isLoading = true;
  bool _isError = false;
  Map<String, dynamic>? _userData;
  int _postCount = 0;
  int _followerCount = 0;
  int _followingCount = 0;
  bool _isFollowing = false;

  List<Map<String, dynamic>> _userVibes = [];
  List<Map<String, dynamic>> _userFlows = [];

  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _fetchUserProfile();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _fetchUserProfile() async {
    setState(() {
      _isLoading = true;
      _isError = false;
    });

    try {
      final currentUserId = supabase.auth.currentUser?.id;
      if (currentUserId == null) {
        throw Exception("User not logged in.");
      }

      // Fetch user data
      final userRes =
          await supabase
              .from('users')
              .select('*, getintouch_id, display_name, profile_url, bio, phone')
              .eq('id', widget.userId)
              .single();
      _userData = userRes;

      // Fetch follower/following counts
      final followerCountRes =
          await supabase
              .from('follows')
              .select()
              .eq('followed_user_id', widget.userId)
              .count();
      _followerCount = followerCountRes.count;

      final followingCountRes =
          await supabase
              .from('follows')
              .select()
              .eq('follower_user_id', widget.userId)
              .count();
      _followingCount = followingCountRes.count;

      // Check if current user is following this profile user
      await _checkFollowStatus(currentUserId);

      // Fetch user's posts (with images)
      final postsRes = await supabase
          .from('posts')
          .select('id, photo_url, caption, created_at, views_count, user_id')
          .eq('user_id', widget.userId)
          .order('created_at', ascending: false);

      _userVibes =
          (postsRes as List<dynamic>)
              .map((e) => e as Map<String, dynamic>)
              .toList();

      // Fetch user's flows
      final flowsRes = await supabase
          .from('flows')
          .select('id, video_url, caption, created_at, views_count, user_id')
          .eq('user_id', widget.userId)
          .order('created_at', ascending: false);
      _userFlows =
          (flowsRes as List<dynamic>)
              .map((e) => e as Map<String, dynamic>)
              .toList();

      // Generate thumbnails for flows if not already present
      for (var flow in _userFlows) {
        if ((flow['thumbnail_url'] == null || flow['thumbnail_url'].isEmpty) &&
            flow['video_url'] != null &&
            flow['video_url'].toString().isNotEmpty) {
          final thumb = await VideoThumbnail.thumbnailFile(
            video: flow['video_url'],
            imageFormat: ImageFormat.JPEG,
            maxWidth: 300,
            quality: 75,
            // Save to temp directory
            thumbnailPath: (await getTemporaryDirectory()).path,
          );
          if (thumb != null) {
            flow['thumbnail_url'] = thumb;
          }
        }
      }

      _postCount = _userVibes.length + _userFlows.length;

      setState(() {
        _isLoading = false;
        _isError = false;
      });
    } catch (e, stackTrace) {
      debugPrint('Error fetching user profile: $e');
      debugPrint('Stack trace: $stackTrace');
      setState(() {
        _isLoading = false;
        _isError = true;
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Failed to load user profile.',
            style: TextStyle(color: Colors.white),
          ),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _checkFollowStatus(String currentUserId) async {
    final response = await supabase
        .from('follows')
        .select('id')
        .eq('follower_user_id', currentUserId)
        .eq('followed_user_id', widget.userId)
        .limit(1);

    setState(() {
      _isFollowing = response.isNotEmpty;
    });
  }

  Future<void> _toggleFollow() async {
    final currentUserId = supabase.auth.currentUser?.id;
    if (currentUserId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You must be logged in to follow users.')),
      );
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      if (_isFollowing) {
        await supabase
            .from('follows')
            .delete()
            .eq('follower_user_id', currentUserId)
            .eq('followed_user_id', widget.userId);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unfollowed ${_userData!['display_name']}')),
        );
      } else {
        await supabase.from('follows').insert({
          'follower_user_id': currentUserId,
          'followed_user_id': widget.userId,
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Following ${_userData!['display_name']}')),
        );
      }
      await _fetchUserProfile();
    } catch (e) {
      debugPrint('Error toggling follow: $e');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Failed to ${_isFollowing ? 'unfollow' : 'follow'} user.',
          ),
        ),
      );
      setState(() {
        _isLoading = false;
      });
    }
  }

  Future<void> _messageUser() async {
    final currentUserId = supabase.auth.currentUser?.id;
    if (currentUserId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('You must be logged in to message users.'),
        ),
      );
      return;
    }

    if (currentUserId == widget.userId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You cannot message yourself.')),
      );
      return;
    }

    try {
      String? chatId;

      final existingChatParticipants = await supabase
          .from('chat_participants')
          .select('chat_id')
          .inFilter('user_id', [currentUserId, widget.userId]);

      final chatsWithBothUsers = <String, int>{};

      for (var participant in existingChatParticipants) {
        final currentChatId = participant['chat_id'] as String;
        chatsWithBothUsers[currentChatId] =
            (chatsWithBothUsers[currentChatId] ?? 0) + 1;
      }

      for (var entry in chatsWithBothUsers.entries) {
        if (entry.value == 2) {
          final chatDetails =
              await supabase
                  .from('chats')
                  .select('is_group')
                  .eq('id', entry.key)
                  .single();
          if (chatDetails['is_group'] == false) {
            chatId = entry.key;
            break;
          }
        }
      }

      if (chatId == null) {
        final newChatResponse =
            await supabase
                .from('chats')
                .insert({'is_group': false})
                .select('id')
                .single();

        chatId = newChatResponse['id'] as String;

        await supabase.from('chat_participants').insert([
          {'chat_id': chatId, 'user_id': currentUserId},
          {'chat_id': chatId, 'user_id': widget.userId},
        ]);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'New chat created with ${_userData!['display_name']}',
            ),
          ),
        );
      }

      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder:
              (context) => ChatPage(
                chatId: chatId!,
                otherUserName: _userData!['display_name'],
                otherUserProfileUrl: _userData!['profile_url'],
              ),
        ),
      );
    } catch (e, stackTrace) {
      debugPrint('Error messaging user: $e');
      debugPrint('Stack trace: $stackTrace');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to start chat. Check console for details.'),
          ),
        );
      }
    }
  }

  Future<void> _showFollowersList() async {
    final followers = await supabase
        .from('follows')
        .select(
          'follower_user_id, users!follower_user_id(getintouch_id, display_name, profile_url)',
        )
        .eq('followed_user_id', widget.userId);

    showModalBottomSheet(
      context: context,
      builder:
          (context) => ListView(
            children: [
              const ListTile(
                title: Text(
                  'Followers',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              ...followers.map<Widget>((f) {
                final user = f['users'] ?? {};
                final getintouchId = user['getintouch_id'] ?? '';
                final displayName = user['display_name'] ?? '';
                return ListTile(
                  leading: CircleAvatar(
                    backgroundImage:
                        user['profile_url'] != null && user['profile_url'] != ''
                            ? NetworkImage(user['profile_url'])
                            : null,
                    child:
                        (user['profile_url'] == null ||
                                user['profile_url'] == '')
                            ? Text(
                              (getintouchId.isNotEmpty ? getintouchId[0] : 'U')
                                  .toUpperCase(),
                            )
                            : null,
                  ),
                  title: Text(
                    getintouchId,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text(
                    displayName,
                    style: const TextStyle(fontSize: 12),
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder:
                            (context) =>
                                UserProfilePage(userId: f['follower_user_id']),
                      ),
                    );
                  },
                );
              }),
            ],
          ),
    );
  }

  Future<void> _showFollowingList() async {
    final following = await supabase
        .from('follows')
        .select(
          'followed_user_id, users!followed_user_id(getintouch_id, display_name, profile_url)',
        )
        .eq('follower_user_id', widget.userId);

    showModalBottomSheet(
      context: context,
      builder:
          (context) => ListView(
            children: [
              const ListTile(
                title: Text(
                  'Following',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              ...following.map<Widget>((f) {
                final user = f['users'] ?? {};
                final getintouchId = user['getintouch_id'] ?? '';
                final displayName = user['display_name'] ?? '';
                return ListTile(
                  leading: CircleAvatar(
                    backgroundImage:
                        user['profile_url'] != null && user['profile_url'] != ''
                            ? NetworkImage(user['profile_url'])
                            : null,
                    child:
                        (user['profile_url'] == null ||
                                user['profile_url'] == '')
                            ? Text(
                              (getintouchId.isNotEmpty ? getintouchId[0] : 'U')
                                  .toUpperCase(),
                            )
                            : null,
                  ),
                  title: Text(
                    getintouchId,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text(
                    displayName,
                    style: const TextStyle(fontSize: 12),
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder:
                            (context) =>
                                UserProfilePage(userId: f['followed_user_id']),
                      ),
                    );
                  },
                );
              }),
            ],
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isCurrentUserProfile =
        supabase.auth.currentUser?.id == widget.userId;

    if (_isLoading) {
      return Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.primary,
          title: const Text('Profile', style: TextStyle(color: Colors.white)),
          iconTheme: const IconThemeData(color: Colors.white),
        ),
        body: const Center(
          child: CircularProgressIndicator(color: AppColors.secondary),
        ),
      );
    }

    if (_isError || _userData == null) {
      return Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.primary,
          title: const Text('Profile', style: TextStyle(color: Colors.white)),
          iconTheme: const IconThemeData(color: Colors.white),
        ),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Could not load profile.',
                style: TextStyle(color: AppColors.textPrimary),
              ),
              const SizedBox(height: 8),
              ElevatedButton(
                onPressed: _fetchUserProfile,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                ),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    final String displayName = _userData!['display_name'] as String? ?? 'User';
    final String getintouchId = _userData!['getintouch_id'] as String? ?? '';
    final String profileUrl = _userData!['profile_url'] as String? ?? '';
    final String bio = _userData!['bio'] as String? ?? '';

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        title: Row(
          children: [
            Text(
              getintouchId.isNotEmpty ? getintouchId : displayName,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
            const Icon(
              Icons.keyboard_arrow_down,
              color: Colors.white,
              size: 20,
            ),
          ],
        ),
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      resizeToAvoidBottomInset: true, // <-- Add this line
      body: RefreshIndicator(
        onRefresh: _fetchUserProfile,
        child: ListView(
          children: [
            // --- Profile Header Section ---
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 16.0,
                vertical: 12.0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      GestureDetector(
                        onTap: () {
                          final profileUrl = _userData!['profile_url'];
                          if (profileUrl != null && profileUrl.isNotEmpty) {
                            showDialog(
                              context: context,
                              builder: (context) => Dialog(
                                backgroundColor: Colors.transparent,
                                insetPadding: const EdgeInsets.all(16),
                                child: GestureDetector(
                                  onTap: () => Navigator.pop(context),
                                  child: InteractiveViewer(
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(16),
                                      child: Image.network(
                                        profileUrl,
                                        fit: BoxFit.contain,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }
                        },
                        child: CircleAvatar(
                          radius: 40,
                          backgroundColor: AppColors.surface,
                          backgroundImage:
                              profileUrl.isNotEmpty
                                  ? NetworkImage(profileUrl)
                                  : null,
                          child:
                              profileUrl.isEmpty
                                  ? Text(
                                    displayName[0].toUpperCase(),
                                    style: const TextStyle(
                                      color: AppColors.textPrimary,
                                      fontSize: 32,
                                    ),
                                  )
                                  : null,
                        ),
                      ),
                      _buildStatColumn('Posts', _postCount),
                      GestureDetector(
                        onTap: _showFollowersList,
                        child: _buildStatColumn('Followers', _followerCount),
                      ),
                      GestureDetector(
                        onTap: _showFollowingList,
                        child: _buildStatColumn('Following', _followingCount),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    displayName,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  if (bio.isNotEmpty)
                    Text(
                      bio,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 14,
                      ),
                    ),
                  const SizedBox(height: 16),
                  if (isCurrentUserProfile)
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder:
                                  (context) =>
                                      ProfileDetailsPage(userId: widget.userId),
                            ),
                          );
                        },
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(
                            color: AppColors.textSecondary,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 8),
                        ),
                        child: const Text(
                          'Edit Profile',
                          style: TextStyle(color: AppColors.textPrimary),
                        ),
                      ),
                    )
                  else
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _toggleFollow,
                            style: OutlinedButton.styleFrom(
                              backgroundColor:
                                  _isFollowing
                                      ? AppColors.surface
                                      : AppColors.primary,
                              side: BorderSide(
                                color:
                                    _isFollowing
                                        ? AppColors.textSecondary
                                        : AppColors.primary,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 8),
                            ),
                            child: Text(
                              _isFollowing ? 'Following' : 'Follow',
                              style: TextStyle(
                                color:
                                    _isFollowing
                                        ? AppColors.textPrimary
                                        : Colors.white,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _messageUser,
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(
                                color: AppColors.textSecondary,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 8),
                            ),
                            child: const Text(
                              'Message',
                              style: TextStyle(color: AppColors.textPrimary),
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const Divider(color: AppColors.surface, thickness: 0.5),

            // --- TabBar and TabBarView Section ---
            Padding(
              padding: const EdgeInsets.only(top: 8.0),
              child: TabBar(
                controller: _tabController,
                indicatorColor: AppColors.secondary,
                labelColor: AppColors.primary,
                unselectedLabelColor: AppColors.textSecondary,
                tabs: const [
                  Tab(icon: Icon(Icons.grid_on)), // Posts
                  Tab(icon: Icon(Icons.video_collection)), // Flows
                ],
              ),
            ),
            SizedBox(
              height: MediaQuery.of(context).size.height * 0.7,
              child: TabBarView(
                controller: _tabController,
                children: [_buildPostsGrid(), _buildFlowsGrid()],
              ),
            ),
          ],
        ),
      ));
  }

  Widget _buildStatColumn(String label, int count) {
    return Column(
      children: [
        Text(
          count.toString(),
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        Text(
          label,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
        ),
      ],
    );
  }

  Widget _buildPostsGrid() {
    if (_userVibes.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 32),
          child: Text(
            'No posts yet.',
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ),
      );
    }
    return GridView.builder(
      physics: const NeverScrollableScrollPhysics(),
      shrinkWrap: true,
      itemCount: _userVibes.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 2,
        mainAxisSpacing: 2,
      ),
      itemBuilder: (context, index) {
        final post = _userVibes[index];
        final String imageUrl = post['photo_url'] ?? '';
        return GestureDetector(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder:
                    (context) => PostViewerPage(
                      posts:
                          _userVibes, // Pass the full list for vertical scroll
                      initialIndex: index, // Pass the tapped index
                      userData: _userData!,
                    ),
              ),
            );
          },
          child:
              imageUrl.isNotEmpty
                  ? Image.network(imageUrl, fit: BoxFit.cover)
                  : Container(
                    color: AppColors.surface.withOpacity(0.5),
                    child: const Icon(
                      Icons.image,
                      color: AppColors.textSecondary,
                    ),
                  ),
        );
      },
    );
  }

  Widget _buildFlowsGrid() {
    if (_userFlows.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 32),
          child: Text(
            'No flows yet.',
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ),
      );
    }
    return GridView.builder(
      physics: const NeverScrollableScrollPhysics(),
      shrinkWrap: true,
      itemCount: _userFlows.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 2,
        mainAxisSpacing: 2,
      ),
      itemBuilder: (context, index) {
        final flow = _userFlows[index];
        final int views = flow['views_count'] ?? 0;
        final String? thumbnailUrl = flow['thumbnail_url'];
        Widget imageWidget;
        if (thumbnailUrl != null && thumbnailUrl.isNotEmpty) {
          if (thumbnailUrl.startsWith('http')) {
            imageWidget = Image.network(thumbnailUrl, fit: BoxFit.cover);
          } else {
            imageWidget = Image.file(File(thumbnailUrl), fit: BoxFit.cover);
          }
        } else {
          imageWidget = Container(
            color: AppColors.surface.withOpacity(0.5),
            child: const Icon(
              Icons.play_circle_fill,
              color: AppColors.secondary,
              size: 40,
            ),
          );
        }
        return GestureDetector(
          onTap: () {
            final flows = _userFlows;
            final initialIndex = flows.indexWhere((f) => f['id'] == flow['id']);
            Navigator.push(
              context,
              MaterialPageRoute(
                builder:
                    (context) => FlowDetailPage(
                      flow: flow,
                      userData: _userData!,
                      allFlows: flows,
                      initialIndex: initialIndex,
                    ),
              ),
            );
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              imageWidget,
              // Play icon overlay (top right)
              const Positioned(
                top: 6,
                right: 6,
                child: Icon(
                  Icons.play_circle_outline,
                  color: Colors.white,
                  size: 22,
                ),
              ),
              // Views overlay (bottom left)
              Positioned(
                left: 6,
                bottom: 6,
                child: Row(
                  children: [
                    const Icon(
                      Icons.remove_red_eye,
                      size: 18,
                      color: Colors.white,
                    ),
                    const SizedBox(width: 2),
                    Text(
                      '$views',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        shadows: [Shadow(blurRadius: 2, color: Colors.black)],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class FlowDetailPage extends StatefulWidget {
  final Map<String, dynamic> flow;
  final Map<String, dynamic> userData;
  final List<Map<String, dynamic>>? allFlows;
  final int? initialIndex;

  const FlowDetailPage({
    super.key,
    required this.flow,
    required this.userData,
    this.allFlows,
    this.initialIndex,
  });

  @override
  State<FlowDetailPage> createState() => _FlowDetailPageState();
}

class _FlowDetailPageState extends State<FlowDetailPage> {
  PageController? _pageController;
  int _currentIndex = 0;
  VideoPlayerController? _controller;
  bool _isInitialized = false;
  int _likeCount = 0;
  bool _isLiked = false;
  List<Map<String, dynamic>> _comments = [];
  final TextEditingController _commentController = TextEditingController();
  bool _isFollowing = false;

  List<Map<String, dynamic>> get _flows => widget.allFlows ?? [widget.flow];

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex ?? 0;
    _pageController = PageController(initialPage: _currentIndex);
    _initVideo(_flows[_currentIndex]);
    _fetchLikesAndComments(_flows[_currentIndex]);
    _checkFollowStatus();
  }

  void _initVideo(Map<String, dynamic> flow) {
    _controller?.dispose();
    _isInitialized = false;
    if (flow['video_url'] != null && flow['video_url'].toString().isNotEmpty) {
      _controller = VideoPlayerController.network(flow['video_url'])
        ..initialize().then((_) {
          setState(() {
            _isInitialized = true;
            _controller!.play(); // Autoplay on open
          });
        });
    }
  }

  Future<void> _fetchLikesAndComments(Map<String, dynamic> flow) async {
    final supabase = Supabase.instance.client;
    final flowId = flow['id'];
    final userId = supabase.auth.currentUser?.id;

    // Likes
    final likesRes = await supabase
        .from('flow_likes')
        .select('user_id')
        .eq('flow_id', flowId);
    setState(() {
      _likeCount = likesRes.length;
      _isLiked = likesRes.any((like) => like['user_id'] == userId);
    });

    // Comments (use 'content' instead of 'comment')
    final commentsRes = await supabase
        .from('flow_comments')
        .select(
          'id, user_id, content, created_at, users (display_name, getintouch_id, profile_url)',
        )
        .eq('flow_id', flowId)
        .order('created_at', ascending: true);
    setState(() {
      _comments =
          (commentsRes as List<dynamic>)
              .map((e) => e as Map<String, dynamic>)
              .toList();
    });
  }

  Future<void> _toggleLike(Map<String, dynamic> flow) async {
    final supabase = Supabase.instance.client;
    final flowId = flow['id'];
    final userId = supabase.auth.currentUser?.id;
    if (userId == null) return;

    if (_isLiked) {
      await supabase
          .from('flow_likes')
          .delete()
          .eq('flow_id', flowId)
          .eq('user_id', userId);
    } else {
      await supabase.from('flow_likes').insert({
        'flow_id': flowId,
        'user_id': userId,
      });
    }
    await _fetchLikesAndComments(flow);
  }

  Future<void> _addComment(Map<String, dynamic> flow) async {
    final supabase = Supabase.instance.client;
    final flowId = flow['id'];
    final userId = supabase.auth.currentUser?.id;
    final comment = _commentController.text.trim();
    if (userId == null || comment.isEmpty) return;

    await supabase.from('flow_comments').insert({
      'flow_id': flowId,
      'user_id': userId,
      'content': comment, // Use 'content' column
    });
    _commentController.clear();
    await _fetchLikesAndComments(flow);
  }

  Future<void> _checkFollowStatus() async {
    final supabase = Supabase.instance.client;
    final currentUserId = supabase.auth.currentUser?.id;
    final profileUserId = widget.userData['id'];
    if (currentUserId == null || profileUserId == null) return;
    final response = await supabase
        .from('follows')
        .select('id')
        .eq('follower_user_id', currentUserId)
        .eq('followed_user_id', profileUserId)
        .limit(1);
    setState(() {
      _isFollowing = response.isNotEmpty;
    });
  }

  Future<void> _toggleFollow() async {
    final supabase = Supabase.instance.client;
    final currentUserId = supabase.auth.currentUser?.id;
    final profileUserId = widget.userData['id'];
    if (currentUserId == null || profileUserId == null) return;

    if (_isFollowing) {
      await supabase
          .from('follows')
          .delete()
          .eq('follower_user_id', currentUserId)
          .eq('followed_user_id', profileUserId);
    } else {
      await supabase.from('follows').insert({
        'follower_user_id': currentUserId,
        'followed_user_id': profileUserId,
      });
    }
    await _checkFollowStatus();
  }

  @override
  void dispose() {
    _controller?.dispose();
    _commentController.dispose();
    _pageController?.dispose();
    super.dispose();
  }

  void _onPageChanged(int index) {
    setState(() {
      _currentIndex = index;
      _initVideo(_flows[_currentIndex]);
      _fetchLikesAndComments(_flows[_currentIndex]);
      _checkFollowStatus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final flow = _flows[_currentIndex];
    final user = widget.userData;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // Video player (full screen, vertical scroll)
          PageView.builder(
            scrollDirection: Axis.vertical,
            controller: _pageController,
            itemCount: _flows.length,
            onPageChanged: _onPageChanged,
            itemBuilder: (context, idx) {
              final flow = _flows[idx];
              return _controller != null && _isInitialized
                  ? GestureDetector(
                    onTap: () {
                      setState(() {
                        _controller!.value.isPlaying
                            ? _controller!.pause()
                            : _controller!.play();
                      });
                    },
                    child: SizedBox.expand(child: VideoPlayer(_controller!)),
                  )
                  : Container(color: Colors.black12);
            },
          ),
          // Gradient overlay for readability
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Colors.black.withOpacity(0.7), Colors.transparent],
                    stops: [0, 0.5],
                  ),
                ),
              ),
            ),
          ),
          // Bottom left: profile, caption, username
          Positioned(
            left: 16,
            bottom: 32,
            right: 100,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    GestureDetector(
                      onTap: () {
                        final profileUrl = user['profile_url'];
                        if (profileUrl != null && profileUrl.isNotEmpty) {
                          showDialog(
                            context: context,
                            builder: (context) => Dialog(
                              backgroundColor: Colors.transparent,
                              insetPadding: const EdgeInsets.all(16),
                              child: GestureDetector(
                                onTap: () => Navigator.pop(context),
                                child: InteractiveViewer(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(16),
                                    child: Image.network(
                                      profileUrl,
                                      fit: BoxFit.contain,
                                    ),
                                  ),
                                ),
                              ),
                            ));
                        }
                      },
                      child: CircleAvatar(
                        radius: 20,
                        backgroundImage:
                            user['profile_url'] != null &&
                                    user['profile_url'] != ''
                                ? NetworkImage(user['profile_url'])
                                : null,
                        child:
                            (user['profile_url'] == null ||
                                    user['profile_url'] == '')
                                ? Text(
                                  (user['getintouch_id'] ?? 'U')[0]
                                      .toUpperCase(),
                                  style: const TextStyle(color: Colors.white),
                                )
                                : null,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      user['getintouch_id'] ?? user['display_name'] ?? 'User',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (Supabase.instance.client.auth.currentUser?.id !=
                        user['id'])
                      OutlinedButton(
                        onPressed: _isFollowing ? null : _toggleFollow,
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: Colors.white),
                          foregroundColor: Colors.white,
                        ),
                        child: Text(_isFollowing ? 'Following' : 'Follow'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  flow['caption'] ?? '',
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          // Right side: actions
          Positioned(
            right: 16,
            bottom: 80,
            child: Column(
              children: [
                IconButton(
                  icon: Icon(
                    _isLiked ? Icons.favorite : Icons.favorite_border,
                    color: _isLiked ? Colors.red : Colors.white,
                    size: 32,
                  ),
                  onPressed: () => _toggleLike(flow),
                ),
                Text(
                  '$_likeCount',
                  style: const TextStyle(color: Colors.white),
                ),
                const SizedBox(height: 16),
                IconButton(
                  icon: const Icon(
                    Icons.comment,
                    color: Colors.white,
                    size: 32,
                  ),
                  onPressed: () {
                    showModalBottomSheet(
                      context: context,
                      isScrollControlled: true,
                      backgroundColor: Colors.black87,
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(16),
                        ),
                      ),
                      builder: (context) {
                        return Padding(
                          padding: MediaQuery.of(context).viewInsets,
                          child: SizedBox(
                            height: MediaQuery.of(context).size.height * 0.6,
                            child: Column(
                              children: [
                                const SizedBox(height: 12),
                                Container(
                                  width: 40,
                                  height: 4,
                                  decoration: BoxDecoration(
                                    color: Colors.white24,
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Expanded(
                                  child:
                                      _comments.isEmpty
                                          ? const Center(
                                            child: Text(
                                              'No comments yet.',
                                              style: TextStyle(
                                                color: Colors.white54,
                                              ),
                                            ),
                                          )
                                          : ListView.builder(
                                            itemCount: _comments.length,
                                            itemBuilder: (context, idx) {
                                              final c = _comments[idx];
                                              final u = c['users'] ?? {};
                                              return ListTile(
                                                leading: CircleAvatar(
                                                  backgroundImage:
                                                      u['profile_url'] !=
                                                                  null &&
                                                              u['profile_url'] !=
                                                                  ''
                                                          ? NetworkImage(
                                                            u['profile_url'],
                                                          )
                                                          : null,
                                                  child:
                                                      (u['profile_url'] ==
                                                                  null ||
                                                              u['profile_url'] ==
                                                                  '')
                                                          ? Text(
                                                            (u['getintouch_id'] ??
                                                                    'U')[0]
                                                                .toUpperCase(),
                                                            style:
                                                                const TextStyle(
                                                                  color:
                                                                      Colors
                                                                          .white,
                                                                ),
                                                          )
                                                          : null,
                                                ),
                                                title: Text(
                                                  u['getintouch_id'] ??
                                                      u['display_name'] ??
                                                      'User',
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                                ),
                                                subtitle: Text(
                                                  c['content'] ?? '',
                                                  style: const TextStyle(
                                                    color: Colors.white70,
                                                  ),
                                                ),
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
                                          controller: _commentController,
                                          style: const TextStyle(
                                            color: Colors.white,
                                          ),
                                          decoration: InputDecoration(
                                            hintText: 'Add a comment...',
                                            hintStyle: const TextStyle(
                                              color: Colors.white54,
                                            ),
                                            filled: true,
                                            fillColor: Colors.white12,
                                            border: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(24),
                                              borderSide: BorderSide.none,
                                            ),
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                                  horizontal: 16,
                                                  vertical: 0,
                                                ),
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.send,
                                          color: Colors.white,
                                        ),
                                        onPressed: () async {
                                          await _addComment(flow);
                                          Navigator.pop(context);
                                        },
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
                ),
                Text(
                  '${_comments.length}',
                  style: const TextStyle(color: Colors.white),
                ),
              ],
            ),
          ),
          // Top: AppBar overlay
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: AppBar(
              backgroundColor: Colors.transparent,
              elevation: 0,
              title: const Text('Flows', style: TextStyle(color: Colors.white)),
              iconTheme: const IconThemeData(color: Colors.white),
              actions: [
                if (Supabase.instance.client.auth.currentUser?.id ==
                    flow['user_id'])
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_vert, color: Colors.white),
                    onSelected: (value) async {
                      if (value == 'delete') {
                        // Delete flow logic
                        await Supabase.instance.client
                            .from('flows')
                            .delete()
                            .eq('id', flow['id']);
                        if (mounted) {
                          Navigator.pop(
                            context,
                          ); // Close detail page after delete
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Flow deleted')),
                          );
                        }
                      }
                    },
                    itemBuilder:
                        (context) => [
                          const PopupMenuItem(
                            value: 'delete',
                            child: Text('Delete'),
                          ),
                        ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class PostViewerPage extends StatefulWidget {
  final List<Map<String, dynamic>> posts;
  final int initialIndex;
  final Map<String, dynamic> userData;

  const PostViewerPage({
    super.key,
    required this.posts,
    required this.initialIndex,
    required this.userData,
  });

  @override
  State<PostViewerPage> createState() => _PostViewerPageState();
}

class _PostViewerPageState extends State<PostViewerPage> {
  late ScrollController _scrollController;
  late int _initialIndex;
  final Map<String, int> _likesCount = {};
  final Map<String, bool> _isLiked = {};
  final Map<String, int> _commentsCount = {};

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    _initialIndex = widget.initialIndex;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToInitial();
      _fetchAllLikesAndComments();
    });
  }

  void _scrollToInitial() {
    if (_initialIndex > 0) {
      _scrollController.jumpTo(_initialIndex * 500); // Approximate height
    }
  }

  Future<void> _fetchAllLikesAndComments() async {
    for (var post in widget.posts) {
      await _fetchLikes(post['id']);
      await _fetchCommentsCount(post['id']);
    }
  }

  Future<void> _fetchLikes(String postId) async {
    final supabase = Supabase.instance.client;
    final userId = supabase.auth.currentUser?.id;
    final likesRes = await supabase
        .from('post_likes')
        .select('user_id')
        .eq('post_id', postId);

    setState(() {
      _likesCount[postId] = likesRes.length;
      _isLiked[postId] = likesRes.any((like) => like['user_id'] == userId);
    });
  }

  Future<void> _fetchCommentsCount(String postId) async {
    final supabase = Supabase.instance.client;
    final commentsRes = await supabase
        .from('post_comments')
        .select('id')
        .eq('post_id', postId);

    setState(() {
      _commentsCount[postId] = commentsRes.length;
    });
  }

  Future<void> _toggleLike(String postId) async {
    final supabase = Supabase.instance.client;
    final userId = supabase.auth.currentUser?.id;
    if (userId == null) return;

    if (_isLiked[postId] == true) {
      await supabase
          .from('post_likes')
          .delete()
          .eq('post_id', postId)
          .eq('user_id', userId);
    } else {
      await supabase.from('post_likes').insert({
        'post_id': postId,
        'user_id': userId,
      });
    }
    await _fetchLikes(postId);
  }

  void _showCommentsSheet(BuildContext context, String postId) async {
    final supabase = Supabase.instance.client;
    final userId = supabase.auth.currentUser?.id;
    final TextEditingController commentController = TextEditingController();

    Future<List<Map<String, dynamic>>> fetchComments() async {
      final res = await supabase
          .from('post_comments')
          .select(
            'id, user_id, content, created_at, users (display_name, getintouch_id, profile_url)',
          )
          .eq('post_id', postId)
          .order('created_at', ascending: true);
      return (res as List).cast<Map<String, dynamic>>();
    }

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) {
        return Padding(
          padding: MediaQuery.of(context).viewInsets,
          child: SizedBox(
            height: MediaQuery.of(context).size.height * 0.6,
            child: Column(
              children: [
                const SizedBox(height: 12),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey[300],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: FutureBuilder<List<Map<String, dynamic>>>(
                    future: fetchComments(),
                    builder: (context, snapshot) {
                      if (!snapshot.hasData) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      final comments = snapshot.data!;
                      if (comments.isEmpty) {
                        return const Center(
                          child: Text(
                            'No comments yet.',
                            style: TextStyle(color: Colors.grey),
                          ),
                        );
                      }
                      return ListView.builder(
                        itemCount: comments.length,
                        itemBuilder: (context, idx) {
                          final c = comments[idx];
                          final u = c['users'] ?? {};
                          return ListTile(
                            leading: CircleAvatar(
                              backgroundImage:
                                  u['profile_url'] != null &&
                                          u['profile_url'] != ''
                                      ? NetworkImage(u['profile_url'])
                                      : null,
                              child:
                                  (u['profile_url'] == null ||
                                          u['profile_url'] == '')
                                      ? Text(
                                        (u['getintouch_id'] ?? 'U')[0]
                                            .toUpperCase(),
                                        style: const TextStyle(
                                          color: Colors.black,
                                        ),
                                      )
                                      : null,
                            ),
                            title: Text(
                              u['getintouch_id'] ?? u['display_name'] ?? 'User',
                              style: const TextStyle(
                                color: Colors.black,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            subtitle: Text(
                              c['content'] ?? '',
                              style: const TextStyle(color: Colors.black87),
                            ),
                          );
                        },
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
                          controller: commentController,
                          style: const TextStyle(color: Colors.black),
                          decoration: InputDecoration(
                            hintText: 'Add a comment...',
                            hintStyle: const TextStyle(color: Colors.grey),
                            filled: true,
                            fillColor: Colors.grey[100],
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide: BorderSide.none,
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 0,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.send, color: Colors.blue),
                        onPressed: () async {
                          final comment = commentController.text.trim();
                          if (userId != null && comment.isNotEmpty) {
                            await supabase.from('post_comments').insert({
                              'post_id': postId,
                              'user_id': userId,
                              'content': comment,
                            });
                            commentController.clear();
                            setState(() {});
                            Navigator.pop(context);
                            _showCommentsSheet(context, postId);
                            await _fetchCommentsCount(postId);
                          }
                        },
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
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.userData;
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 1,
        leading: BackButton(color: Colors.black),
        title: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundImage:
                  user['profile_url'] != null && user['profile_url'] != ''
                      ? NetworkImage(user['profile_url'])
                      : null,
              child:
                  (user['profile_url'] == null || user['profile_url'] == '')
                      ? Text(
                        (user['getintouch_id'] ?? 'U')[0].toUpperCase(),
                        style: const TextStyle(color: Colors.black),
                      )
                      : null,
            ),
            const SizedBox(width: 8),
            Text(
              user['getintouch_id'] ?? user['display_name'] ?? 'User',
              style: const TextStyle(
                color: Colors.black,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.more_vert, color: Colors.black),
            onPressed: () {},
          ),
        ],
      ),
      body: ListView.builder(
        controller: _scrollController,
        itemCount: widget.posts.length,
        itemBuilder: (context, idx) {
          final post = widget.posts[idx];
          final String postId = post['id'].toString();
          final String imageUrl = post['photo_url'] ?? '';
          final String caption = post['caption'] ?? '';
          final int views = post['views_count'] ?? 0;
          final String createdAt = post['created_at'] ?? '';

          return Card(
            margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 0),
            elevation: 0,
            color: Colors.white,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header
                ListTile(
                  leading: GestureDetector(
                    onTap: () {
                      final profileUrl = user['profile_url'];
                      if (profileUrl != null && profileUrl.isNotEmpty) {
                        showDialog(
                          context: context,
                          builder: (context) => Dialog(
                            backgroundColor: Colors.transparent,
                            insetPadding: const EdgeInsets.all(16),
                            child: GestureDetector(
                              onTap: () => Navigator.pop(context),
                              child: InteractiveViewer(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(16),
                                  child: Image.network(
                                    profileUrl,
                                    fit: BoxFit.contain,
                                  ),
                                ),
                              ),
                            ),
                          ));
                      }
                    },
                    child: CircleAvatar(
                      backgroundImage:
                          user['profile_url'] != null && user['profile_url'] != ''
                              ? NetworkImage(user['profile_url'])
                              : null,
                      child:
                          (user['profile_url'] == null || user['profile_url'] == '')
                              ? Text(
                                (user['getintouch_id'] ?? 'U')[0].toUpperCase(),
                                style: const TextStyle(color: Colors.black),
                              )
                              : null,
                    ),
                  ),
                  title: Row(
                    children: [
                      Text(
                        user['getintouch_id'] ?? user['display_name'] ?? 'User',
                        style: const TextStyle(
                          color: Colors.black,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      // No time here
                    ],
                  ),
                  trailing:
                      (Supabase.instance.client.auth.currentUser?.id ==
                              post['user_id'])
                          ? PopupMenuButton<String>(
                            icon: const Icon(
                              Icons.more_vert,
                              color: Colors.black,
                            ),
                            onSelected: (value) async {
                              if (value == 'delete') {
                                // Delete post logic
                                await Supabase.instance.client
                                    .from('posts')
                                    .delete()
                                    .eq('id', postId);
                                setState(() {
                                  widget.posts.removeAt(idx);
                                });
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Post deleted')),
                                );
                              }
                            },
                            itemBuilder:
                                (context) => [
                                  const PopupMenuItem(
                                    value: 'delete',
                                    child: Text('Delete'),
                                  ),
                                ],
                          )
                          : null,
                ),
                // Image
                if (imageUrl.isNotEmpty)
                  AspectRatio(
                    aspectRatio: 1,
                    child: Image.network(
                      imageUrl,
                      fit: BoxFit.cover,
                      width: double.infinity,
                    ),
                  ),
                // Actions
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: Icon(
                          _isLiked[postId] == true
                              ? Icons.favorite
                              : Icons.favorite_border,
                          color:
                              _isLiked[postId] == true
                                  ? Colors.red
                                  : Colors.black,
                        ),
                        onPressed: () => _toggleLike(postId),
                      ),
                      Text(
                        '${_likesCount[postId] ?? 0}',
                        style: const TextStyle(color: Colors.black),
                      ),
                      const SizedBox(width: 16),
                      IconButton(
                        icon: const Icon(Icons.comment, color: Colors.black),
                        onPressed: () => _showCommentsSheet(context, postId),
                      ),
                      Text(
                        '${_commentsCount[postId] ?? 0}',
                        style: const TextStyle(color: Colors.black),
                      ),
                      const Spacer(),
                      Icon(Icons.remove_red_eye, color: Colors.grey, size: 20),
                      const SizedBox(width: 2),
                      Text(
                        '$views',
                        style: const TextStyle(
                          color: Colors.grey,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                ),
                // Caption
                if (caption.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    child: Text(
                      caption,
                      style: const TextStyle(color: Colors.black, fontSize: 15),
                    ),
                  ),
                // Timeframe
                if (createdAt.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 16.0, bottom: 4),
                    child: Text(
                      DateTime.tryParse(createdAt) != null
                          ? timeAgo(DateTime.parse(createdAt))
                          : createdAt,
                      style: const TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          );
        },
      ),
    );
  }
}

// Add this helper function anywhere in your file (outside the widget class)
String timeAgo(DateTime date) {
  final now = DateTime.now();
  final diff = now.difference(date);

  if (diff.inSeconds < 60) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  if (diff.inDays < 30) return '${(diff.inDays / 7).floor()}w ago';
  if (diff.inDays < 365) return '${(diff.inDays / 30).floor()}mo ago';
  return '${(diff.inDays / 365).floor()}y ago';
}
