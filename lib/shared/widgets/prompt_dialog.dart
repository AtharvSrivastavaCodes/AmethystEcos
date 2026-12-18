import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';

/// Asks the user for one line of text. The dialog owns its text controller so
/// it is disposed with the route, not while the closing animation still runs.
Future<String?> showPromptDialog(
  BuildContext context, {
  required String title,
  String? initialValue,
  String? labelText,
  String? hintText,
  String? helperText,
  int? maxLength,
  String confirmLabel = 'Save',
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _PromptDialog(
      title: title,
      initialValue: initialValue,
      labelText: labelText,
      hintText: hintText,
      helperText: helperText,
      maxLength: maxLength,
      confirmLabel: confirmLabel,
    ),
  );
}

class _PromptDialog extends StatefulWidget {
  const _PromptDialog({
    required this.title,
    this.initialValue,
    this.labelText,
    this.hintText,
    this.helperText,
    this.maxLength,
    required this.confirmLabel,
  });

  final String title;
  final String? initialValue;
  final String? labelText;
  final String? hintText;
  final String? helperText;
  final int? maxLength;
  final String confirmLabel;

  @override
  State<_PromptDialog> createState() => _PromptDialogState();
}

class _PromptDialogState extends State<_PromptDialog> {
  late final TextEditingController _field = TextEditingController(
    text: widget.initialValue ?? '',
  );

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _submit() {
    final String value = _field.text.trim();
    if (value.isEmpty) return;
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AmethystColors.surfaceHigh,
      title: Text(widget.title),
      content: TextField(
        controller: _field,
        autofocus: true,
        maxLength: widget.maxLength,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(
          labelText: widget.labelText,
          hintText: widget.hintText,
          helperText: widget.helperText,
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}
