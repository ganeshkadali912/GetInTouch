// lib/profile_details.dart
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:getintouch/main.dart'; // Import main.dart to access AppColors

class ProfileDetailsPage extends StatefulWidget {
  final String userId;
  final Map<String, dynamic>? currentUser; // Add this line

  const ProfileDetailsPage({
    super.key,
    required this.userId,
    this.currentUser, // Add this line to the constructor
  });

  @override
  State<ProfileDetailsPage> createState() => _ProfileDetailsPageState();
}

class _ProfileDetailsPageState extends State<ProfileDetailsPage> {
  final supabase = Supabase.instance.client;

  final TextEditingController usernameController = TextEditingController();
  final TextEditingController getintouchIdController = TextEditingController();
  final TextEditingController phoneController = TextEditingController();
  final TextEditingController bioController = TextEditingController();

  bool isPublic = true;
  bool isLoading = false;
  String? profileImageUrl;
  File? imageFile;

  bool _userRecordExists = false; // New state variable

  final _formKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    fetchUserData();
  }

  Future<void> fetchUserData() async {
    setState(() => isLoading = true);
    try {
      final response =
          await supabase
              .from('users')
              .select()
              .eq('id', widget.userId)
              .maybeSingle(); // Use maybeSingle to handle no record found gracefully

      if (response != null) {
        // User record found, populate controllers
        usernameController.text = response['display_name'] ?? '';
        getintouchIdController.text = response['getintouch_id'] ?? '';
        phoneController.text = response['phone'] ?? '';
        bioController.text = response['bio'] ?? '';
        isPublic = response['is_public'] ?? true;
        profileImageUrl = response['profile_url'];
        _userRecordExists = true; // Mark that the record exists
        debugPrint('DEBUG: Existing user record fetched successfully.');
      } else {
        // No user record found, likely a new user. Keep controllers empty.
        _userRecordExists = false;
        debugPrint(
          'DEBUG: No existing user record found for ${widget.userId}. Assuming new user.',
        );
      }
    } catch (e) {
      debugPrint('ERROR: Error fetching profile: $e');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Error fetching profile: $e',
            style: const TextStyle(color: Colors.white),
          ),
          backgroundColor: AppColors.error,
        ),
      );
    } finally {
      setState(() => isLoading = false);
    }
  }

  Future<bool> isGetInTouchIdUnique(String id) async {
    final res =
        await supabase
            .from('users')
            .select('id')
            .eq('getintouch_id', id)
            .neq('id', widget.userId)
            .maybeSingle();

    return res == null;
  }

  Future<String?> uploadImage(File file) async {
    final fileExt = file.path.split('.').last;
    final fileName = const Uuid().v4();
    final filePath = 'profile_images/$fileName.$fileExt';

    try {
      await supabase.storage.from('avatars').upload(filePath, file);
      final publicUrl = supabase.storage.from('avatars').getPublicUrl(filePath);
      debugPrint('DEBUG: Image uploaded to Storage. URL: $publicUrl');
      return publicUrl;
    } catch (e) {
      debugPrint('ERROR: Supabase Storage Upload Error: $e');
      rethrow;
    }
  }

  Future<void> pickImage() async {
    final pickedFile = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 75,
    );
    if (pickedFile != null) {
      setState(() => imageFile = File(pickedFile.path));
      debugPrint('DEBUG: Image picked successfully: ${pickedFile.path}');
    } else {
      debugPrint('DEBUG: Image picking cancelled.');
    }
  }

  void saveProfileDetails() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => isLoading = true);

    try {
      final id = getintouchIdController.text.trim();
      final String currentGetInTouchId =
          widget.currentUser?['getintouch_id'] as String? ?? '';

      final bool idIsSameAsCurrent = id == currentGetInTouchId;
      final bool idIsGloballyUnique = await isGetInTouchIdUnique(id);

      final bool finalUniquenessCheck = idIsSameAsCurrent || idIsGloballyUnique;

      debugPrint('DEBUG: Entered getintouch_id: $id');
      debugPrint('DEBUG: Current getintouch_id: $currentGetInTouchId');
      debugPrint('DEBUG: Is ID same as current? $idIsSameAsCurrent');
      debugPrint(
        'DEBUG: Is ID globally unique (if different)? $idIsGloballyUnique',
      );
      debugPrint('DEBUG: Final uniqueness check result: $finalUniquenessCheck');

      if (!finalUniquenessCheck) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'GetInTouch ID already taken',
              style: TextStyle(color: Colors.white),
            ),
            backgroundColor: AppColors.error,
          ),
        );
        setState(() => isLoading = false);
        return;
      }

      String? uploadedImageUrl = profileImageUrl;
      if (imageFile != null) {
        debugPrint('DEBUG: Image file is not null, attempting upload...');
        uploadedImageUrl = await uploadImage(imageFile!);
      } else {
        debugPrint(
          'DEBUG: No new image file selected, using existing URL if any: $profileImageUrl',
        );
      }

      final userData = {
        'display_name': usernameController.text.trim(),
        'getintouch_id': id,
        'phone': phoneController.text.trim(),
        'bio': bioController.text.trim(),
        'profile_url': uploadedImageUrl,
        'is_public': isPublic,
        'updated_at': DateTime.now().toIso8601String(),
      };

      debugPrint('DEBUG: Data prepared for operation: $userData');

      if (_userRecordExists) {
        // Update existing record
        debugPrint(
          'DEBUG: User record exists. Attempting UPDATE for ID: ${widget.userId}',
        );
        await supabase.from('users').update(userData).eq('id', widget.userId);
        debugPrint('DEBUG: Update call completed.');
      } else {
        // Insert new record
        // Add the user ID to the data being inserted
        userData['id'] = widget.userId; // Crucial for new inserts
        userData['created_at'] =
            DateTime.now().toIso8601String(); // Add created_at for new inserts

        debugPrint(
          'DEBUG: User record does NOT exist. Attempting INSERT for ID: ${widget.userId}',
        );
        await supabase.from('users').insert(userData);
        debugPrint('DEBUG: Insert call completed.');
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Profile details saved',
            style: TextStyle(color: Colors.white),
          ),
          backgroundColor: AppColors.primary,
        ),
      );

      await Future.delayed(const Duration(seconds: 1));
      Navigator.pop(context);
    } catch (e, stackTrace) {
      debugPrint('ERROR: Full saveProfileDetails exception: $e');
      debugPrint('ERROR: Stack Trace: $stackTrace');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Failed to save profile: $e',
            style: const TextStyle(color: Colors.white),
          ),
          backgroundColor: AppColors.error,
        ),
      );
    } finally {
      setState(() => isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text(
          'Complete Your Profile',
          style: TextStyle(color: Colors.white),
        ),
        backgroundColor: AppColors.primary,
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body:
          isLoading
              ? const Center(
                child: CircularProgressIndicator(color: AppColors.secondary),
              )
              : SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Form(
                  key: _formKey,
                  child: Column(
                    children: [
                      Stack(
                        alignment: Alignment.bottomRight,
                        children: [
                          GestureDetector(
                            onTap: pickImage,
                            child: CircleAvatar(
                              radius: 60,
                              backgroundColor: AppColors.surface,
                              backgroundImage:
                                  imageFile != null
                                      ? FileImage(imageFile!)
                                      : (profileImageUrl != null &&
                                              profileImageUrl!.isNotEmpty
                                          ? NetworkImage(profileImageUrl!)
                                          : const AssetImage(
                                                'assets/default_avatar.png',
                                              )
                                              as ImageProvider),
                              child:
                                  (imageFile == null &&
                                          (profileImageUrl == null ||
                                              profileImageUrl!.isEmpty))
                                      ? Text(
                                        usernameController.text.isNotEmpty
                                            ? usernameController.text[0]
                                                .toUpperCase()
                                            : '?',
                                        style: const TextStyle(
                                          fontSize: 40,
                                          color: AppColors.textPrimary,
                                        ),
                                      )
                                      : null,
                            ),
                          ),
                          Positioned(
                            bottom: 0,
                            right: 4,
                            child: InkWell(
                              onTap: pickImage,
                              child: Container(
                                padding: const EdgeInsets.all(6),
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: AppColors.secondary,
                                ),
                                child: const Icon(
                                  Icons.camera_alt,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 16),
                      TextFormField(
                        controller: usernameController,
                        decoration: InputDecoration(
                          labelText: 'Username',
                          labelStyle: const TextStyle(
                            color: AppColors.textSecondary,
                          ),
                          focusedBorder: const OutlineInputBorder(
                            borderSide: BorderSide(color: AppColors.primary),
                          ),
                          enabledBorder: const OutlineInputBorder(
                            borderSide: BorderSide(color: AppColors.accent),
                          ),
                          fillColor: AppColors.surface,
                          filled: true,
                        ),
                        style: const TextStyle(color: AppColors.textPrimary),
                        validator:
                            (value) =>
                                value == null || value.isEmpty
                                    ? 'Enter a username'
                                    : null,
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: getintouchIdController,
                        decoration: InputDecoration(
                          labelText: 'GetInTouch ID (@handle)',
                          labelStyle: const TextStyle(
                            color: AppColors.textSecondary,
                          ),
                          focusedBorder: const OutlineInputBorder(
                            borderSide: BorderSide(color: AppColors.primary),
                          ),
                          enabledBorder: const OutlineInputBorder(
                            borderSide: BorderSide(color: AppColors.accent),
                          ),
                          fillColor: AppColors.surface,
                          filled: true,
                        ),
                        style: const TextStyle(color: AppColors.textPrimary),
                        validator:
                            (value) =>
                                value == null || value.isEmpty
                                    ? 'Enter a GetInTouch ID'
                                    : null,
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: phoneController,
                        decoration: InputDecoration(
                          labelText: 'Phone Number',
                          labelStyle: const TextStyle(
                            color: AppColors.textSecondary,
                          ),
                          focusedBorder: const OutlineInputBorder(
                            borderSide: BorderSide(color: AppColors.primary),
                          ),
                          enabledBorder: const OutlineInputBorder(
                            borderSide: BorderSide(color: AppColors.accent),
                          ),
                          fillColor: AppColors.surface,
                          filled: true,
                        ),
                        style: const TextStyle(color: AppColors.textPrimary),
                        keyboardType: TextInputType.phone,
                        validator:
                            (value) =>
                                value == null || value.length < 10
                                    ? 'Enter a valid phone number'
                                    : null,
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: bioController,
                        maxLines: 3,
                        decoration: InputDecoration(
                          labelText: 'Bio',
                          labelStyle: const TextStyle(
                            color: AppColors.textSecondary,
                          ),
                          focusedBorder: const OutlineInputBorder(
                            borderSide: BorderSide(color: AppColors.primary),
                          ),
                          enabledBorder: const OutlineInputBorder(
                            borderSide: BorderSide(color: AppColors.accent),
                          ),
                          fillColor: AppColors.surface,
                          filled: true,
                        ),
                        style: const TextStyle(color: AppColors.textPrimary),
                      ),
                      SwitchListTile(
                        value: isPublic,
                        onChanged: (value) => setState(() => isPublic = value),
                        title: const Text(
                          'Public Profile',
                          style: TextStyle(color: AppColors.textPrimary),
                        ),
                        activeColor: AppColors.secondary,
                        inactiveThumbColor: AppColors.accent,
                        inactiveTrackColor: AppColors.surface,
                      ),
                      const SizedBox(height: 20),
                      ElevatedButton(
                        onPressed: isLoading ? null : saveProfileDetails,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 40,
                            vertical: 15,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        child:
                            isLoading
                                ? const CircularProgressIndicator(
                                  color: Colors.white,
                                )
                                : const Text(
                                  'Save Profile',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                      ),
                    ],
                  ),
                ),
              ),
    );
  }
}
