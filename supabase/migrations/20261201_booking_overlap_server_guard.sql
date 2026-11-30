-- ==============================================================================
-- BOOKING: SERVER-SIDE OVERLAP GUARD (SAME SLOT + SAME STAFF) & DURATION IN SLOT RPC
-- Tarikh : 2026-12-01
-- Fail   : 20261201_booking_overlap_server_guard.sql
-- ==============================================================================
-- MASALAH:
--  1. Semakan slot hanya dibuat di app (client). Dua tempahan berasingan boleh
--     lepas untuk masa + staf yang sama (race / app lama / tempahan duration panjang).
--  2. RPC `get_booked_slots` tidak memulangkan `estimated_duration_mins`,
--     jadi tempahan 3 jam hanya dikira menghalang 1 jam oleh pelanggan lain.
-- PENYELESAIAN:
--  A. RPC kini memulangkan duration / nights / check-out (masih tanpa nama/telefon).
--  B. Trigger `trg_prevent_booking_overlap` menolak (ERRCODE 23505) tempahan pelanggan
--     yang bertindih masa dengan tempahan aktif lain bagi staf yang sama.
--     Perniagaan tanpa staf berdaftar (1 sumber) turut dilindungi.
--     Tempahan penginapan (overnight) & tempahan merchant/walk-in tidak disekat.
-- ==============================================================================

-- A. RPC with duration info -----------------------------------------------------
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
      'staff_id',                 b.booking_metadata->>'staff_id',
      'estimated_duration_mins',  b.booking_metadata->'estimated_duration_mins',
      'duration_hours',           b.booking_metadata->'duration_hours',
      'nights_count',             b.booking_metadata->'nights_count',
      'check_out_date',           b.booking_metadata->>'check_out_date'
    )
  FROM public.bookings b
  WHERE b.business_id = p_business_id
    AND b.booking_date >= CURRENT_DATE
    AND b.status NOT IN ('cancelled', 'rejected', 'declined', 'no_show')
    AND NOT (b.status = 'holding' AND b.created_at < now() - interval '10 minutes');
$$;

REVOKE ALL ON FUNCTION public.get_booked_slots(uuid) FROM public;
GRANT EXECUTE ON FUNCTION public.get_booked_slots(uuid) TO anon, authenticated;

-- B. Overlap guard trigger ------------------------------------------------------
CREATE OR REPLACE FUNCTION public.booking_start_minutes(p_time text)
RETURNS integer
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE
    WHEN p_time ~ '^\s*\d{1,2}:\d{2}'
    THEN (substring(p_time from '^\s*(\d{1,2}):')::int * 60)
       + substring(p_time from '^\s*\d{1,2}:(\d{2})')::int
    ELSE NULL
  END;
$$;

CREATE OR REPLACE FUNCTION public.booking_duration_minutes(p_meta jsonb)
RETURNS integer
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT GREATEST(
    60,
    COALESCE(
      NULLIF(p_meta->>'estimated_duration_mins', '')::numeric,
      NULLIF(p_meta->>'duration_hours', '')::numeric * 60,
      60
    )::int
  );
$$;

CREATE OR REPLACE FUNCTION public.prevent_booking_overlap()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid       uuid := auth.uid();
  v_staff     uuid;
  v_start     integer;
  v_end       integer;
  v_conflicts integer;
  v_has_staff boolean;
BEGIN
  -- Only guard active bookings.
  IF NEW.status NOT IN ('holding', 'pending', 'confirmed', 'in_progress') THEN
    RETURN NEW;
  END IF;

  -- Skip: service role / merchant-created (walk-ins, manual) bookings.
  IF v_uid IS NULL THEN RETURN NEW; END IF;
  IF NOT (
    NEW.customer_id = v_uid
    OR (NEW.booking_metadata->>'customer_auth_id') = v_uid::text
  ) THEN
    RETURN NEW;
  END IF;

  -- Skip: overnight stays (date-range based, handled by the app).
  IF NEW.booking_metadata ? 'nights_count' OR NEW.booking_metadata ? 'check_out_date' THEN
    RETURN NEW;
  END IF;

  v_start := public.booking_start_minutes(NEW.booking_time);
  IF v_start IS NULL THEN RETURN NEW; END IF;
  v_end := v_start + public.booking_duration_minutes(NEW.booking_metadata);

  v_staff := COALESCE(
    NEW.staff_id,
    NULLIF(NEW.booking_metadata->>'staff_id', '')::uuid
  );

  IF v_staff IS NULL THEN
    -- "Any staff": only enforce when the business has no registered staff (single resource).
    SELECT EXISTS (
      SELECT 1 FROM public.team_members tm
      WHERE tm.business_id = NEW.business_id AND tm.status = 'active'
    ) INTO v_has_staff;
    IF v_has_staff THEN RETURN NEW; END IF;
  END IF;

  SELECT count(*) INTO v_conflicts
  FROM public.bookings b
  WHERE b.business_id = NEW.business_id
    AND b.booking_date = NEW.booking_date
    AND b.id <> NEW.id
    AND b.status IN ('holding', 'pending', 'confirmed', 'in_progress')
    AND NOT (b.status = 'holding' AND b.created_at < now() - interval '10 minutes')
    AND NOT (b.booking_metadata ? 'nights_count')
    AND (
      v_staff IS NULL
      OR COALESCE(b.staff_id, NULLIF(b.booking_metadata->>'staff_id', '')::uuid) = v_staff
    )
    AND public.booking_start_minutes(b.booking_time) IS NOT NULL
    AND public.booking_start_minutes(b.booking_time) < v_end
    AND public.booking_start_minutes(b.booking_time)
        + public.booking_duration_minutes(b.booking_metadata) > v_start;

  IF v_conflicts > 0 THEN
    RAISE EXCEPTION 'SLOT_ALREADY_BOOKED: this time slot (and staff) is already taken'
      USING ERRCODE = '23505';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_prevent_booking_overlap ON public.bookings;
CREATE TRIGGER trg_prevent_booking_overlap
  BEFORE INSERT OR UPDATE OF status, booking_date, booking_time, staff_id, booking_metadata
  ON public.bookings
  FOR EACH ROW
  EXECUTE FUNCTION public.prevent_booking_overlap();
