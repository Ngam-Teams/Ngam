-- ==============================================================================
-- HOTFIX: COURT BOOKING OVERLAP GUARD & NON-UUID STAFF_ID SAFE CAST
-- Tarikh : 2026-12-02
-- Fail   : 20261202_fix_booking_overlap_court_id.sql
-- ==============================================================================
-- Punca ralat:
--   Trigger `prevent_booking_overlap()` menjalankan `NULLIF(booking_metadata->>'staff_id', '')::uuid`.
--   Apabila tempahan gelanggang (Futsal/Badminton/Sukan) menghantar ID gelanggang bukan-UUID
--   (cth. `court_1764...`), Postgres melempar ralat `22P02: invalid input syntax for type uuid`
--   dan menyekat semua tempahan gelanggang.
--
-- Pembaikan:
--   1. Tambah `court_id` & `court_name` ke dalam RPC `get_booked_slots`.
--   2. Guna perbandingan teks selamat (tanpa paksaan `::uuid`) dalam `prevent_booking_overlap()`
--      serta asingkan semakan pertindihan mengikut gelanggang (`court_id` / `court_name`)
--      supaya Court 1 dan Court 2 pada masa yang sama tidak saling menyekat.
-- ==============================================================================

-- 1. Kemas kini RPC get_booked_slots untuk memulangkan court_id & court_name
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

-- 2. Kemas kini trigger prevent_booking_overlap agar selamat untuk gelanggang & bukan-UUID
CREATE OR REPLACE FUNCTION public.prevent_booking_overlap()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid         uuid := auth.uid();
  v_resource_id text;
  v_start       integer;
  v_end         integer;
  v_conflicts   integer;
  v_has_staff   boolean;
  v_is_court    boolean;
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

  -- Safe text resource key: court_id > staff_id (UUID or metadata text) > lower(court_name)
  v_is_court := (NEW.booking_metadata ? 'court_id') OR (NEW.booking_metadata ? 'court_name');
  v_resource_id := NULLIF(TRIM(COALESCE(
    NEW.booking_metadata->>'court_id',
    NEW.staff_id::text,
    NEW.booking_metadata->>'staff_id',
    CASE WHEN v_is_court THEN LOWER(COALESCE(NEW.booking_metadata->>'court_name', '')) ELSE NULL END
  )), '');

  IF v_resource_id IS NULL THEN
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
      v_resource_id IS NULL
      OR NULLIF(TRIM(COALESCE(
          b.booking_metadata->>'court_id',
          b.staff_id::text,
          b.booking_metadata->>'staff_id',
          CASE
            WHEN (b.booking_metadata ? 'court_id') OR (b.booking_metadata ? 'court_name')
            THEN LOWER(COALESCE(b.booking_metadata->>'court_name', ''))
            ELSE NULL
          END
        )), '') = v_resource_id
    )
    AND public.booking_start_minutes(b.booking_time) IS NOT NULL
    AND public.booking_start_minutes(b.booking_time) < v_end
    AND public.booking_start_minutes(b.booking_time)
        + public.booking_duration_minutes(b.booking_metadata) > v_start;

  IF v_conflicts > 0 THEN
    RAISE EXCEPTION 'SLOT_ALREADY_BOOKED: this time slot (and staff/court) is already taken'
      USING ERRCODE = '23505';
  END IF;

  RETURN NEW;
END;
$$;
