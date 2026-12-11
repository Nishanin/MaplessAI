import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_spacing.dart';
import '../../../../core/routing/app_router.dart';
import '../../../../core/state/auth_state.dart';
import '../../../../core/state/spatial_state.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/app_dialogs.dart';
import '../../../../core/widgets/app_scaffold.dart';
import '../../../../core/widgets/app_status_chip.dart';

/// User Profile & Account Management Screen
/// Owner: Nishant (Phase 2 — Application Routing)
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  Future<void> _handleLogout(BuildContext context, WidgetRef ref) async {
    final confirmed = await AppDialogs.showConfirm(
      context,
      title: 'Sign Out',
      message: 'Are you sure you want to end your MapLess AI session?',
      confirmLabel: 'Sign Out',
      isDestructive: true,
      icon: Icons.logout,
    );

    if (confirmed == true && context.mounted) {
      ref.read(authProvider.notifier).logout();
      Navigator.of(context).pushNamedAndRemoveUntil(AppRouter.login, (route) => false);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authProvider);
    final spatialState = ref.watch(spatialStateProvider);
    final user = authState.user;

    return AppScaffold(
      title: 'User Profile',
      body: SingleChildScrollView(
        padding: AppSpacing.screenPadding,
        child: Column(
          children: [
            // User Profile Header Card
            AppCard(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                children: [
                  CircleAvatar(
                    radius: 36,
                    backgroundColor: AppColors.primary,
                    child: Text(
                      user != null && user.name.isNotEmpty
                          ? user.name.substring(0, 1).toUpperCase()
                          : 'U',
                      style: const TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    user?.name ?? 'Guest User',
                    style: AppTypography.headlineSmall.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    user?.email ?? 'guest@mapless.local',
                    style: AppTypography.bodySmall.copyWith(color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  AppStatusChip(
                    label: user?.role == UserRole.admin
                        ? 'ADMIN ROLE'
                        : (user?.role == UserRole.creator ? 'CREATOR ROLE' : 'VISITOR ROLE'),
                    status: (user?.role.canCreateOrEditMaps == true)
                        ? AppStatusType.active
                        : AppStatusType.info,
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),

            // Verified Role Info Card (Read-Only; managed by Administrators)
            AppCard(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Verified Account Role',
                        style: AppTypography.titleSmall.copyWith(fontWeight: FontWeight.bold),
                      ),
                      AppStatusChip(
                        label: (user?.role.name ?? 'visitor').toUpperCase(),
                        status: (user?.role.canCreateOrEditMaps == true)
                            ? AppStatusType.active
                            : AppStatusType.info,
                        isCompact: true,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    user?.role == UserRole.admin
                        ? 'Administrator: full RBAC, user management, and mapping access.'
                        : (user?.role == UserRole.creator
                            ? 'Creator: create, edit, publish, and version indoor maps.'
                            : 'Visitor: browse maps, run AI queries, and navigate indoors.'),
                    style: AppTypography.bodySmall.copyWith(color: AppColors.textSecondary),
                  ),
                  if (user?.role.isAdmin == true) ...[
                    const SizedBox(height: AppSpacing.md),
                    AppButton(
                      label: 'Manage User Roles',
                      icon: Icons.manage_accounts_outlined,
                      variant: AppButtonVariant.secondary,
                      isFullWidth: true,
                      onPressed: () => _openAdminUserManagement(context, ref),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),

            // Workspace Switcher (Creator / Admin only; never changes backend role)
            if (authState.canSwitchWorkspace) ...[
              AppCard(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.swap_horiz_rounded, color: AppColors.primary, size: 20),
                        const SizedBox(width: AppSpacing.xs),
                        Text(
                          'Workspace Mode',
                          style: AppTypography.titleSmall.copyWith(fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Switch between Creator Studio and the published Visitor experience without changing your account role.',
                      style: AppTypography.bodySmall.copyWith(color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    SegmentedButton<WorkspaceMode>(
                      segments: const [
                        ButtonSegment<WorkspaceMode>(
                          value: WorkspaceMode.creator,
                          icon: Icon(Icons.design_services_outlined, size: 16),
                          label: Text('Creator Mode'),
                        ),
                        ButtonSegment<WorkspaceMode>(
                          value: WorkspaceMode.visitor,
                          icon: Icon(Icons.explore_outlined, size: 16),
                          label: Text('Visitor Mode'),
                        ),
                      ],
                      selected: {authState.workspaceMode},
                      onSelectionChanged: (selection) {
                        if (selection.isNotEmpty) {
                          ref.read(authProvider.notifier).setWorkspaceMode(selection.first);
                        }
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
            ],

            // Active Spatial Session Summary
            AppCard(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Active Spatial Context',
                    style: AppTypography.titleSmall.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.apartment, color: AppColors.primary),
                    title: Text(
                      spatialState.selectedBuilding?.name ?? 'No building selected',
                      style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      'Floor: ${spatialState.selectedFloor?.name ?? "None"}',
                      style: AppTypography.bodySmall,
                    ),
                    trailing: TextButton(
                      onPressed: () => Navigator.pushNamed(context, AppRouter.buildings),
                      child: const Text('Change'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),

            // Navigation Links
            AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.settings_outlined, color: AppColors.textPrimary),
                    title: const Text('Application Settings'),
                    subtitle: const Text('Preferences, cache, diagnostics'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.pushNamed(context, AppRouter.settings),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.history, color: AppColors.textPrimary),
                    title: const Text('Version & Audit History'),
                    subtitle: const Text('Graph snapshots and change logs'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.pushNamed(context, AppRouter.versionHistory),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),

            // Sign Out Button
            AppButton(
              label: 'Sign Out',
              icon: Icons.logout,
              variant: AppButtonVariant.danger,
              isFullWidth: true,
              onPressed: () => _handleLogout(context, ref),
            ),
          ],
        ),
      ),
    );
  }

  void _openAdminUserManagement(BuildContext context, WidgetRef ref) {
    final repo = ref.read(authRepositoryProvider);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetCtx) {
        return _AdminUsersSheet(repo: repo);
      },
    );
  }
}

class _AdminUsersSheet extends StatefulWidget {
  final dynamic repo;
  const _AdminUsersSheet({required this.repo});

  @override
  State<_AdminUsersSheet> createState() => _AdminUsersSheetState();
}

class _AdminUsersSheetState extends State<_AdminUsersSheet> {
  late Future<List<AppUser>> _usersFuture;

  @override
  void initState() {
    super.initState();
    _usersFuture = widget.repo.listUsers();
  }

  void _reload() {
    setState(() {
      _usersFuture = widget.repo.listUsers();
    });
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: SizedBox(
          height: 420,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Admin: User & Role Management', style: AppTypography.titleMedium),
                  IconButton(icon: const Icon(Icons.refresh), onPressed: _reload),
                ],
              ),
              const Divider(),
              Expanded(
                child: FutureBuilder<List<AppUser>>(
                  future: _usersFuture,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snapshot.hasError) {
                      return Center(child: Text('Error: ${snapshot.error}'));
                    }
                    final users = snapshot.data ?? const [];
                    return ListView.separated(
                      itemCount: users.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final u = users[index];
                        return ListTile(
                          title: Text(u.name),
                          subtitle: Text('${u.email} • ${u.isActive ? "Active" : "Disabled"}'),
                          trailing: DropdownButton<UserRole>(
                            value: u.role,
                            items: UserRole.values
                                .map((r) => DropdownMenuItem(value: r, child: Text(r.name)))
                                .toList(),
                            onChanged: (newRole) async {
                              if (newRole == null || newRole == u.role) return;
                              await widget.repo.updateUserRole(u.id, newRole);
                              _reload();
                            },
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
      ),
    );
  }
}
