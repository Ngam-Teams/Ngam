import 'dart:async';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:easy_localization/easy_localization.dart';
import 'custom_bottom_nav.dart';

// ============================================================
// Ngam App — Menu Bawah (Customer)
// Home, Discover, Feed, Inbox, Profile
// ============================================================

class BottomNavCustomer extends StatefulWidget {
  static final ValueNotifier<bool> isVisible = ValueNotifier<bool>(true);

  final int currentIndex;
  final ValueChanged<int> onTap;
  final bool forceDark;

  const BottomNavCustomer({
    super.key,
    required this.currentIndex,
    required this.onTap,
    this.forceDark = false,
  });

  @override
  State<BottomNavCustomer> createState() => _BottomNavCustomerState();
}

class _BottomNavCustomerState extends State<BottomNavCustomer> {
  int? _reloadingTab;
  Timer? _reloadIconTimer;

  @override
  void didUpdateWidget(covariant BottomNavCustomer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentIndex != widget.currentIndex && _reloadingTab != null) {
      _reloadIconTimer?.cancel();
      _reloadingTab = null;
    }
  }

  @override
  void dispose() {
    _reloadIconTimer?.cancel();
    super.dispose();
  }

  void _handleTap(int index) {
    if (index == widget.currentIndex && (index == 0 || index == 2)) {
      _reloadIconTimer?.cancel();
      setState(() => _reloadingTab = index);
      _reloadIconTimer = Timer(const Duration(milliseconds: 700), () {
        if (!mounted) return;
        setState(() => _reloadingTab = null);
      });
    } else if (_reloadingTab != null) {
      _reloadIconTimer?.cancel();
      setState(() => _reloadingTab = null);
    }
    widget.onTap(index);
  }

  @override
  Widget build(BuildContext context) {
    return CustomBottomNav(
      currentIndex: widget.currentIndex,
      onTap: _handleTap,
      forceDark: widget.forceDark,
      items: [
        NavItem(
          icon: _reloadingTab == 0
              ? HugeIcons.strokeRoundedRefresh
              : HugeIcons.strokeRoundedHome11,
          title: 'nav.home'.tr(),
        ),
        NavItem(
          icon: HugeIcons.strokeRoundedMaps,
          title: 'nav.discover'.tr(),
        ),
        NavItem(
          icon: _reloadingTab == 2
              ? HugeIcons.strokeRoundedRefresh
              : HugeIcons.strokeRoundedPlayCircle02,
          title: 'nav.feed'.tr(),
        ),
        NavItem(
          icon: HugeIcons.strokeRoundedInvoice01,
          title: 'nav.activity'.tr(),
        ),
        NavItem(
          icon: HugeIcons.strokeRoundedUser,
          title: 'nav.profile'.tr(),
        ),
      ],
    );
  }
}
