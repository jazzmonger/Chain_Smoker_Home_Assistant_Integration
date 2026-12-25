import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_setup_store.dart';
import '../automation_semantics.dart';
import '../notify_cell_phone.dart';
import '../widgets/onboarding/onboarding_theme.dart';
import '../widgets/onboarding/onboarding_widgets.dart';

/// Ask for a cell phone number before Online portal sign-in.
class OnboardingCellPhoneScreen extends StatefulWidget {
  const OnboardingCellPhoneScreen({super.key});

  @override
  State<OnboardingCellPhoneScreen> createState() =>
      _OnboardingCellPhoneScreenState();
}

class _OnboardingCellPhoneScreenState extends State<OnboardingCellPhoneScreen> {
  final _phone = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_prefill());
  }

  Future<void> _prefill() async {
    final saved = await AppSetupStore.loadNotifyCellPhone();
    if (!mounted || saved == null || saved.isEmpty) return;
    _phone.text = saved;
    setState(() {});
  }

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _continue() async {
    final err = NotifyCellPhone.validate(_phone.text);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    final number = NotifyCellPhone.normalize(_phone.text);
    setState(() {
      _busy = true;
      _error = null;
    });
    await AppSetupStore.saveNotifyCellPhone(number);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    return OnboardingScaffold(
      resizeForKeyboard: true,
      title: 'Cell phone number',
      subtitle: NotifyCellPhone.description,
      subtitleStyle: OnboardingTheme.compactSubtitleStyle,
      body: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(20, 12, 20, 16 + inset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              autocorrect: false,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9+\-\s().]')),
              ],
              style: const TextStyle(color: OnboardingTheme.text, fontSize: 16),
              decoration: OnboardingTheme.fieldDecoration(
                hint: 'Cell phone number',
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: const TextStyle(color: OnboardingTheme.error, fontSize: 12),
              ),
            ],
            const SizedBox(height: 20),
            OnboardingPillButton(
              compact: true,
              semanticsLabel: AutomationSemantics.onboardingCellPhoneContinue,
              label: _busy ? 'Saving...' : 'Continue',
              enabled: !_busy,
              onPressed: _busy ? null : () => unawaited(_continue()),
            ),
          ],
        ),
      ),
    );
  }
}
