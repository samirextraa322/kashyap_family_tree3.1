-- Run with autocommit, never inside the schema migration transaction.
SET lock_timeout = '2s';
SET statement_timeout = '5s';
WITH batch AS (SELECT f.id FROM notification_follows f
  LEFT JOIN persons p ON p.id=f.person_id LEFT JOIN branches b ON b.id=f.branch_id
  WHERE f.family_id IS NULL AND COALESCE(p.family_id,b.family_id) IS NOT NULL
  ORDER BY f.id LIMIT 500 FOR UPDATE OF f SKIP LOCKED)
UPDATE notification_follows f SET family_id=COALESCE(p.family_id,b.family_id)
FROM batch x LEFT JOIN notification_follows old ON old.id=x.id
LEFT JOIN persons p ON p.id=old.person_id LEFT JOIN branches b ON b.id=old.branch_id
WHERE f.id=x.id AND COALESCE(p.family_id,b.family_id) IS NOT NULL;
WITH batch AS (SELECT o.id,b.family_id AS family_id FROM audit_outbox o JOIN notification_broadcasts b ON o.entity_type='NOTIFICATION_BROADCAST' AND o.entity_id=b.id::text
 WHERE o.family_id IS NULL AND b.family_id IS NOT NULL ORDER BY o.id LIMIT 500 FOR UPDATE OF o SKIP LOCKED)
UPDATE audit_outbox o SET family_id=b.family_id FROM batch b WHERE o.id=b.id AND o.family_id IS NULL;
WITH batch AS (SELECT o.id,p.family_id AS family_id FROM audit_outbox o JOIN profile_claims c JOIN persons p ON p.id=c.target_person_id ON o.entity_type='PROFILE_CLAIM' AND o.entity_id=c.id::text
 WHERE o.family_id IS NULL AND p.family_id IS NOT NULL ORDER BY o.id LIMIT 500 FOR UPDATE OF o SKIP LOCKED)
UPDATE audit_outbox o SET family_id=b.family_id FROM batch b WHERE o.id=b.id AND o.family_id IS NULL;
WITH batch AS (SELECT o.id,p.family_id AS family_id FROM audit_outbox o JOIN genealogy_change_requests r JOIN persons p ON p.id=r.target_person_id ON o.entity_type IN ('CHANGE_REQUEST','GENEALOGY_CHANGE_REQUEST') AND o.entity_id=r.id::text
 WHERE o.family_id IS NULL AND p.family_id IS NOT NULL ORDER BY o.id LIMIT 500 FOR UPDATE OF o SKIP LOCKED)
UPDATE audit_outbox o SET family_id=b.family_id FROM batch b WHERE o.id=b.id AND o.family_id IS NULL;
WITH batch AS (SELECT n.id,o.family_id FROM notification_inbox n JOIN audit_outbox o ON o.id=n.outbox_id
 WHERE n.family_id IS NULL AND o.family_id IS NOT NULL ORDER BY n.id LIMIT 500 FOR UPDATE OF n SKIP LOCKED)
UPDATE notification_inbox n SET family_id=b.family_id FROM batch b WHERE n.id=b.id AND n.family_id IS NULL;
RESET lock_timeout;
RESET statement_timeout;
