import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/friendly_error.dart';
import '../services/genealogy_api_service.dart';
import '../services/phone_guard.dart';
import '../services/qr_join.dart';
import '../theme/app_theme.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/look/look_parts.dart';
import 'sign_in_screen.dart';

class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key, required this.api});

  final GenealogyApiService api;

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _next = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  bool _obscureCurrent = true;
  bool _obscureNext = true;
  ({bool available, bool set})? _status;
  String? _loadError;
  String? _error;
  bool _saved = false;

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  Future<void> _loadStatus() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final status = await widget.api.emailPasswordStatus();
      if (!mounted) return;
      setState(() {
        _status = status;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = friendlyError(error, nepali: context.usesNepali);
        _loading = false;
      });
    }
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
      _saved = false;
    });
    try {
      await widget.api.setEmailPassword(
        _next.text,
        currentPassword: _current.text,
      );
      _current.clear();
      _next.clear();
      if (!mounted) return;
      setState(() => _saved = true);
    } catch (error) {
      if (!mounted) return;
      final copy = context.launchText;
      final status = failureStatus(error);
      setState(() {
        _error = switch (status) {
          _
              when isConnectionProblem(error) ||
                  (status ?? 0) >= 500 =>
            friendlyError(error, nepali: context.usesNepali),
          403 => copy(
              ne: 'अहिलेको पासवर्ड मिलेन।',
              en: 'Current password is not right.',
            ),
          400 => copy(
              ne: 'कम्तीमा ८ अक्षरको अरू पासवर्ड छान्नुहोस्।',
              en: 'Choose a different password with at least 8 characters.',
            ),
          429 => copy(
              ne: 'धेरै पटक प्रयास भयो। १५ मिनेट पर्खनुहोस्।',
              en: 'Too many tries. Wait 15 minutes.',
            ),
          _ => friendlyError(error, nepali: context.usesNepali),
        };
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _linkEmail() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      var own = const QrOwnAccount();
      try {
        own = await widget.api.qrOwnAccount();
      } catch (_) {
        // Older servers without /qr-join/me fall through to the plain link flow.
      }
      if (!mounted) return;
      if (own.needsEmail && !await unlockPhone(context)) return;
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (screenContext) => SignInScreen(
            apiService: widget.api,
            linkEmail: true,
            onSignedIn: () => Navigator.pop(screenContext),
          ),
        ),
      );
      if (mounted) await _loadStatus();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'पासवर्ड', en: 'Password')),
      ),
      body: _loading
          ? const LoadingRows.page()
          : SingleChildScrollView(
              padding: pageInsets(context, const EdgeInsets.fromLTRB(24, 20, 24, 28)),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: _buildBody(context),
                ),
              ),
            ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final copy = context.launchText;
    if (_loadError != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(_loadError!, style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: _loadStatus,
            child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again')),
          ),
        ],
      );
    }

    final status = _status;
    if (status == null || !status.available) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            copy(ne: 'पहिले इमेल जोड्नुहोस्।', en: 'Link an email first.'),
            style: Theme.of(context).textTheme.bodyLarge,
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('change-password-link-email'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(54),
            ),
            onPressed: _busy ? null : _linkEmail,
            child: Text(copy(ne: 'इमेल जोड्नुहोस्', en: 'Link email')),
          ),
        ],
      );
    }

    if (!status.set) {
      return Text(
        copy(
          ne: 'पासवर्ड सेट गरिएको छैन। साइन आउट गरेर "पासवर्ड बिर्सनुभयो?" थिचेर पासवर्ड छान्नुहोस्।',
          en: 'No password is set yet. Sign out, then tap "Forgot password?" to choose one.',
        ),
        style: Theme.of(context).textTheme.bodyLarge,
      );
    }

    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(
              child: Text(copy(ne: 'अहिलेको पासवर्ड', en: 'Current password'))),
          const SizedBox(height: 8),
          Semantics(
            label: copy(ne: 'अहिलेको पासवर्ड', en: 'Current password'),
            child: TextFormField(
              key: const Key('current-password'),
              controller: _current,
              enabled: !_busy,
              obscureText: _obscureCurrent,
              autocorrect: false,
              enableSuggestions: false,
              autofillHints: const [AutofillHints.password],
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                // The visible label above can wrap at large text sizes.
                suffixIcon: IconButton(
                  tooltip: _obscureCurrent
                      ? copy(ne: 'पासवर्ड देखाउनुहोस्', en: 'Show password')
                      : copy(ne: 'पासवर्ड लुकाउनुहोस्', en: 'Hide password'),
                  onPressed: () =>
                      setState(() => _obscureCurrent = !_obscureCurrent),
                  icon: Icon(
                    _obscureCurrent
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    color: context.colors.muted,
                  ),
                ),
              ),
              validator: (value) =>
                  (value == null || value.isEmpty || value.length > 128)
                      ? copy(
                          ne: 'अहिलेको पासवर्ड लेख्नुहोस्।',
                          en: 'Enter your current password.',
                        )
                      : null,
            ),
          ),
          const SizedBox(height: 16),
          ExcludeSemantics(
              child: Text(copy(ne: 'नयाँ पासवर्ड', en: 'New password'))),
          const SizedBox(height: 8),
          Semantics(
            label: copy(ne: 'नयाँ पासवर्ड', en: 'New password'),
            child: TextFormField(
              key: const Key('new-password'),
              controller: _next,
              enabled: !_busy,
              obscureText: _obscureNext,
              autocorrect: false,
              enableSuggestions: false,
              autofillHints: const [AutofillHints.newPassword],
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                // The visible label above can wrap at large text sizes.
                helperText:
                    copy(ne: 'कम्तीमा ८ अक्षर', en: 'At least 8 characters'),
                suffixIcon: IconButton(
                  tooltip: _obscureNext
                      ? copy(ne: 'पासवर्ड देखाउनुहोस्', en: 'Show password')
                      : copy(ne: 'पासवर्ड लुकाउनुहोस्', en: 'Hide password'),
                  onPressed: () => setState(() => _obscureNext = !_obscureNext),
                  icon: Icon(
                    _obscureNext
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    color: context.colors.muted,
                  ),
                ),
              ),
              validator: (value) {
                final text = value ?? '';
                if (text.length < 8 || text.length > 128) {
                  return copy(
                    ne: 'कम्तीमा ८ अक्षरको पासवर्ड लेख्नुहोस्।',
                    en: 'Enter a password of at least 8 characters.',
                  );
                }
                return null;
              },
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 14),
            Semantics(
              liveRegion: true,
              child: Text(
                _error!,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: context.colors.accent),
              ),
            ),
          ],
          if (_saved) ...[
            const SizedBox(height: 14),
            Semantics(
              liveRegion: true,
              child: Text(
                copy(
                  ne: 'पासवर्ड बदलियो। अरू उपकरणहरू साइन आउट भए।',
                  en: 'Password changed. Other devices were signed out.',
                ),
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: context.colors.text),
              ),
            ),
          ],
          const SizedBox(height: 20),
          Text(copy(
              ne: 'अरू फोन र यन्त्रहरू साइन आउट हुनेछन्।',
              en: 'Other phones and devices will be signed out.')),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('change-password-save'),
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.sindoor,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(54),
            ),
            onPressed: _busy ? null : _submit,
            child: Text(
              _busy
                  ? copy(ne: 'पर्खनुहोस्…', en: 'Please wait…')
                  : copy(ne: 'पासवर्ड बदल्नुहोस्', en: 'Change password'),
            ),
          ),
        ],
      ),
    );
  }
}
