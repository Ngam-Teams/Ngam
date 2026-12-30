-- ==============================================================================
-- SECURITY PATCH: REVOKE ANON EXECUTE ON INTERNAL TRIGGER & REVIEW HELPERS
-- Tarikh : 2026-12-30
-- Fail   : 20261230_revoke_anon_internal_trigger_helpers.sql
-- ==============================================================================
-- Menyekat panggilan RPC terus oleh `PUBLIC`, `anon`, dan `authenticated`
-- terhadap fungsi trigger dalaman & fungsi pembantu kira semula statistik ulasan
-- (trigger jadual tetap berjalan secara automatik oleh Postgres tanpa memerlukan
-- hak EXECUTE daripada pemanggil REST).

DO $$
BEGIN
  IF to_regprocedure('public.trg_fn_guard_booking_status_escalation()') IS NOT NULL THEN
    REVOKE ALL ON FUNCTION public.trg_fn_guard_booking_status_escalation() FROM PUBLIC, anon, authenticated;
    GRANT EXECUTE ON FUNCTION public.trg_fn_guard_booking_status_escalation() TO service_role;
  END IF;

  IF to_regprocedure('public.trg_fn_sync_business_review_stats()') IS NOT NULL THEN
    REVOKE ALL ON FUNCTION public.trg_fn_sync_business_review_stats() FROM PUBLIC, anon, authenticated;
    GRANT EXECUTE ON FUNCTION public.trg_fn_sync_business_review_stats() TO service_role;
  END IF;

  IF to_regprocedure('public.recompute_business_review_stats(uuid)') IS NOT NULL THEN
    REVOKE ALL ON FUNCTION public.recompute_business_review_stats(uuid) FROM PUBLIC, anon, authenticated;
    GRANT EXECUTE ON FUNCTION public.recompute_business_review_stats(uuid) TO service_role;
  END IF;
END $$;
