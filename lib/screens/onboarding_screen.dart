import 'package:flutter/material.dart';
import 'package:smooth_page_indicator/smooth_page_indicator.dart';
import 'package:provider/provider.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';
import 'package:buckme_savings/data/app_data.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _pageCtrl = PageController();
  int _page = 0;
  final _total = 4;

  final _bankCtrl = TextEditingController();
  String? _selectedBank;

  bool _saving = false;

  static const List<String> _banks = [
    'Belize Bank',
  ];

  Future<void> _finish() async {
    if (_selectedBank == null) {
      AppToast.warning(context, 'Please select your bank', top: true);
      _pageCtrl.animateToPage(1, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
      return;
    }
    setState(() => _saving = true);
    final data = context.read<AppData>();
    await data.setBank(_selectedBank!);
    await data.setOnboarded(true);
    if (!mounted) return;
    Navigator.of(context).pushReplacementNamed('/');
  }

  void _next() {
    if (_page < _total - 1) {
      _pageCtrl.nextPage(duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
    } else {
      _finish();
    }
  }

  void _back() {
    if (_page > 0) {
      _pageCtrl.previousPage(duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
    }
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    _bankCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            // Top bar: back + progress
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 16, 0),
              child: Row(
                children: [
                  IconButton(
                    onPressed: _page > 0 ? _back : null,
                    icon: const Icon(Icons.arrow_back_ios_new, color: Colors.white, size: 20),
                  ),
                  const Spacer(),
                  Text(
                    'Step ${_page + 1} of $_total',
                    style: const TextStyle(color: AppTheme.textMuted, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
            // Progress bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: (_page + 1) / _total,
                  minHeight: 4,
                  backgroundColor: AppTheme.card,
                  valueColor: const AlwaysStoppedAnimation(AppTheme.primary),
                ),
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pageCtrl,
                physics: const NeverScrollableScrollPhysics(),
                onPageChanged: (i) => setState(() => _page = i),
                children: [
                  _WelcomePage(),
                  _BankPage(selectedBank: _selectedBank, banks: _banks, onChanged: (v) => setState(() => _selectedBank = v)),
                  const _AiFeaturesPage(),
                  _SuccessPage(bank: _selectedBank),
                ],
              ),
            ),
            // Bottom: indicator + CTA
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
              child: Column(
                children: [
                  SmoothPageIndicator(
                    controller: _pageCtrl,
                    count: _total,
                    effect: ExpandingDotsEffect(
                      activeDotColor: AppTheme.primary,
                      dotColor: AppTheme.locked,
                      dotHeight: 8,
                      dotWidth: 8,
                      expansionFactor: 3,
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _saving ? null : _next,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      child: _saving
                          ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : Text(
                              _page == _total - 1 ? 'Get Started' : 'Continue',
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                            ),
                    ),
                  ),
                  if (_page < _total - 1) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _finish,
                      child: const Text('Skip for now', style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------- Page 1: Welcome ----------
class _WelcomePage extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // Illustration: stacked cards
          SizedBox(
            height: 150,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Transform.rotate(
                  angle: -0.15,
                  child: _MiniCard(colors: const [Color(0xFF4C1D95), Color(0xFF1E1B4B)]),
                ),
                Transform.rotate(
                  angle: 0.08,
                  child: _MiniCard(colors: const [Color(0xFF9333EA), Color(0xFF6B21A8)]),
                ),
                _MiniCard(colors: const [AppTheme.primary, AppTheme.primaryDark]),
              ],
            ),
          ),
          const SizedBox(height: 40),
          const Text(
            'All your money,\none app',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.bold, height: 1.2),
          ),
          const SizedBox(height: 16),
          const Text(
            'Track spending, grow savings, and stay on top of your finances — in under 2 minutes.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppTheme.textMuted, fontSize: 15, height: 1.5),
          ),
          const SizedBox(height: 24),
          // Expectations
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTheme.card,
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Column(
              children: [
                _ExpectRow(icon: Icons.timer_outlined, text: 'Takes about 1 minute'),
                SizedBox(height: 10),
                _ExpectRow(icon: Icons.shield_outlined, text: 'Bank-grade security'),
                SizedBox(height: 10),
                _ExpectRow(icon: Icons.lock_outline, text: 'Your data stays on your device'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniCard extends StatelessWidget {
  final List<Color> colors;
  const _MiniCard({required this.colors});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 160,
      height: 100,
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: colors, begin: Alignment.topLeft, end: Alignment.bottomRight),
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 16, offset: Offset(0, 8))],
      ),
      child: const Padding(
        padding: EdgeInsets.all(12),
        child: Align(
          alignment: Alignment.bottomLeft,
          child: Text('•••• 4242', style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 1)),
        ),
      ),
    );
  }
}

class _ExpectRow extends StatelessWidget {
  final IconData icon;
  final String text;
  const _ExpectRow({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: AppTheme.primary, size: 20),
        const SizedBox(width: 12),
        Text(text, style: const TextStyle(color: AppTheme.textDark, fontSize: 13)),
      ],
    );
  }
}

// ---------- Page 2: Bank selection ----------
class _BankPage extends StatelessWidget {
  final String? selectedBank;
  final List<String> banks;
  final ValueChanged<String?> onChanged;
  const _BankPage({required this.selectedBank, required this.banks, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 12),
          const Text('Select your bank', style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          const Text('So we can find your nearest ATMs.', style: TextStyle(color: AppTheme.textMuted, fontSize: 14)),
          const SizedBox(height: 24),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: AppTheme.card,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTheme.primary.withValues(alpha: 0.3)),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: selectedBank,
                isExpanded: true,
                dropdownColor: AppTheme.card,
                hint: const Text('Choose your bank', style: TextStyle(color: AppTheme.textMuted)),
                icon: const Icon(Icons.keyboard_arrow_down, color: AppTheme.primary),
                items: banks.map((b) => DropdownMenuItem<String>(
                  value: b,
                  child: Text(b, style: const TextStyle(color: Colors.white)),
                )).toList(),
                onChanged: onChanged,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.card,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Row(
              children: [
                Icon(Icons.lock_outline, color: AppTheme.savings, size: 18),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Stored locally on your device. Never shared with third parties.',
                    style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------- Page 3: AI features guide ----------
class _AiFeaturesPage extends StatelessWidget {
  const _AiFeaturesPage();

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 8),
          const Text('AI that works for you',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          const Text(
            'Everything runs on your device. Pick a small chat model in Settings → '
            'Chat model, or use BytArch cloud if you prefer.',
            style: TextStyle(color: AppTheme.textMuted, fontSize: 13, height: 1.45),
          ),
          const SizedBox(height: 16),
          _FeatureRow(
            icon: Icons.chat_bubble_outline,
            title: 'Ask BuckMe',
            body: 'Chat about your money. Toggle "Tools on" to let it read your '
                'data; "Chat only" for plain conversation.',
          ),
          _FeatureRow(
            icon: Icons.document_scanner_outlined,
            title: 'Scan Receipt',
            body: 'Mirage reads the receipt image offline. Tick the line items '
                'you want, then update your balance.',
          ),
          _FeatureRow(
            icon: Icons.lightbulb_outline,
            title: 'AI Tools',
            body: 'Weekly coach, budget snap and receipt parsing — all use your '
                'chosen local model when available.',
          ),
          _FeatureRow(
            icon: Icons.mic_none,
            title: 'Voice input',
            body: 'Tap the mic in Ask BuckMe. Whistle transcribes offline after '
                'you download it in Settings → On-device models.',
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.card,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text(
              'Models are downloaded only when you choose them — nothing heavy '
              'ships in the app. Downloads keep going in the background with a '
              'notification.',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 12, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    required this.icon,
    required this.title,
    required this.body,
  });
  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: AppTheme.primary.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, color: AppTheme.primary, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 14,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(body,
                    style: const TextStyle(
                        color: AppTheme.textMuted, fontSize: 12, height: 1.35)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------- Page 4: Success ----------
class _SuccessPage extends StatelessWidget {
  final String? bank;
  const _SuccessPage({required this.bank});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 100,
            height: 100,
            decoration: BoxDecoration(
              color: AppTheme.savings.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.check_rounded, color: AppTheme.savings, size: 56),
          ),
          const SizedBox(height: 32),
          Text(
            bank != null && bank!.isNotEmpty ? "You're all set!" : "You're all set",
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          Text(
            'Your bank: ${bank ?? '—'}',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppTheme.textMuted, fontSize: 15, height: 1.5),
          ),
          const SizedBox(height: 32),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppTheme.card,
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Column(
              children: [
                _ExpectRow(icon: Icons.savings_outlined, text: 'Add your first savings goal'),
                SizedBox(height: 10),
                _ExpectRow(icon: Icons.receipt_long_outlined, text: 'Log your first transaction'),
                SizedBox(height: 10),
                _ExpectRow(icon: Icons.atm_outlined, text: 'Find a nearby ATM'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
