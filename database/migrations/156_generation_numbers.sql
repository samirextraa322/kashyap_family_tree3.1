-- A parent is one generation above the child and spouses are equal, inside one family. The number belongs to a
-- connected tree, not to a family or a branch: one branch may hold several unconnected trees.

-- Gives people new numbers and carries along everything that stores "this branch, generation N" and can still
-- act: follows, notices, branch generation names, and the guest choice of events that are not over. When one
-- number is shared by trees that move differently, it follows the tree of whoever chose it (a branch name, which
-- nobody's tree chose, follows most of the people who had the number).
-- p_moves: [{"id": person, "to": number}]. Also used by the API.
CREATE OR REPLACE FUNCTION kft_move_generation_numbers(p_family uuid, p_moves jsonb) RETURNS integer
LANGUAGE plpgsql AS $$
DECLARE
  moved integer;
  r record;
  copy uuid;
BEGIN
  CREATE TEMP TABLE IF NOT EXISTS kft_gen_new (id uuid PRIMARY KEY, n int NOT NULL);
  CREATE TEMP TABLE IF NOT EXISTS kft_gen_before (person_id uuid PRIMARY KEY, branch_id uuid, old_n int, new_n int);
  CREATE TEMP TABLE IF NOT EXISTS kft_gen_names (branch_id uuid, old_n int, new_n int, name_nepali varchar(100),
    name_english varchar(100), description text, version int);
  TRUNCATE kft_gen_new, kft_gen_before, kft_gen_names;
  INSERT INTO kft_gen_new SELECT m.id, m."to" FROM jsonb_to_recordset(p_moves) AS m(id uuid, "to" int)
    ON CONFLICT DO NOTHING;
  -- People added by this very transaction were not "generation N" to anybody before it.
  INSERT INTO kft_gen_before
    SELECT p.id, p.branch_id, p.generation, COALESCE(m.n, p.generation)
      FROM persons p LEFT JOIN kft_gen_new m ON m.id = p.id
     WHERE p.family_id = p_family AND p.generation IS NOT NULL AND p.is_archived = FALSE
       AND p.created_at < transaction_timestamp();

  CREATE OR REPLACE FUNCTION pg_temp.kft_gen_of(p_branch uuid, p_n int, p_owner uuid) RETURNS int
  LANGUAGE plpgsql AS $f$
  DECLARE lo int; hi int; result int;
  BEGIN
    SELECT min(new_n), max(new_n) INTO lo, hi FROM kft_gen_before
      WHERE old_n = p_n AND (p_branch IS NULL OR branch_id = p_branch);
    IF lo IS NULL THEN
      -- Nobody has this number: it moves only when everybody there moves alike.
      SELECT min(new_n - old_n), max(new_n - old_n) INTO lo, hi FROM kft_gen_before
        WHERE p_branch IS NULL OR branch_id = p_branch;
      result := CASE WHEN lo = hi THEN p_n + lo ELSE p_n END;
    ELSIF lo = hi THEN
      result := lo;
    ELSIF p_owner IS NULL THEN
      -- A branch's name for the number belongs to nobody's tree: it goes where most of those who had it went.
      SELECT new_n INTO result FROM kft_gen_before WHERE old_n = p_n AND (p_branch IS NULL OR branch_id = p_branch)
        GROUP BY new_n ORDER BY count(*) DESC, abs(new_n - p_n) DESC LIMIT 1;
    ELSE
      SELECT p_n + b.new_n - b.old_n INTO result FROM user_accounts u
        JOIN kft_gen_before b ON b.person_id = u.person_id WHERE u.id = p_owner;
    END IF;
    RETURN CASE WHEN result BETWEEN 1 AND 100 THEN result ELSE p_n END;
  END $f$;

  -- Follows. The key holds the number too, and a person may not follow the same number twice.
  CREATE TEMP TABLE IF NOT EXISTS kft_gen_follows (id uuid PRIMARY KEY, n int, key text);
  TRUNCATE kft_gen_follows;
  INSERT INTO kft_gen_follows
    SELECT x.id, x.n, x.branch_id::text || ':' || x.n FROM (
      SELECT f.id, f.branch_id, f.generation, pg_temp.kft_gen_of(f.branch_id, f.generation, f.user_id) AS n
        FROM notification_follows f JOIN branches b ON b.id = f.branch_id
       WHERE f.target_type = 'GENERATION' AND b.family_id = p_family) x
     WHERE x.n <> x.generation;
  UPDATE notification_follows f SET target_key = '~' || f.id, generation = g.n FROM kft_gen_follows g WHERE f.id = g.id;
  FOR r IN SELECT g.id, g.key, f.user_id FROM kft_gen_follows g JOIN notification_follows f ON f.id = g.id LOOP
    IF EXISTS (SELECT 1 FROM notification_follows WHERE user_id = r.user_id AND target_type = 'GENERATION' AND target_key = r.key) THEN
      DELETE FROM notification_follows WHERE id = r.id;
    ELSE
      UPDATE notification_follows SET target_key = r.key WHERE id = r.id;
    END IF;
  END LOOP;

  -- Notices. Who may still read a sent one is decided by this number, so it keeps meaning the same people.
  UPDATE notification_broadcasts b SET generation = pg_temp.kft_gen_of(b.branch_id, b.generation, b.created_by_user_id)
   WHERE b.scope = 'GENERATION' AND b.family_id = p_family
     AND b.generation <> pg_temp.kft_gen_of(b.branch_id, b.generation, b.created_by_user_id);

  -- What was sent is kept as it is (it cannot be changed): the event points at a copy with the new number.
  FOR r IN SELECT e.id AS event_id, e.version, a.id AS preview_id, (a.selection->>'generation')::int AS old_n,
                  pg_temp.kft_gen_of((a.selection->>'branchId')::uuid, (a.selection->>'generation')::int, e.host_user_id) AS new_n
             FROM calendar_events e JOIN calendar_audience_previews a ON a.id = e.audience_preview_id
            WHERE e.family_id = p_family AND e.lifecycle_state = 'ACTIVE' AND a.selection->>'type' = 'GENERATION'
              AND (e.starts_at IS NULL OR e.starts_at > now() - interval '1 day')
  LOOP
    CONTINUE WHEN r.new_n = r.old_n;
    INSERT INTO calendar_audience_previews (actor_id, selection, audience_scope, branch_id, basis, fingerprint,
        preview_context, expires_at, event_id, event_version, consumed_at, send_context)
      SELECT actor_id, jsonb_set(selection, '{generation}', to_jsonb(r.new_n)), audience_scope, branch_id,
             jsonb_set(basis, '{selection,generation}', to_jsonb(r.new_n)), fingerprint, preview_context,
             clock_timestamp() + interval '1 minute', r.event_id, r.version, clock_timestamp(), preview_context
        FROM calendar_audience_previews WHERE id = r.preview_id
      RETURNING id INTO copy;
    UPDATE calendar_events SET audience_preview_id = copy WHERE id = r.event_id;
  END LOOP;

  -- Branch generation names. Taken out and put back, so that two neighbouring numbers never collide.
  INSERT INTO kft_gen_names
    SELECT c.branch_id, c.generation, pg_temp.kft_gen_of(c.branch_id, c.generation, NULL), c.name_nepali,
           c.name_english, c.description, c.version
      FROM branch_generation_catalogue c JOIN branches b ON b.id = c.branch_id WHERE b.family_id = p_family;
  -- Two names for one number: the name that is there already, or else the one from the lower number, gets it and the
  -- other keeps its own number. That may take the place of a third name, so again until nothing collides. No name
  -- is ever lost: at the latest all of them stay where they were.
  LOOP
    UPDATE kft_gen_names a SET new_n = a.old_n
     WHERE a.new_n <> a.old_n AND EXISTS (SELECT 1 FROM kft_gen_names b
       WHERE b.branch_id = a.branch_id AND b.new_n = a.new_n AND b.old_n <> a.old_n
         AND (b.new_n = b.old_n OR b.old_n < a.old_n));
    EXIT WHEN NOT FOUND;
  END LOOP;
  DELETE FROM kft_gen_names WHERE old_n = new_n;
  DELETE FROM branch_generation_catalogue c USING kft_gen_names g WHERE c.branch_id = g.branch_id AND c.generation = g.old_n;
  FOR r IN SELECT * FROM kft_gen_names ORDER BY branch_id, new_n LOOP
    r.version := GREATEST(r.version, COALESCE((SELECT max(version) FROM branch_administration_revisions
                                                WHERE branch_id = r.branch_id AND generation = r.new_n), 0)) + 1;
    INSERT INTO branch_administration_revisions (branch_id, generation, version, new_value, reason)
      VALUES (r.branch_id, r.new_n, r.version, jsonb_build_object('generation', r.new_n, 'nameNepali', r.name_nepali,
              'nameEnglish', r.name_english, 'description', r.description, 'version', r.version),
              'Generation numbers moved in this family');
    INSERT INTO branch_generation_catalogue (branch_id, generation, name_nepali, name_english, description, version)
      VALUES (r.branch_id, r.new_n, r.name_nepali, r.name_english, r.description, r.version);
  END LOOP;

  -- persons.version is left alone: an open correction must not become stale because the tree was renumbered.
  UPDATE persons p SET generation = m.n, updated_at = NOW()
    FROM kft_gen_new m WHERE p.id = m.id AND p.family_id = p_family AND p.generation IS DISTINCT FROM m.n;
  GET DIAGNOSTICS moved = ROW_COUNT;
  RETURN moved;
END $$;

-- What the repair below changed, for the down file.
CREATE TABLE IF NOT EXISTS generation_repair_156 (
  person_id uuid PRIMARY KEY REFERENCES persons(id) ON DELETE CASCADE,
  family_id uuid NOT NULL,
  old_generation int NOT NULL,
  new_generation int NOT NULL
);

-- Repair, for families started in the app only. The first family's numbers were entered by people and are not
-- touched. A tree with nothing wrong is not touched. A tree where one person would need two numbers keeps all
-- of its numbers and is recorded. A repaired tree keeps its lowest number.
DO $$
DECLARE
  first_family constant uuid := '00000000-0000-4000-8000-000000000001';
  seed uuid;
  fam uuid;
  step int;
  shift int;
  added int;
  skipped int := 0;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'));
  DROP TABLE IF EXISTS kft_edges, kft_bad, kft_tree, kft_seen, kft_fix;
  -- Both ways round: "other" is "off" generations below "id".
  CREATE TEMP TABLE kft_edges AS
    SELECT e.a AS id, e.b AS other, e.off, pa.family_id
      FROM (SELECT parent_id AS a, child_id AS b, 1 AS off FROM parent_links
            UNION ALL SELECT child_id, parent_id, -1 FROM parent_links
            UNION ALL SELECT person_id, spouse_id, 0 FROM spouse_links WHERE status <> 'CANCELLED'
            UNION ALL SELECT spouse_id, person_id, 0 FROM spouse_links WHERE status <> 'CANCELLED') e
      JOIN persons pa ON pa.id = e.a
      JOIN persons pb ON pb.id = e.b AND pb.family_id = pa.family_id
     WHERE pa.family_id <> first_family;
  CREATE INDEX ON kft_edges (id);
  CREATE TEMP TABLE kft_bad AS
    SELECT DISTINCT e.id, e.family_id FROM kft_edges e
      JOIN persons a ON a.id = e.id JOIN persons b ON b.id = e.other
     WHERE b.generation <> a.generation + e.off;
  CREATE TEMP TABLE kft_tree (id uuid PRIMARY KEY, off int NOT NULL, depth int NOT NULL);
  CREATE INDEX ON kft_tree (depth);
  CREATE TEMP TABLE kft_seen (id uuid PRIMARY KEY);
  CREATE TEMP TABLE kft_fix (id uuid PRIMARY KEY, family_id uuid, n int);

  LOOP
    SELECT b.id, b.family_id INTO seed, fam FROM kft_bad b
      WHERE NOT EXISTS (SELECT 1 FROM kft_seen s WHERE s.id = b.id) LIMIT 1;
    EXIT WHEN NOT FOUND;
    TRUNCATE kft_tree;
    INSERT INTO kft_tree VALUES (seed, 0, 0);
    step := 0;
    LOOP
      INSERT INTO kft_tree
        SELECT DISTINCT ON (e.other) e.other, t.off + e.off, step + 1
          FROM kft_tree t JOIN kft_edges e ON e.id = t.id WHERE t.depth = step
        ON CONFLICT DO NOTHING;
      GET DIAGNOSTICS added = ROW_COUNT;
      EXIT WHEN added = 0;
      step := step + 1;
    END LOOP;
    INSERT INTO kft_seen SELECT id FROM kft_tree ON CONFLICT DO NOTHING;

    SELECT min(p.generation) - min(t.off) INTO shift FROM kft_tree t JOIN persons p ON p.id = t.id WHERE p.generation IS NOT NULL;
    IF EXISTS (SELECT 1 FROM kft_tree t JOIN kft_edges e ON e.id = t.id JOIN kft_tree o ON o.id = e.other
                WHERE o.off <> t.off + e.off)
       OR EXISTS (SELECT 1 FROM kft_tree WHERE off + shift > 100) THEN
      skipped := skipped + 1;
      INSERT INTO audit_outbox (action, entity_type, entity_id, new_value)
        SELECT 'GENERATION_REPAIR_SKIPPED', 'FAMILY', fam::text, jsonb_build_object('personId', seed)
         WHERE NOT EXISTS (SELECT 1 FROM audit_outbox WHERE action = 'GENERATION_REPAIR_SKIPPED' AND entity_id = fam::text
                             AND new_value->>'personId' = seed::text);
      CONTINUE;
    END IF;
    INSERT INTO kft_fix SELECT t.id, fam, t.off + shift FROM kft_tree t JOIN persons p ON p.id = t.id
     WHERE p.generation IS NOT NULL AND p.generation <> t.off + shift;
  END LOOP;

  INSERT INTO generation_repair_156 (person_id, family_id, old_generation, new_generation)
    SELECT f.id, f.family_id, p.generation, f.n FROM kft_fix f JOIN persons p ON p.id = f.id
    ON CONFLICT (person_id) DO UPDATE SET new_generation = EXCLUDED.new_generation;
  FOR fam IN SELECT DISTINCT family_id FROM kft_fix LOOP
    PERFORM kft_move_generation_numbers(fam, (SELECT jsonb_agg(jsonb_build_object('id', id, 'to', n)) FROM kft_fix WHERE family_id = fam));
  END LOOP;

  RAISE NOTICE 'generation repair: % people renumbered, % contradicting trees left alone', (SELECT count(*) FROM kft_fix), skipped;
  DROP TABLE kft_edges, kft_bad, kft_tree, kft_seen, kft_fix;
END $$;
