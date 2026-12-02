-- ==============================================================================
-- BOOKING: AUTO-EXPIRE UNPAID PREPAID BOOKING HOLDS
-- Tarikh : 2026-12-02
-- Fail   : 20261202_expire_unpaid_booking_holds.sql
-- ==============================================================================
-- Tujuan:
--   1. Menyediakan RPC SECURITY DEFINER `public.expire_unpaid_booking_holds(p_hold_minutes)`
--      untuk menukar tempahan prabayar (`status = 'holding'` yang mempunyai `short_ref`)
--      yang telah melebihi tempoh bayaran (lalai: 10 minit) kepada `status = 'cancelled'`
--      supaya rekod dipindahkan kemas ke Sejarah pelanggan dan slot dilepaskan.
--   2. Memadam kunci sementara Step 1 (tanpa `short_ref`) yang terbiar melebihi tempoh.
--   3. Menjadualkan tugasan `pg_cron` setiap 5 minit secara automatik (jika tersedia).
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.expire_unpaid_booking_holds(
  p_hold_minutes INTEGER DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_hold_mins INTEGER := GREATEST(5, COALESCE(p_hold_minutes, 10));
  v_cancelled_count INTEGER := 0;
  v_deleted_drafts INTEGER := 0;
BEGIN
  -- 1. Cancel expired prepaid bookings (those that reached payment & have a short_ref/booking_id)
  UPDATE public.bookings
  SET status = 'cancelled',
      booking_metadata = COALESCE(booking_metadata, '{}'::jsonb) || jsonb_build_object(
        'cancellation_reason', 'Tamat Tempoh Pembayaran (Auto-Expired)',
        'cancelled_at', NOW()
      )
  WHERE status = 'holding'
    AND LOWER(COALESCE(booking_metadata->>'payment_status', 'pending')) <> 'paid'
    AND (
      NULLIF(TRIM(COALESCE(booking_metadata->>'short_ref', '')), '') IS NOT NULL
      OR NULLIF(TRIM(COALESCE(booking_metadata->>'booking_id', '')), '') IS NOT NULL
    )
    AND (
      (
        NULLIF(TRIM(COALESCE(booking_metadata->>'payment_expires_at', '')), '') IS NOT NULL
        AND (booking_metadata->>'payment_expires_at')::timestamptz < NOW()
      )
      OR (
        NULLIF(TRIM(COALESCE(booking_metadata->>'payment_expires_at', '')), '') IS NULL
        AND created_at < (NOW() - make_interval(mins => v_hold_mins))
      )
    );
  GET DIAGNOSTICS v_cancelled_count = ROW_COUNT;

  -- 2. Clean up abandoned Step 1 browsing holds (never reached payment, no short_ref)
  DELETE FROM public.bookings
  WHERE status = 'holding'
    AND NULLIF(TRIM(COALESCE(booking_metadata->>'short_ref', '')), '') IS NULL
    AND NULLIF(TRIM(COALESCE(booking_metadata->>'booking_id', '')), '') IS NULL
    AND created_at < (NOW() - make_interval(mins => v_hold_mins));
  GET DIAGNOSTICS v_deleted_drafts = ROW_COUNT;

  RETURN jsonb_build_object(
    'ok', true,
    'hold_minutes', v_hold_mins,
    'expired_prepaid_bookings', v_cancelled_count,
    'cleaned_browsing_holds', v_deleted_drafts
  );
END;
$$;

REVOKE ALL ON FUNCTION public.expire_unpaid_booking_holds(INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.expire_unpaid_booking_holds(INTEGER) TO authenticated, service_role;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule('ngam_expire_unpaid_booking_holds')
    WHERE EXISTS (
      SELECT 1 FROM cron.job WHERE jobname = 'ngam_expire_unpaid_booking_holds'
    );

    PERFORM cron.schedule(
      'ngam_expire_unpaid_booking_holds',
      '*/5 * * * *',
      'SELECT public.expire_unpaid_booking_holds(10);'
    );
  END IF;
EXCEPTION
  WHEN OTHERS THEN
    NULL;
END $$;
