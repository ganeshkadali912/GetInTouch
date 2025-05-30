// lib/user_profile.dart
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// Still needed for PostgrestResponse if you plan to use it for data.
import 'package:getintouch/main.dart'; // For AppColors
// For firstWhereOrNull, if needed for vibes
import 'package:getintouch/chat_page.dart'; // Import your chat page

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
  int _postCount = 0; // Number of vibes
  int _followerCount = 0;
  int _followingCount = 0;
  bool _isFollowing = false; // State for follow status

  List<Map<String, dynamic>> _userVibes = []; // Their past vibes

  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
    ); // For grid, reels, tagged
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

      // Fetch user's "posts" (vibes)
      final vibesRes = await supabase
          .from('vibes')
          .select('id, content, created_at, expires_at, user_id')
          .eq('user_id', widget.userId)
          .order('created_at', ascending: false);
      _userVibes =
          (vibesRes as List<dynamic>?)
              ?.map((e) => e as Map<String, dynamic>)
              .toList() ??
          [];
      _postCount = _userVibes.length;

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
        .limit(1); // Only need to know if one exists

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
      _isLoading = true; // Show loading while toggling
    });

    try {
      if (_isFollowing) {
        // Unfollow
        await supabase
            .from('follows')
            .delete()
            .eq('follower_user_id', currentUserId)
            .eq('followed_user_id', widget.userId);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unfollowed ${_userData!['display_name']}')),
        );
      } else {
        // Follow
        await supabase.from('follows').insert({
          'follower_user_id': currentUserId,
          'followed_user_id': widget.userId,
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Following ${_userData!['display_name']}')),
        );
      }
      // Re-fetch everything to update counts and follow status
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
        _isLoading = false; // Stop loading on error
      });
    }
  }

  // Refined _messageUser method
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

      // 1. Try to find an existing direct chat between these two users
      // This query needs to join chat_participants to find chats that have exactly these two users
      final existingChatParticipants = await supabase
          .from('chat_participants')
          .select('chat_id')
          .inFilter('user_id', [currentUserId, widget.userId]);

      final chatsWithBothUsers =
          <String, int>{}; // Map chat_id to count of matching participants

      for (var participant in existingChatParticipants) {
        final currentChatId = participant['chat_id'] as String;
        chatsWithBothUsers[currentChatId] =
            (chatsWithBothUsers[currentChatId] ?? 0) + 1;
      }

      // Check if any chat has exactly two participants (these two users) and is not a group chat
      for (var entry in chatsWithBothUsers.entries) {
        if (entry.value == 2) {
          // Found a chat with both
          final chatDetails =
              await supabase
                  .from('chats')
                  .select('is_group')
                  .eq('id', entry.key)
                  .single();
          if (chatDetails['is_group'] == false) {
            // Ensure it's a direct chat
            chatId = entry.key;
            break;
          }
        }
      }

      if (chatId == null) {
        // No existing direct chat found, create a new one
        final newChatResponse =
            await supabase
                .from('chats')
                .insert({
                  'is_group': false, // Mark as a direct chat
                })
                .select('id')
                .single();

        chatId = newChatResponse['id'] as String;

        // Add participants to the new chat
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

  @override
  Widget build(BuildContext context) {
    // If the current user is viewing their own profile, display "Edit Profile" instead of "Follow/Message"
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
        actions: [
          IconButton(
            icon: const Icon(Icons.add_box_outlined, color: Colors.white),
            onPressed: () {
              // TODO: Add functionality like 'New Post' for their profile (if applicable)
            },
          ),
          IconButton(
            icon: const Icon(Icons.menu, color: Colors.white),
            onPressed: () {
              // TODO: Profile menu (settings, etc.)
            },
          ),
        ],
        iconTheme: const IconThemeData(
          color: Colors.white,
        ), // Back button color
      ),
      body: RefreshIndicator(
        onRefresh: _fetchUserProfile,
        child: ListView(
          children: [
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
                      CircleAvatar(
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
                      _buildStatColumn('Posts', _postCount),
                      _buildStatColumn('Followers', _followerCount),
                      _buildStatColumn('Following', _followingCount),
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
                  if (isCurrentUserProfile) // If viewing own profile, show "Edit Profile"
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: () {
                          // TODO: Navigate to ProfileDetailsPage for editing
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Navigate to Edit Profile page.'),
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
                  else // If viewing another user's profile, show Follow/Message/Options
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
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 44, // Small fixed width for the third button
                          child: OutlinedButton(
                            onPressed: () {
                              // TODO: More options (e.g., Report, Block)
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'More options for $displayName',
                                  ),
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
                              padding:
                                  EdgeInsets.zero, // Remove internal padding
                            ),
                            child: const Icon(
                              Icons.person_add_alt_1,
                              color: AppColors.textPrimary,
                              size: 20,
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            // Highlight Reels placeholder
            SizedBox(
              height: 100, // Fixed height for highlights
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: 4, // Example: 3 highlights + 1 "New"
                itemBuilder: (context, index) {
                  return Padding(
                    padding: EdgeInsets.only(left: index == 0 ? 16.0 : 8.0),
                    child: Column(
                      children: [
                        CircleAvatar(
                          radius: 30,
                          backgroundColor: AppColors.surface,
                          child:
                              index == 3
                                  ? const Icon(
                                    Icons.add,
                                    color: AppColors.textSecondary,
                                  )
                                  : const Text(
                                    '💡',
                                    style: TextStyle(fontSize: 24),
                                  ), // Placeholder for highlights
                        ),
                        const SizedBox(height: 4),
                        Text(
                          index == 3 ? 'New' : 'Highlight ${index + 1}',
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const Divider(color: AppColors.surface, thickness: 0.5),
            TabBar(
              controller: _tabController,
              indicatorColor: AppColors.textPrimary,
              labelColor: AppColors.textPrimary,
              unselectedLabelColor: AppColors.textSecondary,
              tabs: const [
                Tab(icon: Icon(Icons.grid_on)), // Posts grid
                Tab(icon: Icon(Icons.video_collection_outlined)), // Reels
                Tab(icon: Icon(Icons.person_pin_outlined)), // Tagged
              ],
            ),
            SizedBox(
              height:
                  MediaQuery.of(context).size.height *
                  0.5, // Adjust height as needed
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildPostsGrid(),
                  const Center(
                    child: Text(
                      'Reels content here',
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  ),
                  const Center(
                    child: Text(
                      'Tagged posts here',
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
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
        child: Text(
          'No vibes yet.',
          style: TextStyle(color: AppColors.textSecondary),
        ),
      );
    }
    return GridView.builder(
      physics:
          const NeverScrollableScrollPhysics(), // Important to allow parent ListView to scroll
      shrinkWrap: true, // Important to allow parent ListView to scroll
      itemCount: _userVibes.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 2,
        mainAxisSpacing: 2,
      ),
      itemBuilder: (context, index) {
        final vibe = _userVibes[index];
        final String content = vibe['content'] as String? ?? '';
        // In a real app, you might show an image thumbnail here.
        // For now, we'll show a colored box with text.
        return GestureDetector(
          onTap: () {
            // TODO: Navigate to a detailed vibe view
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text('Viewing vibe: "$content"')));
          },
          child: Container(
            color: AppColors.surface.withOpacity(
              0.5,
            ), // A darker surface for grid items
            child: Center(
              child: Text(
                content,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 12,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
