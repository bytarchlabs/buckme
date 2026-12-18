import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:buckme_savings/theme/app_theme.dart';

/// Full-screen PIN gate shown at startup and when the app resumes.
class LockScreen extends StatefulWidget {
  final String pin;
  final VoidCallback onUnlocked;

  const LockScreen({super.key, required this.pin, required this.onUnlocked});

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  String _entered = '';
  String? _error;

  void _press(String digit) {
    HapticFeedback.lightImpact();
    setState(() {
      if (_entered.length >= 4) return;
      _entered += digit;
      _error = null;
    });
    if (_entered.length == 4) {
      if (_entered == widget.pin) {
        widget.onUnlocked();
      } else {
        HapticFeedback.heavyImpact();
        setState(() {
          _error = 'Wrong PIN — try again';
          _entered = '';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Column(
          children: [
            const Spacer(),
            Image.asset('assets/icon.jpg', width: 90, height: 90),
            const SizedBox(height: 16),
            const Text('BuckMe', style: TextStyle(color: AppTheme.textDark, fontSize: 26, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            const Text('Enter your PIN', style: TextStyle(color: AppTheme.textMuted, fontSize: 14)),
            const SizedBox(height: 28),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(4, (i) {
                final filled = i < _entered.length;
                return Container(
                  margin: const EdgeInsets.symmetric(horizontal: 8),
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: filled ? AppTheme.primary : Colors.transparent,
                    border: Border.all(color: AppTheme.primary, width: 2),
                    shape: BoxShape.circle,
                  ),
                );
              }),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 20,
              child: Text(_error ?? '', style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.fromLTRB(40, 0, 40, 24),
              child: Column(
                children: [
                  for (final row in [['1', '2', '3'], ['4', '5', '6'], ['7', '8', '9'], ['', '0', '<']])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: row.map((digit) {
                          if (digit.isEmpty) return const SizedBox(width: 64, height: 64);
                          return SizedBox(
                            width: 64,
                            height: 64,
                            child: OutlinedButton(
                              onPressed: digit == '<'
                                  ? () => setState(() {
                                      if (_entered.isNotEmpty) _entered = _entered.substring(0, _entered.length - 1);
                                      _error = null;
                                    })
                                  : () => _press(digit),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppTheme.textDark,
                                side: const BorderSide(color: Color(0x33FFFFFF)),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                                padding: EdgeInsets.zero,
                              ),
                              child: digit == '<'
                                  ? const Icon(Icons.backspace_outlined, color: AppTheme.textMuted)
                                  : Text(digit, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
