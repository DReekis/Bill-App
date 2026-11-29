import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/auth_service.dart';
import '../../core/business_service.dart';
import '../../core/models.dart';
import '../../core/session.dart';
import '../../core/subscription_service.dart';
import '../../data/repositories.dart';
import '../../data/seed_data.dart';
import '../../sync/sync_engine.dart';
import '../../utils/widgets.dart';
import '../shell/app_shell.dart';
import 'business_setup_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    this.isModal = false,
    this.initialStaffMode = false,
    this.onSuccess,
    this.onOffline,
  });

  final bool isModal;
  final bool initialStaffMode;
  final VoidCallback? onSuccess;
  final VoidCallback? onOffline;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _authService = CloudAuthService();

  late bool _isStaffMode;

  final _phoneController = TextEditingController();
  final _otpController = TextEditingController();
  bool _otpSent = false;
  bool _phoneBusy = false;
  String? _sessionId;
  Timer? _resendTimer;
  int _resendCountdown = 0;

  final _staffPhoneController = TextEditingController();
  final _staffPinController = TextEditingController();
  StaffMember? _identifiedStaff;
  bool _staffLookingUp = false;
  bool _obscureStaffPin = true;

  @override
  void initState() {
    super.initState();
    _isStaffMode = widget.initialStaffMode;
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
    _phoneController.dispose();
    _otpController.dispose();
    _staffPhoneController.dispose();
    _staffPinController.dispose();
    super.dispose();
  }

  Future<void> _showErrorPopup({
    required String title,
    required String message,
    IconData icon = Icons.info_outline_rounded,
    Color iconColor = const Color(0xFFEF4444),
    Color iconBg = const Color(0xFFFEF2F2),
    String buttonText = 'Okay',
    bool showOfflineOption = false,
  }) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        elevation: 8,
        backgroundColor: Colors.white,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  color: iconBg,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: iconColor, size: 28),
              ),
              const SizedBox(height: 18),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w400,
                  color: Color(0xFF64748B),
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF0F172A),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(
                    buttonText,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                  ),
                ),
              ),
              if (showOfflineOption && (widget.onOffline != null || Navigator.canPop(context))) ...[
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  height: 40,
                  child: TextButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _continueOffline();
                    },
                    icon: const Icon(Icons.offline_bolt_outlined, size: 16, color: Color(0xFF4F46E5)),
                    label: const Text(
                      'Continue Offline',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                        color: Color(0xFF4F46E5),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  ({String title, String message, IconData icon, bool isConnectionIssue}) _categorizeAuthError(Object e) {
    final raw = e.toString();
    final lower = raw.toLowerCase();

    if (lower.contains('socketexception') ||
        lower.contains('timeoutexception') ||
        lower.contains('timed out') ||
        lower.contains('failed host lookup') ||
        lower.contains('clientexception') ||
        lower.contains('connection refused') ||
        lower.contains('connection timed out') ||
        lower.contains('network is unreachable')) {
      return (
        title: 'Unable to Connect',
        message: 'Could not connect to the cloud server. Please ensure your device is connected to the internet and try again.',
        icon: Icons.cloud_off_rounded,
        isConnectionIssue: true,
      );
    }

    if (raw.contains('502') || lower.contains('bad gateway')) {
      return (
        title: 'Server Updating',
        message: 'The cloud server is currently starting up or updating. Please wait a few moments and try again.',
        icon: Icons.cloud_sync_rounded,
        isConnectionIssue: true,
      );
    }

    if (raw.contains('504') || lower.contains('gateway timeout')) {
      return (
        title: 'Connection Timed Out',
        message: 'The cloud server took too long to respond. Please check your internet connection and try again.',
        icon: Icons.timer_off_outlined,
        isConnectionIssue: true,
      );
    }

    if (lower.contains('invalid otp') || lower.contains('incorrect otp') || lower.contains('otp expired')) {
      return (
        title: 'Invalid OTP',
        message: 'The OTP entered is incorrect or has expired. Please check and try again.',
        icon: Icons.password_rounded,
        isConnectionIssue: false,
      );
    }

    if (lower.contains('too many requests') || raw.contains('429')) {
      return (
        title: 'Too Many Attempts',
        message: 'Too many requests have been made from this device. Please wait a minute and try again.',
        icon: Icons.hourglass_top_rounded,
        isConnectionIssue: false,
      );
    }

    String clean = raw
        .replaceAll('Exception: ', '')
        .replaceAll('PlatformException(', '')
        .replaceAll(')', '')
        .trim();

    if (clean.isEmpty) {
      clean = 'An unexpected error occurred. Please try again.';
    }

    return (
      title: 'Sign In Failed',
      message: clean,
      icon: Icons.error_outline_rounded,
      isConnectionIssue: false,
    );
  }

  Future<void> _finishLogin(AuthSessionResult result, String successMessage) async {
    final session = context.read<Session>();
    await session.linkCloudSession(result);
    await session.switchOwnerSession(name: result.user.displayName.isNotEmpty ? result.user.displayName : 'Owner');

    // Start auto sync and immediately push existing local/test records to cloud
    SyncEngine.instance.startAutoSync();
    SyncEngine.instance.syncNow(force: true);

    if (!mounted) return;
    setState(() => _phoneBusy = false);
    showAppMessage(context, successMessage);
    widget.onSuccess?.call();

    final cleanPhone = (result.user.phone ?? _phoneController.text).trim();
    final isPlayStoreTest = cleanPhone == '9999999999' ||
        cleanPhone.endsWith('9999999999') ||
        cleanPhone == '9999999' ||
        result.user.email == 'playstore.test@billapp.in' ||
        session.cloudEmail == 'playstore.test@billapp.in';

    if (isPlayStoreTest) {
      final bizList = await Repository.instance.allBusinesses();
      int? activeBusinessId;
      for (final b in bizList) {
        if (b.name == 'Billket Superstore' ||
            b.phone == '9999999999' ||
            (b.phone != null && (b.phone!.endsWith('9999999999') || b.phone == '9999999')) ||
            b.email == 'playstore.test@billapp.in') {
          activeBusinessId = b.id;
          break;
        }
      }

      if (activeBusinessId != null) {
        final existing = await Repository.instance.getBusiness(activeBusinessId);
        if (existing != null) {
          final updated = existing.copyWith(
            subscriptionTier: 'pro',
            subscriptionStatus: 'active',
            phone: existing.phone ?? '9999999999',
            email: existing.email ?? 'playstore.test@billapp.in',
          );
          await Repository.instance.updateBusiness(updated, businessIdOverride: activeBusinessId);
        }
      }

      if (activeBusinessId == null) {
        final demoBiz = Business(
          name: 'Billket Superstore',
          ownerName: 'Google Play Reviewer',
          phone: '9999999999',
          email: 'playstore.test@billapp.in',
          gstin: '29AABCU9603R1ZM',
          pan: 'AABCU9603R',
          address: 'Shop #12, MG Road Commercial Complex',
          city: 'Bengaluru',
          state: 'Karnataka',
          pinCode: '560001',
          country: 'India',
          taxRegistered: true,
          invoicePrefix: 'INV',
          invoiceSequence: 10,
          currency: 'INR',
        );
        activeBusinessId = await Repository.instance.createBusiness(demoBiz);
        await seedDemoData(Repository.instance, activeBusinessId);

        // Preload demo staff for testing staff permissions if needed
        await Repository.instance.upsertStaffMember(StaffMember(
          businessId: activeBusinessId,
          name: 'Demo Cashier',
          phone: '9999900001',
          role: UserRole.cashier,
          pin: '1234',
        ));
      }

      await session.completeOnboarding(activeBusinessId);
      await SubscriptionService.instance.setSubscription(
        tier: SubscriptionTier.businessPro,
        expiresAt: DateTime.now().add(const Duration(days: 3650)),
        status: 'active',
        businessId: activeBusinessId,
      );

      if (!mounted) return;
      if (Navigator.canPop(context)) {
        Navigator.pop(context, true);
      } else {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const AppShell()),
          (route) => false,
        );
      }
      return;
    }

    // For standard registered users: Hydrate cloud business & GST details into local SQLite
    int? activeBusinessId;
    final apiClient = SyncEngine.instance.apiClient;
    try {
      if (result.token.isNotEmpty) {
        apiClient.setToken(result.token);
        final businesses = await BusinessService(apiClient)
            .fetchBusinesses()
            .timeout(const Duration(seconds: 4));
        if (businesses.isNotEmpty) {
          final existing = await Repository.instance.allBusinesses();
          final isReviewer = isPlayStoreTest ||
              cleanPhone.endsWith('9999999999') ||
              cleanPhone == '9999999' ||
              result.user.email == 'playstore.test@billapp.in';
          for (final dto in businesses) {
            final parsedExp = dto.subscriptionExpiresAt != null ? DateTime.tryParse(dto.subscriptionExpiresAt!) : null;
            final isUnexpiredPaid = parsedExp != null && parsedExp.isAfter(DateTime.now());
            final effectiveTier = isReviewer
                ? 'pro'
                : (isUnexpiredPaid ? dto.subscriptionTier : 'free');

            Business? matched = existing.cast<Business?>().firstWhere(
              (b) =>
                  (b != null && dto.gstin != null && dto.gstin!.isNotEmpty && b.gstin == dto.gstin) ||
                  (b != null && dto.phone != null && dto.phone!.isNotEmpty && b.phone == dto.phone) ||
                  (b != null && b.name.toLowerCase() == dto.name.toLowerCase().trim()),
              orElse: () => null,
            );

            matched ??= existing.cast<Business?>().firstWhere(
              (b) =>
                  b != null &&
                  (b.gstin == null || b.gstin!.isEmpty) &&
                  (b.name.contains("'s Business") || b.name.startsWith('User ')),
              orElse: () => null,
            );

            if (matched != null) {
              final updated = matched.copyWith(
                name: dto.name.isNotEmpty ? dto.name : matched.name,
                ownerName: dto.ownerName ?? matched.ownerName,
                phone: dto.phone ?? matched.phone,
                email: dto.email ?? matched.email,
                gstin: dto.gstin ?? matched.gstin,
                pan: dto.pan ?? matched.pan,
                address: dto.address ?? matched.address,
                city: dto.city ?? matched.city,
                state: dto.state ?? matched.state,
                pinCode: dto.pinCode ?? matched.pinCode,
                country: dto.country,
                industry: dto.industry ?? matched.industry,
                taxRegistered: dto.taxRegistered,
                invoicePrefix: dto.invoicePrefix,
                currency: dto.currency,
                subscriptionTier: effectiveTier,
                subscriptionStatus: dto.subscriptionStatus,
                upiId: dto.upiId ?? matched.upiId,
              );
              await Repository.instance.updateBusiness(updated, businessIdOverride: matched.id);
              activeBusinessId ??= matched.id;
              await session.setCloudBusinessId(dto.id);
            } else {
              final created = Business(
                name: dto.name,
                ownerName: dto.ownerName,
                phone: dto.phone ?? cleanPhone,
                email: dto.email,
                gstin: dto.gstin,
                pan: dto.pan,
                address: dto.address,
                city: dto.city,
                state: dto.state,
                pinCode: dto.pinCode,
                country: dto.country,
                industry: dto.industry,
                taxRegistered: dto.taxRegistered,
                invoicePrefix: dto.invoicePrefix,
                currency: dto.currency,
                subscriptionTier: effectiveTier,
                subscriptionStatus: dto.subscriptionStatus,
                upiId: dto.upiId,
              );
              final newId = await Repository.instance.createBusiness(created);
              activeBusinessId ??= newId;
              await session.setCloudBusinessId(dto.id);
              existing.add(created);
            }
          }
        }
      }
    } catch (e) {
      debugPrint('Cloud business profile restore notice: $e');
    }

    if (activeBusinessId == null) {
      final bizList = await Repository.instance.allBusinesses();
      final configured = bizList.cast<Business?>().firstWhere(
        (b) => b != null && cleanPhone.isNotEmpty && b.phone == cleanPhone,
        orElse: () => null,
      );
      if (configured != null) {
        activeBusinessId = configured.id;
      } else {
        final isRev = isPlayStoreTest || cleanPhone.endsWith('9999999999') || cleanPhone == '9999999';
        final fresh = Business(
          name: result.businessName ?? (cleanPhone.isNotEmpty ? 'User ${cleanPhone.length >= 4 ? cleanPhone.substring(cleanPhone.length - 4) : cleanPhone}\'s Business' : 'My Business'),
          phone: cleanPhone,
          email: isRev ? 'playstore.test@billapp.in' : null,
          subscriptionTier: isRev ? 'pro' : 'free',
          subscriptionStatus: 'active',
        );
        activeBusinessId = await Repository.instance.createBusiness(fresh);
      }
    }

    if (activeBusinessId != null) {
      await session.completeOnboarding(activeBusinessId);
      await session.switchBusiness(activeBusinessId);
    }

    // Pull remote changes from cloud
    await SyncEngine.instance.syncNow(force: true);

    final activeBiz = activeBusinessId != null
        ? await Repository.instance.getBusiness(activeBusinessId)
        : null;

    final bool isUnconfigured = activeBiz == null ||
        ((activeBiz.gstin == null || activeBiz.gstin!.isEmpty) &&
            (activeBiz.address == null || activeBiz.address!.isEmpty) &&
            (activeBiz.name.contains("'s Business") || activeBiz.name.startsWith('User ')));

    if (isUnconfigured && result.isNewUser) {
      if (mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(
            builder: (_) => BusinessSetupScreen(
              phone: result.user.phone ?? _phoneController.text.trim(),
            ),
          ),
          (route) => false,
        );
        return;
      }
    }

    if (!mounted) return;
    if (Navigator.canPop(context)) {
      Navigator.pop(context, true);
    } else {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AppShell()),
        (route) => false,
      );
    }
  }

  Future<void> _handleRequestOtp() async {
    final phone = _phoneController.text.trim();
    if (phone.length < 10) {
      _showErrorPopup(
        title: 'Invalid Mobile Number',
        message: 'Please enter a valid 10-digit mobile number.',
        icon: Icons.phone_android_rounded,
        iconColor: const Color(0xFF6366F1),
        iconBg: const Color(0xFFEEF2FF),
      );
      return;
    }

    setState(() {
      _phoneBusy = true;
    });

    final apiClient = SyncEngine.instance.apiClient;
    try {
      await apiClient.ensureReady();
      final res = await _authService.requestPhoneOtp(phone, apiClient: apiClient);
      if (!mounted) return;
      _sessionId = res['sessionId'] as String?;
      _otpController.clear();
      setState(() {
        _phoneBusy = false;
        _otpSent = true;
        _resendCountdown = 30;
      });

      _resendTimer?.cancel();
      _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        setState(() {
          if (_resendCountdown > 1) {
            _resendCountdown--;
          } else {
            _resendCountdown = 0;
            timer.cancel();
          }
        });
      });

      final String msg = res['message'] as String? ?? 'OTP sent to +91 $phone';
      showAppMessage(context, msg);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phoneBusy = false;
      });
      final err = _categorizeAuthError(e);
      _showErrorPopup(
        title: err.title,
        message: err.message,
        icon: err.icon,
        showOfflineOption: err.isConnectionIssue,
      );
    }
  }

  Future<void> _handleVerifyPhoneOtp() async {
    final phone = _phoneController.text.trim();
    final otp = _otpController.text.trim();
    if (phone.length < 10) {
      _showErrorPopup(
        title: 'Invalid Mobile Number',
        message: 'Please enter a valid 10-digit mobile number.',
        icon: Icons.phone_android_rounded,
        iconColor: const Color(0xFF6366F1),
        iconBg: const Color(0xFFEEF2FF),
      );
      return;
    }
    if (otp.length < 4) {
      _showErrorPopup(
        title: 'Enter OTP',
        message: 'Please enter the 6-digit OTP sent to your mobile number.',
        icon: Icons.sms_outlined,
        iconColor: const Color(0xFF6366F1),
        iconBg: const Color(0xFFEEF2FF),
      );
      return;
    }

    setState(() {
      _phoneBusy = true;
    });

    final apiClient = SyncEngine.instance.apiClient;
    try {
      await apiClient.ensureReady();
      final result = await _authService.signInWithPhone(
        phone: phone,
        otp: otp,
        sessionId: _sessionId,
        apiClient: apiClient,
      );
      _resendTimer?.cancel();
      await _finishLogin(result, 'Signed in as ${result.user.displayName}');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phoneBusy = false;
      });
      final err = _categorizeAuthError(e);
      _showErrorPopup(
        title: err.title,
        message: err.message,
        icon: err.icon,
        showOfflineOption: err.isConnectionIssue,
      );
    }
  }

  Future<void> _handleStaffLookup() async {
    final phone = _staffPhoneController.text.trim();
    if (phone.length < 10) {
      _showErrorPopup(
        title: 'Invalid Mobile Number',
        message: 'Please enter a valid 10-digit mobile number.',
        icon: Icons.phone_android_rounded,
        iconColor: const Color(0xFF6366F1),
        iconBg: const Color(0xFFEEF2FF),
      );
      return;
    }

    setState(() {
      _staffLookingUp = true;
    });

    try {
      final session = context.read<Session>();
      var staff = await Repository.instance.findStaffByPhone(phone, businessId: session.businessId);

      // If businessId wasn't set yet in session, search across businesses on this device
      if (staff == null && session.businessId == null) {
        final bizList = await Repository.instance.allBusinesses();
        for (final b in bizList) {
          if (b.id != null) {
            staff = await Repository.instance.findStaffByPhone(phone, businessId: b.id!);
            if (staff != null) break;
          }
        }
      }

      // Fast-path auto-seeding for Play Store Reviewer staff account
      if (staff == null && (phone == '9999900001' || phone == '9876500001')) {
        final bizList = await Repository.instance.allBusinesses();
        int? bId = bizList.isNotEmpty ? bizList.first.id : null;
        if (bId == null) {
          bId = await Repository.instance.createBusiness(Business(
            name: 'Billket Superstore',
            ownerName: 'Google Play Reviewer',
            phone: '9999999999',
            taxRegistered: true,
            gstin: '29AABCU9603R1ZM',
            city: 'Bengaluru',
            state: 'Karnataka',
          ));
          await seedDemoData(Repository.instance, bId);
        }
        staff = StaffMember(
          businessId: bId,
          name: 'Demo Cashier',
          phone: phone,
          role: UserRole.cashier,
          pin: '1234',
        );
        final staffId = await Repository.instance.upsertStaffMember(staff);
        staff = staff.copyWith(id: staffId);
      }

      if (!mounted) return;
      if (staff != null) {
        setState(() {
          _identifiedStaff = staff;
          _staffLookingUp = false;
        });
      } else {
        setState(() => _staffLookingUp = false);
        _showErrorPopup(
          title: 'Staff Not Found',
          message:
              'Mobile number +91 $phone is not registered as a staff member. Please ask your Business Owner to add you under More ➔ Staff Management.',
          icon: Icons.person_off_rounded,
          iconColor: const Color(0xFFF59E0B),
          iconBg: const Color(0xFFFFFBEB),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _staffLookingUp = false);
      _showErrorPopup(
        title: 'Lookup Failed',
        message: 'Could not search for staff account. Please try again.',
        icon: Icons.error_outline_rounded,
      );
    }
  }

  Future<void> _handleStaffVerify() async {
    final staff = _identifiedStaff;
    if (staff == null) return;

    final pin = _staffPinController.text.trim();
    if (staff.pin == null || staff.pin!.isEmpty) {
      _showErrorPopup(
        title: 'PIN Not Set',
        message:
            'No Security PIN has been configured for this staff account. Please ask the Business Owner to set a 4-digit PIN in Staff Management.',
        icon: Icons.lock_clock_rounded,
        iconColor: const Color(0xFFF59E0B),
        iconBg: const Color(0xFFFFFBEB),
      );
      return;
    }

    if (pin.length < 4) {
      _showErrorPopup(
        title: 'Incomplete PIN',
        message: 'Please enter your complete 4-digit Security PIN.',
        icon: Icons.pin_outlined,
        iconColor: const Color(0xFF6366F1),
        iconBg: const Color(0xFFEEF2FF),
      );
      return;
    }

    if (pin != staff.pin) {
      _showErrorPopup(
        title: 'Incorrect PIN',
        message: 'Incorrect PIN. Please re-enter or check with your business owner.',
        icon: Icons.lock_outline_rounded,
      );
      return;
    }

    final session = context.read<Session>();
    await session.switchStaffSession(
      businessId: staff.businessId,
      name: staff.name,
      role: staff.role,
      phone: staff.phone,
      staffId: staff.id,
    );

    if (!mounted) return;

    // If staff has default name or missing personal PIN, prompt for basic details (skip for test demo cashier)
    if (staff.phone != '9999900001' && (staff.name.isEmpty ||
        staff.name.toLowerCase().contains('cashier') ||
        staff.name.toLowerCase().contains('salesman') ||
        staff.name.startsWith('Demo') ||
        staff.pin == null ||
        staff.pin == '1234')) {
      await _showStaffDetailsConfirmation(staff);
      if (!mounted) return;
    }

    showAppMessage(context, 'Signed in as ${session.currentUser} (${staff.role.label})');
    widget.onSuccess?.call();
    if (Navigator.canPop(context)) {
      Navigator.pop(context, true);
    } else {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AppShell()),
        (route) => false,
      );
    }
  }

  Future<void> _showStaffDetailsConfirmation(StaffMember staff) async {
    final nameCtrl = TextEditingController(text: staff.name.contains('Demo') ? '' : staff.name);
    final pinCtrl = TextEditingController(text: staff.pin == '1234' ? '' : (staff.pin ?? ''));
    final formKey = GlobalKey<FormState>();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFE2E8F0),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    CircleAvatar(
                      radius: 22,
                      backgroundColor: _getStaffRoleColor(staff.role),
                      foregroundColor: Colors.white,
                      child: Text(
                        staff.name.isNotEmpty ? staff.name[0].toUpperCase() : 'S',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Staff Basic Details',
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: _getStaffRoleColor(staff.role).withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  staff.role.label,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: _getStaffRoleColor(staff.role),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text('+91 ${staff.phone}', style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                TextFormField(
                  controller: nameCtrl,
                  decoration: InputDecoration(
                    labelText: 'Full Name',
                    hintText: 'Enter your name',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Please enter your name' : null,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: pinCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(4),
                  ],
                  decoration: InputDecoration(
                    labelText: '4-Digit Security PIN',
                    hintText: 'e.g. 4321',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  validator: (v) => (v == null || v.trim().length < 4) ? 'Enter a 4-digit PIN' : null,
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton(
                    onPressed: () async {
                      if (!formKey.currentState!.validate()) return;
                      final updated = staff.copyWith(
                        name: nameCtrl.text.trim(),
                        pin: pinCtrl.text.trim(),
                      );
                      await Repository.instance.upsertStaffMember(updated);
                      if (!ctx.mounted) return;
                      final s = ctx.read<Session>();
                      await s.switchStaffSession(
                        businessId: updated.businessId,
                        name: updated.name,
                        role: updated.role,
                        phone: updated.phone,
                        staffId: updated.id,
                      );
                      if (ctx.mounted) Navigator.of(ctx).pop();
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF2563EB),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: const Text('Save & Enter Store', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Color _getStaffRoleColor(UserRole role) {
    switch (role) {
      case UserRole.owner:
        return const Color(0xFF7C3AED);
      case UserRole.admin:
        return const Color(0xFF4F46E5);
      case UserRole.cashier:
        return const Color(0xFF0F766E);
      case UserRole.salesman:
        return const Color(0xFFD97706);
      case UserRole.deliveryBoy:
        return const Color(0xFF16A34A);
      case UserRole.accountant:
        return const Color(0xFF2563EB);
    }
  }

  void _continueOffline() {
    widget.onOffline?.call();
    if (Navigator.canPop(context)) {
      Navigator.pop(context, false);
    }
  }

  void _showLanguageSheet(BuildContext context, Session session) {
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 18, 20, 10),
              child: Text(
                'Choose Language / भाषा चुनें / ভাষা নির্বাচন',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.language_rounded, color: Color(0xFF4F46E5)),
              title: const Text('English', style: TextStyle(fontWeight: FontWeight.w600)),
              trailing: session.localeCode == 'en'
                  ? const Icon(Icons.check_circle_rounded, color: Color(0xFF16A34A))
                  : null,
              onTap: () {
                session.setLocale('en');
                Navigator.pop(ctx);
              },
            ),
            ListTile(
              leading: const Icon(Icons.translate_rounded, color: Color(0xFF4F46E5)),
              title: const Text('हिन्दी (Hindi)', style: TextStyle(fontWeight: FontWeight.w600)),
              trailing: session.localeCode == 'hi'
                  ? const Icon(Icons.check_circle_rounded, color: Color(0xFF16A34A))
                  : null,
              onTap: () {
                session.setLocale('hi');
                Navigator.pop(ctx);
              },
            ),
            ListTile(
              leading: const Icon(Icons.g_translate_rounded, color: Color(0xFF4F46E5)),
              title: const Text('বাংলা (Bengali)', style: TextStyle(fontWeight: FontWeight.w600)),
              trailing: session.localeCode == 'bn'
                  ? const Icon(Icons.check_circle_rounded, color: Color(0xFF16A34A))
                  : null,
              onTap: () {
                session.setLocale('bn');
                Navigator.pop(ctx);
              },
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final isBn = session.localeCode == 'bn';
    final isHi = session.localeCode == 'hi';

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: widget.isModal
            ? IconButton(
                icon: const Icon(Icons.close_rounded, color: Color(0xFF1E293B)),
                onPressed: () => Navigator.pop(context),
              )
            : null,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TextButton.icon(
              onPressed: () => _showLanguageSheet(context, session),
              style: TextButton.styleFrom(
                backgroundColor: const Color(0xFFF1F5F9),
                foregroundColor: const Color(0xFF334155),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              ),
              icon: const Icon(Icons.language_rounded, size: 16, color: Color(0xFF4F46E5)),
              label: Text(
                isBn ? 'বাংলা' : isHi ? 'हिन्दी' : 'English',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // Brand Hero Emblem
                  ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: Image.asset(
                      'assets/images/logo.png',
                      width: 80,
                      height: 80,
                      fit: BoxFit.contain,
                      errorBuilder: (context, error, stackTrace) => Container(
                        width: 76,
                        height: 76,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFF4F46E5), Color(0xFF7C3AED)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(22),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF4F46E5).withValues(alpha: 0.3),
                              blurRadius: 20,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.receipt_long_rounded,
                          color: Colors.white,
                          size: 40,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),

                  // App Title & Friendly Welcome
                  Text(
                    isBn ? 'বিলকেটে স্বাগতম' : isHi ? 'बिलकेट में आपका स्वागत है' : 'Welcome to Billket',
                    style: const TextStyle(
                      fontSize: 27,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A),
                      letterSpacing: -0.6,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isBn
                        ? 'আপনার ব্যবসার জন্য স্মার্ট বিলিং, জিএসটি ইনভয়েস ও ইনভেন্টরি ম্যানেজমেন্ট।'
                        : isHi
                            ? 'आपके व्यापार के लिए स्मार्ट बिलिंग, जीएसटी इनवॉइस और स्टॉक प्रबंधन।'
                            : 'Smart billing, GST invoices & inventory management for your business.',
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF64748B),
                      height: 1.45,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 36),

                  // Segmented Persona Selector (Business Owner vs Staff / Employee)
                  Container(
                    margin: const EdgeInsets.only(bottom: 20),
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () {
                              setState(() {
                                _isStaffMode = false;
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              decoration: BoxDecoration(
                                color: !_isStaffMode ? Colors.white : Colors.transparent,
                                borderRadius: BorderRadius.circular(12),
                                boxShadow: !_isStaffMode
                                    ? [
                                        BoxShadow(
                                          color: Colors.black.withValues(alpha: 0.06),
                                          blurRadius: 8,
                                          offset: const Offset(0, 2),
                                        ),
                                      ]
                                    : null,
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.business_center_rounded,
                                    size: 16,
                                    color: !_isStaffMode ? const Color(0xFF4F46E5) : const Color(0xFF64748B),
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      isBn ? 'ব্যবসার মালিক' : isHi ? 'व्यापार मालिक' : 'Business Owner',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                        color: !_isStaffMode ? const Color(0xFF0F172A) : const Color(0xFF64748B),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () {
                              setState(() {
                                _isStaffMode = true;
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              decoration: BoxDecoration(
                                color: _isStaffMode ? Colors.white : Colors.transparent,
                                borderRadius: BorderRadius.circular(12),
                                boxShadow: _isStaffMode
                                    ? [
                                        BoxShadow(
                                          color: Colors.black.withValues(alpha: 0.06),
                                          blurRadius: 8,
                                          offset: const Offset(0, 2),
                                        ),
                                      ]
                                    : null,
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.badge_rounded,
                                    size: 16,
                                    color: _isStaffMode ? const Color(0xFF4F46E5) : const Color(0xFF64748B),
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      isBn ? 'কর্মী / স্টাফ' : isHi ? 'स्टाफ / कर्मचारी' : 'Staff / Employee',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                        color: _isStaffMode ? const Color(0xFF0F172A) : const Color(0xFF64748B),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Mode-Specific Card
                  if (!_isStaffMode) ...[
                    // Primary Action: Business Owner Login Card
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF0F172A).withValues(alpha: 0.04),
                            blurRadius: 16,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEEF2FF),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(Icons.business_center_rounded, color: Color(0xFF4F46E5), size: 20),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      isBn ? 'লগইন বা সাইন আপ' : isHi ? 'लॉगिन या साइन अप' : 'Login or Sign Up',
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      isBn
                                          ? 'নতুন নম্বর স্বয়ংক্রিয়ভাবে নিবন্ধিত হবে'
                                          : isHi
                                              ? 'नया नंबर अपने आप रजिस्टर हो जाएगा'
                                              : 'Enter phone number. New users are automatically registered.',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Color(0xFF64748B),
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),

                          // Phone Number Input
                          TextField(
                            controller: _phoneController,
                            keyboardType: TextInputType.phone,
                            enabled: !_phoneBusy && !_otpSent,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF0F172A),
                              letterSpacing: 0.5,
                            ),
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(10),
                            ],
                            decoration: InputDecoration(
                              labelText: isBn ? 'মালিকের ফোন নম্বর' : isHi ? 'मालिक का मोबाइल नंबर' : 'Owner Mobile Number',
                              hintText: '9876543210',
                              hintStyle: TextStyle(
                                color: const Color(0xFF94A3B8).withValues(alpha: 0.6),
                                fontWeight: FontWeight.w400,
                                fontSize: 14.5,
                                letterSpacing: 0.5,
                              ),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(color: Color(0xFF4F46E5), width: 1.8),
                              ),
                              prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
                              prefixIcon: const Padding(
                                padding: EdgeInsets.only(left: 14, right: 10),
                                child: Text(
                                  '🇮🇳 +91',
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF1E293B),
                                  ),
                                ),
                              ),
                              suffixIcon: _otpSent
                                  ? IconButton(
                                      icon: const Icon(Icons.edit_outlined, size: 18, color: Color(0xFF4F46E5)),
                                      tooltip: 'Change Number',
                                      onPressed: _phoneBusy ? null : () => setState(() => _otpSent = false),
                                    )
                                  : null,
                            ),
                          ),

                          if (!_otpSent) ...[
                            const SizedBox(height: 16),
                            SizedBox(
                              width: double.infinity,
                              height: 48,
                              child: FilledButton(
                                onPressed: _phoneBusy ? null : _handleRequestOtp,
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF4F46E5),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                                child: _phoneBusy
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                      )
                                    : Text(
                                        isBn ? 'ওটিপি পাঠান' : isHi ? 'ओटीपी प्राप्त करें' : 'Get OTP',
                                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                                      ),
                              ),
                            ),

                          ] else ...[
                            const SizedBox(height: 16),
                            Text(
                              isBn ? 'ওটিপি লিখুন' : isHi ? 'ओटीपी दर्ज करें' : 'Enter 6-Digit OTP',
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: _otpController,
                              keyboardType: TextInputType.number,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 22,
                                letterSpacing: 10,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF1E293B),
                              ),
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                LengthLimitingTextInputFormatter(6),
                              ],
                              decoration: InputDecoration(
                                hintText: '••••••',
                                hintStyle: const TextStyle(letterSpacing: 8, color: Color(0xFF94A3B8)),
                                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(color: Color(0xFF16A34A), width: 1.8),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            SizedBox(
                              width: double.infinity,
                              height: 48,
                              child: FilledButton(
                                onPressed: _phoneBusy ? null : _handleVerifyPhoneOtp,
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF16A34A),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                                child: _phoneBusy
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                      )
                                    : Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          const Icon(Icons.check_circle_outline_rounded, size: 18),
                                          const SizedBox(width: 8),
                                          Text(
                                            isBn ? 'যাচাই করে এগিয়ে যান' : isHi ? 'सत्यापित करें और आगे बढ़ें' : 'Verify & Continue',
                                            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                                          ),
                                        ],
                                      ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                TextButton(
                                  onPressed: _phoneBusy
                                      ? null
                                      : () {
                                          _resendTimer?.cancel();
                                          setState(() {
                                            _otpSent = false;
                                            _resendCountdown = 0;
                                          });
                                        },
                                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                                  child: Text(
                                    isBn ? 'নম্বর পরিবর্তন' : isHi ? 'नंबर बदलें' : 'Change number',
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                                  ),
                                ),
                                TextButton(
                                  onPressed: (_phoneBusy || _resendCountdown > 0) ? null : _handleRequestOtp,
                                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                                  child: Text(
                                    _resendCountdown > 0
                                        ? 'Resend in ${_resendCountdown}s'
                                        : (isBn ? 'পুনরায় ওটিপি পাঠান' : isHi ? 'पुनः ओटीपी भेजें' : 'Resend OTP'),
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: _resendCountdown > 0 ? const Color(0xFF94A3B8) : const Color(0xFF4F46E5),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ] else ...[
                    // Staff / Employee Login Card
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF0F172A).withValues(alpha: 0.04),
                            blurRadius: 16,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEFF6FF),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(Icons.badge_rounded, color: Color(0xFF2563EB), size: 20),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      isBn ? 'কর্মী / স্টাফ লগইন' : isHi ? 'स्टाफ / कर्मचारी लॉगिन' : 'Staff / Employee Login',
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      isBn
                                          ? 'মালিক দ্বারা নিবন্ধিত ফোন নম্বর দিন'
                                          : isHi
                                              ? 'मालिक द्वारा पंजीकृत मोबाइल नंबर दर्ज करें'
                                              : 'Login with your owner-assigned phone',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Color(0xFF64748B),
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),

                          if (_identifiedStaff == null) ...[
                            // Step 1: Staff Phone Lookup
                            TextField(
                              controller: _staffPhoneController,
                              keyboardType: TextInputType.phone,
                              enabled: !_staffLookingUp,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF0F172A),
                                letterSpacing: 0.5,
                              ),
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                LengthLimitingTextInputFormatter(10),
                              ],
                              decoration: InputDecoration(
                                labelText: isBn ? 'স্টাফের ফোন নম্বর' : isHi ? 'स्टाफ का मोबाइल नंबर' : 'Staff Mobile Number',
                                hintText: '9876500001',
                                hintStyle: TextStyle(
                                  color: const Color(0xFF94A3B8).withValues(alpha: 0.6),
                                  fontWeight: FontWeight.w400,
                                  fontSize: 14.5,
                                  letterSpacing: 0.5,
                                ),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.8),
                                ),
                                prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
                                prefixIcon: const Padding(
                                  padding: EdgeInsets.only(left: 14, right: 10),
                                  child: Text(
                                    '🇮🇳 +91',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF1E293B),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                             const SizedBox(height: 14),
                            SizedBox(
                              width: double.infinity,
                              height: 48,
                              child: FilledButton(
                                onPressed: _staffLookingUp ? null : _handleStaffLookup,
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF2563EB),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                                child: _staffLookingUp
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                      )
                                    : Text(
                                        isBn ? 'স্টাফ নম্বর চেক করুন' : isHi ? 'स्टाफ नंबर जांचें' : 'Continue to Verification',
                                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                                      ),
                              ),
                            ),

                          ] else ...[
                            // Step 2: Staff Identified, Enter PIN / OTP
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: _getStaffRoleColor(_identifiedStaff!.role).withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: _getStaffRoleColor(_identifiedStaff!.role).withValues(alpha: 0.25)),
                              ),
                              child: Row(
                                children: [
                                  CircleAvatar(
                                    radius: 20,
                                    backgroundColor: _getStaffRoleColor(_identifiedStaff!.role),
                                    foregroundColor: Colors.white,
                                    child: Text(
                                      _identifiedStaff!.name.isNotEmpty ? _identifiedStaff!.name[0].toUpperCase() : 'S',
                                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _identifiedStaff!.name,
                                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                                        ),
                                        const SizedBox(height: 2),
                                        Row(
                                          children: [
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: _getStaffRoleColor(_identifiedStaff!.role).withValues(alpha: 0.15),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                _identifiedStaff!.role.label,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w800,
                                                  color: _getStaffRoleColor(_identifiedStaff!.role),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              '+91 ${_identifiedStaff!.phone}',
                                              style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.edit_outlined, size: 18, color: Color(0xFF64748B)),
                                    tooltip: 'Change Phone',
                                    onPressed: () {
                                      setState(() {
                                        _identifiedStaff = null;
                                        _staffPinController.clear();
                                      });
                                    },
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                _identifiedStaff!.pin != null && _identifiedStaff!.pin!.isNotEmpty
                                    ? (isBn ? '৪-সংখ্যার কাউন্টার পিন দিন' : isHi ? '4-अंकीय काउंटर पिन दर्ज करें' : 'Enter 4-Digit Security PIN')
                                    : (isBn ? '৪-সংখ্যার ওটিপি লিখুন' : isHi ? '4-अंकीय ओटीपी दर्ज करें' : 'Enter 4-Digit OTP'),
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: _staffPinController,
                              keyboardType: TextInputType.number,
                              textAlign: TextAlign.center,
                              obscureText: _obscureStaffPin,
                              style: const TextStyle(
                                fontSize: 22,
                                letterSpacing: 10,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF1E293B),
                              ),
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                LengthLimitingTextInputFormatter(6),
                              ],
                              decoration: InputDecoration(
                                hintText: '••••',
                                hintStyle: const TextStyle(letterSpacing: 8, color: Color(0xFF94A3B8)),
                                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(color: _getStaffRoleColor(_identifiedStaff!.role), width: 1.8),
                                ),
                                suffixIcon: IconButton(
                                  icon: Icon(
                                    _obscureStaffPin ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                                    size: 18,
                                    color: const Color(0xFF64748B),
                                  ),
                                  onPressed: () => setState(() => _obscureStaffPin = !_obscureStaffPin),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            SizedBox(
                              width: double.infinity,
                              height: 48,
                              child: FilledButton(
                                onPressed: _handleStaffVerify,
                                style: FilledButton.styleFrom(
                                  backgroundColor: _getStaffRoleColor(_identifiedStaff!.role),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Icon(Icons.lock_open_rounded, size: 18),
                                    const SizedBox(width: 8),
                                    Text(
                                      isBn ? 'লগইন করে টিল খুলুন' : isHi ? 'लॉगिन करें और टिल खोलें' : 'Login as ${_identifiedStaff!.role.label}',
                                      style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Align(
                              alignment: Alignment.center,
                              child: TextButton(
                                onPressed: () {
                                  setState(() {
                                    _identifiedStaff = null;
                                    _staffPinController.clear();
                                  });
                                },
                                child: Text(
                                  isBn ? 'ভিন্ন নম্বর চেষ্টা করুন' : isHi ? 'दूसरा नंबर आज़माएं' : 'Change staff number',
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 20),



                  // Offline First Option
                  TextButton.icon(
                    onPressed: _continueOffline,
                    icon: const Icon(Icons.offline_bolt_outlined, size: 16, color: Color(0xFF64748B)),
                    label: Text(
                      isBn ? 'অফলাইনে চালু রাখুন (লোকাল মেমোরি)' : isHi ? 'ऑफ़लाइन जारी रखें (स्थानीय मेमोरी)' : 'Continue Offline (Local Storage)',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}


