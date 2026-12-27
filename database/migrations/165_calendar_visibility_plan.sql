-- The application supplies its single shared branch rule as SQL, with $1/$2
-- placeholders for viewer/event. No request values are interpolated into it.
-- PL/pgSQL is intentionally not inlined: while no active branch is private,
-- the recursive graph is never even planned. This is SECURITY INVOKER.
-- STABLE keeps the gate, graph and caller on the same statement snapshot.
-- Recursive cardinality estimates trigger costly JIT despite tiny real graphs;
-- disable it only inside this function, leaving the caller's setting untouched.
CREATE FUNCTION calendar_hidden_event_hosts(p_graph text, p_viewer uuid DEFAULT NULL, p_event uuid DEFAULT NULL)
RETURNS TABLE(viewer_id uuid, host_id uuid)
LANGUAGE plpgsql STABLE SET jit = off AS $function$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM family_branches WHERE status='ACTIVE' AND is_private) THEN
    RETURN;
  END IF;
  RETURN QUERY EXECUTE p_graph USING p_viewer, p_event;
END;
$function$;
