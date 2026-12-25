import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/database/app_database.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/indian_date_formatter.dart';
import '../../core/widgets/reusable_widgets.dart';

sealed class ExpiryAlertItem {
  DateTime get expiryDate;
  int get reminderDays;
  DateTime get sortTimestamp;
  String get reminderKey;
}

class MedicineBatchAlertItem extends ExpiryAlertItem {
  final Medicine med;
  final MedicineBatch batch;
  MedicineBatchAlertItem({required this.med, required this.batch});

  @override
  DateTime get expiryDate => batch.expiryDate;
  @override
  int get reminderDays => batch.reminderDays;
  @override
  DateTime get sortTimestamp =>
      batch.createdAt.isAfter(med.updatedAt) ? batch.createdAt : med.updatedAt;
  @override
  String get reminderKey => batch.id.toString();
}

class StandaloneExpiryAlertItem extends ExpiryAlertItem {
  final StandaloneExpiryRecord record;
  StandaloneExpiryAlertItem({required this.record});

  @override
  DateTime get expiryDate => record.expiryDate;
  @override
  int get reminderDays => record.reminderDays;
  @override
  DateTime get sortTimestamp => record.updatedAt.isAfter(record.createdAt)
      ? record.updatedAt
      : record.createdAt;
  @override
  String get reminderKey => 'standalone_${record.id}';
}

class NotificationsScreen extends ConsumerStatefulWidget {
  final String? initialCategory;

  const NotificationsScreen({super.key, this.initialCategory});

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    int initialIndex = 0;
    if (widget.initialCategory == 'outOfStock') {
      initialIndex = 0;
    } else if (widget.initialCategory == 'lowStock') {
      initialIndex = 1;
    } else if (widget.initialCategory == 'expiringSoon') {
      initialIndex = 2;
    } else if (widget.initialCategory == 'expired') {
      initialIndex = 3;
    }
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: initialIndex,
    );
    _tabController.addListener(_handleTabChange);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _markCategoryAsSeen(initialIndex);
    });
  }

  void _handleTabChange() {
    if (!_tabController.indexIsChanging) {
      _markCategoryAsSeen(_tabController.index);
    }
  }

  void _markCategoryAsSeen(int index) {
    if (!mounted) return;
    final catKey = switch (index) {
      0 => 'outOfStock',
      1 => 'lowStock',
      2 => 'expiringSoon',
      3 => 'expired',
      _ => 'outOfStock',
    };
    ref.read(databaseProvider).markReminderCategoryAsSeen(catKey);
  }

  @override
  void didUpdateWidget(covariant NotificationsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialCategory != oldWidget.initialCategory &&
        widget.initialCategory != null) {
      int newIndex = 0;
      if (widget.initialCategory == 'outOfStock') {
        newIndex = 0;
      } else if (widget.initialCategory == 'lowStock') {
        newIndex = 1;
      } else if (widget.initialCategory == 'expiringSoon') {
        newIndex = 2;
      } else if (widget.initialCategory == 'expired') {
        newIndex = 3;
      }
      if (_tabController.index != newIndex) {
        _tabController.animateTo(newIndex);
        _markCategoryAsSeen(newIndex);
      }
    }
  }

  @override
  void dispose() {
    _tabController.removeListener(_handleTabChange);
    _tabController.dispose();
    super.dispose();
  }

  void _navigateToInventory(int medId, InventoryFilterCategory category) {
    ref.read(inventoryFilterCategoryProvider.notifier).state = category;
    ref.read(inventorySearchQueryProvider.notifier).state = '';
    ref.read(highlightedMedicineIdProvider.notifier).state = medId;
    if (!mounted) return;
    try {
      if (context.canPop()) {
        context.pop();
      }
    } catch (_) {
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    }
    navigateToPrimarySection(ref, context, 2);
  }

  @override
  Widget build(BuildContext context) {
    final totalCountsAsync = ref.watch(notificationCountsStreamProvider);
    final seenKeysAsync = ref.watch(seenReminderKeysStreamProvider);
    final medicinesAsync = ref.watch(medicinesWithStockStreamProvider);
    final standaloneAsync = ref.watch(allStandaloneExpiryRecordsStreamProvider);

    final totalCounts = totalCountsAsync.asData?.value;
    final seenKeys = seenKeysAsync.asData?.value ?? <String>{};
    final standaloneRecords =
        standaloneAsync.asData?.value ?? <StandaloneExpiryRecord>[];

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        flexibleSpace: Container(
          decoration: const BoxDecoration(gradient: AppColors.heroGradient),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(LucideIcons.arrowLeft, color: Colors.white),
          tooltip: 'Back to Dashboard',
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              navigateToPrimarySection(ref, context, 0);
            }
          },
        ),
        title: Text(
          'Operational Alerts',
          style: GoogleFonts.outfit(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white.withValues(alpha: 0.65),
          indicatorColor: AppColors.cyanVibrant,
          indicatorWeight: 3,
          indicatorSize: TabBarIndicatorSize.tab,
          labelStyle: GoogleFonts.outfit(
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
          tabs: [
            Tab(text: 'Out of Stock (${totalCounts?.outOfStock ?? 0})'),
            Tab(text: 'Low Stock (${totalCounts?.lowStock ?? 0})'),
            Tab(text: 'Expiring Soon (${totalCounts?.expiringSoon ?? 0})'),
            Tab(text: 'Expired (${totalCounts?.expired ?? 0})'),
          ],
        ),
      ),
      body: medicinesAsync.when(
        data: (allMeds) {
          final now = DateTime.now();

          // 1. Out of stock (§14: exclude never-stocked catalogue items & dismissed reminders, latest updated first)
          final outOfStockList = allMeds.where((m) => m.isOutOfStock).toList();
          outOfStockList.sort((a, b) {
            final cmp = b.medicine.updatedAt.compareTo(a.medicine.updatedAt);
            if (cmp != 0) return cmp;
            return b.medicine.createdAt.compareTo(a.medicine.createdAt);
          });

          // 2. Low stock (latest updated first)
          final lowStockList = allMeds.where((m) => m.isLowStock).toList();
          lowStockList.sort((a, b) {
            final cmp = b.medicine.updatedAt.compareTo(a.medicine.updatedAt);
            if (cmp != 0) return cmp;
            return b.medicine.createdAt.compareTo(a.medicine.createdAt);
          });

          // 3. Expiring Soon
          final expiringSoonBatches = <ExpiryAlertItem>[];
          // 4. Expired
          final expiredBatches = <ExpiryAlertItem>[];

          for (final item in allMeds) {
            for (final b in item.batches) {
              if (AppDatabase.isAlertableBatch(b)) {
                if (IndianDateFormatter.isBatchExpired(b.expiryDate, now)) {
                  expiredBatches.add(
                    MedicineBatchAlertItem(med: item.medicine, batch: b),
                  );
                } else if (IndianDateFormatter.isBatchExpiringSoon(
                  b.expiryDate,
                  b.reminderDays,
                  now,
                )) {
                  expiringSoonBatches.add(
                    MedicineBatchAlertItem(med: item.medicine, batch: b),
                  );
                }
              }
            }
          }

          for (final s in standaloneRecords) {
            if (IndianDateFormatter.isBatchExpired(s.expiryDate, now)) {
              expiredBatches.add(StandaloneExpiryAlertItem(record: s));
            } else if (IndianDateFormatter.isBatchExpiringSoon(
              s.expiryDate,
              s.reminderDays,
              now,
            )) {
              expiringSoonBatches.add(StandaloneExpiryAlertItem(record: s));
            }
          }

          // Sort Expiring Soon: LATEST UPDATED/ADDED REMINDER FIRST (§4)
          expiringSoonBatches.sort((a, b) {
            final cmp = b.sortTimestamp.compareTo(a.sortTimestamp);
            if (cmp != 0) return cmp;
            return b.reminderKey.compareTo(a.reminderKey);
          });

          // Sort Expired: LATEST UPDATED/ADDED REMINDER FIRST (§4)
          expiredBatches.sort((a, b) {
            final cmp = b.sortTimestamp.compareTo(a.sortTimestamp);
            if (cmp != 0) return cmp;
            return b.reminderKey.compareTo(a.reminderKey);
          });

          return TabBarView(
            controller: _tabController,
            children: [
              // Out of stock Tab (§14)
              _buildMedicineAlertList(
                items: outOfStockList,
                emptyTitle: 'No Out of Stock Medicines',
                emptyDesc: 'All medicines have available stock or reminders have been dismissed.',
                badgeType: StockStatusType.outOfStock,
                seenKeys: seenKeys,
                isOutOfStock: true,
              ),

              // Low stock Tab
              _buildMedicineAlertList(
                items: lowStockList,
                emptyTitle: 'No Low Stock Warnings',
                emptyDesc:
                    'Inventory levels are currently above minimum thresholds.',
                badgeType: StockStatusType.lowStock,
                seenKeys: seenKeys,
                isOutOfStock: false,
              ),

              // Expiring Soon Tab
              _buildBatchAlertList(
                records: expiringSoonBatches,
                emptyTitle: 'No Expiring Medicines',
                emptyDesc: 'No batches expiring within reminder periods.',
                badgeType: StockStatusType.expiringSoon,
                seenKeys: seenKeys,
              ),

              // Expired Tab
              _buildBatchAlertList(
                records: expiredBatches,
                emptyTitle: 'No Expired Medicines',
                emptyDesc: 'No expired batches currently in active stock.',
                badgeType: StockStatusType.expired,
                seenKeys: seenKeys,
              ),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text('Error: $err')),
      ),
    );
  }

  Widget _buildMedicineAlertList({
    required List<MedicineWithStock> items,
    required String emptyTitle,
    required String emptyDesc,
    required StockStatusType badgeType,
    required Set<String> seenKeys,
    bool isOutOfStock = false,
  }) {
    if (items.isEmpty) {
      return EmptyStateView(
        icon: LucideIcons.checkCircle2,
        title: emptyTitle,
        description: emptyDesc,
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      physics: const BouncingScrollPhysics(),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        final med = item.medicine;
        final key = isOutOfStock
            ? 'outOfStock_${med.id}'
            : 'lowStock_${med.id}';
        final isRead = seenKeys.contains(key);

        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TactileCard(
            onTap: () {
              HapticFeedback.lightImpact();
              _navigateToInventory(
                med.id,
                isOutOfStock
                    ? InventoryFilterCategory.outOfStock
                    : InventoryFilterCategory.lowStock,
              );
            },
            padding: const EdgeInsets.all(16),
            border: !isRead
                ? Border.all(
                    color:
                        (badgeType == StockStatusType.outOfStock
                                ? AppColors.outOfStock
                                : AppColors.lowStock)
                            .withValues(alpha: 0.45),
                    width: 1.5,
                  )
                : Border.all(color: AppColors.border, width: 1),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: badgeType == StockStatusType.outOfStock
                            ? AppColors.outOfStockBg
                            : AppColors.lowStockBg,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        badgeType == StockStatusType.outOfStock
                            ? LucideIcons.alertCircle
                            : LucideIcons.alertTriangle,
                        color: badgeType == StockStatusType.outOfStock
                            ? AppColors.outOfStock
                            : AppColors.lowStock,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  med.name,
                                  style: GoogleFonts.outfit(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (!isRead) ...[
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.primarySoft,
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(
                                          color: AppColors.primary.withValues(
                                            alpha: 0.35,
                                          ),
                                        ),
                                      ),
                                      child: Text(
                                        'NEW',
                                        style: GoogleFonts.inter(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.primaryDark,
                                          letterSpacing: 0.4,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  StatusBadge(type: badgeType),
                                ],
                              ),
                            ],
                          ),
                          if (!isOutOfStock) ...[
                            const SizedBox(height: 4),
                            Text(
                              'Quantity: ${item.totalStock.toInt()} units',
                              style: GoogleFonts.outfit(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppColors.lowStock,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(height: 1, color: AppColors.border),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: PlacementChip(
                          placement: med.placement,
                          medicineName: med.name,
                        ),
                      ),
                    ),
                    if (isOutOfStock) ...[
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () async {
                          final confirm = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  AppRadii.xl,
                                ),
                              ),
                              title: Row(
                                children: [
                                  const Icon(
                                    LucideIcons.bellOff,
                                    color: AppColors.error,
                                    size: 22,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Remove from Reminder?',
                                      style: GoogleFonts.outfit(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 18,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              content: Text(
                                'Remove "${med.name}" from the out-of-stock reminder? The medicine profile remains safely stored in inventory.',
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text('Cancel'),
                                ),
                                ElevatedButton(
                                  onPressed: () => Navigator.pop(ctx, true),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppColors.error,
                                    foregroundColor: Colors.white,
                                  ),
                                  child: const Text('Remove'),
                                ),
                              ],
                            ),
                          );

                          if (confirm == true) {
                            await ref
                                .read(databaseProvider)
                                .dismissOutOfStockReminder(med.id);
                            HapticFeedback.mediumImpact();
                            if (context.mounted) {
                              await showOperationSuccessDialog(
                                context: context,
                                title: 'Removed from Reminder',
                                subtitle:
                                    '${med.name} was removed from the out-of-stock reminder.',
                                isDestructive: true,
                              );
                            }
                          }
                        },
                        borderRadius: BorderRadius.circular(AppRadii.full),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.errorBg,
                            borderRadius: BorderRadius.circular(AppRadii.full),
                            border: Border.all(
                              color: AppColors.error.withValues(alpha: 0.25),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                LucideIcons.bellOff,
                                size: 12,
                                color: AppColors.error,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                'Remove from Reminder',
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.error,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBatchAlertList({
    required List<ExpiryAlertItem> records,
    required String emptyTitle,
    required String emptyDesc,
    required StockStatusType badgeType,
    required Set<String> seenKeys,
  }) {
    if (records.isEmpty) {
      return EmptyStateView(
        icon: LucideIcons.checkCircle2,
        title: emptyTitle,
        description: emptyDesc,
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      physics: const BouncingScrollPhysics(),
      itemCount: records.length,
      itemBuilder: (context, index) {
        final r = records[index];
        final key = badgeType == StockStatusType.expired
            ? 'expired_${r.reminderKey}'
            : 'expiringSoon_${r.reminderKey}';
        final isRead = seenKeys.contains(key);

        if (r is MedicineBatchAlertItem) {
          final med = r.med;
          final batch = r.batch;
          final isLinkedOperational = AppDatabase.isOperationalMedicine(med);
          final hasAssignedPlacement =
              med.placement.trim().isNotEmpty && med.placement.trim() != '-';

          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: TactileCard(
              padding: const EdgeInsets.all(16),
              border: !isRead
                  ? Border.all(
                      color:
                          (badgeType == StockStatusType.expired
                                  ? AppColors.expired
                                  : AppColors.expiringSoon)
                              .withValues(alpha: 0.45),
                      width: 1.5,
                    )
                  : Border.all(color: AppColors.border, width: 1),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: badgeType == StockStatusType.expired
                              ? AppColors.expiredBg
                              : AppColors.expiringSoonBg,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          badgeType == StockStatusType.expired
                              ? LucideIcons.ban
                              : LucideIcons.clock,
                          color: badgeType == StockStatusType.expired
                              ? AppColors.expired
                              : AppColors.expiringSoon,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    'BATCH: ${batch.batchNumber}',
                                    style: GoogleFonts.outfit(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.textPrimary,
                                      letterSpacing: 0.3,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (!isRead) ...[
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppColors.primarySoft,
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                          border: Border.all(
                                            color: AppColors.primary.withValues(
                                              alpha: 0.35,
                                            ),
                                          ),
                                        ),
                                        child: Text(
                                          'NEW',
                                          style: GoogleFonts.inter(
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w800,
                                            color: AppColors.primaryDark,
                                            letterSpacing: 0.4,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                    ],
                                    StatusBadge(type: badgeType),
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              med.name,
                              style: GoogleFonts.outfit(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 6),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    badgeType == StockStatusType.expired
                                        ? 'Expired: ${IndianDateFormatter.formatMonthYear(batch.expiryDate)}'
                                        : 'Expires: ${IndianDateFormatter.formatMonthYear(batch.expiryDate)}',
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color:
                                          badgeType == StockStatusType.expired
                                          ? AppColors.expired
                                          : AppColors.expiringSoon,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                InkWell(
                                  onTap: () async {
                                    final confirm = await showDialog<bool>(
                                      context: context,
                                      builder: (ctx) => AlertDialog(
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            AppRadii.xl,
                                          ),
                                        ),
                                        title: Row(
                                          children: [
                                            const Icon(
                                              LucideIcons.alertTriangle,
                                              color: AppColors.error,
                                              size: 22,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                'Delete Batch?',
                                                style: GoogleFonts.outfit(
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 18,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        content: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'BATCH: ${batch.batchNumber}',
                                              style: GoogleFonts.outfit(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              'Medicine: ${med.name}',
                                              style: GoogleFonts.inter(
                                                fontSize: 13,
                                                color: AppColors.textSecondary,
                                              ),
                                            ),
                                            const SizedBox(height: 10),
                                            Container(
                                              padding: const EdgeInsets.all(10),
                                              decoration: BoxDecoration(
                                                color: AppColors.errorBg,
                                                borderRadius:
                                                    BorderRadius.circular(
                                                      AppRadii.sm,
                                                    ),
                                                border: Border.all(
                                                  color: AppColors.error
                                                      .withValues(alpha: 0.25),
                                                ),
                                              ),
                                              child: Text(
                                                'This will permanently remove this batch record. The medicine profile itself and other batches will remain completely intact.',
                                                style: GoogleFonts.inter(
                                                  fontSize: 12,
                                                  color: AppColors.error,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(ctx, false),
                                            child: const Text('Cancel'),
                                          ),
                                          ElevatedButton(
                                            onPressed: () =>
                                                Navigator.pop(ctx, true),
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor: AppColors.error,
                                              foregroundColor: Colors.white,
                                            ),
                                            child: const Text('Delete Batch'),
                                          ),
                                        ],
                                      ),
                                    );

                                    if (confirm == true) {
                                      await ref
                                          .read(databaseProvider)
                                          .deleteBatch(batch.id);
                                      ref.invalidate(medicinesWithStockStreamProvider);
                                      ref.invalidate(activeMedicinesStreamProvider);
                                      ref.invalidate(sellMedicinesStreamProvider);
                                      HapticFeedback.heavyImpact();
                                      if (context.mounted) {
                                        await showOperationSuccessDialog(
                                          context: context,
                                          title: 'Batch Deleted',
                                          subtitle:
                                              'Batch ${batch.batchNumber} of ${med.name} was removed.',
                                          isDestructive: true,
                                        );
                                      }
                                    }
                                  },
                                  borderRadius: BorderRadius.circular(
                                    AppRadii.full,
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppColors.errorBg,
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.full,
                                      ),
                                      border: Border.all(
                                        color: AppColors.error.withValues(
                                          alpha: 0.25,
                                        ),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          LucideIcons.trash2,
                                          size: 12,
                                          color: AppColors.error,
                                        ),
                                        const SizedBox(width: 5),
                                        Text(
                                          'Delete Batch',
                                          style: GoogleFonts.inter(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.error,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (isLinkedOperational) ...[
                    const SizedBox(height: 10),
                    const Divider(height: 1, color: AppColors.border),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: PlacementChip(
                        placement: hasAssignedPlacement
                            ? med.placement.trim()
                            : 'Not assigned',
                        medicineName: med.name,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        } else if (r is StandaloneExpiryAlertItem) {
          final s = r.record;

          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: TactileCard(
              padding: const EdgeInsets.all(16),
              border: !isRead
                  ? Border.all(
                      color:
                          (badgeType == StockStatusType.expired
                                  ? AppColors.expired
                                  : AppColors.expiringSoon)
                              .withValues(alpha: 0.45),
                      width: 1.5,
                    )
                  : Border.all(color: AppColors.border, width: 1),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: badgeType == StockStatusType.expired
                          ? AppColors.expiredBg
                          : AppColors.expiringSoonBg,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      badgeType == StockStatusType.expired
                          ? LucideIcons.ban
                          : LucideIcons.clock,
                      color: badgeType == StockStatusType.expired
                          ? AppColors.expired
                          : AppColors.expiringSoon,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                'BATCH: ${s.batchNumber}',
                                style: GoogleFonts.outfit(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textPrimary,
                                  letterSpacing: 0.3,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!isRead) ...[
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppColors.primarySoft,
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(
                                        color: AppColors.primary.withValues(
                                          alpha: 0.35,
                                        ),
                                      ),
                                    ),
                                    child: Text(
                                      'NEW',
                                      style: GoogleFonts.inter(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.primaryDark,
                                        letterSpacing: 0.4,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                StatusBadge(type: badgeType),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          s.medicineName,
                          style: GoogleFonts.outfit(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                badgeType == StockStatusType.expired
                                    ? 'Expired: ${IndianDateFormatter.formatMonthYear(s.expiryDate)}'
                                    : 'Expires: ${IndianDateFormatter.formatMonthYear(s.expiryDate)}',
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: badgeType == StockStatusType.expired
                                      ? AppColors.expired
                                      : AppColors.expiringSoon,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            InkWell(
                              onTap: () async {
                                final confirm = await showDialog<bool>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.xl,
                                      ),
                                    ),
                                    title: Row(
                                      children: [
                                        const Icon(
                                          LucideIcons.alertTriangle,
                                          color: AppColors.error,
                                          size: 22,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            'Delete Expiry Tracking?',
                                            style: GoogleFonts.outfit(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 18,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    content: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'BATCH: ${s.batchNumber}',
                                          style: GoogleFonts.outfit(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          'Medicine: ${s.medicineName}',
                                          style: GoogleFonts.inter(
                                            fontSize: 13,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        Container(
                                          padding: const EdgeInsets.all(10),
                                          decoration: BoxDecoration(
                                            color: AppColors.errorBg,
                                            borderRadius: BorderRadius.circular(
                                              AppRadii.sm,
                                            ),
                                            border: Border.all(
                                              color: AppColors.error.withValues(
                                                alpha: 0.25,
                                              ),
                                            ),
                                          ),
                                          child: Text(
                                            'This will permanently remove this expiry tracking record. No medicine inventory or stock is affected.',
                                            style: GoogleFonts.inter(
                                              fontSize: 12,
                                              color: AppColors.error,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.pop(ctx, false),
                                        child: const Text('Cancel'),
                                      ),
                                      ElevatedButton(
                                        onPressed: () =>
                                            Navigator.pop(ctx, true),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: AppColors.error,
                                          foregroundColor: Colors.white,
                                        ),
                                        child: const Text('Delete Tracking'),
                                      ),
                                    ],
                                  ),
                                );

                                if (confirm == true) {
                                  await ref
                                      .read(databaseProvider)
                                      .deleteStandaloneExpiryRecord(s.id);
                                  HapticFeedback.heavyImpact();
                                  if (context.mounted) {
                                    await showOperationSuccessDialog(
                                      context: context,
                                      title: 'Tracking Removed',
                                      subtitle:
                                          'Expiry tracking for ${s.medicineName} (Batch: ${s.batchNumber}) was removed.',
                                      isDestructive: true,
                                    );
                                  }
                                }
                              },
                              borderRadius: BorderRadius.circular(
                                AppRadii.full,
                              ),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.errorBg,
                                  borderRadius: BorderRadius.circular(
                                    AppRadii.full,
                                  ),
                                  border: Border.all(
                                    color: AppColors.error.withValues(
                                      alpha: 0.25,
                                    ),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      LucideIcons.trash2,
                                      size: 12,
                                      color: AppColors.error,
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      'Delete Tracking',
                                      style: GoogleFonts.inter(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.error,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return const SizedBox.shrink();
      },
    );
  }
}
