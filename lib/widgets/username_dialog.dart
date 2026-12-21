import 'package:flutter/material.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/theme/app_theme.dart';

/// Asks for the user's handle (@name) and returns it normalized, or null when
/// cancelled. Friends see the handle next to the real name so people with the
/// same name stay easy to tell apart.
Future<String?> showUsernameDialog(BuildContext context) async {
  final ctrl = TextEditingController(text: AppData.instance.userHandle);
  final v = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppTheme.card,
      title: const Text('Your username',
          style: TextStyle(color: AppTheme.textDark)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Friends see @yourname next to your real name, so two '
            'Marias are easy to tell apart. Letters, numbers, dots, '
            'dashes and underscores; 20 characters max.',
            style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            autofocus: true,
            maxLength: 20,
            style: const TextStyle(color: AppTheme.textDark),
            decoration: const InputDecoration(
              prefixText: '@ ',
              hintText: 'maria.b',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel')),
        TextButton(
            onPressed: () {
              final h = AppData.normalizeHandle(ctrl.text);
              if (h.isEmpty) return;
              Navigator.pop(ctx, h);
            },
            child: const Text('Save')),
      ],
    ),
  );
  ctrl.dispose();
  return v;
}
