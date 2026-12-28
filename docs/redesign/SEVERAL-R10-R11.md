# SEVERAL R10–R11 working hand-off

Branch agent/SEVERAL. No commit or push. FAMILY_SEVERAL_ENABLED remains off by default. R12 and activation are not implemented. The two protected mobile files were not touched.

Implemented source-scoped follows, broadcast eligibility, inbox filtering and family-labelled push targets; final dispatch and post-OAuth batch authorization; grouped version-2 account exports containing own data; second-place merge reference transfer and current merge authority checks. Existing leave, undo and account deletion preserve genealogy. Migration 171 adds/backfills follow provenance and includes rollback; earlier migrations are unchanged.

Owner to confirm: proposed defaults in services/api/src/common/family/several-owner-defaults.ts: leave preserves genealogy and posts, owner hands over before leave, membership creates no connection, unlink restores no revoked consent. Account deletion retains the existing grace-period and author-removal policy.

Audit: fixed legacy-only identity use in review recusals (claims, changes, link reviews and evidence), addition reviewers, guardian/claimed removal checks, local age reads, follows/broadcasts, notice name readers, account export, exact-account lookup, local self-service facts, map ownership, code ownership/listing, inviter independence, safety notices and group succession. Legacy pin writers, bootstrap, immutable-pin context resolution and history snapshots intentionally retain the primary pointer. Branch-wall unions already include membership places; sole-admin ownership checks already include memberships. Remaining positive legacy joining/discovery lookups conservatively deny second-place operations and do not grant visibility or review authority; these compatibility flows are not an activation approval. The complete search inventory follows for review; line numbers refer to the scan snapshot.

Validation: original-code regression run produced seven behavioural failures plus one test-fixture SQL error, with family export and genealogy-preserving deletion already passing. Corrected implementation initially passed ten regressions; the expanded final suite subsequently found the merge-reference defect described above. Final logs and summaries are retained in /tmp/kft-several-results. Do not treat an earlier passing run as validation of later edits.

Files changed:
- services/api/src/common/family/request-place.ts
- services/api/src/database/repositories/addition-reviewers.ts
- services/api/src/database/repositories/brought-in.ts
- services/api/src/database/repositories/request-reminders.ts
- services/api/src/database/repositories/safety-notices.ts
- services/api/src/database/repositories/separate-account.ts
- services/api/src/media/evidence-access.policy.ts
- services/api/src/modules/admin-lookup/admin-lookup.service.ts
- services/api/src/modules/auth/members.service.ts
- services/api/src/modules/change-requests/change-requests.service.ts
- services/api/src/modules/change-requests/family-add.service.ts
- services/api/src/modules/change-requests/family-sending.service.ts
- services/api/src/modules/claims/claims.service.ts
- services/api/src/modules/distant-join/distant-join.service.ts
- services/api/src/modules/families/families.service.ts
- services/api/src/modules/family-code-join/family-code-child-review.ts
- services/api/src/modules/genealogy/close-relatives.ts
- services/api/src/modules/genealogy/duplicate.service.ts
- services/api/src/modules/genealogy/family-codes.service.ts
- services/api/src/modules/genealogy/guardian.service.ts
- services/api/src/modules/genealogy/reviewer-independence.ts
- services/api/src/modules/map/map.service.ts
- services/api/src/modules/notifications/broadcast-eligibility.ts
- services/api/src/modules/notifications/fcm-push.provider.ts
- services/api/src/modules/notifications/notification-broadcasts.service.ts
- services/api/src/modules/notifications/notification-dispatcher.service.ts
- services/api/src/modules/notifications/notification-follows.service.ts
- services/api/src/modules/notifications/notification-inbox.service.ts
- services/api/src/modules/notifications/push-batch.service.ts
- services/api/src/modules/notifications/push-delivery.service.ts
- services/api/src/modules/notifications/push-provider.interface.ts
- services/api/src/modules/notifications/relative-joined-notices.ts
- services/api/src/modules/notifications/request-notices.ts
- services/api/src/modules/privacy-requests/person-removal.service.ts
- services/api/src/modules/profile/minor-policy.ts
- services/api/src/modules/profile/profile-export.service.ts
- services/api/test/fcm-push.provider.spec.ts
- services/api/test/fixtures/several-off-85c854a9.json
- services/api/test/several-family-off-parity.integration.spec.ts

Search inventory (includes canonical projections and legacy compatibility branches):

```text
services/api/src/media/evidence-access.policy.ts:21:  return (await db.query('SELECT person_id FROM user_accounts WHERE id=$1', [viewer.id])).rows[0]?.person_id || null;
services/api/src/database/bootstrap.service.ts:177:        await tx.query('UPDATE user_accounts SET person_id = $1 WHERE id = $2', [personId, superAdmin.id]);
services/api/src/database/repositories/later-joins.ts:38:     SELECT 'ACCESS_INVITE', u.person_id, COALESCE(i.used_at, i.created_at),
services/api/src/database/repositories/families.ts:39:      UNION SELECT fp.family_id FROM user_accounts fu JOIN persons fp ON fp.id = fu.person_id WHERE fu.id = ${account}
services/api/src/database/repositories/families.ts:82:  `EXISTS (SELECT 1 FROM user_accounts su JOIN persons sp ON sp.id = su.person_id WHERE su.id = ${account} AND sp.family_id = ANY(${families}::uuid[]))`;
services/api/src/database/repositories/families.ts:169:            ${selectedFamilySql() ?? '(SELECT p.family_id FROM user_accounts u JOIN persons p ON p.id = u.person_id WHERE u.id = $1::uuid)'} AS own,
services/api/src/database/repositories/families.ts:192:    : `COALESCE((SELECT p.family_id FROM user_accounts u JOIN persons p ON p.id = u.person_id WHERE u.id = ${param}::uuid), '${FIRST_FAMILY_ID}'::uuid)`;
services/api/src/database/repositories/safety-notices.ts:32:    "SELECT u.person_id, p.profile_visibility = 'PRIVATE' AS hidden FROM user_accounts u LEFT JOIN persons p ON p.id = u.person_id WHERE u.id = $1", [accountId])).rows[0];
services/api/src/database/repositories/family-code-waiting.ts:8:  JOIN user_accounts issuer ON issuer.id = c.issuer_account_id AND issuer.person_id = c.issuer_person_id
services/api/src/database/repositories/brought-in.ts:51:      SELECT holder.id FROM user_accounts holder WHERE holder.person_id = came.inviter_person_id
services/api/src/database/repositories/addition-reviewers.ts:47:        AND (u.person_id IS NULL OR u.person_id IS DISTINCT FROM r.decides_id)
services/api/src/database/repositories/addition-reviewers.ts:49:              WHERE (l.parent_id = u.person_id AND l.child_id = r.decides_id)
services/api/src/database/repositories/addition-reviewers.ts:50:                 OR (l.parent_id = r.decides_id AND l.child_id = u.person_id))
services/api/src/database/repositories/addition-reviewers.ts:52:              WHERE (s.person_id = u.person_id AND s.spouse_id = r.decides_id)
services/api/src/database/repositories/addition-reviewers.ts:53:                 OR (s.person_id = r.decides_id AND s.spouse_id = u.person_id))
services/api/src/database/repositories/addition-reviewers.ts:55:              WHERE a.child_id = u.person_id AND b.child_id = r.decides_id))
services/api/src/database/repositories/addition-reviewers.ts:89:        AND u.person_id IS DISTINCT FROM c.target_person_id
services/api/src/database/repositories/addition-reviewers.ts:91:              WHERE (l.parent_id = u.person_id AND l.child_id = t.id) OR (l.parent_id = t.id AND l.child_id = u.person_id))
services/api/src/database/repositories/addition-reviewers.ts:93:              WHERE (s.person_id = u.person_id AND s.spouse_id = t.id) OR (s.person_id = t.id AND s.spouse_id = u.person_id))
services/api/src/database/repositories/addition-reviewers.ts:95:              WHERE a.child_id = u.person_id AND b.child_id = t.id)
services/api/src/database/repositories/person-merge.ts:77:  'user_accounts.person_id': 'MOVE',
services/api/src/database/repositories/branch-wall.ts:65:    ${family ? '' : 'UNION SELECT r.id,u.person_id FROM readers r JOIN user_accounts u ON u.id=r.id WHERE u.person_id IS NOT NULL'}),
services/api/src/database/repositories/branch-wall.ts:110:    'SELECT u.person_id FROM user_accounts u JOIN hosts h ON h.id=u.id WHERE u.person_id IS NOT NULL UNION SELECT fm.person_id FROM family_memberships fm JOIN hosts h ON h.id=fm.account_id WHERE fm.person_id IS NOT NULL',
services/api/src/database/repositories/branch-wall.ts:112:  SELECT h.viewer_id,host.id FROM reader_hidden h JOIN user_accounts host ON host.person_id=h.person_id JOIN hosts selected ON selected.id=host.id
services/api/src/database/repositories/branch-wall.ts:148:     UNION SELECT u.id, TRUE FROM user_accounts u WHERE ${accountPersonSql('u')} IN (SELECT person_id FROM gone)`,
services/api/src/database/repositories/branch-wall.ts:270:        UNION SELECT u.person_id FROM user_accounts u, req WHERE u.id = req.asker),
services/api/src/database/repositories/separate-account.ts:127:          AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL AND u.person_id IS NOT NULL
services/api/src/database/repositories/request-reminders.ts:30:                AND p.claimed_user_id = u.id AND u.person_id = p.id AND NOT ${blocked('u.id', '$1')}
services/api/src/database/repositories/request-reminders.ts:34:         FROM link_requests lr JOIN user_accounts u ON u.id = lr.parent_account_id JOIN persons p ON p.id = lr.parent_person_id
services/api/src/database/repositories/request-reminders.ts:40:                AND u.person_id = r.inviter_person_id AND t.is_archived = FALSE AND t.claimed_user_id IS NULL
services/api/src/modules/calendar/birthday-eligibility.ts:16:      AND NOT EXISTS(SELECT 1 FROM chat_blocks bb JOIN user_accounts ba ON ${familySqlScopeEnabled() ? '(ba.person_id=bp.id OR EXISTS(SELECT 1 FROM family_memberships birthday_place WHERE birthday_place.account_id=ba.id AND birthday_place.person_id=bp.id))' : 'ba.person_id=bp.id'}
services/api/src/modules/privacy-requests/person-removal.service.ts:172:              EXISTS (SELECT 1 FROM user_accounts a WHERE a.person_id = p.id) AS has_account
services/api/src/modules/analytics/how-it-is-going.service.ts:228:        JOIN persons p ON p.id = u.person_id
services/api/src/modules/notifications/notification-inbox.service.ts:471:    const me = (await this.db.query<{ person_id: string | null }>('SELECT person_id FROM user_accounts WHERE id=$1', [userId])).rows[0]?.person_id;
services/api/src/modules/newcomers/newcomers.service.ts:130:        `SELECT u.person_id, u.unlinked_profile,
services/api/src/modules/newcomers/newcomers.service.ts:201:        const inviter = (await tx.query('SELECT person_id FROM user_accounts WHERE id = $1', [recipient])).rows[0]?.person_id;
services/api/src/modules/newcomers/newcomers.service.ts:326:      `SELECT c.id FROM profile_claims c JOIN user_accounts u ON u.id = c.claimant_user_id AND u.person_id IS NULL
services/api/src/modules/newcomers/newcomers.service.ts:369:      `SELECT unlinked_profile FROM user_accounts WHERE id = $1 AND person_id IS NULL AND is_active = TRUE
services/api/src/modules/newcomers/newcomers.service.ts:390:          EXISTS (SELECT 1 FROM user_accounts u WHERE u.id = r.requester_user_id AND (u.person_id IS NOT NULL OR u.deleted_at IS NOT NULL))
services/api/src/modules/notifications/notification-follows.service.ts:39:      !(await this.db.query('SELECT 1 FROM user_accounts u JOIN persons p ON p.id=u.person_id WHERE u.id=$1 AND p.branch_id=$2',[user.id,id])).rows.length)
services/api/src/modules/notifications/notification-follows.service.ts:123:      const u=(await this.db.query(`SELECT u.id,u.person_id,array_agg(DISTINCT r.role) FILTER(WHERE r.role IS NOT NULL) AS roles,
services/api/src/modules/notifications/notification-follows.service.ts:126:        GROUP BY u.id,u.person_id`,[row.user_id])).rows[0];
services/api/src/modules/notifications/notification-follows.service.ts:128:      const context={id:u.id,personId:u.person_id,roles:u.roles as Role[],branchIds:(u.branches??[]) as string[],
services/api/src/modules/notifications/notification-broadcasts.service.ts:115:        EXISTS(SELECT 1 FROM persons p WHERE p.id=u.person_id AND p.branch_id=$2 AND p.is_archived=FALSE))
services/api/src/modules/audit/audit.service.ts:60:     SELECT n.full_name FROM person_names n WHERE n.person_id = u.person_id
services/api/src/modules/notifications/request-notices.ts:115:            r.proposed_changes AS changes, r.status, (SELECT person_id FROM user_accounts WHERE id = $2) AS reader_person_id
services/api/src/modules/calendar/calendar-audience-reresolve.service.ts:291:                 JOIN user_accounts u ON ${accountPersonSql('u')} = i.invited_person_id
services/api/src/modules/families/families.service.ts:135:        ? 'UPDATE user_accounts SET person_id = CASE WHEN legacy_family_id IS NULL THEN COALESCE(person_id,$2) ELSE person_id END, updated_at = NOW() WHERE id = $1'
services/api/src/modules/families/families.service.ts:136:        : 'UPDATE user_accounts SET person_id = $2, updated_at = NOW() WHERE id = $1', [accountId, personId]);
services/api/src/modules/families/families.service.ts:191:             FROM user_accounts u JOIN persons p ON p.id = u.person_id
services/api/src/modules/families/families.service.ts:285:      const self = me.person_id === person;
services/api/src/modules/families/families.service.ts:335:        await tx.query('UPDATE user_accounts SET person_id=NULL,updated_at=NOW() WHERE id=$1 AND person_id=$2', [target,member.person_id]);
services/api/src/modules/families/families.service.ts:358:      `SELECT u.person_id, u.unlinked_profile,
services/api/src/modules/families/families.service.ts:372:    if (!familySqlScopeEnabled() && (account.person_id || account.member || account.has_role)) return 'ALREADY_IN_A_FAMILY';
services/api/src/modules/families/families.service.ts:404:              COALESCE(m.person_id = u.person_id, FALSE) AS active,
services/api/src/modules/families/families.service.ts:453:         FROM family_memberships m JOIN user_accounts u ON u.id = m.account_id JOIN persons p ON p.id = m.person_id
services/api/src/modules/genealogy/close-relatives.ts:35:       FROM persons p JOIN user_accounts u ON u.id = p.claimed_user_id AND u.person_id = p.id
services/api/src/modules/genealogy/linked-adult.ts:14:    `SELECT ${familySqlScopeEnabled() ? accountPersonSql('u') + ' AS person_id' : 'u.person_id'}, u.is_active, u.is_suspended, u.deleted_at,
services/api/src/modules/families/connections.service.ts:173:        'SELECT p.family_id FROM user_accounts u JOIN persons p ON p.id = u.person_id WHERE u.id = $1', [accountId])).rows[0]?.family_id;
services/api/src/modules/families/connections.service.ts:178:      const personId = chosenPerson ?? me.person_id;
services/api/src/modules/families/connections.service.ts:180:      if (personId !== me.person_id && !isAdmin(me)) throw refusal('CONNECT_ADMIN_REQUIRED');
services/api/src/modules/families/connections.service.ts:184:      if (personId !== me.person_id && (await this.accountsOf(tx, [personId])).length) throw refusal('CONNECT_THEY_MUST_ANSWER');
services/api/src/modules/families/connections.service.ts:250:      const personId = chosenPerson ?? me.person_id;
services/api/src/modules/families/connections.service.ts:252:      const answersForSelf = personId === me.person_id;
services/api/src/modules/families/connections.service.ts:471:    const self = me.person_id === personId;
services/api/src/modules/cultural-rules/cultural-content.service.ts:477:        `SELECT n.full_name AS name FROM user_accounts u JOIN person_names n ON n.person_id=${accountPersonSql('u')}
services/api/src/modules/genealogy/guardian.service.ts:70:              (p.is_claimed OR p.claimed_user_id IS NOT NULL OR EXISTS(SELECT 1 FROM user_accounts u WHERE u.person_id = p.id)) AS claimed
services/api/src/modules/genealogy/guardian.service.ts:84:        `SELECT u.person_id,
services/api/src/modules/genealogy/guardian.service.ts:95:        || (await client.query('SELECT 1 FROM user_accounts WHERE person_id=$1', [minorId])).rows.length > 0;
services/api/src/modules/families/branches.service.ts:204:      `SELECT m.account_id FROM family_memberships m JOIN user_accounts u ON u.id = m.account_id JOIN persons p ON p.id = m.person_id
services/api/src/modules/genealogy/duplicate.service.ts:656:      // user_accounts.person_id, by the record's claimed_user_id, or by both.
services/api/src/modules/genealogy/duplicate.service.ts:658:        'SELECT id, person_id FROM user_accounts WHERE person_id IN ($1, $2) ORDER BY id FOR UPDATE',
services/api/src/modules/genealogy/duplicate.service.ts:748:      const moved = await client.query('UPDATE user_accounts SET person_id = $1 WHERE person_id = $2 RETURNING id', [survivingPersonId, mergedPersonId]);
services/api/src/modules/genealogy/duplicate.service.ts:795:        || linked.rows.some((u) => u.id === account && u.person_id === survivingPersonId);
services/api/src/modules/notifications/relative-joined-notices.ts:21:               AND ((l.parent_id = me.person_id AND l.child_id = p.id) OR (l.child_id = me.person_id AND l.parent_id = p.id)))
services/api/src/modules/notifications/relative-joined-notices.ts:23:               AND ((s.person_id = me.person_id AND s.spouse_id = p.id) OR (s.spouse_id = me.person_id AND s.person_id = p.id))))`;
services/api/src/modules/notifications/relative-joined-notices.ts:25:    `SELECT n.id, p.id AS person_id, (r.id IS NOT NULL OR q.id IS NOT NULL) AS invited, me.person_id AS reader_person_id,
services/api/src/modules/notifications/relative-joined-notices.ts:40:              WHERE mine.child_id = me.person_id AND mine.confidence = 'VERIFIED' AND theirs.child_id = p.id))`,
services/api/src/modules/genealogy/link.service.ts:240:  if (account.person_id !== null || account.is_suspended || account.deleted_at) return null;
services/api/src/modules/genealogy/link.service.ts:411:      `SELECT u.id, u.person_id, u.is_phone_verified, u.is_active, u.is_suspended, u.deleted_at,
services/api/src/modules/genealogy/link.service.ts:1277:       LEFT JOIN user_accounts cu ON cu.id = lr.child_account_id AND lr.child_person_id IS NULL
services/api/src/modules/genealogy/link.service.ts:1934:        await tx.query('UPDATE user_accounts SET person_id = $1, updated_at = $2 WHERE id = $3', [
services/api/src/modules/genealogy/family-codes.service.ts:144:         JOIN user_accounts u ON u.id = c.issuer_account_id AND u.person_id = c.issuer_person_id
services/api/src/modules/genealogy/family-codes.service.ts:241:                 EXISTS (SELECT 1 FROM user_accounts u WHERE u.id = $1 AND u.person_id IS NOT NULL)
services/api/src/modules/genealogy/family-inviter.ts:25:        WHERE a.used_by = $1 AND a.status = 'used' AND (NOT $3::boolean OR me.person_id IS NULL)
services/api/src/modules/genealogy/family-inviter.ts:30:         JOIN user_accounts me ON me.id = u.account_id AND me.person_id IS NOT DISTINCT FROM u.account_person_id
services/api/src/modules/genealogy/family-inviter.ts:34:        WHERE u.account_id = $1 AND (me.person_id IS NOT NULL OR ${familyCodeSharingSql('c.issuer_account_id', 'p.family_id', '$1')}) AND u.ended_at IS NULL AND u.used_at > CURRENT_TIMESTAMP - ($2::int * INTERVAL '1 day')
services/api/src/modules/profile/profile-export.service.ts:103:         FROM persons p JOIN user_accounts a ON a.person_id = p.id
services/api/src/modules/map/map.service.ts:32:   WHERE h.status='APPROVED' AND h.map_consent AND h.approx_latitude IS NOT NULL AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL AND u.person_id=h.person_id AND ${inFamilySql('$1::uuid','p.family_id')} AND NOT (h.person_id=ANY($2::uuid[])) ORDER BY h.id LIMIT 5000`,[userId??null,(await branchHidden(this.db,userId)).persons])).rows;
services/api/src/modules/calendar/calendar-audience.service.ts:157:  const viewer=await this.viewer(userId,actor.person_id,actor.roles,tx);
services/api/src/modules/profile/minor-policy.ts:102:       FROM user_accounts u LEFT JOIN persons p ON p.id = u.person_id WHERE u.id = $1`,
services/api/src/modules/genealogy/person-photo.service.ts:49:  JOIN user_accounts u ON u.id = p.claimed_user_id AND ${selectedFamilySql() ? `EXISTS (SELECT 1 FROM family_memberships photo_place WHERE photo_place.account_id = u.id AND photo_place.person_id = p.id AND photo_place.family_id = p.family_id AND photo_place.status = 'ACTIVE')` : 'u.person_id = p.id'}
services/api/src/modules/genealogy/family-suggestions.service.ts:315:            account.person_id,
services/api/src/modules/calendar/calendar.service.ts:512:        const gone=(await client.query(`SELECT id FROM user_accounts WHERE id<>$3 AND (id=ANY($1::uuid[]) OR person_id=ANY($2::uuid[]))`,
services/api/src/modules/calendar/calendar.service.ts:591:      return this.withHistoryActorNames(rows,actor,account.person_id??null,(account.roles??[]) as Role[],client);
services/api/src/modules/calendar/calendar.service.ts:807:        { userId: actor.id, personId: account.person_id ?? null, roles: actor.roles }, ids, client);
services/api/src/modules/calendar/calendar.service.ts:997:    const hosts=(await this.db.query(`SELECT u.id,${accountPersonSql('u')} AS person_id FROM user_accounts u WHERE u.id=ANY($1::uuid[]) AND ${accountPersonSql('u')} IS NOT NULL AND u.deleted_at IS NULL`,[others])).rows as Array<{id:string;person_id:string}>;
services/api/src/modules/calendar/calendar.service.ts:998:    const mine=(await this.db.query(`SELECT ${accountPersonSql('u')} AS person_id FROM user_accounts u WHERE id=$1`,[actor.id])).rows[0]?.person_id??null;
services/api/src/modules/calendar/calendar.service.ts:1093:      if(actor.person_id){
services/api/src/modules/calendar/calendar.service.ts:1097:           ORDER BY (invited_person_id=$2) DESC,updated_at DESC LIMIT 1`,[e.id,actor.person_id,userId])).rows[0];
services/api/src/modules/calendar/calendar.service.ts:1104:            revoked_at=NULL,updated_at=NOW() WHERE id=$1`,[target.id,dto.response,dto.note??null,actor.person_id,userId,keepExistingParty,nextPartySize]);
services/api/src/modules/calendar/calendar.service.ts:1112:            [e.id,actor.person_id,userId,dto.response,dto.note??null,nextPartySize,keepExistingParty]);
services/api/src/modules/calendar/calendar.service.ts:1114:        await this.recordRsvpHistory(e.id,client,actor.person_id,userId,dto.response,dto.note??null,null);
services/api/src/modules/calendar/calendar.service.ts:1156:      actorPersonId:actor.person_id??null,
services/api/src/modules/distant-join/distant-join.service.ts:317:      if (account.person_id) {
services/api/src/modules/distant-join/distant-join.service.ts:1089:      if (account.person_id) {
services/api/src/modules/distant-join/distant-join.service.ts:1744:        'SELECT p.id FROM user_accounts u JOIN persons p ON p.id = u.person_id WHERE u.id = $1 AND p.family_id = $2',
services/api/src/modules/distant-join/distant-join.service.ts:1911:      `SELECT u.id, u.person_id, u.is_active, u.is_suspended, u.deleted_at, u.unlinked_profile,
services/api/src/modules/distant-join/distant-join.service.ts:1923:         JOIN persons p ON p.id = u.person_id AND p.claimed_user_id = u.id AND p.is_archived = FALSE
services/api/src/modules/distant-join/distant-join.service.ts:2172:      `SELECT u.person_id,
services/api/src/modules/distant-join/distant-join.service.ts:2173:              CASE WHEN COALESCE($2::uuid, u.person_id) IS NOT NULL
services/api/src/modules/distant-join/distant-join.service.ts:2174:                   THEN ${nameSql('COALESCE($2::uuid, u.person_id)', 'ne')}
services/api/src/modules/distant-join/distant-join.service.ts:2176:              CASE WHEN COALESCE($2::uuid, u.person_id) IS NOT NULL
services/api/src/modules/distant-join/distant-join.service.ts:2177:                   THEN ${nameSql('COALESCE($2::uuid, u.person_id)', 'en')}
services/api/src/modules/distant-join/distant-join.service.ts:2264:         JOIN user_accounts u ON u.id = p.claimed_user_id AND u.person_id = p.id
services/api/src/modules/distant-join/distant-join.service.ts:2332:       SELECT fm.account_id, u.person_id
services/api/src/modules/distant-join/distant-join.service.ts:2338:          AND (u.person_id IS NULL OR NOT EXISTS (
services/api/src/modules/distant-join/distant-join.service.ts:2339:                SELECT 1 FROM bmembers m WHERE m.person_id = u.person_id AND m.private = TRUE))
services/api/src/modules/claims/qr-joined.service.ts:161:      `SELECT u.person_id, EXISTS (SELECT 1 FROM qr_join_codes q WHERE q.used_by = u.id AND q.status = 'USED' AND q.inviter_user_id = $2) AS mine
services/api/src/modules/claims/qr-joined.service.ts:171:      'SELECT person_id FROM user_accounts WHERE id = $1 AND is_active AND NOT is_suspended AND deleted_at IS NULL', [accountId])).rows[0]?.person_id ?? null;
services/api/src/modules/chat/chat.service.ts:135:   const target=(await this.db.query(`SELECT p.*,u.id AS account_id FROM user_accounts u JOIN persons p ON ${requestPlace() ? 'p.claimed_user_id=u.id AND p.is_claimed' : 'p.id=u.person_id'} WHERE p.id=$1 AND u.is_active=true AND u.is_suspended=false AND u.deleted_at IS NULL AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role NOT IN ('GUEST','REGISTERED_USER'))`,[person.id])).rows[0];
services/api/src/modules/chat/chat.service.ts:167:  const target=(await this.db.query(`SELECT u.id AS account_id FROM user_accounts u WHERE ${requestPlace() ? 'u.id=(SELECT claimed_user_id FROM persons WHERE id=$1 AND is_claimed)' : 'u.person_id=$1'} AND u.is_active=true AND u.is_suspended=false AND u.deleted_at IS NULL AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role NOT IN ('GUEST','REGISTERED_USER'))`,[person.id])).rows[0];
services/api/src/modules/claims/person-join.ts:126:    await tx.query('UPDATE user_accounts SET person_id=COALESCE(person_id,$1),updated_at=NOW() WHERE id=$2 AND (legacy_family_id IS NULL OR legacy_family_id=$3)', [person.id,userId,target.family_id]);
services/api/src/modules/claims/person-join.ts:128:    await tx.query('UPDATE user_accounts SET person_id=$1,updated_at=NOW() WHERE id=$2', [person.id, userId]);
services/api/src/modules/claims/person-join.ts:148:           EXISTS (SELECT 1 FROM user_accounts u WHERE u.id = $1 AND u.person_id IS NOT NULL)
services/api/src/modules/claims/person-join.ts:188:    'UPDATE user_accounts SET person_id = NULL, updated_at = NOW() WHERE id = $1 AND person_id = $2',
services/api/src/modules/claims/person-join.ts:212:        AND NOT EXISTS (${familySqlScopeEnabled() ? "SELECT 1 FROM family_memberships m WHERE m.account_id=$1 AND m.status='ACTIVE' AND m.person_id IS NOT NULL AND m.family_id=p.family_id" : 'SELECT 1 FROM user_accounts u WHERE u.id = $1 AND u.person_id IS NOT NULL'})`,
services/api/src/modules/claims/claims.service.ts:1553:         (SELECT n.full_name FROM person_names n WHERE n.person_id = u.person_id
services/api/src/modules/claims/member-disputes.service.ts:64:    const person=(await client.query(`SELECT p.id,p.claimed_user_id,p.is_claimed,u.person_id AS claimant_person_id
services/api/src/modules/claims/member-disputes.service.ts:122:        JOIN user_accounts u ON u.id=c.claimant_user_id AND u.person_id=p.id
services/api/src/modules/change-requests/family-sending.service.ts:163:          done.set(row.input.key, await this.sendOne(client, userId, account.person_id, sendingId, row, done));
services/api/src/modules/claims/qr-join.service.ts:416:      `SELECT u.person_id, u.is_active, u.is_suspended, u.deleted_at,
services/api/src/modules/claims/qr-join.service.ts:421:    if (account.person_id) throw conflict('ALREADY_IN_FAMILY', 'You have already joined the family');
services/api/src/modules/chat/direct-chat-safety.ts:8:const directPersonSql = ():string => requestPlace() ? `COALESCE(${accountPersonSql('u')},u.person_id)` : 'u.person_id';
services/api/src/modules/change-requests/sole-admin.ts:61:         OR u.person_id = $2
services/api/src/modules/claims/relative-invitations.service.ts:467:    if (!familySqlScopeEnabled() && account.person_id) throw conflict('ALREADY_IN_FAMILY', 'You have already joined the family');
services/api/src/modules/auth/members.service.ts:15:  SELECT u.id, u.is_active, u.is_suspended, u.suspension_reason, u.created_at, u.person_id,
services/api/src/modules/auth/members.service.ts:21:  LEFT JOIN LATERAL (SELECT n.full_name FROM person_names n WHERE n.person_id = u.person_id
services/api/src/modules/chat/newly-joined.service.ts:55:         JOIN user_accounts u ON u.id = p.claimed_user_id AND u.person_id = p.id
services/api/src/modules/auth/family-context.ts:56:           (m.family_id = COALESCE(u.legacy_family_id, (SELECT family_id FROM persons WHERE id = u.person_id))) IS TRUE AS pinned,
services/api/src/modules/auth/family-context.ts:59:           (u.person_id IS NOT NULL OR EXISTS (SELECT 1 FROM family_memberships past WHERE past.account_id = u.id)) AS has_history,
services/api/src/modules/auth/auth.service.ts:1315:        await tx.query('UPDATE user_accounts SET person_id = $1 WHERE id = $2', [personId, user.id]);
services/api/src/modules/chat/elder-answers.service.ts:258:    return { personId: account.person_id, roles };
services/api/src/modules/chat/elder-answers.service.ts:333:         JOIN persons p ON p.id = u.person_id
services/api/src/modules/chat/elder-answers.service.ts:401:         LEFT JOIN user_accounts u ON u.person_id = p.id AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
services/api/src/modules/change-requests/family-add.service.ts:571:      `SELECT 1 FROM user_accounts WHERE id = $1 AND person_id IS NOT NULL
services/api/src/modules/change-requests/family-add.service.ts:654:        const account = (await client.query('SELECT id FROM user_accounts WHERE person_id = $1 AND id = ANY($2::uuid[])',
services/api/src/modules/change-requests/family-add.service.ts:933:         JOIN persons p ON p.id = u.person_id AND p.claimed_user_id = u.id
services/api/src/modules/change-requests/family-add.service.ts:1021:         JOIN user_accounts u ON u.id = p.claimed_user_id AND u.person_id = p.id
services/api/src/modules/family-code-join/family-code-join-access.ts:235:       EXISTS (SELECT 1 FROM user_accounts u WHERE u.id = $1 AND u.person_id IS NOT NULL)
services/api/src/modules/family-code-join/family-code-child-review.ts:13:       JOIN user_accounts u ON u.person_id = p.id AND p.claimed_user_id = u.id AND p.is_claimed = TRUE
services/api/src/modules/family-code-join/family-code-join.service.ts:202:      if (!codeRow || codeRow.issuer_person_id === account.person_id || codeRow.issuer_account_id === actor.id) {
services/api/src/modules/family-code-join/family-code-join.service.ts:215:          [codeRow.id, actor.id, account.person_id],
services/api/src/modules/family-code-join/family-code-join.service.ts:222:          [codeRow.id, actor.id, codeRow.issuer_person_id, account.person_id],
services/api/src/modules/family-code-join/family-code-join.service.ts:1700:         JOIN person_names n ON n.person_id = u.person_id
services/api/src/modules/notifications/notification-follows.service.ts:20:    const row=(await this.db.query(`SELECT ${accountPersonSql('u')} AS person_id FROM user_accounts u
services/api/src/modules/notifications/notification-follows.service.ts:124:      const u=(await this.db.query(`SELECT u.id,${accountPersonSql('u')} AS person_id,${selectedAccountRolesSql('u.id') ? selectedAccountRolesSql('u.id') + ' AS roles, ARRAY[]::uuid[] AS branches FROM user_accounts u WHERE u.id=$1' : `array_agg(DISTINCT r.role) FILTER(WHERE r.role IS NOT NULL) AS roles,
services/api/src/modules/admin-lookup/admin-lookup.service.ts:23:   const row=(await this.db.query('SELECT id,is_active,is_suspended,is_phone_verified,person_id,created_at FROM user_accounts WHERE id=$1 AND deleted_at IS NULL',[id])).rows[0];
services/api/src/media/evidence-access.policy.ts:22:  return (await db.query(`SELECT ${accountPersonSql('u')} AS person_id FROM user_accounts u WHERE id=$1`, [viewer.id])).rows[0]?.person_id || null;
services/api/src/database/repositories/safety-notices.ts:32:    "SELECT u.person_id, p.profile_visibility = 'PRIVATE' AS hidden FROM user_accounts u LEFT JOIN persons p ON p.id = u.person_id WHERE u.id = $1", [accountId])).rows[0];
services/api/src/modules/calendar/calendar-recurrence.service.ts:26:  const u=(await tx.query(`SELECT u.*${selectedFamilySql() ? `,${accountPersonSql('u')} AS person_id,EXISTS(SELECT 1 FROM family_memberships reviewer_place WHERE reviewer_place.account_id=u.id AND reviewer_place.family_id=${selectedFamilySql()} AND reviewer_place.status='ACTIVE' AND reviewer_place.role IN ('OWNER','ADMIN')) AS local_reviewer` : ''} FROM user_accounts u WHERE u.id=$1 AND u.is_active AND ${verifiedCalendarIdentity()}
services/api/src/database/repositories/branch-wall.ts:110:    'SELECT u.person_id FROM user_accounts u JOIN hosts h ON h.id=u.id WHERE u.person_id IS NOT NULL UNION SELECT fm.person_id FROM family_memberships fm JOIN hosts h ON h.id=fm.account_id WHERE fm.person_id IS NOT NULL',
services/api/src/database/repositories/branch-wall.ts:270:        UNION SELECT u.person_id FROM user_accounts u, req WHERE u.id = req.asker),
services/api/src/database/repositories/brought-in.ts:31:  const same = (alias: string) => `(${alias}.inviter_user_id = ${inviter} OR ${alias}.inviter_person_id = (SELECT person_id FROM user_accounts WHERE id = ${inviter}))`;
services/api/src/modules/calendar/birthday.service.ts:196:      `SELECT u.id,${accountPersonSql('u')} AS person_id FROM user_accounts u
services/api/src/modules/calendar/birthday.service.ts:229:      `SELECT ${accountPersonSql('u')} AS person_id FROM user_accounts u WHERE u.id=$1 AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL
services/api/src/modules/calendar/birthday.service.ts:262:      `SELECT ${accountPersonSql('u')} AS person_id FROM user_accounts u WHERE ${accountPersonSql('u')}=ANY($1::uuid[]) AND u.is_active=TRUE AND u.is_suspended=FALSE
services/api/src/modules/newcomers/newcomers.service.ts:201:        const inviter = (await tx.query('SELECT person_id FROM user_accounts WHERE id = $1', [recipient])).rows[0]?.person_id;
services/api/src/modules/newcomers/newcomers.service.ts:220:      const user = (await tx.query('SELECT person_id FROM user_accounts WHERE id = $1', [userId])).rows[0];
services/api/src/modules/newcomers/newcomers.service.ts:443:        const joined = (await tx.query('SELECT person_id FROM user_accounts WHERE id = $1', [gcr.requester_user_id])).rows[0];
services/api/src/modules/newcomers/newcomers.service.ts:548:        `SELECT claimed_user_id, (SELECT person_id FROM user_accounts WHERE id = $2) AS joined FROM persons WHERE id = $1`, [personId, newId])).rows[0];
services/api/src/modules/notifications/notification-inbox.service.ts:473:    const me = (await this.db.query<{ person_id: string | null }>(`SELECT ${accountPersonSql('u')} AS person_id FROM user_accounts u WHERE id=$1`, [userId])).rows[0]?.person_id;
services/api/src/modules/distant-join/distant-join.service.ts:1999:      'SELECT person_id FROM user_accounts WHERE id = $1 AND is_active = TRUE AND NOT is_suspended AND deleted_at IS NULL',
services/api/src/modules/genealogy/family-codes.service.ts:336:    const sql = `SELECT person_id, is_active, is_suspended, deleted_at FROM user_accounts WHERE id = $1${lock ? ' FOR SHARE' : ''}`;
services/api/src/modules/calendar/calendar.service.ts:997:    const hosts=(await this.db.query(`SELECT u.id,${accountPersonSql('u')} AS person_id FROM user_accounts u WHERE u.id=ANY($1::uuid[]) AND ${accountPersonSql('u')} IS NOT NULL AND u.deleted_at IS NULL`,[others])).rows as Array<{id:string;person_id:string}>;
services/api/src/modules/calendar/calendar.service.ts:998:    const mine=(await this.db.query(`SELECT ${accountPersonSql('u')} AS person_id FROM user_accounts u WHERE id=$1`,[actor.id])).rows[0]?.person_id??null;
services/api/src/modules/calendar/calendar.service.ts:1243:      const viewer=(await this.db.query(`SELECT ${accountPersonSql('u')} AS person_id,ARRAY(SELECT r.role FROM user_roles r WHERE r.user_id=u.id${selectedRoleSql('r')}) AS roles FROM user_accounts u WHERE u.id=$1`,[userId],client)).rows[0];
services/api/src/modules/genealogy/link.service.ts:94:    JOIN persons b ON b.id = COALESCE(lr.child_person_id, (SELECT person_id FROM user_accounts WHERE id = lr.child_account_id))
services/api/src/modules/change-requests/family-sending.service.ts:154:      const account = (await client.query('SELECT person_id FROM user_accounts WHERE id = $1', [userId])).rows[0];
services/api/src/modules/genealogy/guardian.service.ts:65:    const acct = await client.query<{ person_id: string | null }>(`SELECT ${accountPersonSql('u')} AS person_id FROM user_accounts u WHERE id=$1`, [row.guardian_account_id]);
services/api/src/modules/genealogy/duplicate.service.ts:659:        familySqlScopeEnabled() ? `SELECT u.id,u.person_id FROM user_accounts u WHERE u.person_id IN ($1,$2) OR EXISTS(SELECT 1 FROM family_memberships m WHERE m.account_id=u.id AND m.person_id IN ($1,$2)) ORDER BY u.id FOR UPDATE` : 'SELECT id, person_id FROM user_accounts WHERE person_id IN ($1, $2) ORDER BY id FOR UPDATE',
services/api/src/modules/change-requests/change-requests.service.ts:200:      const account = await client.query('SELECT person_id FROM user_accounts WHERE id = $1', [requesterUserId]);
services/api/src/modules/change-requests/change-requests.service.ts:1390:    const actorUserRes = await client.query('SELECT person_id FROM user_accounts WHERE id = $1', [actor.id]);
services/api/src/modules/genealogy/reviewer-independence.ts:48:    `SELECT ${accountPersonSql('reviewer')} AS person_id FROM user_accounts reviewer WHERE id = $1`,
services/api/src/modules/change-requests/family-add.service.ts:384:        `SELECT person_id, unlinked_profile FROM user_accounts
services/api/src/modules/change-requests/family-add.service.ts:466:        `SELECT person_id FROM user_accounts
services/api/src/modules/change-requests/family-add.service.ts:707:    const people = (await client.query('SELECT id, person_id FROM user_accounts WHERE id::text = ANY($1::text[])', [[...told.keys()]])).rows;
services/api/src/modules/change-requests/family-add.service.ts:715:      `SELECT person_id FROM user_accounts WHERE id = ANY($1::uuid[]) ORDER BY array_position($1::uuid[], id)`, [accounts],
services/api/src/modules/change-requests/family-add.service.ts:1000:          AND lr.created_person_id IS DISTINCT FROM (SELECT person_id FROM user_accounts WHERE id = $1)
services/api/src/modules/genealogy/person-photo.service.ts:147:      `SELECT u.id, ${accountPersonSql('u')} AS person_id FROM user_accounts u WHERE u.id = ANY($1::uuid[]) AND ${accountPersonSql('u')} IS NOT NULL`, [ids])).rows;
services/api/src/modules/profile/profile.service.ts:478:        'SELECT person_id, privacy_settings, analytics_opt_out FROM user_accounts WHERE id = $1 FOR UPDATE', [userId],
services/api/src/modules/profile/account-deletion.service.ts:91:        `SELECT id, person_id FROM user_accounts
services/api/src/modules/family-code-join/family-code-join.service.ts:1208:          'SELECT id, person_id, is_active, is_suspended, deleted_at FROM user_accounts WHERE id = $1 FOR UPDATE',
services/api/src/modules/auth/access-invites/access-invites.service.ts:117:          'SELECT person_id, is_active, is_suspended, deleted_at FROM user_accounts WHERE id = $1 FOR SHARE',
services/api/src/modules/chat/elder-answers.service.ts:242:        'SELECT person_id, is_active, is_suspended, deleted_at FROM user_accounts WHERE id = $1',
services/api/src/modules/chat/chat.service.ts:193:    const organizer = (await client.query<{ person_id: string; profile_visibility: string }>(`SELECT p.id AS person_id,p.profile_visibility FROM user_accounts u JOIN persons p ON p.id=${accountPersonSql('u')} AND NOT p.is_archived WHERE u.id=$1`, [event.host_user_id])).rows[0];
services/api/src/modules/chat/chat.service.ts:194:    const viewer = (await client.query<{ person_id: string }>(`SELECT ${accountPersonSql('u')} AS person_id FROM user_accounts u WHERE id=$1`, [user.id])).rows[0];
services/api/src/modules/chat/chat.service.ts:959:   const self=(await client.query(`SELECT ${accountPersonSql('u')} AS person_id FROM user_accounts u WHERE id=$1`,[user.id])).rows[0];
services/api/src/modules/claims/qr-joined.service.ts:31:  AND q.inviter_person_id IS DISTINCT FROM (SELECT person_id FROM user_accounts WHERE id = ${viewer})
services/api/src/modules/claims/qr-joined.service.ts:171:      'SELECT person_id FROM user_accounts WHERE id = $1 AND is_active AND NOT is_suspended AND deleted_at IS NULL', [accountId])).rows[0]?.person_id ?? null;
services/api/src/modules/claims/relative-invitations.service.ts:465:      `SELECT person_id, is_active, is_suspended, deleted_at, unlinked_profile FROM user_accounts WHERE id = $1${lock ? ' FOR UPDATE' : ''}`, [accountId])).rows[0];
services/api/src/modules/claims/person-invitations.service.ts:176:      const user = (await tx.query('SELECT id,phone_number,is_phone_verified,person_id FROM user_accounts WHERE id=$1 FOR SHARE', [requester.id])).rows[0];
services/api/src/modules/claims/claims.service.ts:1653:    const actorUserRes = await client.query('SELECT person_id FROM user_accounts WHERE id = $1', [actor.id]);
services/api/src/modules/claims/person-join.ts:212:        AND NOT EXISTS (${familySqlScopeEnabled() ? "SELECT 1 FROM family_memberships m WHERE m.account_id=$1 AND m.status='ACTIVE' AND m.person_id IS NOT NULL AND m.family_id=p.family_id" : 'SELECT 1 FROM user_accounts u WHERE u.id = $1 AND u.person_id IS NOT NULL'})`,
scripts/audit-family-places.sql:4:FROM user_accounts u JOIN persons p ON p.id = u.person_id
scripts/audit-family-places.sql:17:SELECT count(*) AS missing_legacy_places FROM user_accounts u JOIN persons p ON p.id=u.person_id
```

## Final verification

Expanded R10/R11 regression: 15/15 pass. Migration 171 upgrade/rollback and full migration upgrade suite: pass (1 and 8 tests). Disabled response/query-count parity: pass. Normal and strict TypeScript: pass. All seven architecture files and final notification/provider unit files: pass. Existing targeted integration neighbours passed through family-branches-review; the earlier long neighbour batch was interrupted by the usage limit, so later entries in that batch were not run. No full suite was run. Test logs are in /tmp/kft-several-results.

The final original-code run's result is recorded below. Implementation sources were restored afterward.

```text
      at Object.<anonymous> (several-family-notices-export.integration.spec.ts:185:86)

Test Suites: 1 failed, 1 total
Tests:       13 failed, 2 passed, 15 total
Snapshots:   0 total
Time:        15.943 s
Ran all test suites within paths "test/several-family-notices-export.integration.spec.ts".
```

Not done: R12, activation/deployment, mobile/admin screens, exhaustive race interleavings, and the interrupted neighbour batch’s remaining files. Keep the switch off. Next step: supervisor review of this uncommitted diff, then CI and the remaining neighbours before activation work. No commit SHA exists.
