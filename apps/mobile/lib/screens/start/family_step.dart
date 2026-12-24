import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import '../link_requests_screen.dart';

/// Offered once, right after the first profile is saved. Nothing here is
/// required: [onDone] leaves for Home at any time.
class FamilyStep extends StatelessWidget {
  const FamilyStep(
      {super.key,
      required this.api,
      required this.canAddChild,
      required this.onDone});

  final GenealogyApiService api;

  /// The server only lets an account outside the tree ask for a parent.
  final bool canAddChild;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    void openConnections() => Navigator.push(context,
        MaterialPageRoute<void>(builder: (_) => LinkRequestsScreen(api: api)));
    const size = Size.fromHeight(52);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          onDone();
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 32),
                Center(
                  child: Container(
                    width: 80,
                    height: 80,
                    decoration: BoxDecoration(
                      color: context.colors.softPeach,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    alignment: Alignment.center,
                    child: AppIcon(
                      AppGlyph.people,
                      size: 38,
                      color: context.colors.accent,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  copy(ne: 'तपाईंको परिवार', en: 'Your family'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 10),
                Text(
                  copy(
                    ne: 'आफ्नो नजिकको परिवार थप्नुहोस्। अर्को व्यक्तिले पुष्टि गरेपछि मात्र सम्बन्ध जोडिन्छ।',
                    en: 'Add your close family. You are connected only after the other person confirms.',
                  ),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: context.colors.muted,
                      ),
                ),
                const SizedBox(height: 28),
                FilledButton.icon(
                  key: const Key('family-step-parent'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.sindoor,
                    foregroundColor: Colors.white,
                    minimumSize: size,
                  ),
                  onPressed: openConnections,
                  icon: const Icon(Icons.person_add_alt),
                  label: Text(
                    copy(ne: 'अभिभावक थप्नुहोस्', en: 'Add a parent'),
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: const Key('family-step-child'),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: context.colors.stone,
                    foregroundColor: context.colors.text,
                    side: BorderSide.none,
                    minimumSize: size,
                  ),
                  onPressed: canAddChild ? openConnections : null,
                  icon: const Icon(Icons.child_care),
                  label: Text(
                    copy(ne: 'सन्तान थप्नुहोस्', en: 'Add a child'),
                  ),
                ),
                if (!canAddChild)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      copy(
                        ne: 'तपाईं वंशावलीमा जोडिएपछि सन्तान थप्न सकिन्छ।',
                        en: 'You can add a child after you are in the family tree.',
                      ),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                const SizedBox(height: 16),
                TextButton.icon(
                  key: const Key('family-step-skip'),
                  style: TextButton.styleFrom(
                    foregroundColor: context.colors.muted,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: onDone,
                  icon: const Icon(Icons.arrow_forward),
                  label: Text(
                    copy(ne: 'अहिले छोड्नुहोस्', en: 'Skip for now'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
