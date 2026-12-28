-- Subscriptions retain their origin; enabled readers quarantine ambiguous legacy rows.
ALTER TABLE notification_follows ADD COLUMN family_id UUID REFERENCES families(id);
UPDATE notification_follows f SET family_id=p.family_id FROM persons p WHERE p.id=f.person_id;
UPDATE notification_follows f SET family_id=b.family_id FROM branches b WHERE b.id=f.branch_id;
CREATE INDEX notification_follows_family_idx ON notification_follows(user_id,family_id,id);
UPDATE audit_outbox o SET family_id=b.family_id FROM notification_broadcasts b
 WHERE o.entity_type='NOTIFICATION_BROADCAST' AND o.entity_id=b.id::text AND o.family_id IS NULL;
UPDATE audit_outbox o SET family_id=p.family_id FROM profile_claims c JOIN persons p ON p.id=c.target_person_id
 WHERE o.entity_type='PROFILE_CLAIM' AND o.entity_id=c.id::text AND o.family_id IS NULL;
UPDATE audit_outbox o SET family_id=p.family_id FROM genealogy_change_requests r JOIN persons p ON p.id=r.target_person_id
 WHERE o.entity_type IN ('CHANGE_REQUEST','GENEALOGY_CHANGE_REQUEST') AND o.entity_id=r.id::text AND o.family_id IS NULL;
UPDATE notification_inbox n SET family_id=o.family_id FROM audit_outbox o WHERE o.id=n.outbox_id AND n.family_id IS NULL;
