import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../services/several_events.dart';
import '../../widgets/family_places_view.dart';

/// Aggregate remembrance IDs identify days, not people. The aggregate contract
/// provides no person ID or day detail GET route; show only its supplied fields.
class SeveralRemembranceScreen extends StatelessWidget {
  const SeveralRemembranceScreen({super.key, required this.api, required this.item});

  final GenealogyApiService api;
  final SeveralEventItem item;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final date = item.nepalDateYmd;
    return Scaffold(
      appBar: AppBar(title: Text(copy(ne: 'सम्झना दिन', en: 'Remembrance day'))),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FamilyTag(
              api: api,
              familyId: item.familyId,
              label: severalFamilyLabel(api, item.familyId, item.familyName,
                  nepali: context.usesNepali),
            ),
          ),
          const SizedBox(height: 16),
          if (item.title != null)
            Text(item.title!, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          Text(date == null
              ? copy(ne: 'मिति उपलब्ध छैन', en: 'Date unavailable')
              : friendlyDateOnly(date, nepali: context.usesNepali) ??
                  copy(ne: 'मिति उपलब्ध छैन', en: 'Date unavailable')),
          if (item.location != null) ...[
            const SizedBox(height: 12),
            Text(item.location!),
          ],
        ],
      ),
    );
  }
}
