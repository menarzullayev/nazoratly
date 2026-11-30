-- 0072_demo_clear_restrict (up)
-- Why: PostgreSQL 18 reports a delete blocked by an ON DELETE RESTRICT foreign key as SQLSTATE 23001 (restrict_violation);
--   17 and older report 23503 (foreign_key_violation). demo_clear() caught only the old code, so on 18 a real record that
--   references demo data surfaced as a raw database error instead of DM001. Both codes now lead to DM001.
-- CREATE OR REPLACE keeps the owner and the grants made in 0016.

CREATE OR REPLACE FUNCTION demo_clear() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_org      BIGINT := app_org_id();
  v_deleted  JSONB := '{}'::jsonb;
  v_blockers JSONB := '[]'::jsonb;
  v_n        BIGINT;
  v_t        TEXT;
  v_tbl      TEXT;
  v_con      TEXT;
BEGIN
  IF v_org IS NULL THEN RAISE EXCEPTION 'no organization in the session' USING ERRCODE = '42501'; END IF;

  SELECT count(*) INTO v_n FROM attendance a JOIN lessons l ON l.org_id = a.org_id AND l.id = a.lesson_id
   WHERE a.org_id = v_org AND l.is_demo AND NOT a.is_demo;
  IF v_n > 0 THEN v_blockers := v_blockers || jsonb_build_object('table', 'attendance', 'count', v_n); END IF;
  SELECT count(*) INTO v_n FROM group_schedules gs JOIN study_groups g ON g.org_id = gs.org_id AND g.id = gs.group_id
   WHERE gs.org_id = v_org AND g.is_demo AND NOT gs.is_demo;
  IF v_n > 0 THEN v_blockers := v_blockers || jsonb_build_object('table', 'group_schedules', 'count', v_n); END IF;
  SELECT count(*) INTO v_n FROM student_guardians sg JOIN students s ON s.org_id = sg.org_id AND s.id = sg.student_id
   WHERE sg.org_id = v_org AND s.is_demo;
  IF v_n > 0 THEN v_blockers := v_blockers || jsonb_build_object('table', 'student_guardians', 'count', v_n); END IF;
  IF jsonb_array_length(v_blockers) > 0 THEN
    RAISE EXCEPTION 'demo data is referenced by real records' USING ERRCODE = 'DM001', DETAIL = v_blockers::text;
  END IF;

  BEGIN
    FOREACH v_t IN ARRAY ARRAY['attendance','payment_allocations','lead_interactions','leads','lead_sources','waitlist_entries',
                               'charges','payments','expenses','enrollments','lessons','group_schedules','study_groups',
                               'courses','teachers','students'] LOOP
      EXECUTE format('WITH d AS (DELETE FROM %I WHERE org_id = $1 AND is_demo RETURNING 1) SELECT count(*) FROM d', v_t)
        INTO v_n USING v_org;
      IF v_n > 0 THEN v_deleted := v_deleted || jsonb_build_object(v_t, v_n); END IF;
    END LOOP;
  EXCEPTION WHEN foreign_key_violation OR restrict_violation THEN
    GET STACKED DIAGNOSTICS v_tbl = TABLE_NAME, v_con = CONSTRAINT_NAME;
    RAISE EXCEPTION 'demo data is referenced by real records' USING ERRCODE = 'DM001',
      DETAIL = jsonb_build_array(jsonb_build_object('table', v_tbl, 'constraint', v_con))::text;
  END;
  RETURN v_deleted;
END $$;
