import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/services/offline_pack_service.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Manages offline map packs: define an area (defaults to the current GPS
/// position, falling back to Belize City), download its tiles, and inspect or
/// delete packs later.
class OfflinePacksScreen extends StatefulWidget {
  const OfflinePacksScreen({super.key});

  @override
  State<OfflinePacksScreen> createState() => _OfflinePacksScreenState();
}

class _OfflinePacksScreenState extends State<OfflinePacksScreen> {
  List<OfflinePack> _packs = [];
  bool _loading = true;
  bool _busy = false;
  double _lat = 17.5046;
  double _lng = -88.1962;

  @override
  void initState() {
    super.initState();
    _refresh();
    _useCurrentLocation();
  }

  Future<void> _refresh() async {
    final packs = await OfflinePackService.instance.list();
    if (!mounted) return;
    setState(() {
      _packs = packs;
      _loading = false;
    });
  }

  Future<void> _useCurrentLocation() async {
    try {
      final pos = await OfflinePackService.instance.determinePosition();
      if (pos != null) {
        setState(() {
          _lat = pos.latitude;
          _lng = pos.longitude;
        });
      }
    } catch (_) {
      // Keep the default city center.
    }
  }

  Future<void> _createPack(OfflinePackCenter center) async {
    final nameCtrl = TextEditingController(text: 'Belize City area');
    final radiusCtrl = TextEditingController(text: '4');
    final zoomMinCtrl = TextEditingController(text: '11');
    final zoomMaxCtrl = TextEditingController(text: '15');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Download offline map', style: TextStyle(color: AppTheme.textDark)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              style: const TextStyle(color: AppTheme.textDark),
              decoration: const InputDecoration(labelText: 'Pack name', labelStyle: TextStyle(color: AppTheme.textMuted)),
            ),
            TextField(
              controller: zoomMinCtrl,
              keyboardType: TextInputType.number,
              style: const TextStyle(color: AppTheme.textDark),
              decoration: const InputDecoration(labelText: 'Min zoom (10–16)', labelStyle: TextStyle(color: AppTheme.textMuted)),
            ),
            TextField(
              controller: zoomMaxCtrl,
              keyboardType: TextInputType.number,
              style: const TextStyle(color: AppTheme.textDark),
              decoration: const InputDecoration(labelText: 'Max zoom (10–16)', labelStyle: TextStyle(color: AppTheme.textMuted)),
            ),
            TextField(
              controller: radiusCtrl,
              keyboardType: TextInputType.number,
              style: const TextStyle(color: AppTheme.textDark),
              decoration: const InputDecoration(labelText: 'Radius (km)', labelStyle: TextStyle(color: AppTheme.textMuted)),
            ),
            const SizedBox(height: 8),
            const Text(
              'Tiles are plain OSM raster tiles. Bigger areas use more data and storage.',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Download')),
        ],
      ),
    );
    if (ok != true) return;

    final zmin = int.tryParse(zoomMinCtrl.text) ?? 11;
    final zmax = int.tryParse(zoomMaxCtrl.text) ?? 15;
    final radius = double.tryParse(radiusCtrl.text) ?? 4;
    if (zmin < 8 || zmax > 16 || zmax < zmin || radius <= 0) {
      if (mounted) AppToast.error(context, 'Check those values');
      return;
    }

    setState(() => _busy = true);
    try {
      final pack = await OfflinePackService.instance.create(
        name: nameCtrl.text.trim().isEmpty ? 'Offline pack' : nameCtrl.text.trim(),
        center: LatLngCenter(_lat, _lng),
        zoomMin: zmin,
        zoomMax: zmax,
        radiusKm: radius,
      );
      if (!mounted) return;
      await _refresh();
      if (mounted) {
        AppToast.success(
          context,
          '${pack.tiles.length} tiles downloaded · '
          '${((await OfflinePackService.instance.sizeOf(pack)) / 1048576).toStringAsFixed(1)} MB',
        );
      }
    } catch (e) {
      if (mounted) AppToast.error(context, 'Download failed: ${e.toString().replaceFirst('Exception: ', '')}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_ios_new, color: AppTheme.textDark, size: 20),
                ),
                const SizedBox(width: 4),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Offline Packs', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
                      Text('Download map tiles to use without internet', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(14)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Current location', style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 14)),
                  const SizedBox(height: 4),
                  Text(
                    'GPS: ${_lat.toStringAsFixed(4)}, ${_lng.toStringAsFixed(4)}',
                    style: const TextStyle(color: AppTheme.textMuted, fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : _useCurrentLocation,
                          icon: const Icon(Icons.my_location, size: 16),
                          label: const Text('Use my location'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.primary,
                            side: const BorderSide(color: AppTheme.primary),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: _busy ? null : () => _createPack(OfflinePackCenter(_lat, _lng)),
                          icon: const Icon(Icons.download, size: 16),
                          label: const Text('Download pack'),
                          style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primary, foregroundColor: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            if (_busy) const Center(child: CircularProgressIndicator(color: AppTheme.primary)),

            if (!_busy && _loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(child: CircularProgressIndicator(color: AppTheme.primary)),
              ),

            if (!_busy && !_loading) ...[
              const Text('Packs', style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 15)),
              const SizedBox(height: 8),
              if (_packs.isEmpty)
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
                  child: const Center(
                    child: Text('No packs yet — download one to explore offline.',
                        style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
                  ),
                )
              else
                ..._packs.map((p) => _PackTile(
                      pack: p,
                      onDelete: () => _delete(p),
                      onOpen: () => _openPack(p),
                    )),
            ],
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(14)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Storage', style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 14)),
                  const SizedBox(height: 8),
                  FutureBuilder<double>(
                    future: OfflinePackService.instance.cachedSize(),
                    builder: (context, snap) {
                      final size = snap.data ?? 0;
                      final count = snap.hasData ? 0 : 0;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${(size / 1048576).toStringAsFixed(1)} MB cached tiles',
                            style: const TextStyle(color: AppTheme.textMuted, fontSize: 12),
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: _busy ? null : _clearAll,
                              icon: const Icon(Icons.delete_sweep, size: 16),
                              label: const Text('Clear all offline data'),
                              style: OutlinedButton.styleFrom(foregroundColor: Colors.redAccent),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _delete(OfflinePack pack) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Delete pack?', style: TextStyle(color: AppTheme.textDark)),
        content: Text('“${pack.name}” and its tiles will be removed. Tiles still used by another pack are kept.',
            style: const TextStyle(color: AppTheme.textMuted, fontSize: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await OfflinePackService.instance.delete(pack);
    if (!mounted) return;
    await _refresh();
    AppToast.success(context, 'Pack deleted');
  }

  Future<void> _openPack(OfflinePack pack) async {
    final dir = await OfflinePackService.instance.tileDirFor(pack);
    final size = await OfflinePackService.instance.sizeOf(pack);
    if (!mounted) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.card,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.map, color: AppTheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(pack.name,
                      style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 18)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text('Tiles: ${pack.tiles.length}',
                style: const TextStyle(color: AppTheme.textMuted, fontSize: 13)),
            Text('Zoom ${pack.zoomMin}–${pack.zoomMax}, ${pack.radiusKm} km radius',
                style: const TextStyle(color: AppTheme.textMuted, fontSize: 13)),
            Text('${(size / 1048576).toStringAsFixed(1)} MB',
                style: const TextStyle(color: AppTheme.textMuted, fontSize: 13)),
            Text('Created ${pack.createdAt.toLocal().toString().split('.').first}',
                style: const TextStyle(color: AppTheme.textMuted, fontSize: 13)),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: pack.id));
                      if (!ctx.mounted) return;
                      AppToast.success(ctx, 'Pack ID copied');
                    },
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text('Copy ID'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      Navigator.pushNamed(context, '/offline-packs-preview', arguments: pack.id);
                    },
                    icon: const Icon(Icons.visibility, size: 16),
                    label: const Text('Preview'),
                    style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primary, foregroundColor: Colors.white),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _clearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Clear offline data?', style: TextStyle(color: AppTheme.textDark)),
        content: const Text('All downloaded tiles and packs will be removed. Maps will need to download again.',
            style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await OfflinePackService.instance.clearAll();
    if (!mounted) return;
    await _refresh();
    AppToast.success(context, 'Offline data cleared');
  }
}

class _PackTile extends StatelessWidget {
  final OfflinePack pack;
  final VoidCallback onDelete;
  final VoidCallback onOpen;
  const _PackTile({required this.pack, required this.onDelete, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          const Icon(Icons.download_done, color: AppTheme.savings, size: 24),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(pack.name, style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.w600, fontSize: 14)),
                Text(
                  '${pack.tiles.length} tiles · z${pack.zoomMin}–${pack.zoomMax}',
                  style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.info_outline, color: AppTheme.textMuted, size: 20),
            onPressed: onOpen,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, color: AppTheme.textMuted, size: 20),
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}
