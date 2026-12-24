import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/services/extension_launcher.dart';
import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/extras.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

String _fmt(double v) {
  if (v >= 1000) {
    return v.toStringAsFixed(0).replaceAllMapped(RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  }
  return v.toStringAsFixed(2);
}

/// Home for goal photos, streaks, round-ups, challenges, wishlist and pledges.
class GoalsPlusScreen extends StatefulWidget {
  const GoalsPlusScreen({super.key});

  @override
  State<GoalsPlusScreen> createState() => _GoalsPlusScreenState();
}

class _GoalsPlusScreenState extends State<GoalsPlusScreen> {
  final _picker = ImagePicker();

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back_ios_new, color: AppTheme.textDark, size: 20),
              ),
              const SizedBox(width: 4),
              const Text('Goals & Challenges', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
            ],
          ),
          const SizedBox(height: 14),

          // --- streak + goal photo ---
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _streakCard(data)),
              const SizedBox(width: 10),
              Expanded(child: _photoCard(data)),
            ],
          ),
          const SizedBox(height: 14),

          // --- round-ups ---
          _roundUpCard(data),
          const SizedBox(height: 16),

          // --- challenges ---
          _sectionHeader('Challenges', Icons.emoji_events, () => _addChallenge(data)),
          const SizedBox(height: 8),
          if (data.challenges.isEmpty)
            _emptyCard('No challenges yet — start one!')
          else
            ...data.challenges.map((c) => _challengeTile(c, data)),
          const SizedBox(height: 16),

          // --- wishlist ---
          _sectionHeader('Wishlist', Icons.shopping_bag, () => _addWish(data)),
          const SizedBox(height: 8),
          if (data.wishlist.isEmpty)
            _emptyCard('Nothing on your wishlist yet')
          else
            ...data.wishlist.map((w) => _wishTile(w, data)),
          const SizedBox(height: 16),

          // --- pledges ---
          _sectionHeader('Family pledges', Icons.people, () => _addPledge(data)),
          const SizedBox(height: 8),
          if (data.pledges.isEmpty)
            _emptyCard('No pledges yet — add a family member')
          else
            ...data.pledges.map((p) => _pledgeTile(p, data)),
          const SizedBox(height: 16),

          // --- sou-sou ---
          _sectionHeader('Sou-sou clubs', Icons.autorenew,
              () => launchExtension(context, 'com.example.sou_sou')),
          const SizedBox(height: 8),
          _souSouCard(data),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _streakCard(AppData data) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.local_fire_department, color: AppTheme.warning, size: 26),
          const SizedBox(height: 8),
          Text('${data.streakDays} days', style: const TextStyle(color: AppTheme.textDark, fontSize: 20, fontWeight: FontWeight.bold)),
          const Text('saving streak', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
        ],
      ),
    );
  }

  Widget _photoCard(AppData data) {
    return InkWell(
      onTap: () => _pickPhoto(data),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: 96,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(14)),
        child: Row(
          children: [
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                color: AppTheme.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: data.goalPhotoPath.isNotEmpty && File(data.goalPhotoPath).existsSync()
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.file(File(data.goalPhotoPath), fit: BoxFit.cover),
                    )
                  : const Icon(Icons.add_photo_alternate, color: AppTheme.primary),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text('Goal photo', style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 14)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickPhoto(AppData data) async {
    final file = await _picker.pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (file == null) return;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final target = '${dir.path}${Platform.pathSeparator}goal_photo.jpg';
      final saved = await File(file.path).copy(target);
      await data.setGoalPhotoPath(saved.path);
      if (mounted) AppToast.success(context, 'Goal photo updated');
    } catch (_) {
      if (mounted) AppToast.error(context, 'Could not save photo');
    }
  }

  Widget _roundUpCard(AppData data) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.currency_exchange, color: AppTheme.savings, size: 20),
              const SizedBox(width: 8),
              const Text('Round-up savings', style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 15)),
              const Spacer(),
              Switch(
                value: data.roundUpEnabled,
                onChanged: (v) => data.setRoundUpEnabled(v),
                activeThumbColor: AppTheme.savings,
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text('Round each expense up and save the spare change automatically.',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
          const SizedBox(height: 12),
          Row(
            children: [
              const Text('Nearest: ', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
              for (final step in [0.50, 1.0]) ...[
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(step == 0.50 ? '50¢' : '\$1', style: TextStyle(color: data.roundUpStep == step ? Colors.white : AppTheme.textDark, fontSize: 11)),
                    selected: data.roundUpStep == step,
                    selectedColor: AppTheme.primary,
                    backgroundColor: AppTheme.card,
                    onSelected: (_) => data.setRoundUpStep(step),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Pot', style: TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                    Text('\$${_fmt(data.roundUpPot)}', style: const TextStyle(color: AppTheme.savings, fontSize: 18, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('All time', style: TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                    Text('\$${_fmt(data.roundUpTotal)}', style: const TextStyle(color: AppTheme.textDark, fontSize: 16, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
              ElevatedButton(
                onPressed: data.roundUpPot <= 0
                    ? null
                    : () async {
                        final amount = await data.sweepRoundUpPot();
                        if (mounted) AppToast.success(context, 'Swept \$${_fmt(amount)} into savings');
                      },
                style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
                child: const Text('Sweep', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _souSouCard(AppData data) {
    final active = data.souSous.where((s) => !s.archived).toList();
    final totalPot = active.fold<double>(0, (sum, s) => sum + s.pot);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => launchExtension(context, 'com.example.sou_sou'),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppTheme.savings.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.autorenew, color: AppTheme.savings, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Sou-sou tracker',
                      style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 14)),
                  const SizedBox(height: 2),
                  Text(
                    active.isEmpty
                        ? 'Rotate a savings pot with friends or family'
                        : '${active.length} active club${active.length == 1 ? '' : 's'} · '
                            '\$${_fmt(totalPot)} pots per round',
                    style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: AppTheme.textMuted, size: 20),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(String title, IconData icon, VoidCallback onAdd) {
    return Row(
      children: [
        Icon(icon, color: AppTheme.primary, size: 18),
        const SizedBox(width: 6),
        Text(title, style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 15)),
        const Spacer(),
        IconButton(onPressed: onAdd, icon: const Icon(Icons.add, color: AppTheme.primary), tooltip: 'Add'),
      ],
    );
  }

  Widget _emptyCard(String text) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
      child: Center(child: Text(text, style: const TextStyle(color: AppTheme.textMuted, fontSize: 13))),
    );
  }

  Widget _challengeTile(Challenge c, AppData data) {
    final expected = c.expectedSaved();
    final saved = data.totalSaved;
    final progress = expected > 0 ? (saved / expected).clamp(0.0, 1.0) : 0.0;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(c.title, style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 14))),
              Text('Week ${c.weekNumber}', style: const TextStyle(color: AppTheme.primary, fontSize: 12)),
              IconButton(
                icon: const Icon(Icons.delete_outline, color: AppTheme.textMuted, size: 18),
                onPressed: () => data.setChallenges(data.challenges.where((x) => x.id != c.id).toList()),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              backgroundColor: AppTheme.bg,
              valueColor: const AlwaysStoppedAnimation(AppTheme.savings),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Saved \$${_fmt(saved)} of \$${_fmt(expected)} expected by now · target \$${_fmt(c.target)}',
            style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _wishTile(WishItem w, AppData data) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
      child: ListTile(
        leading: Icon(w.bought ? Icons.check_circle : Icons.radio_button_unchecked,
            color: w.bought ? AppTheme.savings : AppTheme.primary),
        title: Text(w.title, style: TextStyle(
            color: AppTheme.textDark, fontSize: 14,
            decoration: w.bought ? TextDecoration.lineThrough : null)),
        subtitle: Text(w.note.isEmpty ? 'Wishlist' : w.note, style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('\$${_fmt(w.price)}', style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold)),
            IconButton(
              icon: const Icon(Icons.delete_outline, color: AppTheme.textMuted, size: 18),
              onPressed: () => data.setWishlist(data.wishlist.where((x) => x.id != w.id).toList()),
            ),
          ],
        ),
        onTap: () => data.setWishlist(data.wishlist
            .map((x) => x.id == w.id ? x.copyWith(bought: !x.bought) : x)
            .toList()),
      ),
    );
  }

  Widget _pledgeTile(Pledge p, AppData data) {
    final progress = p.pledged > 0 ? (p.given / p.pledged).clamp(0.0, 1.0) : 0.0;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: AppTheme.primary.withValues(alpha: 0.2),
                child: Text(p.name.isEmpty ? '?' : p.name[0].toUpperCase(), style: const TextStyle(color: AppTheme.primary, fontSize: 13)),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(p.name, style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 14))),
              Text('\$${_fmt(p.given)} / \$${_fmt(p.pledged)}', style: const TextStyle(color: AppTheme.savings, fontSize: 12)),
              IconButton(
                icon: const Icon(Icons.delete_outline, color: AppTheme.textMuted, size: 18),
                onPressed: () => data.setPledges(data.pledges.where((x) => x.id != p.id).toList()),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              backgroundColor: AppTheme.bg,
              valueColor: const AlwaysStoppedAnimation(AppTheme.savings),
            ),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => _givePledge(data, p),
              child: const Text('Record contribution', style: TextStyle(fontSize: 12)),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _givePledge(AppData data, Pledge p) async {
    final ctrl = TextEditingController();
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: Text('Contribution from ${p.name}', style: const TextStyle(color: AppTheme.textDark, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: const TextStyle(color: AppTheme.textDark),
          decoration: const InputDecoration(prefixText: '\$ '),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              final n = double.tryParse(ctrl.text);
              if (n != null && n > 0) Navigator.pop(ctx, n);
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (v == null) return;
    await data.setPledges(data.pledges
        .map((x) => x.id == p.id ? Pledge(id: x.id, name: x.name, pledged: x.pledged, given: x.given + v) : x)
        .toList());
    await data.setSavingsBalance(data.savingsBalance + v, title: '${p.name} contribution');
    if (mounted) AppToast.success(context, 'Contribution recorded');
  }

  Future<void> _addChallenge(AppData data) async {
    String kind = 'weekly52';
    final titleCtrl = TextEditingController(text: '52-week challenge');
    final targetCtrl = TextEditingController(text: '1378');
    final picked = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: AppTheme.card,
          title: const Text('New challenge', style: TextStyle(color: AppTheme.textDark)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final k in ['weekly52', 'nospend', 'custom']) ...[
                RadioListTile<String>(
                  value: k,
                  groupValue: kind,
                  title: Text(k == 'weekly52' ? '52-week ladder' : k == 'nospend' ? 'No-spend challenge' : 'Custom target',
                      style: const TextStyle(color: AppTheme.textDark, fontSize: 14)),
                  onChanged: (v) {
                    setDlg(() {
                      kind = v ?? 'custom';
                      titleCtrl.text = k == 'weekly52' ? '52-week challenge' : k == 'nospend' ? 'No-spend challenge' : 'My challenge';
                      targetCtrl.text = k == 'weekly52' ? '1378' : k == 'nospend' ? '200' : '500';
                    });
                  },
                ),
              ],
              TextField(controller: titleCtrl, style: const TextStyle(color: AppTheme.textDark),
                  decoration: const InputDecoration(labelText: 'Name', labelStyle: TextStyle(color: AppTheme.textMuted))),
              TextField(controller: targetCtrl, keyboardType: TextInputType.number,
                  style: const TextStyle(color: AppTheme.textDark),
                  decoration: const InputDecoration(labelText: 'Target amount', prefixText: '\$ ', labelStyle: TextStyle(color: AppTheme.textMuted))),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Start')),
          ],
        ),
      ),
    );
    if (picked != true) return;
    final target = double.tryParse(targetCtrl.text) ?? 0;
    if (target <= 0) return;
    final list = List<Challenge>.from(data.challenges);
    list.insert(0, Challenge(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      kind: kind,
      title: titleCtrl.text.trim().isEmpty ? 'Challenge' : titleCtrl.text.trim(),
      target: target,
      startIso: DateTime.now().toIso8601String(),
    ));
    await data.setChallenges(list);
  }

  Future<void> _addWish(AppData data) async {
    final title = TextEditingController();
    final price = TextEditingController();
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Add to wishlist', style: TextStyle(color: AppTheme.textDark)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: title, autofocus: true, style: const TextStyle(color: AppTheme.textDark),
                decoration: const InputDecoration(labelText: 'What do you want?', labelStyle: TextStyle(color: AppTheme.textMuted))),
            TextField(controller: price, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(color: AppTheme.textDark),
                decoration: const InputDecoration(labelText: 'Price', prefixText: '\$ ', labelStyle: TextStyle(color: AppTheme.textMuted))),
            TextField(controller: note, style: const TextStyle(color: AppTheme.textDark),
                decoration: const InputDecoration(labelText: 'Note (optional)', labelStyle: TextStyle(color: AppTheme.textMuted))),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add')),
        ],
      ),
    );
    if (ok != true || title.text.trim().isEmpty) return;
    final list = List<WishItem>.from(data.wishlist);
    list.insert(0, WishItem(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      title: title.text.trim(),
      price: double.tryParse(price.text) ?? 0,
      note: note.text.trim(),
    ));
    await data.setWishlist(list);
  }

  Future<void> _addPledge(AppData data) async {
    final name = TextEditingController();
    final amount = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Family pledge', style: TextStyle(color: AppTheme.textDark)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: name, autofocus: true, style: const TextStyle(color: AppTheme.textDark),
                decoration: const InputDecoration(labelText: 'Name', labelStyle: TextStyle(color: AppTheme.textMuted))),
            TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(color: AppTheme.textDark),
                decoration: const InputDecoration(labelText: 'Pledged amount', prefixText: '\$ ', labelStyle: TextStyle(color: AppTheme.textMuted))),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add')),
        ],
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    final list = List<Pledge>.from(data.pledges);
    list.add(Pledge(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: name.text.trim(),
      pledged: double.tryParse(amount.text) ?? 0,
      given: 0,
    ));
    await data.setPledges(list);
  }
}
