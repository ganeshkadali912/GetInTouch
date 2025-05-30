// lib/home.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:getintouch/main.dart'; // Assuming this handles initial routing to login
import 'package:getintouch/profile_details.dart';
import 'package:getintouch/vibe_creation_page.dart';
import 'package:getintouch/search.dart';
import 'package:getintouch/chat_page.dart';
import 'package:getintouch/settings_page.dart'; // New import for SettingsPage
import 'package:getintouch/about_us_page.dart'; // New import for AboutUsPage
import 'package:getintouch/create_group_page.dart'; // Import for CreateGroupPage
import 'dart:math';
import 'package:collection/collection.dart';
import 'main.dart';
import 'package:intl/intl.dart';
import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart'; // Added for image caching

final supabase = Supabase.instance.client;

const String _defaultProfileImageAsset = 'assets/default_profile_pic.png';

// Enum to define chat filtering options - MOVED HERE
enum ChatFilter { all, direct, groups }

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin {
  int _selectedTab = 0;
  bool _isLoadingInitialData = true;
  bool _isError = false;
  Map<String, dynamic>? currentUser;
  List<dynamic> vibes = [];
  Map<String, dynamic>? currentUserVibe;
  List<dynamic> chats =
      []; // This list will hold all fetched chats (direct and groups)
  List<dynamic> _streaks = [];
  int _totalUnreadMessages = 0;

  final List<StreamSubscription> _subscriptions = [];

  late TabController _tabController; // Controller for the new TabBar

  final List<String> _homeVibeHints = [
    'Share your vibe',
    'What\'s up?',
    'Current thoughts?',
    'Your daily update',
    'Write a quick quote',
    'How are you feeling?',
    'Something new?',
    'Any exciting news?',
    'Just chilling...',
    'Vibe check!',
  ];

  late String _currentHomeHintText;

  @override
  void initState() {
    super.initState();
    _currentHomeHintText =
        _homeVibeHints[Random().nextInt(_homeVibeHints.length)];

    // Initialize TabController for chat filtering
    _tabController = TabController(
      length: 3,
      vsync: this,
    ); // 3 tabs: All, Direct, Groups

    // Set system UI overlay style once in initState
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: AppColors.primary,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarColor: AppColors.primary,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isLoadingInitialData) {
      _fetchEverything();
    }
  }

  Future<void> _fetchEverything() async {
    _cancelSubscriptions(); // Cancel all previous subscriptions before setting up new ones

    setState(() {
      _isLoadingInitialData = true;
      _isError = false;
      _totalUnreadMessages = 0;
    });

    try {
      final userId = supabase.auth.currentUser?.id;
      if (userId == null) {
        throw Exception("User not logged in! Cannot fetch data.");
      }

      final List<dynamic> results = await Future.wait<dynamic>([
        supabase.from('users').select().eq('id', userId).single(),
        supabase
            .from('follows')
            .select('followed_user_id')
            .eq('follower_user_id', userId),
        supabase
            .from('streaks')
            .select('user1_id, user2_id, current_streak')
            .or('user1_id.eq.$userId,user2_id.eq.$userId'),
        supabase
            .from('chat_participants')
            .select('chat_id')
            .eq('user_id', userId),
      ]);

      currentUser = results[0] as Map<String, dynamic>;
      final followingRes = results[1] as List<dynamic>?;
      _streaks = results[2] as List<dynamic>? ?? [];
      final userChatParticipants = results[3] as List<dynamic>?;

      final followingIds =
          followingRes
              ?.map<String>((e) => e['followed_user_id'] as String)
              .toList() ??
          [];
      final targetIds = [...followingIds, userId];

      // Initial fetch for vibes using server-side filtering for expires_at
      final vibesRes = await supabase
          .from('vibes')
          .select(
            'id, content, created_at, expires_at, user_id, users!user_id(id, display_name, getintouch_id, profile_url)',
          )
          .inFilter('user_id', targetIds)
          .gt('expires_at', DateTime.now().toUtc().toIso8601String())
          .order('created_at', ascending: false);

      List<Map<String, dynamic>> fetchedVibes =
          (vibesRes as List<dynamic>?)
              ?.map((e) => e as Map<String, dynamic>)
              .toList() ??
          [];

      currentUserVibe = fetchedVibes.firstWhereOrNull(
        (vibe) => (vibe['user_id'] as String?) == userId,
      );

      vibes =
          fetchedVibes
              .where((vibe) => (vibe['user_id'] as String?) != userId)
              .toList();

      final List<String> chatIdsForCurrentUser =
          userChatParticipants?.map((p) => p['chat_id'] as String).toList() ??
          [];

      if (chatIdsForCurrentUser.isNotEmpty) {
        final chatsRes = await supabase
            .from('chats')
            .select(
              'id, is_group, group_name, group_photo, last_message_time, archived, '
              'chat_participants(user_id, users(id, display_name, getintouch_id, profile_url))',
            )
            .inFilter('id', chatIdsForCurrentUser)
            // Chats are already ordered by most recent message here
            .order('last_message_time', ascending: false);
        chats = chatsRes as List<dynamic>? ?? [];

        await _fetchMessagesAndCalculateUnread(chatIdsForCurrentUser, userId);
        _setupRealtimeMessagesListener(chatIdsForCurrentUser, userId);
      } else {
        chats = [];
        _totalUnreadMessages = 0;
      }

      setState(() {
        _isLoadingInitialData = false;
        _isError = false;
        _currentHomeHintText =
            _homeVibeHints[Random().nextInt(_homeVibeHints.length)];
      });
    } catch (e) {
      setState(() {
        _isLoadingInitialData = false;
        _isError = true;
        _currentHomeHintText =
            _homeVibeHints[Random().nextInt(_homeVibeHints.length)];
      });
    }
  }

  Future<void> _fetchMessagesAndCalculateUnread(
    List<String> chatIds,
    String currentUserId,
  ) async {
    int unreadSum = 0;

    final messagesRes = await supabase
        .from('messages')
        .select('chat_id, sender_id, seen_by, content, timestamp')
        .inFilter('chat_id', chatIds);

    final allFetchedMessages =
        (messagesRes as List<dynamic>? ?? [])
            .map((e) => e as Map<String, dynamic>)
            .toList();

    final Map<String, List<Map<String, dynamic>>> messagesByChat = {};
    for (var msg in allFetchedMessages) {
      final chatId = msg['chat_id'] as String;
      messagesByChat.putIfAbsent(chatId, () => []).add(msg);
    }

    List<dynamic> updatedChatsList = [];
    for (var chat in chats) {
      final String chatId = chat['id'] as String;
      final List<Map<String, dynamic>> messagesForChat =
          messagesByChat[chatId] ?? [];

      messagesForChat.sort(
        (a, b) =>
            (b['timestamp'] as String).compareTo(a['timestamp'] as String),
      );

      String lastMsgContent = '';
      String formattedLastMsgTime = '';
      int unreadCountForChat = 0;

      if (messagesForChat.isNotEmpty) {
        final lastMsg = messagesForChat.first;
        lastMsgContent = lastMsg['content'] as String? ?? '';
        try {
          final DateTime lastMessageDateTime = DateTime.parse(
            lastMsg['timestamp'] as String,
          );
          formattedLastMsgTime = DateFormat(
            'HH:mm',
          ).format(lastMessageDateTime.toLocal());
        } catch (_) {
          /* Error parsing handled silently */
        }

        final messagesNotSentByCurrentUser =
            messagesForChat
                .where((msg) => (msg['sender_id'] as String?) != currentUserId)
                .toList();

        unreadCountForChat =
            messagesNotSentByCurrentUser.where((msg) {
              final List<dynamic> seenBy =
                  msg['seen_by'] as List<dynamic>? ?? [];
              return !seenBy.contains(currentUserId);
            }).length;
        unreadSum += unreadCountForChat;
      }

      chat['last_message_content'] = lastMsgContent;
      chat['formatted_last_message_time'] = formattedLastMsgTime;
      chat['unread_count_for_chat'] = unreadCountForChat;
      updatedChatsList.add(chat);
    }

    setState(() {
      _totalUnreadMessages = unreadSum;
      chats = updatedChatsList;
    });
  }

  void _setupRealtimeMessagesListener(
    List<String> chatIds,
    String currentUserId,
  ) {
    // Note: _cancelSubscriptions is called at the start of _fetchEverything
    // This ensures old subscriptions are cleared before new ones are set up on refresh.
    final subscription = supabase
        .from('messages')
        .stream(primaryKey: ['id'])
        .inFilter('chat_id', chatIds)
        .listen(
          (_) {
            _fetchMessagesAndCalculateUnread(chatIds, currentUserId);
          },
          onError: (error) {
            debugPrint('Error in messages real-time stream: $error');
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Failed to update messages in real-time.'),
                ),
              );
            }
          },
        );
    _subscriptions.add(subscription);
  }

  void _cancelSubscriptions() {
    for (var subscription in _subscriptions) {
      subscription.cancel();
    }
    _subscriptions.clear();
  }

  @override
  void dispose() {
    _cancelSubscriptions();
    _tabController.dispose(); // Dispose the TabController
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Added PopScope here
      canPop: false, // Prevents popping
      onPopInvoked: (didPop) {
        if (didPop) {
          // If the system back gesture/button already popped, do nothing.
          // This typically happens if canPop is true.
          return;
        }
        // If canPop is false, this means the user tried to pop but we prevented it.
        // You can optionally show a snackbar or a dialog here if you want to notify the user.
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Back navigation is disabled on the home screen.'),
            duration: Duration(seconds: 2),
          ),
        );
        // Do nothing else, as we want to prevent going back.
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: _buildTopBar(),
        body:
            _isLoadingInitialData
                ? const Center(
                  child: CircularProgressIndicator(color: AppColors.secondary),
                )
                : _isError
                ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        "Failed to load data.",
                        style: TextStyle(color: AppColors.textPrimary),
                      ),
                      const SizedBox(height: 8),
                      ElevatedButton(
                        onPressed: _fetchEverything,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                        ),
                        child: const Text("Retry"),
                      ),
                    ],
                  ),
                )
                : RefreshIndicator(
                  onRefresh: _fetchEverything,
                  child:
                      _selectedTab == 0
                          ? Column(
                            // Use Column to stack Vibes, TabBar, and TabBarView
                            children: [
                              _buildVibesSection(),
                              const Divider(color: AppColors.accent, height: 2),
                              _buildChatFilterTabBar(), // New TabBar for filtering chats
                              Expanded(
                                // Expanded to fill remaining space
                                child: TabBarView(
                                  controller: _tabController,
                                  children: [
                                    _buildChatListSection(ChatFilter.all),
                                    _buildChatListSection(ChatFilter.direct),
                                    _buildChatListSection(ChatFilter.groups),
                                  ],
                                ),
                              ),
                            ],
                          )
                          : _getTabContent(_selectedTab),
                ),
        bottomNavigationBar: _buildBottomNavBar(),
      ),
    );
  }

  AppBar _buildTopBar() {
    final String profileUrl = currentUser?['profile_url'] as String? ?? '';

    return AppBar(
      backgroundColor: AppColors.primary,
      elevation: 0,
      automaticallyImplyLeading: false, // Ensure no default back button
      // Menu button moved to the leading position
      leading: PopupMenuButton<String>(
        icon: const Icon(Icons.menu, color: Colors.white), // Menu icon
        onSelected: (String result) async {
          if (result == 'create_group') {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const CreateGroupPage()),
            );
          } else if (result == 'settings') {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder:
                    (context) => SettingsPage(
                      currentUser: currentUser, // Pass current user data
                    ),
              ),
            ).then((_) => _fetchEverything()); // Refresh data on return
          } else if (result == 'about_us') {
            // New 'About Us' option
            Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const AboutUsPage()),
            );
          } else if (result == 'logout') {
            // Show confirmation dialog before logging out
            final bool? confirmLogout = await showDialog<bool>(
              context: context,
              builder: (BuildContext dialogContext) {
                return AlertDialog(
                  title: const Text('Confirm Logout'),
                  content: const Text('Are you sure you want to log out?'),
                  actions: <Widget>[
                    TextButton(
                      onPressed: () => Navigator.of(dialogContext).pop(false),
                      child: const Text('Cancel'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(dialogContext).pop(true),
                      child: const Text('Log Out'),
                    ),
                  ],
                );
              },
            );

            if (confirmLogout == true) {
              await supabase.auth.signOut();
              // Navigate back to the very first route (e.g., login/auth page)
              if (mounted) {
                Navigator.pushAndRemoveUntil(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const MyApp(),
                  ), // Assuming MainApp handles initial auth routing
                  (Route<dynamic> route) => false,
                );
              }
            }
          }
        },
        itemBuilder:
            (BuildContext context) => <PopupMenuEntry<String>>[
              const PopupMenuItem<String>(
                value: 'create_group',
                child: Text('Create Group'),
              ),
              const PopupMenuItem<String>(
                value: 'settings',
                child: Text('Settings'),
              ),
              const PopupMenuItem<String>(
                // New menu item
                value: 'about_us',
                child: Text('About Us'),
              ),
              const PopupMenuItem<String>(
                value: 'logout',
                child: Text('Log Out'),
              ),
            ],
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
        IconButton(
          icon: const Icon(Icons.favorite_border, color: Colors.white),
          onPressed: () {
            // Notifications/likes functionality
          },
        ),
        GestureDetector(
          onTap: () {
            if (currentUser != null) {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder:
                      (context) => ProfileDetailsPage(
                        userId: supabase.auth.currentUser!.id,
                        currentUser: currentUser!,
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

  Widget _buildVibesSection() {
    final String currentUserName =
        currentUser?['display_name'] as String? ?? 'You';
    final String currentUserProfileUrl =
        currentUser?['profile_url'] as String? ?? '';

    final int itemCount = vibes.length + 1;

    return Container(
      height: 140,
      color: AppColors.background,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        itemCount: itemCount,
        itemBuilder: (context, index) {
          if (index == 0) {
            final bool hasActiveVibe = currentUserVibe != null;
            final String vibeContent =
                hasActiveVibe
                    ? (currentUserVibe!['content'] as String? ?? '')
                    : _currentHomeHintText;

            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
              child: Column(
                children: [
                  GestureDetector(
                    onTap: () async {
                      final bool? vibeUpdated = await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder:
                              (context) => VibeCreationPage(
                                userId: supabase.auth.currentUser!.id,
                                initialVibe: currentUserVibe,
                              ),
                        ),
                      );
                      if (vibeUpdated == true) {
                        // Vibe was updated, trigger a refresh
                        _fetchEverything();
                      }
                    },
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          margin: const EdgeInsets.only(bottom: 4),
                          decoration: BoxDecoration(
                            color:
                                hasActiveVibe
                                    ? AppColors.primary.withOpacity(0.8)
                                    : AppColors.surface,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          constraints: const BoxConstraints(maxWidth: 70),
                          child: Text(
                            vibeContent,
                            style: TextStyle(
                              color:
                                  hasActiveVibe
                                      ? Colors.white
                                      : AppColors.textPrimary,
                              fontSize: 10,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                          ),
                        ),
                        Stack(
                          alignment: Alignment.center,
                          children: [
                            CircleAvatar(
                              radius: 24,
                              backgroundColor: AppColors.secondary,
                              backgroundImage:
                                  currentUserProfileUrl.isNotEmpty
                                      ? CachedNetworkImageProvider(
                                        currentUserProfileUrl,
                                      )
                                      : const AssetImage(
                                            _defaultProfileImageAsset,
                                          )
                                          as ImageProvider,
                            ),
                            if (!hasActiveVibe)
                              const Positioned(
                                bottom: 0,
                                right: 0,
                                child: Icon(
                                  Icons.add_circle,
                                  color: AppColors.primary,
                                  size: 20,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    currentUserName,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 12,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            );
          }
          final vibe = vibes[index - 1] as Map<String, dynamic>;
          final user = vibe['users'] as Map<String, dynamic>? ?? {};
          final displayName = user['display_name'] as String? ?? '';
          final profileUrl = user['profile_url'] as String? ?? '';
          final noteContent = vibe['content'] as String? ?? '';

          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            child: Column(
              children: [
                if (noteContent.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    margin: const EdgeInsets.only(bottom: 4),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    constraints: const BoxConstraints(maxWidth: 70),
                    child: Text(
                      noteContent,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 10,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                    ),
                  ),
                GestureDetector(
                  onTap: () {
                    if (user['id'] != null) {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder:
                              (context) => ProfileDetailsPage(
                                userId: user['id'] as String,
                                currentUser: currentUser!,
                              ),
                        ),
                      );
                    }
                  },
                  child: CircleAvatar(
                    radius: 24,
                    backgroundColor: AppColors.surface,
                    backgroundImage:
                        profileUrl.isNotEmpty
                            ? CachedNetworkImageProvider(profileUrl)
                            : const AssetImage(_defaultProfileImageAsset)
                                as ImageProvider,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  displayName,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 12,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildChatFilterTabBar() {
    return Container(
      color: AppColors.primary, // Background color for the TabBar
      child: TabBar(
        controller: _tabController,
        indicatorColor:
            AppColors.secondary, // Color of the selected tab indicator
        labelColor: Colors.white, // Color of the selected tab label
        unselectedLabelColor:
            AppColors.accent, // Color of unselected tab labels
        tabs: const [
          Tab(text: 'All'),
          Tab(text: 'Direct'),
          Tab(text: 'Groups'),
        ],
      ),
    );
  }

  Widget _buildChatListSection(ChatFilter filter) {
    final currentUserId = supabase.auth.currentUser!.id;

    List<dynamic> filteredChats = [];
    if (filter == ChatFilter.all) {
      filteredChats = chats;
    } else if (filter == ChatFilter.direct) {
      filteredChats =
          chats.where((chat) => !(chat['is_group'] as bool? ?? false)).toList();
    } else if (filter == ChatFilter.groups) {
      filteredChats =
          chats.where((chat) => (chat['is_group'] as bool? ?? false)).toList();
    }

    if (filteredChats.isEmpty && !_isLoadingInitialData) {
      String message = 'No chats yet! Start a conversation.';
      if (filter == ChatFilter.direct) {
        message = 'No direct messages yet.';
      } else if (filter == ChatFilter.groups) {
        message = 'No groups yet. Create one!';
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 64.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.forum, size: 48, color: AppColors.accent),
            SizedBox(height: 16),
            Text(message, style: TextStyle(color: AppColors.textSecondary)),
          ],
        ),
      );
    }
    return ListView.separated(
      shrinkWrap: true,
      // physics: const NeverScrollableScrollPhysics(), // Removed as it's now in a TabBarView
      itemCount: filteredChats.length,
      separatorBuilder:
          (_, __) => const Divider(
            color: AppColors.surface,
            indent: 18,
            endIndent: 18,
            height: 2,
          ),
      itemBuilder: (context, index) {
        final chat = filteredChats[index] as Map<String, dynamic>;
        final isGroup = chat['is_group'] as bool? ?? false;
        String title = "";
        String profileUrl = "";
        String userIdForHero = ''; // Will be used for Hero tag
        int? currentStreak;

        if (isGroup) {
          title = chat['group_name'] as String? ?? 'Group';
          profileUrl = chat['group_photo'] as String? ?? "";
          userIdForHero = 'group_${chat['id']}'; // Unique tag for group chats
        } else {
          final List<dynamic> participantsList =
              chat['chat_participants'] as List<dynamic>? ?? [];
          final otherParticipant = participantsList.firstWhereOrNull(
            (p) => (p['user_id'] as String?) != currentUserId,
          );

          if (otherParticipant != null) {
            final otherUser =
                otherParticipant['users'] as Map<String, dynamic>? ?? {};
            final String otherUserId = otherUser['id'] as String;
            title = otherUser['display_name'] as String? ?? 'Unknown User';
            profileUrl = otherUser['profile_url'] as String? ?? "";
            userIdForHero = otherUserId; // Use other user's ID for Hero tag

            final matchingStreak = _streaks.firstWhereOrNull((streak) {
              final String user1 = streak['user1_id'] as String;
              final String user2 = streak['user2_id'] as String;
              return (user1 == currentUserId && user2 == otherUserId) ||
                  (user1 == otherUserId && user2 == currentUserId);
            });

            if (matchingStreak != null) {
              currentStreak = matchingStreak['current_streak'] as int?;
            }
          } else {
            title = "Unknown User";
            profileUrl = "";
            userIdForHero = 'unknown_user_${chat['id']}'; // Fallback unique tag
          }
        }

        final String lastMsgContent =
            chat['last_message_content'] as String? ?? "No messages yet.";
        final String formattedLastMsgTime =
            chat['formatted_last_message_time'] as String? ?? '';
        final int unreadCountForChat =
            chat['unread_count_for_chat'] as int? ?? 0;

        return ListTile(
          leading: GestureDetector(
            onTap: () {
              if (profileUrl.isNotEmpty) {
                Navigator.of(context).push(
                  PageRouteBuilder(
                    opaque: false, // Make the route opaque for dialog
                    pageBuilder: (BuildContext context, _, __) {
                      return Dialog(
                        backgroundColor: Colors.transparent,
                        insetPadding: EdgeInsets.all(16),
                        child: GestureDetector(
                          onTap: () => Navigator.of(context).pop(),
                          child: Hero(
                            tag:
                                'profile_pic_$userIdForHero', // Same tag as the source
                            child: CachedNetworkImage(
                              imageUrl: profileUrl,
                              fit: BoxFit.contain,
                              placeholder:
                                  (context, url) => Center(
                                    child: CircularProgressIndicator(
                                      color: AppColors.secondary,
                                    ),
                                  ),
                              errorWidget:
                                  (context, url, error) => Image.asset(
                                    _defaultProfileImageAsset,
                                    fit: BoxFit.contain,
                                  ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                );
              }
            },
            child: Hero(
              tag:
                  'profile_pic_$userIdForHero', // Unique tag for Hero animation
              child: CircleAvatar(
                radius: 24,
                backgroundColor: AppColors.surface,
                backgroundImage:
                    profileUrl.isNotEmpty
                        ? CachedNetworkImageProvider(profileUrl)
                        : const AssetImage(_defaultProfileImageAsset)
                            as ImageProvider,
              ),
            ),
          ),
          title: Text(
            title,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontWeight: FontWeight.w500,
              fontSize: 17,
            ),
          ),
          subtitle: Row(
            children: [
              Expanded(
                child: Text(
                  lastMsgContent,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 13,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (!isGroup && currentStreak != null && currentStreak > 0)
                Padding(
                  padding: const EdgeInsets.only(left: 8.0),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.local_fire_department,
                        color: Colors.orange,
                        size: 16,
                      ),
                      Text(
                        '$currentStreak',
                        style: const TextStyle(
                          color: Colors.orange,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          trailing: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                formattedLastMsgTime,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 11,
                ),
              ),
              if (unreadCountForChat > 0)
                Container(
                  margin: const EdgeInsets.only(top: 4),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.secondary,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '$unreadCountForChat',
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
            ],
          ),
          onTap: () async {
            final chatId = chat['id'] as String;

            await markMessagesAsSeen(chatId, currentUserId);

            await Navigator.push(
              context,
              MaterialPageRoute(
                builder:
                    (context) => ChatPage(
                      chatId: chatId,
                      otherUserName: title,
                      otherUserProfileUrl: profileUrl,
                      isGroupChat: isGroup, // <--- THIS IS THE CRUCIAL LINE
                    ),
              ),
            );
            _fetchEverything();
          },
        );
      },
    );
  }

  Widget _buildBottomNavBar() {
    return BottomNavigationBar(
      type: BottomNavigationBarType.fixed,
      backgroundColor: AppColors.primary,
      currentIndex: _selectedTab,
      selectedItemColor: AppColors.secondary,
      unselectedItemColor: AppColors.accent,
      onTap: (idx) {
        if (idx == 2) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder:
                  (context) => VibeCreationPage(
                    userId: supabase.auth.currentUser!.id,
                    initialVibe: currentUserVibe,
                  ),
            ),
          ).then((_) {
            _fetchEverything();
          });
        } else {
          setState(() => _selectedTab = idx);
        }
      },
      items: [
        BottomNavigationBarItem(
          icon: Stack(
            children: [
              const Icon(Icons.chat),
              if (_totalUnreadMessages > 0)
                Positioned(
                  right: 0,
                  child: Container(
                    padding: const EdgeInsets.all(1),
                    decoration: BoxDecoration(
                      color: Colors.red,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    constraints: const BoxConstraints(
                      minWidth: 12,
                      minHeight: 12,
                    ),
                    child: Text(
                      '$_totalUnreadMessages',
                      style: const TextStyle(color: Colors.white, fontSize: 8),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
            ],
          ),
          label: "Chats",
        ),
        const BottomNavigationBarItem(
          icon: Icon(Icons.camera_alt),
          label: "Moments",
        ),
        const BottomNavigationBarItem(
          icon: Icon(Icons.add_circle_outline),
          label: "Add",
        ),
        const BottomNavigationBarItem(
          icon: Icon(Icons.star_border),
          label: "Glory",
        ),
        const BottomNavigationBarItem(icon: Icon(Icons.movie), label: "Flows"),
      ],
    );
  }

  Widget _getTabContent(int idx) {
    final tabNames = ["Chats", "Moments", "Add", "Glory", "Flows"];
    return Center(
      child: Text(
        "${tabNames[idx]} tab content",
        style: const TextStyle(color: AppColors.textSecondary, fontSize: 24),
      ),
    );
  }
}

Future<void> markMessagesAsSeen(String chatId, String currentUserId) async {
  try {
    final response = await supabase
        .from('messages')
        .select('id, seen_by')
        .eq('chat_id', chatId)
        .not('sender_id', 'eq', currentUserId);

    final List<dynamic> messagesToUpdate = response as List<dynamic>? ?? [];

    List<String> idsToUpdate = [];
    for (final message in messagesToUpdate) {
      final List<dynamic> seenBy = message['seen_by'] as List<dynamic>? ?? [];
      if (!seenBy.contains(currentUserId)) {
        idsToUpdate.add(message['id'] as String);
      }
    }

    if (idsToUpdate.isNotEmpty) {
      for (final message in messagesToUpdate) {
        final List<dynamic> seenBy = message['seen_by'] as List<dynamic>? ?? [];
        final updatedSeenBy = List<String>.from(seenBy)..add(currentUserId);
        await supabase
            .from('messages')
            .update({'seen_by': updatedSeenBy})
            .eq('id', message['id']);
      }
    }
  } catch (e) {
    debugPrint('Error marking messages as seen: $e');
  }
}
