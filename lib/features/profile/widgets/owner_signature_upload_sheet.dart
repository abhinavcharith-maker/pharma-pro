import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/database/app_database.dart';
import '../../../core/services/ai_invoice_service.dart';
import '../../../core/theme/app_theme.dart';

/// Modal bottom sheet for uploading the Pharmacy Owner Signature photo,
/// displaying clear photo + AI quota + internet guidance, verifying active
/// internet, and removing the background using Gemini AI and the shared
/// monthly AI credit pool.
class OwnerSignatureUploadSheet extends StatefulWidget {
  final AppDatabase db;
  final AiInvoiceQuota initialQuota;

  const OwnerSignatureUploadSheet({
    super.key,
    required this.db,
    required this.initialQuota,
  });

  static Future<AiSignatureProcessResponse?> show({
    required BuildContext context,
    required AppDatabase db,
    required AiInvoiceQuota initialQuota,
  }) {
    return showModalBottomSheet<AiSignatureProcessResponse?>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => OwnerSignatureUploadSheet(
        db: db,
        initialQuota: initialQuota,
      ),
    );
  }

  @override
  State<OwnerSignatureUploadSheet> createState() =>
      _OwnerSignatureUploadSheetState();
}

class _OwnerSignatureUploadSheetState extends State<OwnerSignatureUploadSheet> {
  late AiInvoiceQuota _quota;
  Uint8List? _selectedBytes;
  String? _selectedFileName;
  int? _selectedSizeBytes;
  String? _errorMessage;
  bool _isOfflineError = false;
  bool _isProcessing = false;

  @override
  void initState() {
    super.initState();
    _quota = widget.initialQuota;
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  Future<void> _pickPhotoFile() async {
    if (_isProcessing) return;
    try {
      List<PlatformFile> files = [];
      try {
        files = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
        );
      } catch (_) {
        files = await FilePicker.pickFiles(type: FileType.image);
      }

      if (files.isEmpty || !mounted) return;
      final picked = files.first;
      Uint8List? bytes;
      try {
        final readBytes = await picked.readAsBytes();
        if (readBytes.isNotEmpty) {
          bytes = readBytes;
        }
      } catch (_) {}
      if ((bytes == null || bytes.isEmpty) && picked.path != null) {
        final file = File(picked.path!);
        if (await file.exists()) {
          bytes = await file.readAsBytes();
        }
      }

      if (bytes == null || bytes.isEmpty) {
        setState(() {
          _errorMessage = 'Could not read the selected signature photo.';
          _isOfflineError = false;
        });
        return;
      }

      AiInvoiceService.validateSignatureImageBytes(
        bytes: bytes,
        fileName: picked.name,
      );

      if (!mounted) return;
      setState(() {
        _selectedBytes = bytes;
        _selectedFileName = picked.name;
        _selectedSizeBytes = bytes!.length;
        _errorMessage = null;
        _isOfflineError = false;
      });
    } on AiInvoiceException catch (e) {
      if (!mounted) return;
      setState(() {
        _selectedBytes = null;
        _selectedFileName = null;
        _selectedSizeBytes = null;
        _errorMessage = e.message;
        _isOfflineError = e.isOffline;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Unable to open the selected image. Please try again.';
        _isOfflineError = false;
      });
    }
  }

  Future<void> _captureCameraPhoto() async {
    if (_isProcessing) return;
    try {
      final picker = ImagePicker();
      final xFile = await picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 92,
      );
      if (xFile == null || !mounted) return;
      final bytes = await xFile.readAsBytes();
      final name = xFile.name.isNotEmpty ? xFile.name : 'owner_signature.jpg';

      AiInvoiceService.validateSignatureImageBytes(
        bytes: bytes,
        fileName: name,
      );
      if (!mounted) return;
      setState(() {
        _selectedBytes = bytes;
        _selectedFileName = name;
        _selectedSizeBytes = bytes.length;
        _errorMessage = null;
        _isOfflineError = false;
      });
    } on AiInvoiceException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        _isOfflineError = e.isOffline;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Camera capture is unavailable on this device.';
        _isOfflineError = false;
      });
    }
  }

  Future<void> _handleRemoveBackgroundAndSave() async {
    if (_isProcessing || _selectedBytes == null || _selectedFileName == null) {
      return;
    }

    setState(() {
      _isProcessing = true;
      _errorMessage = null;
      _isOfflineError = false;
    });

    try {
      final isOnline = await AiInvoiceService.checkInternetConnectivity();
      if (!isOnline) {
        if (!mounted) return;
        setState(() {
          _isProcessing = false;
          _isOfflineError = true;
          _errorMessage =
              'No internet connection. Please turn on Wi-Fi or mobile data and tap Retry.';
        });
        return;
      }

      final response = await AiInvoiceService.processOwnerSignatureBytes(
        db: widget.db,
        bytes: _selectedBytes!,
        fileName: _selectedFileName!,
      );

      if (!mounted) return;
      Navigator.of(context).pop(response);
    } on AiInvoiceException catch (e) {
      if (!mounted) return;
      if (e.code == 'AI_MONTHLY_LIMIT_REACHED') {
        try {
          _quota = await AiInvoiceService.fetchMonthlyQuota(widget.db);
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _isOfflineError = e.isOffline;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _isOfflineError = false;
        _errorMessage =
            'Unable to process this signature photo right now. Your monthly AI limit was not charged.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final quotaExhausted = _quota.isExhausted;
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final systemNavBottom = MediaQuery.viewPaddingOf(context).bottom;
    final bottomPadding = math.max(viewInsetsBottom, systemNavBottom) + 32.0;

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.xl)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 16, 20, bottomPadding),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.primarySoft,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                      ),
                      child: const Icon(
                        LucideIcons.sparkles,
                        size: 20,
                        color: AppColors.primaryDark,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Upload Signature Photo',
                            style: GoogleFonts.outfit(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            'AI background removal for sales receipt slips',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(LucideIcons.x, size: 20),
                      onPressed: _isProcessing
                          ? null
                          : () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Shared Monthly AI Quota Banner
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: quotaExhausted
                        ? AppColors.error.withValues(alpha: 0.08)
                        : AppColors.primarySoft,
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    border: Border.all(
                      color: quotaExhausted
                          ? AppColors.error.withValues(alpha: 0.3)
                          : AppColors.primary.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            quotaExhausted
                                ? LucideIcons.alertTriangle
                                : LucideIcons.gauge,
                            size: 16,
                            color: quotaExhausted
                                ? AppColors.error
                                : AppColors.primaryDark,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              quotaExhausted
                                  ? 'Monthly AI limit reached (${_quota.limit}/${_quota.limit})'
                                  : '${_quota.remaining} of ${_quota.limit} shared AI credits remaining this month',
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: quotaExhausted
                                    ? AppColors.error
                                    : AppColors.primaryDark,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: _quota.isUnlimited
                                  ? AppColors.success.withValues(alpha: 0.14)
                                  : AppColors.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(
                                AppRadii.full,
                              ),
                            ),
                            child: Text(
                              _quota.isUnlimited ? 'Unlimited' : 'Limited',
                              style: GoogleFonts.inter(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: _quota.isUnlimited
                                    ? AppColors.success
                                    : AppColors.primaryDark,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        quotaExhausted
                            ? 'This shared monthly AI quota (also used by Supplier AI invoice uploads) resets on ${_quota.resetAtDisplay}.'
                            : 'Uploading a signature consumes 1 credit from your shared monthly AI quota (same pool used in Supplier Management). Resets on ${_quota.resetAtDisplay}.',
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Proper Signature Photo & Internet Guidance
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'How to take & upload a clean signature photo',
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      _GuideBullet(
                        text:
                            'Sign clearly with dark black or dark blue pen on plain unlined white paper.',
                      ),
                      const SizedBox(height: 4),
                      _GuideBullet(
                        text:
                            'Take the photo in bright, even lighting and frame/crop closely around the signature.',
                      ),
                      const SizedBox(height: 4),
                      _GuideBullet(
                        text:
                            'Turn on your Internet connection: AI removes the background, compacts the file to a tiny transparent PNG, and places it directly above "Pharmacy Owner Signature" on transaction slips.',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                if (quotaExhausted) ...[
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Close'),
                    ),
                  ),
                ] else ...[
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('btn_sig_pick_gallery'),
                          onPressed: _isProcessing ? null : _pickPhotoFile,
                          icon: const Icon(LucideIcons.image, size: 18),
                          label: const Text('Choose Photo'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('btn_sig_take_camera'),
                          onPressed: _isProcessing ? null : _captureCameraPhoto,
                          icon: const Icon(LucideIcons.camera, size: 18),
                          label: const Text('Camera'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Center(
                    child: Text(
                      'Supported formats: JPG, JPEG, PNG, WEBP • Uses 1 shared AI credit on success',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        color: AppColors.textMuted,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),

                  if (_selectedBytes != null && _selectedFileName != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                LucideIcons.image,
                                size: 18,
                                color: AppColors.primary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '${_selectedFileName!} (${_formatSize(_selectedSizeBytes ?? _selectedBytes!.length)})',
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textPrimary,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (!_isProcessing)
                                IconButton(
                                  icon: const Icon(LucideIcons.trash2, size: 17),
                                  color: AppColors.textMuted,
                                  onPressed: () {
                                    setState(() {
                                      _selectedBytes = null;
                                      _selectedFileName = null;
                                      _selectedSizeBytes = null;
                                      _errorMessage = null;
                                      _isOfflineError = false;
                                    });
                                  },
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Container(
                            width: double.infinity,
                            height: 80,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(AppRadii.sm),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(AppRadii.sm),
                              child: Image.memory(
                                _selectedBytes!,
                                height: 74,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  if (_errorMessage != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.error.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(
                          color: AppColors.error.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                _isOfflineError
                                    ? LucideIcons.wifiOff
                                    : LucideIcons.alertCircle,
                                size: 17,
                                color: AppColors.error,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _errorMessage!,
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    color: AppColors.error,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (_isOfflineError) ...[
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: () =>
                                      AiInvoiceService.openInternetSettings(),
                                  icon: const Icon(
                                    LucideIcons.settings,
                                    size: 15,
                                  ),
                                  label: const Text('Network Settings'),
                                ),
                                ElevatedButton.icon(
                                  onPressed: _handleRemoveBackgroundAndSave,
                                  icon: const Icon(
                                    LucideIcons.refreshCw,
                                    size: 15,
                                  ),
                                  label: const Text('Retry'),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      key: const Key('btn_sig_process_ai'),
                      onPressed: (_isProcessing || _selectedBytes == null)
                          ? null
                          : _handleRemoveBackgroundAndSave,
                      icon: _isProcessing
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(LucideIcons.sparkles, size: 18),
                      label: Text(
                        _isProcessing
                            ? 'Removing Background...'
                            : 'Remove Background & Save',
                        style: GoogleFonts.outfit(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GuideBullet extends StatelessWidget {
  final String text;
  const _GuideBullet({required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Container(
            width: 5,
            height: 5,
            decoration: const BoxDecoration(
              color: AppColors.primary,
              shape: BoxShape.circle,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: GoogleFonts.inter(
              fontSize: 11.5,
              color: AppColors.textSecondary,
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }
}
