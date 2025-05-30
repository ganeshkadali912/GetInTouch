// lib/search.dart
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:getintouch/main.dart'; // Import main.dart for AppColors
import 'package:getintouch/user_profile.dart'; // <<< NEW: Import UserProfilePage

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  _SearchPageState createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final supabase = Supabase.instance.client;
  final TextEditingController _searchController = TextEditingController();
  List<Map<String, dynamic>> _searchResults = [];
  bool _isLoading = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _searchUsers(String searchTerm) async {
    if (searchTerm.isEmpty) {
      setState(() {
        _searchResults = [];
      });
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      // Search by getintouch_id or phone (case-insensitive)
      final response = await supabase
          .from('users')
          .select()
          .or('getintouch_id.ilike.*$searchTerm*,phone.ilike.*$searchTerm*')
          .limit(20); // Limit the number of results

      setState(() {
        _searchResults =
            (response as List<dynamic>).cast<Map<String, dynamic>>();
      });
        } catch (e) {
      debugPrint('Error searching users: $e');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Failed to search users.',
            style: TextStyle(color: Colors.white),
          ),
          backgroundColor: AppColors.error,
        ),
      );
      setState(() {
        _searchResults = [];
      });
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        title: const Text(
          'Search Users',
          style: TextStyle(color: Colors.white),
        ),
        iconTheme: const IconThemeData(
          color: Colors.white,
        ), // Set back arrow color
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            TextField(
              controller: _searchController,
              style: const TextStyle(color: AppColors.textPrimary),
              decoration: InputDecoration(
                hintText: 'Search by GetInTouch ID or Phone',
                hintStyle: const TextStyle(color: AppColors.textSecondary),
                prefixIcon: const Icon(Icons.search, color: AppColors.accent),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10.0),
                  borderSide: const BorderSide(color: AppColors.accent),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10.0),
                  borderSide: const BorderSide(color: AppColors.secondary),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10.0),
                  borderSide: const BorderSide(color: AppColors.accent),
                ),
              ),
              onChanged: _searchUsers,
            ),
            const SizedBox(height: 20),
            Expanded(
              child:
                  _isLoading
                      ? const Center(
                        child: CircularProgressIndicator(
                          color: AppColors.secondary,
                        ),
                      )
                      : _searchResults.isEmpty
                      ? const Center(
                        child: Text(
                          'No users found.',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      )
                      : ListView.builder(
                        itemCount: _searchResults.length,
                        itemBuilder: (context, index) {
                          final user = _searchResults[index];
                          return ListTile(
                            leading: CircleAvatar(
                              backgroundImage:
                                  user['profile_url'] != null
                                      ? NetworkImage(user['profile_url'])
                                      : null,
                              backgroundColor: AppColors.surface,
                              child:
                                  user['profile_url'] == null
                                      ? Text(
                                        user['display_name'][0].toUpperCase(),
                                        style: const TextStyle(
                                          color: AppColors.textPrimary,
                                        ),
                                      )
                                      : null,
                            ),
                            title: Text(
                              user['display_name'],
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                              ),
                            ),
                            subtitle: Text(
                              'GetInTouch ID: ${user['getintouch_id']}, Phone: ${user['phone']}',
                              style: const TextStyle(
                                color: AppColors.textSecondary,
                              ),
                            ),
                            onTap: () {
                              final selectedUserId = user['id'] as String;
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder:
                                      (context) => UserProfilePage(
                                        userId:
                                            selectedUserId, // <<< NEW: Navigate to UserProfilePage
                                      ),
                                ),
                              );
                            },
                          );
                        },
                      ),
            ),
          ],
        ),
      ),
    );
  }
}
