import 'package:flutter/material.dart';
import 'package:getintouch/user_profile.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player/video_player.dart';

class GlobalFlowsPage extends StatefulWidget {
  final int? initialIndex;
  const GlobalFlowsPage({super.key, this.initialIndex});

  @override
  State<GlobalFlowsPage> createState() => _GlobalFlowsPageState();
}

class _GlobalFlowsPageState extends State<GlobalFlowsPage> {
  final supabase = Supabase.instance.client;
  List<Map<String, dynamic>> _flows = [];
  int _currentIndex = 0;
  VideoPlayerController? _controller;
  bool _isInitialized = false;
  bool _isLoading = true;
  int _likeCount = 0;
  bool _isLiked = false;
  List<Map<String, dynamic>> _comments = [];
  final TextEditingController _commentController = TextEditingController();
  bool _isFollowing = false;
  PageController? _pageController;

  @override
  void initState() {
    super.initState();
    _fetchAllFlows();
  }

  Future<void> _fetchAllFlows() async {
    setState(() => _isLoading = true);
    final flowsRes = await supabase
        .from('flows')
        .select('*, users(id, getintouch_id, display_name, profile_url)')
        .order('created_at', ascending: false);

    _flows =
        (flowsRes as List<dynamic>)
            .map((e) => e as Map<String, dynamic>)
            .toList();
    _currentIndex = widget.initialIndex ?? 0;
    _pageController = PageController(initialPage: _currentIndex);

    if (_flows.isNotEmpty) {
      _initVideo(_flows[_currentIndex]);
      _fetchLikesAndComments(_flows[_currentIndex]);
      _checkFollowStatus(_flows[_currentIndex]);
    }
    setState(() => _isLoading = false);
  }

  void _initVideo(Map<String, dynamic> flow) {
    _controller?.dispose();
    _isInitialized = false;
    if (flow['video_url'] != null && flow['video_url'].toString().isNotEmpty) {
      _controller = VideoPlayerController.network(flow['video_url'])
        ..initialize().then((_) {
          setState(() {
            _isInitialized = true;
            _controller!.play();
          });
        });
    }
  }

  Future<void> _fetchLikesAndComments(Map<String, dynamic> flow) async {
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

    // Comments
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
    final flowId = flow['id'];
    final userId = supabase.auth.currentUser?.id;
    final comment = _commentController.text.trim();
    if (userId == null || comment.isEmpty) return;

    await supabase.from('flow_comments').insert({
      'flow_id': flowId,
      'user_id': userId,
      'content': comment,
    });
    _commentController.clear();
    await _fetchLikesAndComments(flow);
  }

  Future<void> _checkFollowStatus(Map<String, dynamic> flow) async {
    final currentUserId = supabase.auth.currentUser?.id;
    final profileUserId = flow['user_id'];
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

  Future<void> _toggleFollow(Map<String, dynamic> flow) async {
    final currentUserId = supabase.auth.currentUser?.id;
    final profileUserId = flow['user_id'];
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
    await _checkFollowStatus(flow);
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
      _checkFollowStatus(_flows[_currentIndex]);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(child: CircularProgressIndicator(color: Colors.white)),
      );
    }
    if (_flows.isEmpty) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Text('No flows yet.', style: TextStyle(color: Colors.white)),
        ),
      );
    }
    final flow = _flows[_currentIndex];
    final user = flow['users'] ?? {};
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
          // Bottom left: profile, caption, username, follow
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
                        final userId = user['id'];
                        if (userId != null) {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder:
                                  (context) => UserProfilePage(userId: userId),
                            ),
                          );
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
                    GestureDetector(
                      onTap: () {
                        final userId = user['id'];
                        if (userId != null) {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder:
                                  (context) => UserProfilePage(userId: userId),
                            ),
                          );
                        }
                      },
                      child: Text(
                        user['getintouch_id'] ?? user['display_name'] ?? 'User',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (Supabase.instance.client.auth.currentUser?.id !=
                        flow['user_id'])
                      OutlinedButton(
                        onPressed:
                            _isFollowing ? null : () => _toggleFollow(flow),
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
                        await Supabase.instance.client
                            .from('flows')
                            .delete()
                            .eq('id', flow['id']);
                        if (mounted) {
                          Navigator.pop(context);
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
