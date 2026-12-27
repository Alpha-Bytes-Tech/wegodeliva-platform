import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../l10n/generated/app_localizations.dart';
import 'account_repository.dart';

final accountProvider = FutureProvider.autoDispose<Account>(
  (ref) => ref.watch(accountRepositoryProvider).me(),
);

abstract final class AccountRoutes {
  static const edit = '/account/edit';
  static const password = '/account/password';
  static const delete = '/account/delete';
  static const referrals = '/referrals';
  static const inbox = '/inbox';
}

/// After a change the server returns the account: refresh the session's copy and ours.
void _accountChanged(WidgetRef ref, Map<String, Object?> json) {
  ref
      .read(authControllerProvider.notifier)
      .userUpdated(AuthUser.fromJson(json));
  ref.invalidate(accountProvider);
}

String _message(AppLocalizations l10n, ApiException e) =>
    e.code == 'network_error' ? l10n.networkError : e.error.message;

String? _fieldError(ApiException? e, String field) {
  final errors = e?.error.fields[field];
  return errors == null || errors.isEmpty ? null : errors.first;
}

/// Edit profile (spec 09 §9.7): photo, name, phone and email.
class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key});

  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  bool _filled = false;
  bool _saving = false;
  bool _photoBusy = false;
  ApiException? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _save(Account account) async {
    final l10n = AppLocalizations.of(context);
    final name = _name.text.trim();
    final phone = _phone.text.trim();
    final phoneChanged = phone != account.phone;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final json = await ref
          .read(accountRepositoryProvider)
          .updateProfile(
            name: name == account.name ? null : name,
            phone: phoneChanged ? phone : null,
            currentPassword: phoneChanged && account.hasPassword
                ? _password.text
                : null,
          );
      if (!mounted) return;
      _accountChanged(ref, json);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.profileSaved)));
      context.pop();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e;
        });
      }
    }
  }

  Future<void> _changePhoto({bool remove = false}) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    String? path;
    if (!remove) {
      final picked = await ref.read(photoPickerProvider)();
      if (picked == null || !mounted) return;
      setState(() => _photoBusy = true);
      try {
        path = await ref.read(photoUploaderProvider)('avatar', picked);
      } on ApiException catch (e) {
        if (mounted) setState(() => _photoBusy = false);
        messenger.showSnackBar(SnackBar(content: Text(_message(l10n, e))));
        return;
      }
    } else {
      setState(() => _photoBusy = true);
    }
    try {
      final json = await ref
          .read(accountRepositoryProvider)
          .updateProfile(avatarPath: path, removeAvatar: remove);
      if (mounted) _accountChanged(ref, json);
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(_message(l10n, e))));
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  Future<void> _changeEmail(Account account) async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => const _ChangeEmailDialog(),
    );
    if (changed == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context).emailChanged)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final account = ref.watch(accountProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.editProfile)),
      body: account.when(
        loading: () => WgdStateView.loading(label: l10n.loading),
        error: (_, _) => WgdStateView.error(
          title: l10n.loadFailed,
          retryLabel: l10n.retry,
          onRetry: () => ref.invalidate(accountProvider),
        ),
        data: (a) {
          if (!_filled) {
            _filled = true;
            _name.text = a.name;
            _phone.text = a.phone;
          }
          final phoneChanged = _phone.text.trim() != a.phone;
          return ListView(
            padding: const EdgeInsets.all(WgdSpacing.md),
            children: [
              Center(child: AccountAvatar(account: a, radius: 40)),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TextButton(
                    onPressed: _photoBusy ? null : () => _changePhoto(),
                    child: Text(l10n.changePhoto),
                  ),
                  if (a.avatarUrl != null)
                    TextButton(
                      onPressed: _photoBusy
                          ? null
                          : () => _changePhoto(remove: true),
                      child: Text(l10n.removePhotoAction),
                    ),
                ],
              ),
              TextField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                autofillHints: const [AutofillHints.name],
                decoration: InputDecoration(
                  labelText: l10n.nameLabel,
                  errorText: _fieldError(_error, 'name'),
                ),
              ),
              const SizedBox(height: WgdSpacing.md),
              TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                autofillHints: const [AutofillHints.telephoneNumber],
                decoration: InputDecoration(
                  labelText: l10n.phoneLabel,
                  errorText: _fieldError(_error, 'phone'),
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (phoneChanged && a.hasPassword) ...[
                const SizedBox(height: WgdSpacing.md),
                TextField(
                  controller: _password,
                  obscureText: true,
                  autofillHints: const [AutofillHints.password],
                  decoration: InputDecoration(
                    labelText: l10n.currentPassword,
                    helperText: l10n.passwordNeededForPhone,
                    errorText: _fieldError(_error, 'current_password'),
                  ),
                ),
              ],
              const SizedBox(height: WgdSpacing.md),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.emailLabel),
                subtitle: Text(
                  a.pendingEmail == null
                      ? a.email
                      : l10n.emailPending(a.email, a.pendingEmail!),
                ),
                trailing: TextButton(
                  onPressed: () => _changeEmail(a),
                  child: Text(l10n.change),
                ),
              ),
              if (_error != null && _error!.error.fields.isEmpty) ...[
                WgdStatusMessage.error(_message(l10n, _error!)),
                const SizedBox(height: WgdSpacing.md),
              ],
              const SizedBox(height: WgdSpacing.md),
              WgdPrimaryButton(
                label: l10n.save,
                busy: _saving,
                busyLabel: l10n.saving,
                onPressed: () => _save(a),
              ),
            ],
          );
        },
      ),
    );
  }
}

class AccountAvatar extends StatelessWidget {
  const AccountAvatar({super.key, required this.account, this.radius = 24});

  final Account account;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final url = account.avatarUrl;
    return CircleAvatar(
      radius: radius,
      foregroundImage: url == null ? null : NetworkImage(url),
      // A photo that fails to load falls back to the initial.
      onForegroundImageError: url == null ? null : (_, _) {},
      child: Text(
        account.name.isEmpty ? '?' : account.name[0].toUpperCase(),
        semanticsLabel: '',
      ),
    );
  }
}

/// New email: send a code to it, then enter the code.
class _ChangeEmailDialog extends ConsumerStatefulWidget {
  const _ChangeEmailDialog();

  @override
  ConsumerState<_ChangeEmailDialog> createState() => _ChangeEmailDialogState();
}

class _ChangeEmailDialogState extends ConsumerState<_ChangeEmailDialog> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  bool _codeSent = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _next() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(accountRepositoryProvider);
    try {
      if (!_codeSent) {
        await repo.requestEmailChange(_email.text.trim());
        if (mounted) setState(() => _codeSent = true);
      } else {
        final json = await repo.confirmEmailChange(_code.text.trim());
        if (!mounted) return;
        _accountChanged(ref, json);
        Navigator.of(context).pop(true);
        return;
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(
          () => _error =
              _fieldError(e, 'email') ??
              _fieldError(e, 'code') ??
              _message(l10n, e),
        );
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.changeEmail),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _email,
            enabled: !_codeSent,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: InputDecoration(
              labelText: l10n.newEmailLabel,
              errorText: _codeSent ? null : _error,
            ),
          ),
          if (_codeSent) ...[
            const SizedBox(height: WgdSpacing.sm),
            Text(l10n.codeSentTo(_email.text.trim())),
            TextField(
              controller: _code,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              autofillHints: const [AutofillHints.oneTimeCode],
              decoration: InputDecoration(
                labelText: l10n.codeLabel,
                errorText: _error,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel),
        ),
        TextButton(
          onPressed: _busy ? null : _next,
          child: Text(_codeSent ? l10n.confirm : l10n.sendCode),
        ),
      ],
    );
  }
}

/// Set a password (accounts made with a code or Google/Apple) or change it (ADR 0012).
class PasswordScreen extends ConsumerStatefulWidget {
  const PasswordScreen({super.key});

  @override
  ConsumerState<PasswordScreen> createState() => _PasswordScreenState();
}

class _PasswordScreenState extends ConsumerState<PasswordScreen> {
  final _current = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  ApiException? _error;
  String? _mismatch;

  @override
  void dispose() {
    _current.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save(Account account) async {
    final l10n = AppLocalizations.of(context);
    if (_password.text != _confirm.text) {
      setState(() => _mismatch = l10n.passwordsDontMatch);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _mismatch = null;
    });
    try {
      await ref
          .read(accountRepositoryProvider)
          .setPassword(
            currentPassword: account.hasPassword ? _current.text : null,
            password: _password.text,
          );
      if (!mounted) return;
      ref.invalidate(accountProvider);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.passwordSaved)));
      context.pop();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final account = ref.watch(accountProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          account.value?.hasPassword ?? true
              ? l10n.changePassword
              : l10n.setPassword,
        ),
      ),
      body: account.when(
        loading: () => WgdStateView.loading(label: l10n.loading),
        error: (_, _) => WgdStateView.error(
          title: l10n.loadFailed,
          retryLabel: l10n.retry,
          onRetry: () => ref.invalidate(accountProvider),
        ),
        data: (a) => AutofillGroup(
          child: ListView(
            padding: const EdgeInsets.all(WgdSpacing.md),
            children: [
              if (!a.hasPassword) ...[
                Text(l10n.setPasswordHelp),
                const SizedBox(height: WgdSpacing.md),
              ],
              if (a.hasPassword) ...[
                TextField(
                  controller: _current,
                  obscureText: true,
                  autofillHints: const [AutofillHints.password],
                  decoration: InputDecoration(
                    labelText: l10n.currentPassword,
                    errorText: _fieldError(_error, 'current_password'),
                  ),
                ),
                const SizedBox(height: WgdSpacing.md),
              ],
              TextField(
                controller: _password,
                obscureText: true,
                autofillHints: const [AutofillHints.newPassword],
                decoration: InputDecoration(
                  labelText: l10n.newPassword,
                  helperText: l10n.passwordRules,
                  errorText: _fieldError(_error, 'password'),
                ),
              ),
              const SizedBox(height: WgdSpacing.md),
              TextField(
                controller: _confirm,
                obscureText: true,
                autofillHints: const [AutofillHints.newPassword],
                decoration: InputDecoration(
                  labelText: l10n.confirmPassword,
                  errorText: _mismatch,
                ),
              ),
              if (_error != null && _error!.error.fields.isEmpty) ...[
                const SizedBox(height: WgdSpacing.md),
                WgdStatusMessage.error(_message(l10n, _error!)),
              ],
              const SizedBox(height: WgdSpacing.lg),
              WgdPrimaryButton(
                label: l10n.save,
                busy: _busy,
                busyLabel: l10n.saving,
                onPressed: () => _save(a),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Delete account (spec 09 §9.7, required by the stores): explains what happens, says what
/// blocks it, then confirms with a code sent by email.
class DeleteAccountScreen extends ConsumerStatefulWidget {
  const DeleteAccountScreen({super.key});

  @override
  ConsumerState<DeleteAccountScreen> createState() =>
      _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends ConsumerState<DeleteAccountScreen> {
  final _code = TextEditingController();
  final _reason = TextEditingController();
  bool _codeSent = false;
  bool _busy = false;
  String? _error;
  List<String> _blockers = const [];

  @override
  void dispose() {
    _code.dispose();
    _reason.dispose();
    super.dispose();
  }

  String _blocker(AppLocalizations l10n, String reason) => switch (reason) {
    'open_orders' => l10n.deleteBlockedOrders,
    'wallet_balance' => l10n.deleteBlockedWallet,
    _ => l10n.deleteBlockedOther,
  };

  Future<void> _sendCode() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
      _blockers = const [];
    });
    try {
      await ref.read(accountRepositoryProvider).requestDeletion();
      if (mounted) setState(() => _codeSent = true);
    } on ApiException catch (e) {
      if (!mounted) return;
      final reasons = e.error.meta['reasons'];
      setState(() {
        if (e.code == 'account_delete_blocked' && reasons is List) {
          _blockers = reasons.map((r) => r.toString()).toList();
        } else {
          _error = _message(l10n, e);
        }
      });
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _delete() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final reason = _reason.text.trim();
      await ref
          .read(accountRepositoryProvider)
          .deleteAccount(
            code: _code.text.trim(),
            reason: reason.isEmpty ? null : reason,
          );
      // The server has revoked every token: forget ours and go to sign-in.
      await ref.read(authControllerProvider.notifier).sessionRejected();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _fieldError(e, 'code') ?? _message(l10n, e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.deleteAccount)),
      body: ListView(
        padding: const EdgeInsets.all(WgdSpacing.md),
        children: [
          Text(l10n.deleteAccountWarning),
          const SizedBox(height: WgdSpacing.sm),
          Text(l10n.deleteAccountPoints),
          if (_blockers.isNotEmpty) ...[
            const SizedBox(height: WgdSpacing.md),
            Text(l10n.deleteBlockedTitle, style: theme.textTheme.titleSmall),
            for (final b in _blockers)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.block, color: theme.colorScheme.error),
                title: Text(_blocker(l10n, b)),
              ),
          ],
          const SizedBox(height: WgdSpacing.md),
          TextField(
            controller: _reason,
            maxLength: 255,
            decoration: InputDecoration(labelText: l10n.deleteReasonLabel),
          ),
          if (_codeSent) ...[
            Text(l10n.deleteCodeSent),
            TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              autofillHints: const [AutofillHints.oneTimeCode],
              decoration: InputDecoration(labelText: l10n.codeLabel),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: WgdSpacing.md),
            WgdStatusMessage.error(_error!),
          ],
          const SizedBox(height: WgdSpacing.lg),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: theme.colorScheme.error,
              foregroundColor: theme.colorScheme.onError,
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: _busy ? null : (_codeSent ? _delete : _sendCode),
            child: Text(_codeSent ? l10n.deleteForever : l10n.sendCode),
          ),
        ],
      ),
    );
  }
}

/// ADR 0012: after an email-code sign-in took over an old account, the customer re-enters
/// their phone number before going on.
class ConfirmPhoneDialog extends ConsumerStatefulWidget {
  const ConfirmPhoneDialog({super.key});

  @override
  ConsumerState<ConfirmPhoneDialog> createState() => _ConfirmPhoneDialogState();
}

class _ConfirmPhoneDialogState extends ConsumerState<ConfirmPhoneDialog> {
  final _phone = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final json = await ref
          .read(accountRepositoryProvider)
          .confirmPhone(_phone.text.trim());
      if (!mounted) return;
      _accountChanged(ref, json);
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _fieldError(e, 'phone') ?? _message(l10n, e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.confirmPhoneTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.confirmPhoneMessage),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            autofillHints: const [AutofillHints.telephoneNumber],
            decoration: InputDecoration(
              labelText: l10n.phoneLabel,
              errorText: _error,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(l10n.later),
        ),
        TextButton(onPressed: _busy ? null : _save, child: Text(l10n.confirm)),
      ],
    );
  }
}
