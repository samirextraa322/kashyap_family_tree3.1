/** Caller-local projections shared by the directory and aggregate home reader. */
export const ownPlaceNameSql = (membership = 'm', language?: 'en'|'ne'): string =>
  `(SELECT full_name FROM person_names WHERE person_id=${membership}.person_id ${language ? `AND language='${language}'` : ''} ORDER BY is_primary DESC,id LIMIT 1)`;

export const placeAssignmentsSql = (account = '$1', membership = 'm'): string => `COALESCE((SELECT jsonb_agg(jsonb_build_object('role',r.role,'branchId',r.branch_id) ORDER BY r.role,r.branch_id)
  FROM user_roles r JOIN branches b ON b.id=r.branch_id WHERE r.user_id=${account} AND b.family_id=${membership}.family_id
  AND (NOT r.family_grant OR ${membership}.role IN ('OWNER','ADMIN'))
  AND r.role IN ('VERIFIED_MEMBER','BRANCH_ADMIN','BRANCH_VERIFIER','COMMUNITY_MODERATOR','CULTURAL_HISTORIAN')
  AND (r.role<>'VERIFIED_MEMBER' OR r.branch_id=(SELECT branch_id FROM persons WHERE id=${membership}.person_id))),'[]')`;

/** No family writes or whole-tree walks. Token is an opaque invalidation hint, never authority. */
export const placeVersionSql = (account = '$1', membership = 'm', family = 'f'): string => `md5(jsonb_build_array(
  to_jsonb(${membership}), ${family}.status, ${family}.picture_asset_id,
  (SELECT to_jsonb(p) FROM persons p WHERE p.id=${membership}.person_id),
  (SELECT jsonb_agg(to_jsonb(n) ORDER BY n.id) FROM person_names n WHERE n.person_id=${membership}.person_id),
  ${placeAssignmentsSql(account,membership)},
  (SELECT jsonb_agg(to_jsonb(b) ORDER BY b.id) FROM branches b WHERE b.family_id=${family}.id AND
    (b.id=(SELECT branch_id FROM persons WHERE id=${membership}.person_id) OR EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=${account} AND r.branch_id=b.id))),
  (SELECT jsonb_agg(to_jsonb(b) ORDER BY b.id) FROM family_branches b WHERE b.family_id=${family}.id),
  (SELECT jsonb_agg(to_jsonb(br) ORDER BY br.branch_id,br.person_id) FROM family_branch_roots br WHERE br.family_id=${family}.id),
  (SELECT jsonb_agg(to_jsonb(ba) ORDER BY ba.branch_id) FROM family_branch_admins ba JOIN family_branches fb ON fb.id=ba.branch_id WHERE ba.account_id=${account} AND fb.family_id=${family}.id),
  (SELECT jsonb_agg(to_jsonb(a) ORDER BY a.setting_key) FROM application_settings a WHERE a.setting_key LIKE 'visibility.%'),
  (SELECT jsonb_agg(to_jsonb(q) ORDER BY q.id) FROM family_code_join_requests q WHERE q.account_id=${account} AND q.family_id=${family}.id)
)::text)`;
