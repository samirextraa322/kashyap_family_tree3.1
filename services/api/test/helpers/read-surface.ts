import { TwoFamilies } from './two-families';

/** Every read address of the running app, and what of family A to ask each for. Shared by the walls' tests. */
export function readSurface(families: () => TwoFamilies, UNKNOWN: string) {
  /** Every address that can be read, from the running app: a new one is asked without anybody adding it here. */
  const readRoutes = (): string[] => {
    const stack = families().app.getHttpAdapter().getInstance().router.stack as Array<{ route?: { path: string; methods: Record<string, boolean> } }>;
    // "/me" is a second name for "/profile".
    return [...new Set(stack.filter((layer) => layer.route?.methods.get).map((layer) => layer.route!.path))].filter((path) => !/^\/me(\/|$)/.test(path)).sort();
  };
  /** The things of family A to ask an address for. Anything not listed is asked with an unknown id. */
  const targets = (route: string): string[][] => {
    const t = families(), { A } = t, i = A.ids, count = (route.match(/:\w+/g) ?? []).length;
    const each = (...values: string[]) => values.map((value) => [value]);
    const known: Array<[RegExp, string[][]]> = [
      [/^\/community\/posts\/:id\/media\/:/, [[i.ZalPostEveryone, i.ZalPostPicture]]],
      [/^\/community\/(posts|reels)\/:id/, each(i.ZalPostEveryone, i.ZalPostRelatives, i.ZalPostBranch)],
      [/^\/calendar\/events\/:id\/photos\/:/, [[i.ZalEventEveryone, i.ZalEventPicture]]],
      [/^\/calendar\/events\/:id/, each(i.ZalEventPublic, i.ZalEventEveryone, i.ZalEventBranch, i.ZalEventFamily, i.ZalEventInvited)],
      [/^\/chat\/conversations\/:id\/messages\/:/, [[i.ZalChatGroup, i.ZalChatPicture]]],
      [/^\/chat\/conversations\/:id/, each(i.ZalChatDirect, i.ZalChatGroup)],
      [/^\/cultural\/content\/(documents|published)\/:id/, each(i.ZalArticle, i.ZalTextBranch, i.ZalTextGotra)],
      [/^\/elder-answers\/:id/, each(i.ZalStory)],
      [/^\/notifications\/broadcasts\/:id/, each(i.ZalNoticeAll, i.ZalNoticeGeneration, i.ZalNoticeBranch)],
      [/^\/admin\/branches\/:id\/generations\/:/, [[A.branch, '3']]],
      [/^\/admin\/branches\/:id/, each(A.branch)],
      [/^\/admin\/members\/:id/, each(A.asha.userId)],
      [/^\/change-requests\/:id\/evidence\/:/, [[i.ZalAsked, UNKNOWN]]],
      [/^\/change-requests\/:id/, each(i.ZalAsked)],
      [/^\/families\/:familyId\/picture$/, each(A.family ?? UNKNOWN)],
      [/^\/distant-join\/families\/:familyId/, each(A.family ?? UNKNOWN)],
      [/^\/distant-join\/unplaced\/:id/, each(i.ZalUnplaced ?? UNKNOWN)],
      [/^\/claims\/:id/, each(i.ZalClaim)],
      [/:personId|\/people\/:id|\/person\/:/, each(A.father, A.asha.personId, A.bina.personId, A.grandfather, A.open.personId)],
    ];
    return !count ? [[]] : known.find(([pattern]) => pattern.test(route))?.[1] ?? [Array(count).fill(UNKNOWN)];
  };
  const queries = (route: string): string => { const t = families(); return ({
    '/claims/alone-decisions': `familyId=${t.A.family ?? UNKNOWN}`,
    '/distant-join/unplaced/:id/alone': `personId=${t.A.father}`,
    '/admin/lookup': `type=PERSON&id=${t.A.father}`,
    '/calendar/invitees': 'q=Zal',
    '/calendar/period': `source=AD&view=MONTH&date=${new Date(Date.now() + 5 * 86_400_000 + 20_700_000 /* the day in Nepal */).toISOString().slice(0, 10)}`,
    '/calendar/recurrences/:id/preview': 'year=2027',
    '/chat/conversations/:id/messages/search': 'q=Zal',
    '/cultural/marriage/eligibility': 'gotra1=ZalGotra&gotra2=ZalGotra',
    '/genealogy/duplicates/compare': `personAId=${t.A.father}&personBId=${t.A.grandfather}`,
    '/genealogy/family-suggestions': 'query=Zal&role=father',
    '/genealogy/search': 'query=Zal',
    '/notifications/broadcasts/eligible-members': 'query=000',
  } as Record<string, string>)[route] ?? ''; };
  return { readRoutes, targets, queries };
}
