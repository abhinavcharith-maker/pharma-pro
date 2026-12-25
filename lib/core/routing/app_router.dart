import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../database/app_database.dart';
import '../../features/navigation/main_swipe_navigation_screen.dart';
import '../../features/purchases/new_purchase_screen.dart';
import '../../features/backup_restore/backup_restore_screen.dart';
import '../../features/notifications/notifications_screen.dart';
import '../../features/profile/profile_screen.dart';
import '../models/receipt_extracted_item.dart';
import '../../features/purchases/receipt_review_screen.dart';

/// Established primary-workflow page transition builder (180ms subtle fade + vertical slide).
/// Reuses the exact duration (180ms), curves, and subtle offset used by primary sections.
CustomTransitionPage<T> buildPrimaryWorkflowTransitionPage<T>({
  required LocalKey key,
  required Widget child,
  String? name,
  Object? arguments,
  String? restorationId,
}) {
  return CustomTransitionPage<T>(
    key: key,
    name: name,
    arguments: arguments,
    restorationId: restorationId,
    child: child,
    transitionDuration: const Duration(milliseconds: 180),
    reverseTransitionDuration: const Duration(milliseconds: 180),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curvedAnimation = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeOutCubic,
      );

      final curvedSecondary = CurvedAnimation(
        parent: secondaryAnimation,
        curve: const Interval(0.0, 0.45, curve: Curves.easeOut),
        reverseCurve: const Interval(0.0, 1.0, curve: Curves.easeOutCubic),
      );

      return FadeTransition(
        opacity: Tween<double>(begin: 1.0, end: 0.0).animate(curvedSecondary),
        child: SlideTransition(
          position:
              Tween<Offset>(
                begin: Offset.zero,
                end: const Offset(0.0, 0.015),
              ).animate(
                CurvedAnimation(
                  parent: secondaryAnimation,
                  curve: Curves.easeOutCubic,
                  reverseCurve: Curves.easeOutCubic,
                ),
              ),
          child: FadeTransition(
            opacity: Tween<double>(
              begin: 0.0,
              end: 1.0,
            ).animate(curvedAnimation),
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0.0, 0.015),
                end: Offset.zero,
              ).animate(curvedAnimation),
              child: child,
            ),
          ),
        ),
      );
    },
  );
}

final appRouter = GoRouter(
  initialLocation: '/',
  routes: [
    GoRoute(
      path: '/',
      builder: (context, state) =>
          const MainSwipeNavigationScreen(initialPage: 0),
    ),
    GoRoute(
      path: '/sell',
      pageBuilder: (context, state) => buildPrimaryWorkflowTransitionPage(
        key: state.pageKey,
        child: const MainSwipeNavigationScreen(initialPage: 1),
      ),
    ),
    GoRoute(
      path: '/stock',
      pageBuilder: (context, state) => buildPrimaryWorkflowTransitionPage(
        key: state.pageKey,
        child: const MainSwipeNavigationScreen(initialPage: 2),
      ),
    ),
    GoRoute(
      path: '/suppliers',
      pageBuilder: (context, state) => buildPrimaryWorkflowTransitionPage(
        key: state.pageKey,
        child: const MainSwipeNavigationScreen(initialPage: 3),
      ),
    ),
    GoRoute(
      path: '/reports',
      pageBuilder: (context, state) => buildPrimaryWorkflowTransitionPage(
        key: state.pageKey,
        child: const MainSwipeNavigationScreen(initialPage: 4),
      ),
    ),
    GoRoute(
      path: '/purchases/new',
      builder: (context, state) {
        SupplierSummary? supplier;
        List<PurchaseCartItem> cartItems = const [];
        String? pendingAiSessionId;
        String? initialInvoiceNumber;
        DateTime? initialPurchaseDate;
        if (state.extra is SupplierSummary) {
          supplier = state.extra as SupplierSummary;
        } else if (state.extra is Map<String, dynamic>) {
          final extraMap = state.extra as Map<String, dynamic>;
          if (extraMap['supplier'] is SupplierSummary) {
            supplier = extraMap['supplier'] as SupplierSummary;
          }
          if (extraMap['cartItems'] is List<PurchaseCartItem>) {
            cartItems = extraMap['cartItems'] as List<PurchaseCartItem>;
          }
          if (extraMap['pendingAiSessionId'] is String) {
            pendingAiSessionId = extraMap['pendingAiSessionId'] as String;
          }
          if (extraMap['initialInvoiceNumber'] is String) {
            initialInvoiceNumber = extraMap['initialInvoiceNumber'] as String;
          }
          if (extraMap['initialPurchaseDate'] is DateTime) {
            initialPurchaseDate = extraMap['initialPurchaseDate'] as DateTime;
          }
        }
        return NewPurchaseScreen(
          initialSupplier: supplier,
          cartItems: cartItems,
          pendingAiSessionId: pendingAiSessionId,
          initialInvoiceNumber: initialInvoiceNumber,
          initialPurchaseDate: initialPurchaseDate,
        );
      },
    ),
    GoRoute(
      path: '/purchases/review',
      builder: (context, state) {
        final extraMap = state.extra is Map<String, dynamic>
            ? state.extra as Map<String, dynamic>
            : <String, dynamic>{};
        final supplier = extraMap['supplier'] as SupplierSummary;
        final items =
            (extraMap['items'] as List<ReceiptExtractedItem>?) ?? const [];
        final sourceTitle =
            (extraMap['sourceTitle'] as String?) ?? 'Scanned Receipt';
        final sessionId = extraMap['sessionId'] as String?;
        final invoiceNumber = extraMap['invoiceNumber'] as String?;
        final invoiceDate = extraMap['invoiceDate'] as DateTime?;
        final sessionCreatedAt = extraMap['sessionCreatedAt'] as DateTime?;
        final stagedMedicineIds =
            (extraMap['stagedMedicineIds'] as List<int>?) ?? const [];

        return ReceiptReviewScreen(
          supplier: supplier,
          initialItems: items,
          sourceTitle: sourceTitle,
          sessionId: sessionId,
          invoiceNumber: invoiceNumber,
          invoiceDate: invoiceDate,
          sessionCreatedAt: sessionCreatedAt,
          initialStagedMedicineIds: stagedMedicineIds,
        );
      },
    ),
    GoRoute(
      path: '/backup',
      pageBuilder: (context, state) {
        final extra = state.extra as Map<String, dynamic>?;
        final path =
            extra?['path'] as String? ?? state.uri.queryParameters['path'];
        final fileName =
            extra?['fileName'] as String? ??
            state.uri.queryParameters['fileName'];
        return buildPrimaryWorkflowTransitionPage(
          key: state.pageKey,
          child: BackupRestoreScreen(
            initialBackupPath: path,
            initialBackupFileName: fileName,
          ),
        );
      },
    ),
    GoRoute(
      path: '/notifications',
      pageBuilder: (context, state) {
        final categoryStr = state.uri.queryParameters['category'];
        return buildPrimaryWorkflowTransitionPage(
          key: state.pageKey,
          child: NotificationsScreen(initialCategory: categoryStr),
        );
      },
    ),
    GoRoute(
      path: '/profile',
      pageBuilder: (context, state) => buildPrimaryWorkflowTransitionPage(
        key: state.pageKey,
        child: const ProfileScreen(),
      ),
    ),
  ],
);
