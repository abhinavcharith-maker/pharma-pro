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

/// Modal bottom sheet for selecting an invoice (PDF/JPG/JPEG/PNG), checking
/// monthly AI allowance, verifying connectivity, and sending to Gemini 3.8.
class AiInvoiceUploadSheet extends StatefulWidget {
  final SupplierSummary supplier;
  final AppDatabase db;
  final AiInvoiceQuota initialQuota;
  final VoidCallback onSwitchToManual;

  const AiInvoiceUploadSheet({
    super.key,
    required this.supplier,
    required this.db,
    required this.initialQuota,
    required this.onSwitchToManual,
  });

  static Future<AiInvoiceAnalysisResponse?> show({
    required BuildContext context,
    required SupplierSummary supplier,
    required AppDatabase db,
    required AiInvoiceQuota initialQuota,
    required VoidCallback onSwitchToManual,
  }) {
    return showModalBottomSheet<AiInvoiceAnalysisResponse?>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => AiInvoiceUploadSheet(
        supplier: supplier,
        db: db,
        initialQuota: initialQuota,
        onSwitchToManual: onSwitchToManual,
      ),
    );
  }

  @override
  State<AiInvoiceUploadSheet> createState() => _AiInvoiceUploadSheetState();
}

class _AiInvoiceUploadSheetState extends State<AiInvoiceUploadSheet> {
  late AiInvoiceQuota _quota;
  Uint8List? _selectedBytes;
  String? _selectedFileName;
  int? _selectedSizeBytes;
  String? _errorMessage;
  bool _isOfflineError = false;
  bool _isAnalyzing = false;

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

  Future<void> _pickFile() async {
    if (_isAnalyzing) return;
    try {
      List<PlatformFile> files = [];
      try {
        files = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png'],
        );
      } catch (_) {
        files = await FilePicker.pickFiles(type: FileType.any);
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
          _errorMessage = 'Could not read the selected invoice file.';
          _isOfflineError = false;
        });
        return;
      }

      AiInvoiceService.validateInvoiceBytes(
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
        _errorMessage = 'Unable to open the selected file. Please try again.';
        _isOfflineError = false;
      });
    }
  }

  Future<void> _captureInvoicePhoto() async {
    if (_isAnalyzing) return;
    try {
      final picker = ImagePicker();
      final xFile = await picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 92,
      );
      if (xFile == null || !mounted) return;
      final bytes = await xFile.readAsBytes();
      final name = xFile.name.isNotEmpty ? xFile.name : 'invoice_photo.jpg';

      AiInvoiceService.validateInvoiceBytes(bytes: bytes, fileName: name);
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

  Future<void> _handleSendAndAnalyze() async {
    if (_isAnalyzing || _selectedBytes == null || _selectedFileName == null) {
      return;
    }

    setState(() {
      _isAnalyzing = true;
      _errorMessage = null;
      _isOfflineError = false;
    });

    try {
      final isOnline = await AiInvoiceService.checkInternetConnectivity();
      if (!isOnline) {
        if (!mounted) return;
        setState(() {
          _isAnalyzing = false;
          _isOfflineError = true;
          _errorMessage =
              'No internet connection. Please turn on Wi-Fi or mobile data and tap Retry.';
        });
        return;
      }

      final response = await AiInvoiceService.analyzeInvoiceBytes(
        db: widget.db,
        bytes: _selectedBytes!,
        fileName: _selectedFileName!,
        supplierNameHint: widget.supplier.supplier.name,
      );

      if (!mounted) return;
      Navigator.of(context).pop(response);
    } on AiInvoiceException catch (e) {
      if (!mounted) return;
      setState(() {
        _isAnalyzing = false;
        _errorMessage = e.message;
        _isOfflineError = e.isOffline;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isAnalyzing = false;
        _isOfflineError = false;
        _errorMessage =
            'Unable to analyze this invoice right now. Your monthly AI limit was not charged.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final quotaExhausted = _quota.isExhausted;
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final systemNavBottom = MediaQuery.viewPaddingOf(context).bottom;
    final bottomPadding = math.max(viewInsetsBottom, systemNavBottom) + 32.0;

    return PopScope(
      canPop: !_isAnalyzing,
      child: Container(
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
                    color: const Color(0xFFEEF2FF),
                    borderRadius: BorderRadius.circular(AppRadii.md),
                  ),
                  child: const Icon(
                    LucideIcons.sparkles,
                    size: 20,
                    color: Color(0xFF4F46E5),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Upload Supplier Invoice',
                        style: GoogleFonts.outfit(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        widget.supplier.supplier.name,
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(LucideIcons.x, size: 20),
                  onPressed:
                      _isAnalyzing ? null : () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Monthly Quota Banner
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
                        color:
                            quotaExhausted ? AppColors.error : AppColors.primaryDark,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          quotaExhausted
                              ? 'Monthly AI limit reached (${_quota.limit}/${_quota.limit})'
                              : '${_quota.remaining} of ${_quota.limit} AI invoice analyses remaining this month',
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
                          borderRadius: BorderRadius.circular(AppRadii.full),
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
                  const SizedBox(height: 4),
                  Text(
                    quotaExhausted
                        ? 'Your ${_quota.limit} monthly AI invoice analyses will reset on ${_quota.resetAtDisplay}. Manual purchase entry remains unlimited.'
                        : 'Resets on ${_quota.resetAtDisplay}. Failed analyses do not consume your monthly allowance.',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            if (quotaExhausted) ...[
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.onSwitchToManual();
                  },
                  icon: const Icon(LucideIcons.keyboard, size: 18),
                  label: const Text('Enter Purchase Manually'),
                ),
              ),
            ] else ...[
              // File Selection Buttons
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('btn_ai_select_invoice_file'),
                      onPressed: _isAnalyzing ? null : _pickFile,
                      icon: const Icon(LucideIcons.fileUp, size: 18),
                      label: const Text('Select Invoice'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('btn_ai_capture_invoice_photo'),
                      onPressed: _isAnalyzing ? null : _captureInvoicePhoto,
                      icon: const Icon(LucideIcons.camera, size: 18),
                      label: const Text('Camera'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Supported formats: PDF, JPG, JPEG, PNG (max 15 MB)',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 14),

              // Selected File Card
              if (_selectedFileName != null && _selectedSizeBytes != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _selectedFileName!.toLowerCase().endsWith('.pdf')
                            ? LucideIcons.fileText
                            : LucideIcons.image,
                        size: 20,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _selectedFileName!,
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              _formatSize(_selectedSizeBytes!),
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!_isAnalyzing)
                        IconButton(
                          icon: const Icon(LucideIcons.trash2, size: 18),
                          color: AppColors.textMuted,
                          onPressed: () {
                            setState(() {
                              _selectedBytes = null;
                              _selectedFileName = null;
                              _selectedSizeBytes = null;
                              _errorMessage = null;
                            });
                          },
                        ),
                    ],
                  ),
                ),

              // Error / Offline Banner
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
                              icon: const Icon(LucideIcons.settings, size: 15),
                              label: const Text('Network Settings'),
                            ),
                            ElevatedButton.icon(
                              onPressed: _handleSendAndAnalyze,
                              icon: const Icon(LucideIcons.refreshCw, size: 15),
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

              // Send / Analyze Action Button
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  key: const Key('btn_ai_send_analyze'),
                  onPressed: (_isAnalyzing || _selectedBytes == null)
                      ? null
                      : _handleSendAndAnalyze,
                  icon: _isAnalyzing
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
                    _isAnalyzing ? 'Analyzing Invoice...' : 'Send / Analyze',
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
              if (_isAnalyzing) ...[
                const SizedBox(height: 8),
                Center(
                  child: Text(
                    'Extracting all medicine items... Large invoices (40+ items) may take 1–2 minutes.',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 8),
            ],
          ],
        ),
            ),
          ),
        ),
      ),
    );
  }
}
