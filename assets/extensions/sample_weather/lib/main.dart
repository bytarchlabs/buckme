import 'package:flutter/material.dart';

import 'package:ext_api/ext_api.dart';

Widget build(BuildContext context) {
  return Card(
    margin: const EdgeInsets.all(16),
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Sample Weather',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          const Text(
              'This card is interpreted Dart, rendered by the host with '
              'real Flutter widgets.'),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: () async {
              await hostNotify(
                  title: 'Sample Weather',
                  body: 'The extension can notify (permission granted).');
            },
            child: const Text('Notify me'),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () {
              hostLog('sample button pressed');
            },
            child: const Text('Log a line'),
          ),
        ],
      ),
    ),
  );
}
