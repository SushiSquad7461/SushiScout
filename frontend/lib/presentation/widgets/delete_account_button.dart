import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/auth/auth_exceptions.dart';
import '../../data/local/preferences.dart';
import '../../data/repositories/rejected_writes.dart';
import '../providers/auth_provider.dart';
import '../theme/app_theme.dart';
import 'progress_dialog.dart';
import 'rejected_write_banner.dart';
import 'type_to_confirm_dialog.dart';

/// Deletes the account of the signed-in person, after a question. The settings
/// show it, and so does the team screen, because a person with no team cannot
/// open the settings.
class DeleteAccountButton extends ConsumerStatefulWidget {
  const DeleteAccountButton({super.key});

  @override
  ConsumerState<DeleteAccountButton> createState() =>
      _DeleteAccountButtonState();
}

class _DeleteAccountButtonState extends ConsumerState<DeleteAccountButton> {
  bool _deleting = false;
  String? _error;

  Future<void> _delete() async {
    final unsaved = unsavedReportsWarning(
      ref.read(rejectedWritesProvider).length,
      'delete your account',
    );
    // A team can share a tablet, so this can be the name of another scout.
    final stored = (ref.read(settingsProvider)[PrefKeys.scouterName] ?? '')
        .trim();
    // Without a team, the person cannot open the settings to correct the name.
    final ask =
        stored.isNotEmpty && ref.read(authProvider).currentTeamId == null;
    final isMine = ask ? await _askIfMine(stored) : true;
    if (isMine == null || !mounted) return;
    final name = isMine ? stored : '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => TypeToConfirmDialog(
        title: 'delete your account?',
        message: [
          ?unsaved,
          'This deletes your account, your name, and your email address, and '
              'takes you out of every team. You cannot undo it.',
          if (name.isNotEmpty)
            'It also removes the name "$name" from the reports of your teams '
                'and the teams that you were in before.'
                '${ask ? '' : ' If that is not your name, cancel and change '
                          'it in the settings first.'}',
          'If you own a team, transfer or delete it first.',
          'Your reports stay with your teams, but without your name. Reports '
              'that still wait on your other devices are lost.',
        ].join('\n\n'),
        word: 'delete',
        fieldLabel: 'type delete',
      ),
    );
    if (confirmed != true || !mounted) return;
    // The server takes the stored name off the reports, so clear the name of
    // another scout first.
    if (await _run(clearName: !isMine) || !mounted) return;
    if (await _askWithoutApple() != true || !mounted) return;
    await _run(clearName: !isMine, keepAppleAccess: true);
  }

  /// False if the account is still there because of Apple. Shows each other
  /// failure itself.
  Future<bool> _run({
    required bool clearName,
    bool keepAppleAccess = false,
  }) async {
    setState(() {
      _deleting = true;
      _error = null;
    });
    // Covers the app until the server answers, as a leave does. The server
    // refuses a report that the scout starts meanwhile.
    final navigator = Navigator.of(context);
    final progress = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const ProgressDialog(),
    );
    unawaited(navigator.push(progress));
    try {
      if (clearName) {
        await ref.read(settingsProvider.notifier).setScouterName('');
      }
      await ref
          .read(authProvider.notifier)
          .deleteAccount(keepAppleAccess: keepAppleAccess);
      // The sign-in screen is now below. This widget can be gone already.
      if (navigator.mounted) navigator.popUntil((route) => route.isFirst);
    } on AppleRevokeFailed {
      return false;
    } catch (e) {
      if (mounted) setState(() => _error = userMessageFor(e));
    } finally {
      if (progress.isActive) navigator.removeRoute(progress);
      if (mounted) setState(() => _deleting = false);
    }
    return true;
  }

  /// A person can lose their Apple account, and Windows and the web app cannot
  /// remove the access. That must not keep their account here.
  Future<bool?> _askWithoutApple() => showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('delete without Apple?'),
      scrollable: true,
      content: const Text(
        'SushiScout could not remove its access to your Apple account. You can '
        'delete your SushiScout account anyway.\n\n'
        'To remove the access yourself, go to account.apple.com, open "Sign in '
        'with Apple", and remove SushiScout.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('delete anyway'),
        ),
      ],
    ),
  );

  /// Null if the person cancels.
  Future<bool?> _askIfMine(String name) => showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('is "$name" your name?'),
      scrollable: true,
      content: const Text(
        'This device uses that name for new reports. If it is yours, it is '
        'removed from the reports of all the teams that you were in.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('not my name'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('my name'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = _error;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton(
          onPressed: _deleting ? null : _delete,
          style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
          child: Text(_deleting ? 'deleting…' : 'delete account'),
        ),
        if (error != null) ...[
          const SizedBox(height: AppTheme.spacingXs),
          Text(
            error,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
      ],
    );
  }
}
