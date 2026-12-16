import 'package:material_ui/material_ui.dart';

import '../../../state/ecosystem_controller.dart';

import 'amethyst_table_page.dart';
import 'ecosystem_detail_page.dart';

/// Opens the detail screen for one ecosystem.
Future<void> openEcosystem(BuildContext context, String ecosystemId) {
  EcosystemScope.read(context).markEcosystemOpened(ecosystemId);
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => EcosystemDetailPage(ecosystemId: ecosystemId),
    ),
  );
}

/// Opens the ecosystem's own Amethyst Table conversation.
Future<void> openAmethystTable(BuildContext context, String ecosystemId) {
  EcosystemScope.read(context).markEcosystemOpened(ecosystemId);
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => AmethystTablePage(ecosystemId: ecosystemId),
    ),
  );
}
