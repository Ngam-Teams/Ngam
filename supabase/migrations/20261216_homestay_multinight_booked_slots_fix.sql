-- ==============================================================================
-- BOOKING: FIX MULTI-NIGHT HOMESTAY OVERLAP & ROOM_ID IN GET_BOOKED_SLOTS
-- Tarikh : 2026-12-16
-- Fail   : 20261216_homestay_multinight_booked_slots_fix.sql
-- ==============================================================================
-- Tujuan:
-- 1. Pulangkan `room_id` & `room_name` dalam RPC `get_booked_slots` supaya homestay
--    berbilang unit/bilik dapat menyekat unit yang tepat secara berasingan.
-- 2. Sertakan penginapan bermalam yang sedang berlangsung (check-in semalam atau
--    sebelumnya tetapi `check_out_date > CURRENT_DATE`) supaya malam yang masih
--    dihuni TIDAK terbuka untuk tempahan berganda (double-booking).
-- Idempotent: selamat dijalankan berulang kali.

CREATE OR REPLACE FUNCTION public.get_booked_slots(p_business_id uuid)
RETURNS TABLE (
  id               uuid,
  booking_date     date,
  booking_time     varchar,
  staff_id         uuid,
  status           varchar,
  created_at       timestamptz,
  booking_metadata jsonb
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    b.id,
    b.booking_date,
    b.booking_time::varchar,
    b.staff_id,
    b.status::varchar,
    b.created_at,
    jsonb_build_object(
      'provider_name',            b.booking_metadata->>'provider_name',
      'court_id',                 b.booking_metadata->>'court_id',
      'court_name',               b.booking_metadata->>'court_name',
      'room_id',                  b.booking_metadata->>'room_id',
      'room_name',                b.booking_metadata->>'room_name',
      'staff_id',                 b.booking_metadata->>'staff_id',
      'estimated_duration_mins',  b.booking_metadata->'estimated_duration_mins',
      'duration_hours',           b.booking_metadata->'duration_hours',
      'nights_count',             b.booking_metadata->'nights_count',
      'check_in_date',            b.booking_metadata->>'check_in_date',
      'check_out_date',           b.booking_metadata->>'check_out_date'
    )
  FROM public.bookings b
  WHERE b.business_id = p_business_id
    AND (
      b.booking_date >= CURRENT_DATE
      OR (
        NULLIF(TRIM(COALESCE(b.booking_metadata->>'check_out_date', '')), '') IS NOT NULL
        AND (b.booking_metadata->>'check_out_date') ~ '^\d{4}-\d{2}-\d{2}$'
        AND (b.booking_metadata->>'check_out_date')::date > CURRENT_DATE
      )
    )
    AND b.status NOT IN ('cancelled', 'rejected', 'declined', 'no_show')
    AND NOT (b.status = 'holding' AND b.created_at < now() - interval '10 minutes');
$$;

REVOKE ALL ON FUNCTION public.get_booked_slots(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_booked_slots(uuid) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
