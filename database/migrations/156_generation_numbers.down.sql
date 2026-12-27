-- Puts back the old number of everybody the repair changed whose number is still the one it gave, and moves the
-- stored "generation N" choices back with them. It cannot bring back: people added or renumbered since (they keep
-- their numbers, so a tree that grew after the repair can come out uneven), a follow dropped as a duplicate, a
-- number that trees sharing a branch moved differently, or branch-name version numbers and history (append-only).
DO $$
DECLARE fam uuid;
BEGIN
  IF to_regclass('generation_repair_156') IS NULL THEN RETURN; END IF;
  PERFORM pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'));
  FOR fam IN SELECT DISTINCT family_id FROM generation_repair_156 LOOP
    PERFORM kft_move_generation_numbers(fam, COALESCE((SELECT jsonb_agg(jsonb_build_object('id', r.person_id, 'to', r.old_generation))
      FROM generation_repair_156 r JOIN persons p ON p.id = r.person_id AND p.generation = r.new_generation
     WHERE r.family_id = fam), '[]'::jsonb));
  END LOOP;
END $$;
DROP TABLE IF EXISTS generation_repair_156;
DROP FUNCTION IF EXISTS kft_move_generation_numbers(uuid, jsonb);
