// lib/home.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:getintouch/posts/create_post_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:getintouch/main.dart'; // Assuming this handles initial routing to login
import 'package:getintouch/login.dart'; // Import the LoginPage class
import 'package:getintouch/profile_details.dart';
import 'package:getintouch/vibe_creation_page.dart';
import 'package:getintouch/search.dart';
import 'package:getintouch/chat_page.dart';

import 'package:getintouch/about_us_page.dart';
import 'package:getintouch/create_group_page.dart';
import 'package:getintouch/moments/moments_screen.dart';
import 'package:getintouch/flows/global_flows_page.dart'; // <-- Add this import
import 'dart:math';
import 'package:collection/collection.dart';
import 'package:intl/intl.dart';
import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:getintouch/moments/create_moment_screen.dart';
import 'package:getintouch/flows/flow_creation_page.dart';
import 'user_profile.dart'; // Import FlowCreationPage
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert'; // Import dart:convert for JSON encoding/decoding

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

  // New variable to track if there are new notifications
  bool _hasNewNotifications = false;
  bool get hasNewNotifications => _hasNewNotifications;
  int _newNotificationCount = 0; // --- In _HomePageState, add this field ---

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

    // --- Load from Cache First ---
    final prefs = await SharedPreferences.getInstance();
    final cachedData = prefs.getString('home_data');
    if (cachedData != null) {
      try {
        final decodedData = jsonDecode(cachedData) as Map<String, dynamic>;
        currentUser = decodedData['currentUser'] as Map<String, dynamic>?;
        vibes = decodedData['vibes'] as List<dynamic>? ?? [];
        currentUserVibe =
            decodedData['currentUserVibe'] as Map<String, dynamic>?;
        chats = decodedData['chats'] as List<dynamic>? ?? [];
        _streaks = decodedData['_streaks'] as List<dynamic>? ?? [];
        _totalUnreadMessages = decodedData['_totalUnreadMessages'] as int? ?? 0;

        setState(() {
          _isLoadingInitialData = false;
        });
      } catch (e) {
        print('Error loading data from cache: $e');
        // Handle the error appropriately, e.g., show a message to the user
      }
    }

    // --- Fetch Data from Supabase ---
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

        // --- Remove Duplicate Chats ---
        chats = _removeDuplicateChats(chats, userId);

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

      // --- Save to Cache ---
      try {
        final dataToCache = {
          'currentUser': currentUser,
          'vibes': vibes,
          'currentUserVibe': currentUserVibe,
          'chats': chats,
          '_streaks': _streaks,
          '_totalUnreadMessages': _totalUnreadMessages,
        };
        await prefs.setString('home_data', jsonEncode(dataToCache));
      } catch (e) {
        print('Error saving data to cache: $e');
        // Handle the error appropriately, e.g., log it
      }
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
            debugPrint('Error in messages real-time stream');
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
          
          return;
        }
        // If canPop is false, this means the user tried to pop but we prevented it.
        // You can optionally show a snackbar or a dialog here if you want to notify the user.
        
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
        floatingActionButton: _selectedTab == 0 ? _ChatAddFAB() : null,
      ),
    );
  }

  AppBar _buildTopBar() {
    final String profileUrl = currentUser?['profile_url'] as String? ?? '';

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
            if (currentUser != null) {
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
        return Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: 0.55, // Half the screen width
            heightFactor: 1,
            child: Material(
              color: AppColors.surface,
              elevation: 16,
              borderRadius: const BorderRadius.only(
                topRight: Radius.circular(32),
                bottomRight: Radius.circular(32),
              ),
              child: SafeArea(
                child: Builder(
                  builder: (context) {
                    final String profileUrl =
                        currentUser?['profile_url'] as String? ?? '';
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Profile section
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
                                  currentUser?['display_name'] ?? 'User',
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
                        // Menu options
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
                                      currentUser: currentUser,
                                    ),
                              ),
                            ).then((_) => _fetchEverything());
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
                                          () => Navigator.of(
                                            dialogContext,
                                          ).pop(true),
                                      child: const Text('Log Out'),
                                    ),
                                  ],
                                );
                              },
                            );
                            if (confirmLogout == true) {
                              await supabase.auth.signOut();
                              // Clear local cache
                              final prefs =
                                  await SharedPreferences.getInstance();
                              await prefs.clear();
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
                    );
                  },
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
                                userId:
                                    supabase
                                        .auth
                                        .currentUser!
                                        .id, // Pass userId here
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
                              (context) =>
                                  UserProfilePage(userId: user['id'] as String),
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
                    opaque: false,
                    pageBuilder: (BuildContext context, _, __) {
                      return Dialog(
                        backgroundColor: Colors.transparent,
                        insetPadding: const EdgeInsets.all(16),
                        child: Stack(
                          children: [
                            GestureDetector(
                              onTap: () {}, // Prevent tap-through
                              child: InteractiveViewer(
                                child: Hero(
                                  tag: 'profile_pic_$userIdForHero',
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(16),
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
                              ),
                            ),
                            Positioned(
                              top: 8,
                              right: 8,
                              child: GestureDetector(
                                onTap: () => Navigator.of(context).pop(),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.black54,
                                    shape: BoxShape.circle,
                                  ),
                                  padding: const EdgeInsets.all(6),
                                  child: const Icon(
                                    Icons.close,
                                    color: Colors.white,
                                    size: 28,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                );
              }
            },
            child: Hero(
              tag: 'profile_pic_$userIdForHero',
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
      onTap: (idx) async {
        if (idx == 2) {
          // Show popup menu for "Add" options
          _showAddPopupMenu();
        } else if (idx == 1) {
          final result = await Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => const MomentsScreen()),
          );
          _fetchEverything();
        } else if (idx == 3) {
          // Flows tab index
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => const GlobalFlowsPage()),
          );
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

        const BottomNavigationBarItem(icon: Icon(Icons.movie), label: "Flows"),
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
                initialVibe: currentUserVibe,
              ),
        ),
      );
      _fetchEverything();
    } else if (result == 'moments') {
      final bool? momentCreated = await Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const CreateMomentScreen()),
      );
      if (momentCreated == true) {
        _fetchEverything();
      }
    } else if (result == 'flows') {
      final bool? flowCreated = await Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const FlowCreationPage()),
      );
      if (flowCreated == true) {
        _fetchEverything();
      }
    } else if (result == 'post') {
      final bool? postCreated = await Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const CreatePostPage()),
      );
      if (postCreated == true) {
        _fetchEverything();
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

  Widget _getTabContent(int idx) {
    final tabNames = ["Chats", "Moments", "Add", "Flows"];
    return Center(
      child: Text(
        "${tabNames[idx]} tab content",
        style: const TextStyle(color: AppColors.textSecondary, fontSize: 24),
      ),
    );
  }

  List<dynamic> _removeDuplicateChats(
    List<dynamic> chatList,
    String currentUserId,
  ) {
    final Set<String> participantKeySet = {};
    final List<dynamic> uniqueChats = [];

    for (var chat in chatList) {
      if (chat['is_group'] == true) {
        // For group chats, use the chat ID as the key
        final chatId = chat['id'] as String;
        if (!participantKeySet.contains(chatId)) {
          participantKeySet.add(chatId);
          uniqueChats.add(chat);
        }
      } else {
        // For direct chats, create a key based on sorted user IDs
        final List<dynamic> participantsList =
            chat['chat_participants'] as List<dynamic>? ?? [];
        final participantIds =
            participantsList.map((p) => p['user_id'] as String).toList()
              ..sort(); // Ensure consistent order
        final participantKey = participantIds.join('_'); // Create a unique key

        if (!participantKeySet.contains(participantKey)) {
          participantKeySet.add(participantKey);
          uniqueChats.add(chat);
        }
      }
    }

    return uniqueChats;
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

// --- Update NotificationsPage to show more details and handle new notification badge ---

class NotificationsPage extends StatefulWidget {
  final VoidCallback? onViewed;
  final void Function(int)? onCount;
  const NotificationsPage({super.key, this.onViewed, this.onCount});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  final supabase = Supabase.instance.client;
  List<Map<String, dynamic>> _notifications = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _fetchNotifications();
    _markAllAsRead();
  }

  Future<void> _fetchNotifications() async {
    setState(() => _isLoading = true);
    final userId = supabase.auth.currentUser?.id;
    if (userId == null) {
      setState(() => _isLoading = false);
      widget.onCount?.call(0);
      return;
    }

    // Fetch user's flows and posts
    final flowsRes = await supabase
        .from('flows')
        .select('id, caption')
        .eq('user_id', userId);
    final postsRes = await supabase
        .from('posts')
        .select('id, caption')
        .eq('user_id', userId);

    final flowIds = (flowsRes as List<dynamic>).map((e) => e['id']).toList();
    final postIds = (postsRes as List<dynamic>).map((e) => e['id']).toList();

    // Map for quick lookup of captions
    final flowCaptions = {for (var f in flowsRes) f['id']: f['caption'] ?? ''};
    final postCaptions = {for (var p in postsRes) p['id']: p['caption'] ?? ''};

    List<Map<String, dynamic>> notifications = [];

    // Likes on flows
    if (flowIds.isNotEmpty) {
      final likesRes = await supabase
          .from('flow_likes')
          .select(
            'user_id, flow_id, created_at, is_read, users(display_name, getintouch_id, profile_url)',
          )
          .inFilter('flow_id', flowIds)
          .order('created_at', ascending: false);

      for (final like in likesRes as List<dynamic>) {
        notifications.add({
          'type': 'like_flow',
          'user': like['users'],
          'flow_id': like['flow_id'],
          'caption': flowCaptions[like['flow_id']] ?? '',
          'created_at': like['created_at'],
          'is_read': like['is_read'] ?? false,
          'notification_id': like['id'],
        });
      }
    }

    // Comments on flows
    if (flowIds.isNotEmpty) {
      final commentsRes = await supabase
          .from('flow_comments')
          .select(
            'user_id, flow_id, content, created_at, is_read, users(display_name, getintouch_id, profile_url)',
          )
          .inFilter('flow_id', flowIds)
          .order('created_at', ascending: false);

      for (final comment in commentsRes as List<dynamic>) {
        notifications.add({
          'type': 'comment_flow',
          'user': comment['users'],
          'flow_id': comment['flow_id'],
          'caption': flowCaptions[comment['flow_id']] ?? '',
          'content': comment['content'],
          'created_at': comment['created_at'],
          'is_read': comment['is_read'] ?? false,
          'notification_id': comment['id'],
        });
      }
    }

    // Likes on posts
    if (postIds.isNotEmpty) {
      final likesRes = await supabase
          .from('post_likes')
          .select(
            'user_id, post_id, created_at, is_read, users(display_name, getintouch_id, profile_url)',
          )
          .inFilter('post_id', postIds)
          .order('created_at', ascending: false);

      for (final like in likesRes as List<dynamic>) {
        notifications.add({
          'type': 'like_post',
          'user': like['users'],
          'post_id': like['post_id'],
          'caption': postCaptions[like['post_id']] ?? '',
          'created_at': like['created_at'],
          'is_read': like['is_read'] ?? false,
          'notification_id': like['id'],
        });
      }
    }

    // Comments on posts
    if (postIds.isNotEmpty) {
      final commentsRes = await supabase
          .from('post_comments')
          .select(
            'user_id, post_id, content, created_at, is_read, users(display_name, getintouch_id, profile_url)',
          )
          .inFilter('post_id', postIds)
          .order('created_at', ascending: false);

      for (final comment in commentsRes as List<dynamic>) {
        notifications.add({
          'type': 'comment_post',
          'user': comment['users'],
          'post_id': comment['post_id'],
          'caption': postCaptions[comment['post_id']] ?? '',
          'content': comment['content'],
          'created_at': comment['created_at'],
          'is_read': comment['is_read'] ?? false,
          'notification_id': comment['id'],
        });
      }
    }

    // New followers
    final followersRes = await supabase
        .from('follows')
        .select(
          'follower_user_id, created_at, users!follows_follower_user_id_fkey(display_name, getintouch_id, profile_url)',
        )
        .eq('followed_user_id', userId)
        .order('created_at', ascending: false);

    for (final follow in followersRes as List<dynamic>) {
      notifications.add({
        'type': 'follow',
        'user': follow['users'], // This will now be the follower's user info
        'created_at': follow['created_at'],
        'is_read': follow['is_read'] ?? false,
        'notification_id': follow['id'],
      });
    }

    // Sort by created_at descending
    notifications.sort(
      (a, b) =>
          (b['created_at'] as String).compareTo(a['created_at'] as String),
    );

    setState(() {
      _notifications = notifications;
      _isLoading = false;
    });

    setState(() {
      // Access _hasNewNotifications through the getter
      // Assuming you have access to the HomePage state somehow, e.g., through a callback or inherited widget
      // If not, you might need to refactor how notifications are handled to share state
      // For now, I'm commenting out this line as it's unclear how to access the HomePage state here
      // _hasNewNotifications = _notifications.any((n) => n['is_read'] == false);
    });
  }

  // Mark all as read (for badge)
  Future<void> _markAllAsRead() async {
    // You may want to update your notification tables to support is_read
    // Here we just call the callback to clear the badge
    widget.onViewed?.call();
  }

  // --- For opening the actual flow on tap ---
  void _openFlow(String flowId) async {
    // Fetch all flows to get the index of the flowId
    final flowsRes = await supabase
        .from('flows')
        .select('id')
        .order('created_at', ascending: false);
    final flows =
        (flowsRes as List<dynamic>).map((e) => e['id'] as String).toList();
    final idx = flows.indexOf(flowId);
    if (idx != -1) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => GlobalFlowsPage(initialIndex: idx),
        ),
      );
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Flow not found.')));
    }
  }

  // --- Add this method inside _NotificationsPageState ---

  void _openPost(String postId) async {
    // Fetch all posts for the current user (so we can get the list and index)
    final userId = supabase.auth.currentUser?.id;
    if (userId == null) return;

    // Fetch posts for the current user (the owner of the notification)
    final postsRes = await supabase
        .from('posts')
        .select('id, photo_url, caption, created_at, views_count, user_id')
        .eq('user_id', userId)
        .order('created_at', ascending: false);

    final posts =
        (postsRes as List<dynamic>)
            .map((e) => e as Map<String, dynamic>)
            .toList();
    final idx = posts.indexWhere((p) => p['id'].toString() == postId);

    if (idx != -1) {
      // Fetch user data for the post viewer
      final userRes =
          await supabase
              .from('users')
              .select('id, display_name, getintouch_id, profile_url')
              .eq('id', userId)
              .single();

      Navigator.push(
        context,
        MaterialPageRoute(
          builder:
              (context) => PostViewerPage(
                posts: posts,
                initialIndex: idx,
                userData: userRes,
              ),
        ),
      );
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Post not found.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
      ),
      body:
          _isLoading
              ? const Center(
                child: CircularProgressIndicator(color: AppColors.secondary),
              )
              : _notifications.isEmpty
              ? const Center(
                child: Text(
                  'No notifications yet.',
                  style: TextStyle(color: AppColors.textSecondary),
                ),
              )
              : ListView.builder(
                itemCount: _notifications.length,
                itemBuilder: (context, idx) {
                  final n = _notifications[idx];
                  final user = n['user'] ?? {};
                  final profileUrl = user['profile_url'] ?? '';
                  final userName =
                      user['getintouch_id'] ?? user['display_name'] ?? 'User';
                  final createdAt = n['created_at'] ?? '';
                  final type = n['type'];
                  final content = n['content'] ?? '';
                  final caption = n['caption'] ?? '';

                  String mainText = '';
                  VoidCallback? onTap;

                  if (type == 'like_flow') {
                    mainText = '$userName liked your flow: "$caption"';
                    onTap =
                        n['flow_id'] != null
                            ? () => _openFlow(n['flow_id'].toString())
                            : null;
                  } else if (type == 'comment_flow') {
                    mainText =
                        '$userName commented on your flow: "$caption"\n"$content"';
                    onTap =
                        n['flow_id'] != null
                            ? () => _openFlow(n['flow_id'].toString())
                            : null;
                  } else if (type == 'like_post') {
                    mainText = '$userName liked your post: "$caption"';
                    onTap =
                        n['post_id'] != null
                            ? () => _openPost(n['post_id'].toString())
                            : null;
                  } else if (type == 'comment_post') {
                    mainText =
                        '$userName commented on your post: "$caption"\n"$content"';
                    onTap =
                        n['post_id'] != null
                            ? () => _openPost(n['post_id'].toString())
                            : null;
                  } else if (type == 'follow') {
                    mainText = '$userName started following you';
                    onTap = null;
                  }

                  return ListTile(
                    onTap: onTap,
                    leading: CircleAvatar(
                      backgroundImage:
                          profileUrl.isNotEmpty
                              ? NetworkImage(profileUrl)
                              : null,
                      child:
                          profileUrl.isEmpty
                              ? Text(
                                userName[0].toUpperCase(),
                                style: const TextStyle(color: Colors.white),
                              )
                              : null,
                    ),
                    title: RichText(
                      text: TextSpan(
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 15,
                        ),
                        children: [
                          TextSpan(
                            text: userName,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          if (type == 'like_flow')
                            TextSpan(text: ' liked your flow: "$caption"'),
                          if (type == 'comment_flow')
                            TextSpan(
                              text: ' commented on your flow: "$caption"\n',
                            ),
                          if (type == 'like_post')
                            TextSpan(text: ' liked your post: "$caption"'),
                          if (type == 'comment_post')
                            TextSpan(
                              text: ' commented on your post: "$caption"\n',
                            ),
                          if (type == 'follow')
                            TextSpan(text: ' started following you'),
                          if (type == 'comment_flow' || type == 'comment_post')
                            TextSpan(
                              text: content,
                              style: const TextStyle(
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                        ],
                      ),
                    ),
                    subtitle: Text(
                      createdAt.isNotEmpty
                          ? DateTime.tryParse(createdAt) != null
                              ? timeAgo(DateTime.parse(createdAt))
                              : createdAt
                          : '',
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  );
                },
              ),
    );
  }
}

class _ChatAddFAB extends StatefulWidget {
  @override
  State<_ChatAddFAB> createState() => _ChatAddFABState();
}

class _ChatAddFABState extends State<_ChatAddFAB>
    with SingleTickerProviderStateMixin {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.bottomRight,
      children: [
        // Show the two options if expanded
        if (_expanded) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 100, right: 8),
            child: FloatingActionButton(
              heroTag: 'fab_add_person',
              mini: true,
              backgroundColor: AppColors.primary,
              onPressed: () {
                setState(() => _expanded = false);
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => const SearchPage()),
                );
              },
              tooltip: 'Start chat with person',
              child: const Icon(Icons.person_add_alt_1, color: Colors.white),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 50, right: 8),
            child: FloatingActionButton(
              heroTag: 'fab_add_group',
              mini: true,
              backgroundColor: AppColors.primary,
              onPressed: () {
                setState(() => _expanded = false);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const CreateGroupPage(),
                  ),
                );
              },
              tooltip: 'Create group chat',
              child: const Icon(Icons.group_add, color: Colors.white),
            ),
          ),
        ],
        // Main FAB
        Padding(
          padding: const EdgeInsets.only(bottom: 8, right: 8),
          child: FloatingActionButton(
            heroTag: 'fab_main',
            backgroundColor: AppColors.secondary,
            onPressed: () => setState(() => _expanded = !_expanded),
            tooltip: 'Add Chat',
            child: Icon(
              _expanded ? Icons.close : Icons.chat,
              color: Colors.white,
            ),
          ),
        ),
      ],
    );
  }
}
