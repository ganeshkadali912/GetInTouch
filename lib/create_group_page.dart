// lib/create_group_page.dart
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:io';
import 'package:uuid/uuid.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:collection/collection.dart'; // For firstWhereOrNull
import 'package:getintouch/main.dart'; // For AppColors

final supabase = Supabase.instance.client;

class CreateGroupPage extends StatefulWidget {
  final String? existingChatId; // Optional: if provided, it's an edit operation

  const CreateGroupPage({super.key, this.existingChatId});

  @override
  State<CreateGroupPage> createState() => _CreateGroupPageState();
}

class _CreateGroupPageState extends State<CreateGroupPage> {
  final TextEditingController _groupNameController = TextEditingController();
  final TextEditingController _searchController =
      TextEditingController(); // NEW: Search controller
  List<Map<String, dynamic>> _users = [];
  List<Map<String, dynamic>> _filteredUsers =
      []; // NEW: Filtered list for search
  List<Map<String, dynamic>> _selectedUsers = []; // Users to be in the group
  File? _groupImage;
  String? _groupImageUrl; // For displaying existing image
  bool _isLoading = true;
  String? _currentUserId;
  bool _isEditMode = false;

  // Storing initial state for comparison in edit mode
  String? _initialGroupName;
  String? _initialGroupImageUrl;
  List<String> _initialMemberIds = [];

  @override
  void initState() {
    super.initState();
    _currentUserId = supabase.auth.currentUser?.id;
    if (_currentUserId == null) {
      // Handle not logged in state
      Navigator.of(context).pop();
      return;
    }
    _isEditMode = widget.existingChatId != null;
    _fetchUsers();

    // NEW: Add listener to search controller
    _searchController.addListener(_filterUsers);
  }

  @override
  void dispose() {
    _groupNameController.dispose();
    _searchController.dispose(); // NEW: Dispose search controller
    super.dispose();
  }

  Future<void> _fetchUsers() async {
    setState(() {
      _isLoading = true;
    });
    try {
      final response = await supabase
          .from('users')
          .select('id, display_name, getintouch_id, profile_url')
          .neq(
            'id',
            _currentUserId!,
          ); // Exclude current user from selectable list

      _users = List<Map<String, dynamic>>.from(response as List<dynamic>);
      _filteredUsers = List.from(
        _users,
      ); // Initialize filtered list with all users

      if (_isEditMode) {
        await _loadExistingGroupDetails();
      } else {
        // For new group creation, current user is automatically selected
        final currentUserData =
            await supabase
                .from('users')
                .select('id, display_name, getintouch_id, profile_url')
                .eq('id', _currentUserId!)
                .single();
        _selectedUsers.add(currentUserData);
      }
    } catch (e) {
      debugPrint('Error fetching users or group details: $e');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to load data: $e')));
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  // NEW: Filter users based on search input
  void _filterUsers() {
    final query = _searchController.text.toLowerCase();
    setState(() {
      _filteredUsers =
          _users.where((user) {
            final displayName = user['display_name']?.toLowerCase() ?? '';
            final getintouchId = user['getintouch_id']?.toLowerCase() ?? '';
            return displayName.contains(query) || getintouchId.contains(query);
          }).toList();
    });
  }

  Future<void> _loadExistingGroupDetails() async {
    try {
      final groupChat =
          await supabase
              .from('chats')
              .select(
                'id, group_name, group_photo, '
                'chat_participants(user_id, users(id, display_name, getintouch_id, profile_url))',
              )
              .eq('id', widget.existingChatId!)
              .single();

      _groupNameController.text = groupChat['group_name'] as String? ?? '';
      _groupImageUrl = groupChat['group_photo'] as String?;

      final List<dynamic> participantsData =
          groupChat['chat_participants'] as List<dynamic>? ?? [];
      _selectedUsers =
          participantsData
              .map((p) => p['users'] as Map<String, dynamic>)
              .toList();

      // Initialize original state for comparison
      _initialGroupName = _groupNameController.text;
      _initialGroupImageUrl = _groupImageUrl;
      _initialMemberIds = _selectedUsers.map((u) => u['id'] as String).toList();
    } catch (e) {
      debugPrint('Error loading existing group details: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to load group details: $e')),
        );
      }
      Navigator.of(context).pop(); // Go back if details can't be loaded
    }
  }

  Future<void> _pickGroupImage() async {
    final ImagePicker picker = ImagePicker();
    final XFile? image = await picker.pickImage(source: ImageSource.gallery);

    if (image != null) {
      setState(() {
        _groupImage = File(image.path);
        _groupImageUrl = null; // Clear URL if a new image is selected
      });
    }
  }

  Future<String?> _uploadImage() async {
    if (_groupImage == null) {
      return _groupImageUrl; // Return existing URL if no new image picked
    }

    try {
      final String fileName =
          'group_photos/${const Uuid().v4()}.jpg'; // Unique filename
      final String path = await supabase.storage
          .from('chatmedia')
          .upload(
            fileName,
            _groupImage!,
            fileOptions: const FileOptions(
              upsert: true,
              contentType: 'image/jpeg',
            ),
          );
      return supabase.storage.from('chatmedia').getPublicUrl(fileName);
    } catch (e) {
      debugPrint('Error uploading group image: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to upload group image: $e')),
        );
      }
      return null;
    }
  }

  Future<void> _handleGroupAction() async {
    if (_groupNameController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Group name cannot be empty')),
      );
      return;
    }
    if (_selectedUsers.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select at least one other member')),
      );
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      final String? imageUrl = await _uploadImage();

      if (_isEditMode) {
        // --- Update Existing Group ---
        await supabase
            .from('chats')
            .update({
              'group_name': _groupNameController.text.trim(),
              'group_photo': imageUrl,
            })
            .eq('id', widget.existingChatId!);

        // Manage participants
        final List<String> currentMemberIds =
            _selectedUsers.map((u) => u['id'] as String).toList();

        // Members to add (not in initial, but in current selected)
        final membersToAdd =
            currentMemberIds
                .where((id) => !_initialMemberIds.contains(id))
                .toList();

        // Members to remove (in initial, but not in current selected)
        final membersToRemove =
            _initialMemberIds
                .where((id) => !currentMemberIds.contains(id))
                .toList();

        // Add new participants
        for (String userId in membersToAdd) {
          await supabase.from('chat_participants').insert({
            'chat_id': widget.existingChatId!,
            'user_id': userId,
          });
        }

        // Remove old participants
        for (String userId in membersToRemove) {
          await supabase
              .from('chat_participants')
              .delete()
              .eq('chat_id', widget.existingChatId!)
              .eq('user_id', userId);
        }

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Group updated successfully!')),
          );
          Navigator.of(context).pop(true); // Indicate success for refresh
        }
      } else {
        // --- Create New Group ---
        final String newChatId = const Uuid().v4();
        await supabase.from('chats').insert({
          'id': newChatId,
          'is_group': true,
          'group_name': _groupNameController.text.trim(),
          'group_photo': imageUrl,
          'last_message_time': DateTime.now().toIso8601String(),
        });

        final List<Map<String, dynamic>> participants =
            _selectedUsers.map((user) {
              return {'chat_id': newChatId, 'user_id': user['id']};
            }).toList();

        await supabase.from('chat_participants').insert(participants);

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Group created successfully!')),
          );
          Navigator.of(context).pop(true); // Indicate success for refresh
        }
      }
    } catch (e) {
      debugPrint('Error in group action: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Failed to ${_isEditMode ? 'update' : 'create'} group.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _leaveGroup() async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('Leave Group?'),
          content: Text(
            'Are you sure you want to leave "${_groupNameController.text}"?',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Leave', style: TextStyle(color: Colors.red)),
            ),
          ],
        );
      },
    );

    if (confirm == true &&
        _currentUserId != null &&
        widget.existingChatId != null) {
      setState(() {
        _isLoading = true;
      });
      try {
        await supabase
            .from('chat_participants')
            .delete()
            .eq('chat_id', widget.existingChatId!)
            .eq('user_id', _currentUserId!);

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('You have left the group.')),
          );
          // Navigate back to home or chat list after leaving
          Navigator.of(
            context,
          ).popUntil((route) => route.isFirst); // Go to home
        }
      } catch (e) {
        debugPrint('Error leaving group: $e');
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('Failed to leave group: $e')));
        }
      } finally {
        if (mounted) {
          setState(() {
            _isLoading = false;
          });
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final String pageTitle = _isEditMode ? 'Edit Group' : 'New Group';
    final String buttonText = _isEditMode ? 'Save Changes' : 'Create Group';

    return Scaffold(
      appBar: AppBar(
        title: Text(pageTitle),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
      ),
      body:
          _isLoading
              ? const Center(
                child: CircularProgressIndicator(color: AppColors.secondary),
              )
              : SingleChildScrollView(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: GestureDetector(
                        onTap: _pickGroupImage,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            CircleAvatar(
                              radius: 60,
                              backgroundColor: AppColors.surface,
                              backgroundImage:
                                  _groupImage != null
                                      ? FileImage(_groupImage!) as ImageProvider
                                      : (_groupImageUrl != null &&
                                                  _groupImageUrl!.isNotEmpty
                                              ? CachedNetworkImageProvider(
                                                _groupImageUrl!,
                                              )
                                              : const AssetImage(
                                                'assets/default_profile_pic.png',
                                              ))
                                          as ImageProvider,
                              child:
                                  (_groupImage == null &&
                                          (_groupImageUrl == null ||
                                              _groupImageUrl!.isEmpty))
                                      ? const Icon(
                                        Icons.camera_alt,
                                        size: 40,
                                        color: AppColors.accent,
                                      )
                                      : null,
                            ),
                            Positioned(
                              bottom: 0,
                              right: 0,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: AppColors.secondary,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 2,
                                  ),
                                ),
                                child: const Icon(
                                  Icons.edit,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    TextField(
                      controller: _groupNameController,
                      decoration: InputDecoration(
                        labelText: 'Group Name',
                        hintText: 'Enter group name',
                        labelStyle: const TextStyle(
                          color: AppColors.textSecondary,
                        ),
                        hintStyle: const TextStyle(
                          color: AppColors.textSecondary,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: AppColors.accent),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: const BorderSide(
                            color: AppColors.secondary,
                            width: 2,
                          ),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        fillColor: AppColors.surface,
                        filled: true,
                      ),
                      style: const TextStyle(color: AppColors.textPrimary),
                      cursorColor: AppColors.secondary,
                    ),
                    const SizedBox(height: 30),
                    Text(
                      'Members (${_selectedUsers.length})',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    // Display selected members (current user always first in create mode)
                    Wrap(
                      spacing: 8.0,
                      runSpacing: 8.0,
                      children:
                          _selectedUsers.map((user) {
                            final isCurrentUser = user['id'] == _currentUserId;
                            return Chip(
                              avatar: CircleAvatar(
                                backgroundImage:
                                    (user['profile_url'] != null &&
                                            user['profile_url'].isNotEmpty)
                                        ? CachedNetworkImageProvider(
                                              user['profile_url'],
                                            )
                                            as ImageProvider
                                        : const AssetImage(
                                          'assets/default_profile_pic.png',
                                        ),
                                backgroundColor: AppColors.primary,
                              ),
                              label: Text(
                                user['display_name'] ?? 'Unknown',
                                style: const TextStyle(
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              deleteIcon:
                                  isCurrentUser &&
                                          !_isEditMode // Allow removing only current user in create mode if they are the only one.
                                      ? null // Don't show delete icon for current user if only one selected or if editing
                                      : Icon(
                                        Icons.close,
                                        size: 18,
                                        color: AppColors.textSecondary,
                                      ),
                              onDeleted:
                                  isCurrentUser && !_isEditMode
                                      ? null
                                      : () {
                                        setState(() {
                                          _selectedUsers.remove(user);
                                        });
                                      },
                              backgroundColor: AppColors.surface,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20),
                                side: const BorderSide(color: AppColors.accent),
                              ),
                            );
                          }).toList(),
                    ),
                    const SizedBox(height: 20),
                    // NEW: Search bar for available users
                    TextField(
                      controller: _searchController,
                      decoration: InputDecoration(
                        labelText: 'Search Users',
                        hintText: 'Search by name or GetInTouch ID',
                        prefixIcon: const Icon(
                          Icons.search,
                          color: AppColors.textSecondary,
                        ),
                        labelStyle: const TextStyle(
                          color: AppColors.textSecondary,
                        ),
                        hintStyle: const TextStyle(
                          color: AppColors.textSecondary,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: AppColors.accent),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: const BorderSide(
                            color: AppColors.secondary,
                            width: 2,
                          ),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        fillColor: AppColors.surface,
                        filled: true,
                      ),
                      style: const TextStyle(color: AppColors.textPrimary),
                      cursorColor: AppColors.secondary,
                    ),
                    const SizedBox(
                      height: 20,
                    ), // Added spacing after search bar
                    Text(
                      'Available Users',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount:
                          _filteredUsers.length, // Use filtered users here
                      itemBuilder: (context, index) {
                        final user =
                            _filteredUsers[index]; // Use filtered users here
                        final bool isSelected = _selectedUsers.any(
                          (selected) => selected['id'] == user['id'],
                        );
                        final bool isCurrentUser = user['id'] == _currentUserId;

                        if (isCurrentUser) {
                          return const SizedBox.shrink(); // Don't show current user in selectable list
                        }

                        return ListTile(
                          leading: CircleAvatar(
                            backgroundImage:
                                (user['profile_url'] != null &&
                                        user['profile_url'].isNotEmpty)
                                    ? CachedNetworkImageProvider(
                                          user['profile_url'],
                                        )
                                        as ImageProvider
                                    : const AssetImage(
                                      'assets/default_profile_pic.png',
                                    ),
                            backgroundColor: AppColors.surface,
                          ),
                          title: Text(
                            user['display_name'] ?? 'Unknown User',
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                            ),
                          ),
                          subtitle: Text(
                            user['getintouch_id'] ?? '',
                            style: const TextStyle(
                              color: AppColors.textSecondary,
                            ),
                          ),
                          trailing: Checkbox(
                            value: isSelected,
                            onChanged: (bool? value) {
                              setState(() {
                                if (value == true) {
                                  _selectedUsers.add(user);
                                } else {
                                  _selectedUsers.removeWhere(
                                    (selected) => selected['id'] == user['id'],
                                  );
                                }
                              });
                            },
                            activeColor: AppColors.secondary,
                            checkColor: Colors.white,
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 30),
                    Center(
                      child: ElevatedButton(
                        onPressed: _handleGroupAction,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.secondary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 40,
                            vertical: 15,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: Text(
                          buttonText,
                          style: const TextStyle(fontSize: 18),
                        ),
                      ),
                    ),
                    if (_isEditMode) // Show leave group button only in edit mode
                      Padding(
                        padding: const EdgeInsets.only(top: 20.0),
                        child: Center(
                          child: TextButton(
                            onPressed: _leaveGroup,
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.red,
                            ),
                            child: const Text(
                              'Leave Group',
                              style: TextStyle(fontSize: 16),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
    );
  }
}
