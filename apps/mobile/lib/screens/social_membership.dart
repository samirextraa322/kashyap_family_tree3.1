import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import 'my_claims_screen.dart';
import '../widgets/when_code_waits.dart';
import 'person_invitation_screen.dart';
import '../widgets/look/app_icon.dart';

enum SocialAccess {
  checking,
  admitted,
  signedOut,
  unlinked,
  pending,
  unknown,
  failed
}

SocialAccess socialAccessFailure(Object error) {
  if (error is ApiRequestException) {
    if (error.statusCode == 401) {
      return SocialAccess.signedOut;
    }
    if (error.statusCode == 403 &&
        error.message == 'Verified community membership is required') {
      return SocialAccess.unknown;
    }
  }
  return SocialAccess.failed;
}

Future<SocialAccess> readSocialMembership(GenealogyApiService api) async {
  try {
    final result = await api.requestJson('/claims/mine?paged=true',
        boundAccountId: api.chatAccountId);
    if (result is! Map || result['items'] is! List) {
      return SocialAccess.unknown;
    }
    final claims = result['items'] as List;
    const inReview = {
      'PENDING_TIER1',
      'PENDING_TIER2',
      'RESUBMITTED',
      'ESCALATED',
      'CORRECTION_REQUESTED',
    };
    if (claims
        .any((claim) => claim is Map && inReview.contains(claim['status']))) {
      return SocialAccess.pending;
    }
    if (!result.containsKey('nextCursor') ||
        result['nextCursor'] != null ||
        claims.any((claim) =>
            claim is! Map ||
            claim['status'] is! String ||
            claim['status'] == 'APPROVED' ||
            claim['status'] == 'DISPUTED')) {
      return SocialAccess.unknown;
    }
    return SocialAccess.unlinked;
  } catch (_) {
    return SocialAccess.unknown;
  }
}

class SocialMembershipCard extends StatelessWidget {
  const SocialMembershipCard({
    super.key,
    required this.api,
    required this.access,
    required this.purpose,
    required this.onRefresh,
    this.onFindFamily,
    this.onSignIn,
  });

  final GenealogyApiService api;
  final SocialAccess access;
  final String purpose;
  final Future<void> Function() onRefresh;
  final VoidCallback? onFindFamily, onSignIn;

  @override
  Widget build(BuildContext context) {
    final signedOut = access == SocialAccess.signedOut;
    final pending = access == SocialAccess.pending;
    final unlinked = access == SocialAccess.unlinked;
    final title = switch (access) {
      SocialAccess.signedOut =>
        context.launchText(ne: 'साइन इन गर्नुहोस्', en: 'Sign in to continue'),
      SocialAccess.pending => context.launchText(
          ne: 'तपाईंको अनुरोध समीक्षामा छ',
          en: 'Your family link is under review'),
      SocialAccess.unlinked => context.launchText(
          ne: 'आफ्नो परिवारमा जोडिनुहोस्', en: 'Join your family'),
      _ => context.launchText(
          ne: 'सदस्यता प्रमाणीकरण आवश्यक छ', en: 'Verification required'),
    };
    final explanation = switch (access) {
      SocialAccess.signedOut => context.launchText(
          ne: 'जारी राख्न निमन्त्रणा पाएको इमेलबाट साइन इन गर्नुहोस्।',
          en: 'Use the email address that received your invitation.'),
      SocialAccess.pending => context.launchText(
          ne: 'समीक्षकले तपाईंको अनुरोध हेर्दै हुनुहुन्छ। कुनै विवरण मागिएको छ कि भनेर स्थिति हेर्नुहोस्।',
          en: 'A reviewer is checking your request. Check its status for any requested details.'),
      SocialAccess.unlinked => context.launchText(
          ne: 'आफ्नो परिवार खोज्नुहोस्, वा आफन्तले पठाउनुभएको निमन्त्रणा प्रयोग गर्नुहोस्।',
          en: 'Find your family, or use an invitation from a relative.'),
      _ => context.launchText(
          ne: 'यो सुविधा प्रमाणित सदस्यका लागि हो। आफ्नो अनुरोधको स्थिति हेर्नुहोस्।',
          en: 'A reviewer must verify your membership to use this feature. Check your request status for updates.'),
    };

    Future<void> open(Widget screen) async {
      final generation = api.pushSessionGeneration;
      await Navigator.of(context)
          .push(MaterialPageRoute<Object?>(builder: (_) => screen));
      if (context.mounted && api.pushSessionGeneration == generation) {
        await onRefresh();
      }
    }

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: context.colors.stone,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: context.colors.softPeach,
                  borderRadius: BorderRadius.circular(16),
                ),
                alignment: Alignment.center,
                child: AppIcon(
                  pending ? AppGlyph.waiting : AppGlyph.lock,
                  color: context.colors.accent,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(purpose, style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 8),
          Text(explanation, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (signedOut && onSignIn != null)
                FilledButton(
                  onPressed: onSignIn,
                  child: Text(context.launchText(
                    ne: 'साइन इन गर्नुहोस्',
                    en: 'Sign in',
                  )),
                ),
              if (unlinked && onFindFamily == null)
                WhenCodeWaits(
                    api: api,
                    child: FilledButton(
                        onPressed: () => open(PersonInvitationScreen(api: api)),
                        child: Text(context.launchText(
                            ne: 'व्यवस्थापकको कोड प्रयोग गर्नुहोस्',
                            en: 'Use the admin’s code')))),
              if (unlinked && onFindFamily != null)
                FilledButton(
                  onPressed: onFindFamily,
                  child: Text(context.launchText(
                    ne: 'मेरो परिवार खोज्नुहोस्',
                    en: 'Find my family',
                  )),
                ),
              if (!signedOut)
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    backgroundColor: context.colors.surface,
                  ),
                  onPressed: () => open(MyClaimsScreen(api: api)),
                  child: Text(context.launchText(
                    ne: 'मेरो अनुरोध हेर्नुहोस्',
                    en: 'Check my request',
                  )),
                ),
              TextButton(style: context.redWords, 
                onPressed: onRefresh,
                child: Text(context.launchText(
                  ne: 'फेरि हेर्नुहोस्',
                  en: 'Check again',
                )),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
