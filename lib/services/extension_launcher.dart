// Opens an extension by id, treating uninstalled ones like the Marketplace.
//
// The social and money tools now live only as extensions, so the cards that
// used to open host routes hand the user to the extension screen. When the
// extension is not installed (or disabled), the Marketplace opens on its
// official repo listing instead of a dead end.

import 'package:flutter/material.dart';

import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/screens/extension_screen.dart';
import 'package:buckme_savings/screens/marketplace_screen.dart';

/// The GitHub repo the official BuckMe example extensions publish to. An
/// uninstalled tool opens the Marketplace here so it can be installed with
/// one tap.
const String kOfficialExtensionRepo = 'bytarchlabs/buckme-extensions';

/// Pushes the extension screen for [extensionId]. Falls back to the
/// Marketplace (on the official repo) when the extension is not installed,
/// so an uninstalled tool still leads somewhere useful.
Future<void> launchExtension(BuildContext context, String extensionId) async {
  final record = ExtensionManager.instance.byId(extensionId);
  if (record == null || !record.enabled) {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => const MarketplaceScreen(
          request: MarketplaceRequest(repo: kOfficialExtensionRepo),
        ),
      ),
    );
    return;
  }
  await Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => ExtensionScreen(extensionId: extensionId),
    ),
  );
}

/// Whether [extensionId] is installed and enabled right now.
bool isExtensionInstalled(String extensionId) =>
    ExtensionManager.instance.byId(extensionId) != null;
