import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Asks before something is deleted for good. The person must type [word], and
/// capital letters do not matter. Closes with true, or with null on cancel.
class TypeToConfirmDialog extends StatefulWidget {
  final String title;
  final String message;
  final String word;
  final String fieldLabel;

  /// A question above the word. The keyboard then stays closed at first, because
  /// it would cover the question on a phone.
  final Widget? question;

  const TypeToConfirmDialog({
    super.key,
    required this.title,
    required this.message,
    required this.word,
    required this.fieldLabel,
    this.question,
  });

  @override
  State<TypeToConfirmDialog> createState() => _TypeToConfirmDialogState();
}

class _TypeToConfirmDialogState extends State<TypeToConfirmDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  bool get _matches {
    final word = widget.word.trim().toLowerCase();
    return word.isNotEmpty && _ctrl.text.trim().toLowerCase() == word;
  }

  void _confirm() => Navigator.pop(context, true);

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(widget.title),
      // With the keyboard open, a small phone has little room.
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.message),
          const SizedBox(height: AppTheme.spacingMd),
          if (widget.question != null) ...[
            widget.question!,
            const SizedBox(height: AppTheme.spacingMd),
          ],
          Text('Type ${widget.word} to confirm.'),
          const SizedBox(height: AppTheme.spacingSm),
          TextField(
            controller: _ctrl,
            autofocus: widget.question == null,
            decoration: InputDecoration(labelText: widget.fieldLabel),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (_matches) _confirm();
            },
            // The keyboard stays open if the text is wrong.
            onEditingComplete: () {},
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('cancel'),
        ),
        FilledButton(
          onPressed: _matches ? _confirm : null,
          style: FilledButton.styleFrom(
            backgroundColor: colorScheme.error,
            foregroundColor: colorScheme.onError,
          ),
          child: const Text('delete forever'),
        ),
      ],
    );
  }
}
