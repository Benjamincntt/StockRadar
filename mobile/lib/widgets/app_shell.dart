import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../core/api/api_client.dart';
import '../core/services/app_services.dart';
import '../core/services/push_service.dart';
import '../core/theme/app_colors.dart';
import '../widgets/app_bottom_nav.dart';
import '../widgets/exit_confirm_dialog.dart';
import '../widgets/juice_logo.dart';
import '../widgets/live_quote.dart';
import '../widgets/wave_background.dart';

class MobileShell extends StatefulWidget {
  const MobileShell({super.key, required this.child, required this.navIndex, required this.title});

  final Widget child;
  final int navIndex;
  final String title;

  @override
  State<MobileShell> createState() => _MobileShellState();
}

class _MobileShellState extends State<MobileShell> {
  var _busy = false;

  Future<void> _onPopInvoked(bool didPop) async {
    if (didPop || _busy) return;
    _busy = true;
    try {
      final path = GoRouterState.of(context).uri.path;
      if (path != '/') {
        if (mounted) context.go('/');
        return;
      }

      final leave = await showExitConfirmDialog(context);
      if (leave && mounted) {
        await SystemNavigator.pop();
      }
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) => _onPopInvoked(didPop),
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        backgroundColor: Colors.transparent,
        body: WaveBackground(
          child: Column(
            children: [
              AppTopBar(title: widget.title),
              Expanded(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: AppColors.maxContentWidth),
                    child: widget.child,
                  ),
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: AppBottomNav(currentIndex: widget.navIndex),
      ),
    );
  }
}

class AppTopBar extends StatelessWidget {
  const AppTopBar({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final themeService = context.watch<ThemeService>();
    final scheme = Theme.of(context).colorScheme;
    final isLight = !themeService.isDark;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.headerBg(context),
        border: Border(bottom: BorderSide(color: scheme.outline.withValues(alpha: 0.4))),
        boxShadow: isLight ? null : [BoxShadow(color: Colors.black.withValues(alpha: 0.25), blurRadius: 16)],
      ),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 56,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                const SizedBox(
                  width: 44,
                  height: 40,
                  child: Center(
                    child: JuiceLogo(variant: JuiceLogoVariant.mark, size: JuiceLogoSize.sm),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const LiveStatusBadge(),
                    IconButton(
                      onPressed: themeService.toggle,
                      icon: Icon(
                        themeService.isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                        size: 20,
                      ),
                      tooltip: themeService.isDark ? 'Chuyển nền sáng' : 'Chuyển nền tối',
                      style: IconButton.styleFrom(
                        // Đủ 48dp vùng chạm theo chuẩn cảm ứng (SH-05).
                        minimumSize: const Size(48, 48),
                        padding: EdgeInsets.zero,
                        backgroundColor: AppColors.surfaceLow(context),
                      ),
                    ),
                    if (auth.isLoggedIn)
                      IconButton(
                        onPressed: () => _guiThongBaoThu(context),
                        icon: const Icon(Icons.notifications_outlined, size: 20),
                        tooltip: 'Gửi thông báo thử',
                        style: IconButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          padding: EdgeInsets.zero,
                          backgroundColor: AppColors.surfaceLow(context),
                        ),
                      ),
                    if (auth.isLoggedIn)
                      IconButton(
                        onPressed: () => _dangXuat(context, auth),
                        icon: const Icon(Icons.logout, size: 18),
                        tooltip: 'Đăng xuất',
                        style: IconButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          padding: EdgeInsets.zero,
                          backgroundColor: AppColors.surfaceLow(context),
                        ),
                      )
                    else
                      TextButton(
                        onPressed: () => context.go('/login'),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          backgroundColor: isLight
                              ? scheme.primary.withValues(alpha: 0.1)
                              : AppColors.surfaceLow(context),
                          foregroundColor: isLight ? scheme.primary : scheme.onSurface,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                            side: isLight
                                ? BorderSide.none
                                : BorderSide(color: scheme.outline.withValues(alpha: 0.5)),
                          ),
                        ),
                        child: const Text('Đăng nhập', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Hỏi đăng xuất máy này hay mọi máy, rồi thu hồi phiên trên server và về màn đăng nhập (spec 022).
  ///
  /// [auth] dịch vụ phiên đăng nhập. Đăng xuất mọi máy lỗi mạng thì báo lỗi và giữ phiên để thử lại.
  Future<void> _dangXuat(BuildContext context, AuthService auth) async {
    final dangXuatMoiMay = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Đăng xuất'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Đăng xuất máy này'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Đăng xuất mọi máy (khi mất máy)'),
          ),
        ],
      ),
    );
    if (dangXuatMoiMay == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (dangXuatMoiMay) {
        await auth.logoutAllDevices();
      } else {
        await auth.logout(goMay: true, revokeOnServer: true);
      }
    } on ApiException catch (loi) {
      messenger.showSnackBar(SnackBar(
        content: Text('Chưa đăng xuất được mọi máy: ${ApiClient.friendlyMessage(loi.message, loi.statusCode)}'),
      ));
      return;
    }
    if (context.mounted) context.go('/login');
  }

  /// Gửi tin thử rồi báo kết quả; nhắc bật quyền và tắt tối ưu pin khi cần (US1 AC4, edge vivo).
  Future<void> _guiThongBaoThu(BuildContext context) async {
    final api = context.read<ApiClient>();
    final push = context.read<PushService>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      final ketQua = await api.guiThuThongBao();
      final soMay = (ketQua['soThietBi'] as num?)?.toInt() ?? 0;
      final guiDuoc = ketQua['guiDuoc'] == true;
      final dong = <String>[
        guiDuoc ? 'Đã gửi tới $soMay máy' : 'Chưa có máy nào đăng ký nhận tin trên tài khoản này.',
        if (!push.daDuocQuyen) 'Thông báo đang bị chặn — bật trong Cài đặt app.',
        'Tắt tối ưu pin cho JUICE',
      ];
      messenger.showSnackBar(SnackBar(
        content: Text(dong.join('\n')),
        action: push.daDuocQuyen
            ? null
            : SnackBarAction(label: 'Mở cài đặt', onPressed: () => push.moCaiDatThongBao()),
      ));
    } on ApiException catch (loi) {
      messenger.showSnackBar(SnackBar(
        content: Text(loi.statusCode == 503
            ? 'Chưa bật kênh đẩy trên server'
            : ApiClient.friendlyMessage(loi.message, loi.statusCode)),
      ));
    }
  }
}
