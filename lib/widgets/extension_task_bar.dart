// The on-screen progress bar of an extension install, update or removal,
// fed by ExtensionTaskService.

import 'package:flutter/material.dart';

import 'package:buckme_savings/services/extension_task_service.dart';

const Color _text = Color(0xFFE9EAEE);
const Color _grayText = Color(0xFF9BA0A4);
const Color _primary = Color(0xFF3D50FA);
const Color _error = Color(0xFFF53B66);

class ExtensionTaskBar extends StatelessWidget {
  const ExtensionTaskBar({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ExtensionTask?>(
      valueListenable: ExtensionTaskService.instance.task,
      builder: (context, task, _) {
        if (task == null) return const SizedBox.shrink();
        final color = task.failed
            ? _error
            : task.done
                ? const Color(0xFF48E484)
                : _primary;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  task.failed
                      ? Icons.error_outline
                      : task.done
                          ? Icons.check_circle_outline
                          : Icons.downloading,
                  size: 18,
                  color: color,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    task.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: _text,
                        fontSize: 14,
                        fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: task.done ? 1 : task.progress,
                minHeight: 4,
                backgroundColor: const Color(0xFF2B2C30),
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              task.phase,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: _grayText, fontSize: 12),
            ),
          ],
        );
      },
    );
  }
}
