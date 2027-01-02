import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../screens/start/ask_to_be_added_screen.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';

/// A new phone number or e-mail always makes a new, empty account. This says so,
/// and how to get back: sign in the old way, or ask the family admin.
///
/// [recordTaken] is for a record that already has an account. Whose account it
/// is, the app does not know and does not say.
Future<void> showOldAccountHelp(BuildContext context,
    {required GenealogyApiService api,
    Future<void> Function()? onSignOut,
    bool recordTaken = false,
    bool canAsk = true}) async {
  final session = api.pushSessionGeneration;
  final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheet) {
        final copy = sheet.launchText;
        final theme = Theme.of(sheet);
        return SafeArea(
            child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                child: Column(
                    key: const Key('old-account-help'),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                          recordTaken
                              ? copy(ne: 'यो तपाईं हुनुहुन्छ?', en: 'Is this you?')
                              : copy(
                                  ne: 'पहिले पनि एप चलाउनुभएको थियो?',
                                  en: 'Used the app before?'),
                          style: theme.textTheme.titleLarge),
                      const SizedBox(height: 12),
                      Text(
                          recordTaken
                              ? copy(
                                  ne: 'यो नाम पहिले नै एउटा खातासँग जोडिएको छ। त्यो तपाईंकै पुरानो खाता हो भने, पहिलेको फोन नम्बर वा इमेलबाट साइन इन गर्नुहोस्।',
                                  en: 'This record is already joined to an account. If that is your own older account, sign in with the phone number or e-mail you used before.')
                              : copy(
                                  ne: 'यो खाता नयाँ हो। नयाँ फोन नम्बर वा इमेलले नयाँ खाता बनाउँछ। तपाईंको परिवार पुरानै खातामा छ। पहिलेको नम्बर वा इमेलबाट साइन इन गर्नुहोस्।',
                                  en: 'This account is new. A new phone number or e-mail makes a new account. Your family is still on the old one. Sign in with the number or e-mail you used before.'),
                          style: theme.textTheme.bodyLarge),
                      const SizedBox(height: 12),
                      Text(
                          canAsk
                              ? copy(
                                  ne: 'पुरानो नम्बर वा इमेल चल्दैन भने, वा यो खाता तपाईंको होइन भने, थपिदिन अनुरोध गर्नुहोस्। परिवारको व्यवस्थापकले हेरेर मिलाउनेछन्।',
                                  en: 'If the old one no longer works, or that account is not yours, ask to be added. The family admin looks and puts it right.')
                              : copy(
                                  ne: 'पुरानो नम्बर वा इमेल चल्दैन भने, यहाँ आफ्नो नाम र जन्ममिति लेख्नुहोस्। त्यसपछि होममा “थपिदिन अनुरोध” थिच्नुहोस्।',
                                  en: 'If the old one no longer works, write your name and birth date here. Then press “Ask to be added” on Home.'),
                          style: theme.textTheme.bodyLarge),
                      const SizedBox(height: 20),
                      if (onSignOut != null)
                        FilledButton(
                            key: const Key('old-account-sign-in'),
                            onPressed: () => Navigator.pop(sheet, 'old'),
                            child: Text(
                                copy(
                                    ne: 'पुरानो खाताबाट साइन इन',
                                    en: 'Sign in with the old one'),
                                textAlign: TextAlign.center)),
                      const SizedBox(height: 8),
                      if (canAsk)
                        OutlinedButton(
                            key: const Key('old-account-ask'),
                            onPressed: () => Navigator.pop(sheet, 'ask'),
                            child: Text(copy(
                                ne: 'थपिदिन अनुरोध', en: 'Ask to be added')))
                      else
                        TextButton(style: context.redWords, 
                            onPressed: () => Navigator.pop(sheet),
                            child: Text(copy(
                                ne: 'यहीँ अगाडि बढ्छु', en: 'Go on here'))),
                    ])));
      });
  if (!context.mounted || api.pushSessionGeneration != session) return;
  if (choice == 'old') {
    Navigator.of(context).popUntil((route) => route.isFirst);
    await onSignOut!();
  } else if (choice == 'ask') {
    await Navigator.push(
        context,
        MaterialPageRoute<bool>(
            builder: (_) => AskToBeAddedScreen(api: api)));
  }
}
