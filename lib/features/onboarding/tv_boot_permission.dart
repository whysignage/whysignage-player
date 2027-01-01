import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/i18n/app_localizations.dart';

class TvBootPermission extends StatefulWidget {
  const TvBootPermission(this.strings, {super.key});
  final AppLocalizations strings;

  @override
  State<TvBootPermission> createState() => _TvBootPermissionState();
}

class _TvBootPermissionState extends State<TvBootPermission>
    with WidgetsBindingObserver {
  static const channel = MethodChannel('whysignage/window_control');
  bool? allowed;
  bool unavailable = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  Future<void> refresh() async {
    try {
      final status = await channel.invokeMethod<bool>('canStartOverHome');
      if (mounted) setState(() => allowed = status);
    } on PlatformException {
      if (mounted) setState(() => unavailable = true);
    } on MissingPluginException {
      // Older embedders do not expose this capability.
    }
  }

  Future<void> openSettings() async {
    try {
      if (await channel.invokeMethod<bool>('openBootPermission') == true) return;
    } on PlatformException {
      // Some TV vendors do not expose special access settings.
    } on MissingPluginException {
      // Keep onboarding usable without the native integration.
    }
    if (mounted) setState(() => unavailable = true);
  }

  @override
  Widget build(BuildContext context) {
    final tr = widget.strings.tr;
    if (unavailable) return Text(tr('boot_unavailable'));
    if (allowed == null) return const SizedBox.shrink();
    return TextButton.icon(
      key: const Key('tv-boot-access'),
      onPressed: openSettings,
      icon: Icon(allowed! ? Icons.check_circle : Icons.power_settings_new),
      label: Text(tr(allowed! ? 'boot_granted' : 'boot_settings')),
    );
  }
}
