import 'package:flutter/material.dart';

import '../../localization/bs_calendar_labels.dart';
import '../../localization/launch_copy.dart';
import '../../services/bs_calendar.dart';
import '../../services/calendar_time.dart';
import '../../services/family_connections.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/add_relative.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/page_header.dart';
import '../../widgets/newcomer_question.dart';
import '../link_request_create_screen.dart';
import '../link_requests_screen.dart' show linkRequestSentMessage;
import '../new_family/family_page_parts.dart';
import '../new_family/start_choice_screen.dart';
import '../start/ask_to_be_added_screen.dart';
import '../start/start_family_screen.dart';

/// Shared widgets and plain words for the family-connection pages, reusing the
/// approved look of lib/screens/new_family/connect_families_screen.dart.

/// Plain-arrow top bar for the connect screens, matching the app's usual
/// back arrow style by reusing [HeaderBack].
class ConnectPageTopBar extends StatelessWidget {
  const ConnectPageTopBar({
    super.key,
    required this.title,
    this.onBack,
    this.backKey,
  });

  final String title;
  final VoidCallback? onBack;
  final Key? backKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final back = onBack == null
        ? null
        : HeaderBack(backKey: backKey, onPressed: onBack);
    final titleWidget = Semantics(
      header: true,
      child: Text(title, style: theme.textTheme.headlineSmall),
    );
    if (usesLargeFamilyText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (back != null) ...[back, const SizedBox(height: 4)],
          titleWidget,
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (back != null) ...[back, const SizedBox(width: 4)],
        Expanded(child: titleWidget),
      ],
    );
  }
}

/// The 3 lines explaining what each side sees once a connection opens.
class ConnectScopeCard extends StatelessWidget {
  const ConnectScopeCard({super.key});

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final large = usesLargeFamilyText(context);
    final iconCircle = FamilyIconCircle(
      child: AppIcon(
        AppGlyph.eye,
        size: 22,
        color: colors.accent,
      ),
    );
    final title = Text(
      copy(
        ne: 'दुवैतिरबाट देखिने व्यक्तिहरू मात्र',
        en: 'Only these people will be seen',
      ),
      textAlign: large ? TextAlign.center : TextAlign.start,
      style: theme.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w700,
      ),
    );
    return SoftCard(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (large) ...[
              Center(child: iconCircle),
              const SizedBox(height: 10),
              title,
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  iconCircle,
                  const SizedBox(width: 12),
                  Expanded(child: title),
                ],
              ),
            const SizedBox(height: 14),
            _ScopeCheckItem(
              text: copy(ne: 'जीवनसाथी', en: 'The spouse'),
            ),
            const SizedBox(height: 10),
            _ScopeCheckItem(
              text: copy(
                ne: 'जीवनसाथीका आमाबुबा',
                en: "The spouse's parents",
              ),
            ),
            const SizedBox(height: 10),
            _ScopeCheckItem(
              text: copy(
                ne: 'जीवनसाथीका दाजुभाइ र दिदीबहिनी',
                en: "The spouse's brothers and sisters",
              ),
            ),
            const SizedBox(height: 12),
            Text(
              copy(
                ne: '१८ वर्षभन्दा कम उमेरका कोही पनि देखिँदैनन्।',
                en: 'Anyone under 18 stays hidden.',
              ),
              key: const Key('connect-scope-age-note'),
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
          ],
        ),
      ),
    );
  }
}

/// The quiet card explaining what is never shared across families.
class ConnectNeverCard extends StatelessWidget {
  const ConnectNeverCard({super.key});

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final large = usesLargeFamilyText(context);
    final iconCircle = FamilyIconCircle(
      child: AppIcon(
        AppGlyph.eyeOff,
        size: 22,
        color: colors.muted,
      ),
    );
    final title = Text(
      copy(
        ne: 'कहिल्यै साझा हुँदैन',
        en: 'Never shared',
      ),
      textAlign: large ? TextAlign.center : TextAlign.start,
      style: theme.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w700,
      ),
    );
    return SoftCard(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (large) ...[
              Center(child: iconCircle),
              const SizedBox(height: 10),
              title,
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  iconCircle,
                  const SizedBox(width: 12),
                  Expanded(child: title),
                ],
              ),
            const SizedBox(height: 12),
            Text(
              copy(
                ne: 'पोस्ट, कार्यक्रम, कुराकानी र अन्य आफन्त कहिल्यै साझा हुँदैनन्।',
                en: 'Posts, events, chats, and other relatives are never shared.',
              ),
              style: theme.textTheme.bodyMedium?.copyWith(color: colors.text),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScopeCheckItem extends StatelessWidget {
  const _ScopeCheckItem({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: AppIcon(AppGlyph.check, size: 18, color: colors.accent),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(color: colors.text),
          ),
        ),
      ],
    );
  }
}

/// Formats a server UTC ISO instant using the app's Nepali (BS) or English
/// date helpers, on Nepal wall clock. Returns null if unavailable.
String? connectDateText(BuildContext context, String? iso) {
  if (iso == null || iso.trim().isEmpty) return null;
  final instant = DateTime.tryParse(iso);
  if (instant == null) return null;
  final wall = instant.isUtc ? nepalWallClock(instant) : instant;
  if (context.usesNepali) {
    final bs = BsDay.fromAd(wall);
    if (bs != null) return context.bsDate(bs);
    return friendlyDate(wall, nepali: true);
  }
  return friendlyDate(wall, nepali: false);
}

/// Neutral relation label for someone seen through an open connection.
String connectRelationLabel(BuildContext context, ConnectedRelation? relation) {
  final copy = context.launchText;
  return switch (relation) {
    ConnectedRelation.spouse => copy(ne: 'जीवनसाथी', en: 'Spouse'),
    ConnectedRelation.parent => copy(ne: 'आमाबुबा', en: 'Parent'),
    ConnectedRelation.sibling => copy(
        ne: 'दाजुभाइ वा दिदीबहिनी',
        en: 'Brother or sister',
      ),
    null => copy(ne: 'आफन्त', en: 'Relative'),
  };
}

/// One plain sentence describing a connection's state.
String connectStateSentence(BuildContext context, FamilyConnection c) {
  final copy = context.launchText;
  final nepali = context.usesNepali;
  return switch (c.state) {
    FamilyConnectionState.waitingAnswer => copy(
        ne: 'जीवनसाथीले कोड खोलेर जवाफ दिन बाँकी छ।',
        en: 'Waiting for your spouse to open the code and answer.',
      ),
    FamilyConnectionState.waitingConfirmation => c.canConfirm
        ? copy(
            ne: 'कसले जवाफ दियो भनेर पक्का गर्नुहोस्।',
            en: 'Check who answered before this starts.',
          )
        : switch (c.otherFamilyName(nepali)) {
            final name? => copy(
                ne: '$nameले कसले जवाफ दियो भनेर हेर्न बाँकी छ।',
                en: 'Waiting for $name to check who answered.',
              ),
            null => copy(
                ne: 'अनुरोध गर्नेले कसले जवाफ दियो भनेर हेर्न बाँकी छ।',
                en: 'Waiting for the person who asked to check who answered.',
              ),
          },
    FamilyConnectionState.waitingPeriod => switch (
          connectDateText(context, c.opensAt)) {
        final date? => copy(
            ne: '$date मा खुल्छ।',
            en: 'Opens on $date.',
          ),
        null => copy(
            ne: 'केही दिनमा खुल्ने पर्खाइमा छ।',
            en: 'Waiting to open.',
          ),
      },
    FamilyConnectionState.objected => switch ((
          c.objectedByMySide,
          c.objectedByOtherSide
        )) {
        (true, true) => copy(
            ne: 'दुवै परिवारले आपत्ति जनाएका छन्।',
            en: 'Both families objected.',
          ),
        (true, false) => copy(
            ne: 'तपाईंको परिवारले आपत्ति जनाएको छ।',
            en: 'Your family objected.',
          ),
        (false, true) => copy(
            ne: 'अर्को परिवारले आपत्ति जनाएको छ।',
            en: 'The other family objected.',
          ),
        _ => copy(
            ne: 'आपत्ति जनाइएको छ।',
            en: 'An objection was raised.',
          ),
      },
    FamilyConnectionState.open => copy(
        ne: 'जोडिएको छ।',
        en: 'Connected.',
      ),
    FamilyConnectionState.expired => copy(
        ne: 'यो अनुरोधको समय सकियो।',
        en: 'This request ran out of time.',
      ),
    FamilyConnectionState.declined => copy(
        ne: 'यो अनुरोध स्वीकार भएन।',
        en: 'This request was turned down.',
      ),
    FamilyConnectionState.withdrawn => copy(
        ne: 'यो अनुरोध रद्द गरियो।',
        en: 'This request was cancelled.',
      ),
    FamilyConnectionState.undone => copy(
        ne: 'यो सम्बन्ध हटाइयो।',
        en: 'This connection was undone.',
      ),
    FamilyConnectionState.unknown => copy(
        ne: 'अवस्था अहिले उपलब्ध छैन।',
        en: 'Status unavailable right now.',
      ),
  };
}

/// Couple line ("Through A and B") when both names are available.
String? connectCoupleLine(BuildContext context, FamilyConnection c) {
  final nepali = context.usesNepali;
  final personName = c.personName(nepali);
  final spouseName = c.spouseName(nepali);
  if (personName == null || spouseName == null) return null;
  return context.launchText(
    ne: '$personName र $spouseNameको विवाहबाट',
    en: 'Through $personName and $spouseName',
  );
}

/// Secondary line for a connection row in "My family", keeping the state pill
/// without repeating the same status word right above it.
String? connectRowSubtitle(BuildContext context, FamilyConnection c) {
  return switch (c.state) {
    FamilyConnectionState.open => connectCoupleLine(context, c),
    FamilyConnectionState.expired ||
    FamilyConnectionState.declined ||
    FamilyConnectionState.withdrawn ||
    FamilyConnectionState.undone =>
      connectDateText(context, c.endedAt) ?? connectCoupleLine(context, c),
    FamilyConnectionState.unknown => connectCoupleLine(context, c),
    _ => connectStateSentence(context, c),
  };
}

/// True when a connection has ended (declined, undone, withdrawn, or expired).
bool connectionEnded(FamilyConnection c) =>
    c.state == FamilyConnectionState.declined ||
    c.state == FamilyConnectionState.undone ||
    c.state == FamilyConnectionState.withdrawn ||
    c.state == FamilyConnectionState.expired;

/// True when this connection needs attention from the current viewer and
/// should stand at the top of My family under "Needs your answer".
bool connectionNeedsAction(FamilyConnection c) =>
    c.canConfirm ||
    (c.canObject && c.state == FamilyConnectionState.waitingPeriod) ||
    c.state == FamilyConnectionState.objected;

/// Short state pill label for the list and detail header.
String connectStateBadge(BuildContext context, FamilyConnection c) {
  final copy = context.launchText;
  return switch (c.state) {
    FamilyConnectionState.waitingAnswer =>
      copy(ne: 'जवाफ बाँकी', en: 'Waiting'),
    FamilyConnectionState.waitingConfirmation => c.canConfirm
        ? copy(ne: 'तपाईंको पालो', en: 'Your check')
        : copy(ne: 'पुष्टि बाँकी', en: 'Waiting'),
    FamilyConnectionState.waitingPeriod =>
      copy(ne: 'खुल्ने क्रममा', en: 'Opening soon'),
    FamilyConnectionState.objected => copy(ne: 'आपत्ति', en: 'Objected'),
    FamilyConnectionState.open => copy(ne: 'जोडिएको', en: 'Connected'),
    FamilyConnectionState.expired => copy(ne: 'समय सकियो', en: 'Expired'),
    FamilyConnectionState.declined => copy(ne: 'अस्वीकार', en: 'Declined'),
    FamilyConnectionState.withdrawn => copy(ne: 'रद्द', en: 'Cancelled'),
    FamilyConnectionState.undone => copy(ne: 'हटाइयो', en: 'Undone'),
    FamilyConnectionState.unknown => copy(ne: 'उपलब्ध छैन', en: 'Unavailable'),
  };
}

/// Calm heading for a connection row/page when the other family name is not
/// yet known (before confirmation on the asking side).
String connectTitle(BuildContext context, FamilyConnection c) {
  final nepali = context.usesNepali;
  final other = c.otherFamilyName(nepali);
  if (other != null) return other;
  final spouse = c.spouseName(nepali);
  if (spouse != null) {
    return context.launchText(
      ne: '$spouseको परिवार',
      en: "$spouse's family",
    );
  }
  return context.launchText(ne: 'परिवार जोड्ने अनुरोध', en: 'Family connection');
}

/// Help card shown when the server returns CONNECT_NO_MARRIAGE.
class ConnectNoMarriageCard extends StatelessWidget {
  const ConnectNoMarriageCard({
    super.key,
    required this.onAddSpouse,
    this.busy = false,
  });

  final VoidCallback? onAddSpouse;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    return SoftCard(
      key: const Key('connect-no-marriage'),
      margin: EdgeInsets.zero,
      color: colors.softPeach,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              copy(
                ne: 'पहिले जीवनसाथी थप्नुहोस्',
                en: 'Add your spouse first',
              ),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              copy(
                ne: 'परिवार जोड्न पहिले यो परिवारको वंशवृक्षमा तपाईंको जीवनसाथीलाई जीवनसाथीका रूपमा राखिनुपर्छ।',
                en: 'To connect two families, your spouse must first be in this family’s tree as your spouse.',
              ),
              style: theme.textTheme.bodyMedium?.copyWith(color: colors.text),
            ),
            if (onAddSpouse != null) ...[
              const SizedBox(height: 14),
              FamilyPrimaryButton(
                buttonKey: const Key('connect-add-spouse'),
                label: copy(ne: 'जीवनसाथी थप्नुहोस्', en: 'Add spouse'),
                onPressed: busy ? null : onAddSpouse,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Help card shown when the viewer does not belong to any family yet and has
/// a spouse's code. Leads to the existing start page (join or start a family)
/// instead of "Add spouse".
class ConnectNoFamilyCard extends StatelessWidget {
  const ConnectNoFamilyCard({
    super.key,
    required this.onGoStart,
    this.busy = false,
  });

  final VoidCallback? onGoStart;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    return SoftCard(
      key: const Key('connect-no-family'),
      margin: EdgeInsets.zero,
      color: colors.softPeach,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              copy(
                ne: 'कोड प्रयोग गर्नुअघि पहिले आफ्नो परिवारमा जोडिनुहोस् वा नयाँ परिवार सुरु गर्नुहोस्।',
                en: 'Before using this code, join your family or start a new family first.',
              ),
              style: theme.textTheme.bodyMedium?.copyWith(color: colors.text),
            ),
            if (onGoStart != null) ...[
              const SizedBox(height: 14),
              FamilyPrimaryButton(
                buttonKey: const Key('connect-go-start'),
                label: copy(
                  ne: 'परिवारमा जोडिनुहोस् वा सुरु गर्नुहोस्',
                  en: 'Join or start a family',
                ),
                onPressed: busy ? null : onGoStart,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Opens the existing start choice page (join an existing family or start a
/// new one) without persisting any entered connection code.
Future<void> openStartFromConnect(
  BuildContext context, {
  required GenealogyApiService api,
}) async {
  Future<void> openInvited(BuildContext navContext) async {
    await Navigator.push<void>(
      navContext,
      MaterialPageRoute<void>(
        builder: (page) => Scaffold(
          appBar: AppBar(),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: InvitedQuestion(
                api: api,
                centred: true,
                alreadyInvited: true,
                onAddMe: () {
                  Navigator.pop(page);
                  Navigator.push<bool>(
                    navContext,
                    MaterialPageRoute<bool>(
                      builder: (_) => AskToBeAddedScreen(api: api),
                    ),
                  );
                },
                onCodeAccepted: () async {
                  Navigator.pop(page);
                  final sent = await Navigator.push<String>(
                    navContext,
                    MaterialPageRoute<String>(
                      builder: (_) => LinkRequestCreateScreen(
                        api: api,
                        ownPersonId: null,
                        codeAccepted: true,
                      ),
                    ),
                  );
                  if (navContext.mounted && sent != null) {
                    ScaffoldMessenger.maybeOf(navContext)?.showSnackBar(
                      SnackBar(
                        content: Text(linkRequestSentMessage(navContext, sent)),
                      ),
                    );
                  }
                },
                onLater: () => Navigator.pop(page),
              ),
            ),
          ),
        ),
      ),
    );
  }

  await Navigator.push<void>(
    context,
    MaterialPageRoute<void>(
      builder: (choiceContext) => StartChoiceScreen(
        onInvited: () => openInvited(choiceContext),
        onStartNew: () async {
          final said = await openStartFamily(choiceContext, api);
          if (said == joinInstead && choiceContext.mounted) {
            await openInvited(choiceContext);
          }
        },
        onLater: () => Navigator.pop(choiceContext),
      ),
    ),
  );
}

/// Opens the existing Add Relative sheet locked to ADD_SPOUSE.
Future<void> openAddSpouseFromConnect(
  BuildContext context, {
  required GenealogyApiService api,
  required String? personId,
  String? personName,
}) async {
  var id = personId;
  var name = (personName ?? '').trim();
  if (id == null || id.isEmpty || name.isEmpty) {
    try {
      final profile = await api.getMyProfile();
      if (!context.mounted) return;
      if (id == null || id.isEmpty) {
        id = profile['personId'] as String?;
      }
      if (name.isEmpty) {
        final person = profile['person'];
        final nepali = context.usesNepali;
        if (person is Map) {
          final primary = person[
                  nepali ? 'primaryNameNepali' : 'primaryNameEnglish']
              as String?;
          final fallback = person[
                  nepali ? 'primaryNameEnglish' : 'primaryNameNepali']
              as String?;
          if (primary != null && primary.trim().isNotEmpty) {
            name = primary.trim();
          } else if (fallback != null && fallback.trim().isNotEmpty) {
            name = fallback.trim();
          }
        }
        final personal = profile['personalProfile'];
        if (name.isEmpty && personal is Map && personal['fullName'] is String) {
          name = (personal['fullName'] as String).trim();
        }
      }
    } catch (_) {
      if (id == null || id.isEmpty) id = null;
    }
  }
  if (!context.mounted) return;
  if (id == null || id.isEmpty) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          context.launchText(
            ne: 'पहिले वंशवृक्षमा आफ्नो विवरण जोड्नुहोस्।',
            en: 'First link your own record in this family tree.',
          ),
        ),
      ),
    );
    return;
  }
  await showAddRelative(
    context,
    api: api,
    personId: id,
    personName: name,
    isMe: true,
    type: 'ADD_SPOUSE',
  );
}

/// Scrollable confirmation dialog so buttons stay reachable after the full
/// warning text at 320 px / 2x text.
Future<bool> showConnectConfirmDialog(
  BuildContext context, {
  required String title,
  required String body,
  required String yesLabel,
  String? noLabel,
  Key yesKey = const Key('connect-dialog-yes'),
}) async {
  final said = await showDialog<bool>(
    context: context,
    builder: (dialog) => AppDialog(
      scrollable: true,
      title: Text(title),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(body),
          const SizedBox(height: 20),
          OverflowBar(
            alignment: MainAxisAlignment.end,
            spacing: 8,
            overflowSpacing: 8,
            children: [
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: () => Navigator.pop(dialog, false),
                child: Text(
                  noLabel ??
                      dialog.launchText(ne: 'रद्द गर्नुहोस्', en: 'Cancel'),
                ),
              ),
              FilledButton(
                key: yesKey,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(yesLabel, textAlign: TextAlign.center),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  return said == true;
}

/// Equal-weight pair of buttons for irreversible or sensitive binary choices
/// (such as "Yes, that is them" and "No"). Stacks cleanly at large text sizes.
class ConnectEqualButtons extends StatelessWidget {
  const ConnectEqualButtons({
    super.key,
    required this.firstKey,
    required this.firstLabel,
    required this.onFirst,
    required this.secondKey,
    required this.secondLabel,
    required this.onSecond,
  });

  final Key firstKey;
  final String firstLabel;
  final VoidCallback? onFirst;
  final Key secondKey;
  final String secondLabel;
  final VoidCallback? onSecond;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = FilledButton.styleFrom(
      backgroundColor: colors.stone,
      foregroundColor: colors.text,
      disabledBackgroundColor: colors.field,
      disabledForegroundColor: colors.muted,
      minimumSize: const Size.fromHeight(54),
    );
    final first = FilledButton(
      key: firstKey,
      style: style,
      onPressed: onFirst,
      child: Text(firstLabel, textAlign: TextAlign.center),
    );
    final second = FilledButton(
      key: secondKey,
      style: style,
      onPressed: onSecond,
      child: Text(secondLabel, textAlign: TextAlign.center),
    );
    if (usesLargeFamilyText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          first,
          const SizedBox(height: 10),
          second,
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: first),
        const SizedBox(width: 10),
        Expanded(child: second),
      ],
    );
  }
}
