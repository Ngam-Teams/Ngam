-- ==============================================================================
-- BOOKING: UNIFIED SERVICES, COURTS, QUEUE, STAFF RPC & OVERLAP HARDENING
-- Tarikh : 2026-12-30
-- Fail   : 20261230_unified_booking_courts_queue_hardening.sql
-- ==============================================================================

-- ==============================================================================
-- 1. PERLUASKAN SKEMA STAF BOLEH DITEMPAH (`public.team_members`) + INDEKS
-- ==============================================================================
ALTER TABLE public.team_members
  ADD COLUMN IF NOT EXISTS avatar_url TEXT,
  ADD COLUMN IF NOT EXISTS is_bookable BOOLEAN NOT NULL DEFAULT TRUE,
  ADD COLUMN IF NOT EXISTS gender TEXT,
  ADD COLUMN IF NOT EXISTS bio TEXT,
  ADD COLUMN IF NOT EXISTS specialties TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[],
  ADD COLUMN IF NOT EXISTS assigned_service_ids UUID[] NOT NULL DEFAULT ARRAY[]::UUID[],
  ADD COLUMN IF NOT EXISTS working_hours JSONB;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'team_members_gender_check'
      AND conrelid = 'public.team_members'::regclass
  ) THEN
    ALTER TABLE public.team_members
      ADD CONSTRAINT team_members_gender_check
      CHECK (gender IS NULL OR gender IN ('male', 'female', 'other'));
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_team_members_business_bookable
  ON public.team_members (business_id, is_bookable)
  WHERE status IS DISTINCT FROM 'inactive';

CREATE INDEX IF NOT EXISTS idx_bookings_business_date_status
  ON public.bookings (business_id, booking_date, status);

CREATE INDEX IF NOT EXISTS idx_queue_tickets_business_created
  ON public.queue_tickets (business_id, created_at DESC);

-- ==============================================================================
-- 2. RPC AWAM SELAMAT STAF BOLEH DITEMPAH (`get_public_bookable_staff`)
--    Menyelesaikan sekatan RLS `team_members` tanpa mendedahkan PII (emel/tel/kod)
-- ==============================================================================
DROP FUNCTION IF EXISTS public.get_public_bookable_staff(UUID, DATE);
CREATE OR REPLACE FUNCTION public.get_public_bookable_staff(
  p_business_id UUID,
  p_date DATE DEFAULT NULL
)
RETURNS TABLE (
  id UUID,
  name TEXT,
  designation TEXT,
  department TEXT,
  avatar_url TEXT,
  gender TEXT,
  bio TEXT,
  specialties TEXT[],
  assigned_service_ids UUID[],
  working_hours JSONB,
  is_on_leave BOOLEAN
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT
    tm.id,
    tm.name,
    tm.designation,
    tm.department,
    tm.avatar_url,
    tm.gender,
    tm.bio,
    COALESCE(tm.specialties, ARRAY[]::TEXT[]) AS specialties,
    COALESCE(tm.assigned_service_ids, ARRAY[]::UUID[]) AS assigned_service_ids,
    tm.working_hours,
    CASE
      WHEN p_date IS NULL OR tm.user_id IS NULL THEN FALSE
      ELSE EXISTS (
        SELECT 1
        FROM public.staff_leaves sl
        WHERE sl.business_id = p_business_id
          AND sl.user_id = tm.user_id
          AND LOWER(COALESCE(sl.status, '')) = 'approved'
          AND p_date BETWEEN sl.start_date AND sl.end_date
      )
    END AS is_on_leave
  FROM public.team_members tm
  WHERE tm.business_id = p_business_id
    AND COALESCE(tm.is_bookable, TRUE) = TRUE
    AND LOWER(COALESCE(tm.status, 'active')) NOT IN ('inactive', 'terminated', 'suspended')
  ORDER BY tm.created_at ASC;
$$;

REVOKE ALL ON FUNCTION public.get_public_bookable_staff(UUID, DATE) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_bookable_staff(UUID, DATE) TO anon, authenticated, service_role;

-- ==============================================================================
-- 3. PEMBANTU PARSING MASA 24-JAM & 12-JAM (`booking_start_minutes`)
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.booking_start_minutes(p_time TEXT)
RETURNS INTEGER
LANGUAGE plpgsql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
DECLARE
  v_clean TEXT;
  v_m TEXT[];
  v_h INTEGER;
  v_min INTEGER;
  v_ampm TEXT;
BEGIN
  IF p_time IS NULL THEN
    RETURN NULL;
  END IF;
  v_clean := UPPER(TRIM(p_time));
  IF v_clean = '' THEN
    RETURN NULL;
  END IF;

  -- Sokong format 'HH:MM', 'H:MM', 'HH:MM AM/PM', 'HH:MM:SS'
  v_m := regexp_match(v_clean, '^([0-9]{1,2}):([0-9]{2})(?::[0-9]{2})?\s*(AM|PM)?$');
  IF v_m IS NULL THEN
    RETURN NULL;
  END IF;

  v_h := v_m[1]::integer;
  v_min := v_m[2]::integer;
  v_ampm := COALESCE(v_m[3], '');

  IF v_min < 0 OR v_min > 59 THEN
    RETURN NULL;
  END IF;

  IF v_ampm = 'PM' THEN
    IF v_h < 12 THEN v_h := v_h + 12; END IF;
  ELSIF v_ampm = 'AM' THEN
    IF v_h = 12 THEN v_h := 0; END IF;
  END IF;

  IF v_h < 0 OR v_h > 23 THEN
    RETURN NULL;
  END IF;

  RETURN v_h * 60 + v_min;
END;
$$;

REVOKE ALL ON FUNCTION public.booking_start_minutes(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.booking_start_minutes(TEXT) TO anon, authenticated, service_role;

-- ==============================================================================
-- 4. PULIHKAN & NAIK TARAF `get_booked_slots(UUID)` + `get_booked_slots_batch`
--    (Pulangkan id, created_at, duration_hours, estimated_duration_mins, provider_name)
-- ==============================================================================
DROP FUNCTION IF EXISTS public.get_booked_slots(UUID);
CREATE OR REPLACE FUNCTION public.get_booked_slots(p_business_id UUID)
RETURNS TABLE (
  id UUID,
  booking_date DATE,
  booking_time TEXT,
  staff_id UUID,
  service_name TEXT,
  status TEXT,
  created_at TIMESTAMPTZ,
  booking_metadata JSONB
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_today_myt DATE := (NOW() AT TIME ZONE 'Asia/Kuala_Lumpur')::date;
BEGIN
  RETURN QUERY
  SELECT
    b.id,
    b.booking_date,
    b.booking_time::text,
    b.staff_id,
    b.service_name::text,
    b.status::text,
    b.created_at,
    jsonb_build_object(
      'court_id', b.booking_metadata->'court_id',
      'court_name', b.booking_metadata->'court_name',
      'room_id', b.booking_metadata->'room_id',
      'room_name', b.booking_metadata->'room_name',
      'rooms_count', COALESCE(b.booking_metadata->'rooms_count', '1'::jsonb),
      'assigned_units', b.booking_metadata->'assigned_units',
      'source', b.booking_metadata->'source',
      'check_in_date', COALESCE(b.booking_metadata->'check_in_date', to_jsonb(b.booking_date::text)),
      'check_out_date', b.booking_metadata->'check_out_date',
      'nights_count', b.booking_metadata->'nights_count',
      'duration_hours', b.booking_metadata->'duration_hours',
      'estimated_duration_mins', b.booking_metadata->'estimated_duration_mins',
      'buffer_minutes', b.booking_metadata->'buffer_minutes',
      'provider_name', b.booking_metadata->'provider_name',
      'payment_expires_at', b.booking_metadata->'payment_expires_at'
    ) AS booking_metadata
  FROM public.bookings b
  WHERE b.business_id = p_business_id
    AND b.status NOT IN ('cancelled', 'rejected', 'no_show', 'completed')
    AND (
      b.booking_date >= (v_today_myt - 1)
      OR (
        COALESCE(b.booking_metadata->>'check_out_date', '') ~ '^\d{4}-\d{2}-\d{2}'
        AND SUBSTRING(b.booking_metadata->>'check_out_date' FROM 1 FOR 10)::date > v_today_myt
      )
      OR (
        COALESCE(b.booking_metadata->>'nights_count', '') ~ '^\d+$'
        AND (b.booking_date + GREATEST(1, (b.booking_metadata->>'nights_count')::integer)) > v_today_myt
      )
    )
    AND NOT (
      b.status = 'holding'
      AND LOWER(COALESCE(b.booking_metadata->>'payment_status', '')) NOT IN ('paid', 'deposit_paid')
      AND COALESCE(
        CASE
          WHEN COALESCE(b.booking_metadata->>'payment_expires_at', '') <> ''
          THEN (b.booking_metadata->>'payment_expires_at')::timestamptz
          ELSE NULL
        END,
        b.created_at + INTERVAL '10 minutes'
      ) < NOW()
    );
END;
$$;

REVOKE ALL ON FUNCTION public.get_booked_slots(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_booked_slots(UUID) TO anon, authenticated, service_role;

DROP FUNCTION IF EXISTS public.get_booked_slots_batch(UUID[], DATE);
CREATE OR REPLACE FUNCTION public.get_booked_slots_batch(
  p_business_ids UUID[],
  p_booking_date DATE
)
RETURNS TABLE (
  id UUID,
  business_id UUID,
  booking_date DATE,
  booking_time TEXT,
  staff_id UUID,
  status TEXT,
  created_at TIMESTAMPTZ,
  booking_metadata JSONB
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_business_ids IS NULL OR array_length(p_business_ids, 1) IS NULL THEN
    RETURN;
  END IF;

  RETURN QUERY
  SELECT
    b.id,
    b.business_id,
    b.booking_date,
    b.booking_time::text,
    b.staff_id,
    b.status::text,
    b.created_at,
    jsonb_build_object(
      'court_id', b.booking_metadata->'court_id',
      'court_name', b.booking_metadata->'court_name',
      'duration_hours', b.booking_metadata->'duration_hours',
      'estimated_duration_mins', b.booking_metadata->'estimated_duration_mins',
      'buffer_minutes', b.booking_metadata->'buffer_minutes',
      'provider_name', b.booking_metadata->'provider_name',
      'payment_expires_at', b.booking_metadata->'payment_expires_at'
    ) AS booking_metadata
  FROM public.bookings b
  WHERE b.business_id = ANY(p_business_ids[1:120])
    AND b.booking_date IN (p_booking_date, p_booking_date - 1)
    AND b.status NOT IN ('cancelled', 'rejected', 'no_show', 'completed')
    AND NOT (
      b.status = 'holding'
      AND LOWER(COALESCE(b.booking_metadata->>'payment_status', '')) NOT IN ('paid', 'deposit_paid')
      AND COALESCE(
        CASE
          WHEN COALESCE(b.booking_metadata->>'payment_expires_at', '') <> ''
          THEN (b.booking_metadata->>'payment_expires_at')::timestamptz
          ELSE NULL
        END,
        b.created_at + INTERVAL '10 minutes'
      ) < NOW()
    );
END;
$$;

REVOKE ALL ON FUNCTION public.get_booked_slots_batch(UUID[], DATE) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_booked_slots_batch(UUID[], DATE) TO anon, authenticated, service_role;

-- ==============================================================================
-- 5. NAIK TARAF `prevent_booking_overlap()` — LALUAN A (STAY) + LALUAN B (SELANG MASA & KAPASITI)
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.prevent_booking_overlap()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_meta JSONB := COALESCE(NEW.booking_metadata, '{}'::jsonb);
  v_is_stay BOOLEAN := FALSE;
  v_nights INTEGER := 0;
  v_raw_checkout TEXT := TRIM(COALESCE(v_meta->>'check_out_date', ''));
  v_raw_checkin TEXT := TRIM(COALESCE(v_meta->>'check_in_date', ''));
  v_check_in DATE;
  v_check_out DATE;
  v_req_rooms INTEGER := 1;
  v_room_id TEXT := LOWER(TRIM(COALESCE(v_meta->>'room_id', '')));
  v_room_name TEXT := LOWER(TRIM(COALESCE(v_meta->>'room_name', COALESCE(NEW.service_name, ''))));
  v_op_hours JSONB;
  v_total_chairs INTEGER := 1;
  v_rooms JSONB;
  v_room JSONB;
  v_matched_room JSONB := NULL;
  v_total_units INTEGER := 1;
  v_unit_list JSONB;
  v_avail_units INTEGER := 0;
  v_blocked_arr JSONB;
  v_blk JSONB;
  v_blk_start DATE;
  v_blk_end DATE;
  v_blk_units INTEGER;
  v_has_blocked_dates BOOLEAN := FALSE;
  v_day DATE;
  v_booked_units INTEGER;
  v_blocked_units INTEGER;
  v_lock_key TEXT;
  -- Pemboleh ubah Laluan B (Slot Masa)
  v_court_id TEXT;
  v_new_start INTEGER;
  v_new_dur INTEGER;
  v_new_buf INTEGER;
  v_new_end INTEGER;
  v_open_mins INTEGER;
  v_close_mins INTEGER;
  v_wraps_midnight BOOLEAN := FALSE;
  v_conflicts INTEGER := 0;
  v_capacity INTEGER := 1;
  v_blk_slot JSONB;
  v_blk_slot_start INTEGER;
  v_blk_slot_end INTEGER;
  v_blk_court TEXT;
  v_blk_date DATE;
BEGIN
  IF NEW.status IN ('cancelled', 'rejected', 'no_show', 'completed') THEN
    RETURN NEW;
  END IF;

  IF COALESCE(v_meta->>'source', '') = 'manual_block' THEN
    RETURN NEW;
  END IF;

  IF NEW.business_id IS NULL OR NEW.booking_date IS NULL THEN
    RETURN NEW;
  END IF;

  BEGIN
    v_nights := COALESCE(NULLIF(TRIM(COALESCE(v_meta->>'nights_count', '')), '')::integer, 0);
  EXCEPTION WHEN OTHERS THEN
    v_nights := 0;
  END;

  v_is_stay := (v_nights > 0) OR (v_raw_checkout ~ '^\d{4}-\d{2}-\d{2}');

  SELECT operating_hours, GREATEST(1, COALESCE(total_chairs, 1))
  INTO v_op_hours, v_total_chairs
  FROM public.business_settings
  WHERE business_id = NEW.business_id
  LIMIT 1;

  -- ---------------------------------------------------------------------------
  -- LALUAN A: TEMPAHAN PENGINAPAN BERMALAM (STAY / HOMESTAY / HOTEL / PET HOTEL)
  -- ---------------------------------------------------------------------------
  IF v_is_stay THEN
    BEGIN
      IF v_raw_checkin ~ '^\d{4}-\d{2}-\d{2}' THEN
        v_check_in := SUBSTRING(v_raw_checkin FROM 1 FOR 10)::date;
      ELSE
        v_check_in := NEW.booking_date;
      END IF;
    EXCEPTION WHEN OTHERS THEN
      v_check_in := NEW.booking_date;
    END;

    BEGIN
      IF v_raw_checkout ~ '^\d{4}-\d{2}-\d{2}' THEN
        v_check_out := SUBSTRING(v_raw_checkout FROM 1 FOR 10)::date;
      ELSE
        v_check_out := v_check_in + GREATEST(v_nights, 1);
      END IF;
    EXCEPTION WHEN OTHERS THEN
      v_check_out := v_check_in + GREATEST(v_nights, 1);
    END;

    IF v_check_out <= v_check_in THEN
      RAISE EXCEPTION 'Tarikh daftar keluar mestilah selepas tarikh daftar masuk.'
        USING ERRCODE = '22023';
    END IF;

    BEGIN
      v_req_rooms := GREATEST(1, COALESCE(NULLIF(TRIM(COALESCE(v_meta->>'rooms_count', '')), '')::integer, 1));
    EXCEPTION WHEN OTHERS THEN
      v_req_rooms := 1;
    END;

    v_lock_key := NEW.business_id::text || ':stay:' || COALESCE(NULLIF(v_room_id, ''), NULLIF(v_room_name, ''), 'all');
    PERFORM pg_advisory_xact_lock(hashtext(v_lock_key));

    v_rooms := CASE
      WHEN v_op_hours IS NOT NULL AND jsonb_typeof(v_op_hours->'rooms') = 'array'
      THEN v_op_hours->'rooms'
      ELSE '[]'::jsonb
    END;

    FOR v_room IN SELECT value FROM jsonb_array_elements(v_rooms)
    LOOP
      IF v_room_id <> '' AND LOWER(TRIM(COALESCE(v_room->>'id', ''))) = v_room_id THEN
        v_matched_room := v_room;
        EXIT;
      END IF;
      IF v_matched_room IS NULL AND v_room_name <> '' AND LOWER(TRIM(COALESCE(v_room->>'name', ''))) = v_room_name THEN
        v_matched_room := v_room;
      END IF;
    END LOOP;

    IF v_matched_room IS NOT NULL THEN
      BEGIN
        v_total_units := GREATEST(1, COALESCE(NULLIF(TRIM(COALESCE(v_matched_room->>'units_count', '')), '')::integer, 1));
      EXCEPTION WHEN OTHERS THEN
        v_total_units := 1;
      END;

      v_unit_list := v_matched_room->'unit_list';
      IF v_unit_list IS NOT NULL AND jsonb_typeof(v_unit_list) = 'array' AND jsonb_array_length(v_unit_list) > 0 THEN
        SELECT COUNT(*) INTO v_avail_units
        FROM jsonb_array_elements(v_unit_list) u
        WHERE LOWER(COALESCE(u->>'status', 'available')) NOT IN ('maintenance', 'cleaning', 'inactive');
        v_total_units := v_avail_units;
      END IF;

      IF v_total_units <= 0 THEN
        RAISE EXCEPTION 'Bilik ini sedang dalam penyelenggaraan dan tidak tersedia buat masa ini.'
          USING ERRCODE = '23P01';
      END IF;
    END IF;

    v_blocked_arr := CASE
      WHEN v_op_hours IS NOT NULL AND jsonb_typeof(v_op_hours->'blocked_dates') = 'array'
      THEN v_op_hours->'blocked_dates'
      ELSE '[]'::jsonb
    END;
    v_has_blocked_dates := jsonb_array_length(v_blocked_arr) > 0;

    v_day := v_check_in;
    WHILE v_day < v_check_out LOOP
      v_blocked_units := 0;

      IF v_has_blocked_dates THEN
        FOR v_blk IN SELECT value FROM jsonb_array_elements(v_blocked_arr)
        LOOP
          BEGIN
            v_blk_start := SUBSTRING(COALESCE(v_blk->>'start_date', '') FROM 1 FOR 10)::date;
            v_blk_end := SUBSTRING(COALESCE(v_blk->>'end_date', v_blk->>'start_date', '') FROM 1 FOR 10)::date;
          EXCEPTION WHEN OTHERS THEN
            v_blk_start := NULL;
            v_blk_end := NULL;
          END;

          IF v_blk_start IS NOT NULL AND v_blk_end IS NOT NULL
             AND v_day >= v_blk_start AND v_day <= v_blk_end THEN
            IF COALESCE(TRIM(v_blk->>'room_id'), '') = ''
               OR LOWER(TRIM(COALESCE(v_blk->>'room_id', ''))) = 'all'
               OR (v_room_id <> '' AND LOWER(TRIM(COALESCE(v_blk->>'room_id', ''))) = v_room_id) THEN
              BEGIN
                v_blk_units := COALESCE(NULLIF(TRIM(COALESCE(v_blk->>'units_blocked', '')), '')::integer, v_total_units);
              EXCEPTION WHEN OTHERS THEN
                v_blk_units := v_total_units;
              END;
              v_blocked_units := v_blocked_units + GREATEST(1, v_blk_units);
            END IF;
          END IF;
        END LOOP;
      END IF;

      SELECT COALESCE(SUM(
        CASE
          WHEN COALESCE(b.booking_metadata->>'rooms_count', '') ~ '^\d+$'
            THEN GREATEST(1, (b.booking_metadata->>'rooms_count')::integer)
          ELSE 1
        END
      ), 0)
      INTO v_booked_units
      FROM public.bookings b
      WHERE b.business_id = NEW.business_id
        AND b.id IS DISTINCT FROM NEW.id
        AND b.status NOT IN ('cancelled', 'rejected', 'no_show', 'completed')
        AND NOT (
          b.status = 'holding'
          AND LOWER(COALESCE(b.booking_metadata->>'payment_status', '')) NOT IN ('paid', 'deposit_paid')
          AND COALESCE(
            CASE
              WHEN COALESCE(b.booking_metadata->>'payment_expires_at', '') <> ''
              THEN (b.booking_metadata->>'payment_expires_at')::timestamptz
              ELSE NULL
            END,
            b.created_at + INTERVAL '10 minutes'
          ) < NOW()
        )
        AND (
          (v_room_id <> '' AND LOWER(TRIM(COALESCE(b.booking_metadata->>'room_id', ''))) = v_room_id)
          OR (
            COALESCE(TRIM(b.booking_metadata->>'room_id'), '') = ''
            AND v_room_name <> ''
            AND LOWER(TRIM(COALESCE(b.booking_metadata->>'room_name', COALESCE(b.service_name, '')))) = v_room_name
          )
          OR (
            COALESCE(TRIM(b.booking_metadata->>'room_id'), '') = ''
            AND COALESCE(TRIM(b.booking_metadata->>'room_name'), '') = ''
            AND COALESCE(b.booking_metadata->>'source', '') = 'manual_block'
          )
        )
        AND v_day >= b.booking_date
        AND v_day < (
          CASE
            WHEN COALESCE(b.booking_metadata->>'check_out_date', '') ~ '^\d{4}-\d{2}-\d{2}'
              THEN SUBSTRING(b.booking_metadata->>'check_out_date' FROM 1 FOR 10)::date
            WHEN COALESCE(b.booking_metadata->>'nights_count', '') ~ '^\d+$'
              THEN b.booking_date + GREATEST(1, (b.booking_metadata->>'nights_count')::integer)
            ELSE b.booking_date + 1
          END
        );

      IF (v_booked_units + v_blocked_units + v_req_rooms) > v_total_units THEN
        RAISE EXCEPTION 'Tarikh % telah penuh atau disekat oleh pemilik. Sila pilih tarikh atau bilik lain.', v_day
          USING ERRCODE = '23P01';
      END IF;

      v_day := v_day + 1;
    END LOOP;

    RETURN NEW;
  END IF;

  -- ---------------------------------------------------------------------------
  -- LALUAN B: TEMPAHAN SLOT MASA (GELANGGANG SUKAN, BARBER, SALUN, SPA, CAR WASH, DLL.)
  -- ---------------------------------------------------------------------------
  IF NEW.booking_time IS NULL OR TRIM(NEW.booking_time) = '' THEN
    RETURN NEW;
  END IF;

  v_new_start := public.booking_start_minutes(NEW.booking_time);
  IF v_new_start IS NULL THEN
    RETURN NEW;
  END IF;

  -- Tentukan tempoh sesi sebenar (minit) + buffer penyelenggaraan
  BEGIN
    IF COALESCE(v_meta->>'estimated_duration_mins', '') ~ '^[0-9]+$' THEN
      v_new_dur := (v_meta->>'estimated_duration_mins')::integer;
    ELSIF COALESCE(v_meta->>'duration_hours', '') ~ '^[0-9]+(\.[0-9]+)?$' THEN
      v_new_dur := ROUND((v_meta->>'duration_hours')::numeric * 60)::integer;
    ELSIF COALESCE(v_meta->>'duration_minutes', '') ~ '^[0-9]+$' THEN
      v_new_dur := (v_meta->>'duration_minutes')::integer;
    ELSE
      v_new_dur := 60;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    v_new_dur := 60;
  END;
  v_new_dur := LEAST(GREATEST(v_new_dur, 15), 720);

  BEGIN
    v_new_buf := CASE
      WHEN COALESCE(v_meta->>'buffer_minutes', '') ~ '^[0-9]+$'
      THEN LEAST(GREATEST((v_meta->>'buffer_minutes')::integer, 0), 60)
      ELSE 0
    END;
  EXCEPTION WHEN OTHERS THEN
    v_new_buf := 0;
  END;

  -- Kesan waktu operasi lewat malam (cth: 09:00 -> 02:00)
  v_open_mins := public.booking_start_minutes(COALESCE(v_op_hours->>'open_time', '09:00'));
  v_close_mins := public.booking_start_minutes(COALESCE(v_op_hours->>'close_time', '22:00'));
  IF v_open_mins IS NOT NULL AND v_close_mins IS NOT NULL AND v_close_mins <= v_open_mins AND v_close_mins > 0 THEN
    v_wraps_midnight := TRUE;
    IF v_new_start < v_close_mins THEN
      v_new_start := v_new_start + 1440;
    END IF;
  END IF;
  v_new_end := v_new_start + v_new_dur + v_new_buf;

  v_court_id := NULLIF(TRIM(COALESCE(v_meta->>'court_id', '')), '');

  -- Kunci nasihat pada peringkat tarikh + sumber (BUKAN jam sahaja) supaya 18:00 (2j) & 19:00 (1j) bersiri
  v_lock_key := NEW.business_id::text || ':slot:' || NEW.booking_date::text || ':' || COALESCE(v_court_id, NEW.staff_id::text, 'any');
  PERFORM pg_advisory_xact_lock(hashtext(v_lock_key));

  -- Semak sekatan manual slot/tarikh gelanggang atau perkhidmatan (`blocked_slots` / `blocked_dates`)
  IF v_op_hours IS NOT NULL AND jsonb_typeof(v_op_hours->'blocked_slots') = 'array' THEN
    FOR v_blk_slot IN SELECT value FROM jsonb_array_elements(v_op_hours->'blocked_slots')
    LOOP
      BEGIN
        v_blk_date := SUBSTRING(COALESCE(v_blk_slot->>'date', '') FROM 1 FOR 10)::date;
      EXCEPTION WHEN OTHERS THEN
        v_blk_date := NULL;
      END;
      IF v_blk_date IS NOT NULL AND v_blk_date = NEW.booking_date THEN
        v_blk_court := NULLIF(TRIM(COALESCE(v_blk_slot->>'court_id', v_blk_slot->>'resource_id', '')), '');
        IF v_blk_court IS NULL OR LOWER(v_blk_court) = 'all' OR (v_court_id IS NOT NULL AND LOWER(v_blk_court) = LOWER(v_court_id)) THEN
          v_blk_slot_start := COALESCE(public.booking_start_minutes(v_blk_slot->>'start_time'), 0);
          v_blk_slot_end := COALESCE(public.booking_start_minutes(v_blk_slot->>'end_time'), 1440);
          IF v_wraps_midnight AND v_blk_slot_start < v_close_mins THEN
            v_blk_slot_start := v_blk_slot_start + 1440;
          END IF;
          IF v_blk_slot_end <= v_blk_slot_start THEN
            v_blk_slot_end := v_blk_slot_end + 1440;
          END IF;
          IF v_new_start < v_blk_slot_end AND v_blk_slot_start < v_new_end THEN
            RAISE EXCEPTION 'Slot masa ini sedang disekat oleh pemilik premis. Sila pilih masa lain.'
              USING ERRCODE = '23P01';
          END IF;
        END IF;
      END IF;
    END LOOP;
  END IF;

  -- Kira jumlah tempahan bertindih mengikut selang masa sebenar
  WITH existing_intervals AS (
    SELECT
      b.id,
      b.staff_id,
      NULLIF(TRIM(COALESCE(b.booking_metadata->>'court_id', '')), '') AS b_court_id,
      CASE
        WHEN v_wraps_midnight AND public.booking_start_minutes(b.booking_time) < v_close_mins
        THEN public.booking_start_minutes(b.booking_time) + 1440
        ELSE public.booking_start_minutes(b.booking_time)
      END AS ex_start,
      LEAST(GREATEST(
        CASE
          WHEN COALESCE(b.booking_metadata->>'estimated_duration_mins', '') ~ '^[0-9]+$'
            THEN (b.booking_metadata->>'estimated_duration_mins')::integer
          WHEN COALESCE(b.booking_metadata->>'duration_hours', '') ~ '^[0-9]+(\.[0-9]+)?$'
            THEN ROUND((b.booking_metadata->>'duration_hours')::numeric * 60)::integer
          WHEN COALESCE(b.booking_metadata->>'duration_minutes', '') ~ '^[0-9]+$'
            THEN (b.booking_metadata->>'duration_minutes')::integer
          ELSE 60
        END, 15), 720)
      + CASE
          WHEN COALESCE(b.booking_metadata->>'buffer_minutes', '') ~ '^[0-9]+$'
            THEN LEAST(GREATEST((b.booking_metadata->>'buffer_minutes')::integer, 0), 60)
          ELSE 0
        END AS ex_dur
    FROM public.bookings b
    WHERE b.business_id = NEW.business_id
      AND b.booking_date = NEW.booking_date
      AND b.id IS DISTINCT FROM NEW.id
      AND b.status NOT IN ('cancelled', 'rejected', 'no_show', 'completed')
      AND public.booking_start_minutes(b.booking_time) IS NOT NULL
      AND NOT (
        b.status = 'holding'
        AND LOWER(COALESCE(b.booking_metadata->>'payment_status', '')) NOT IN ('paid', 'deposit_paid')
        AND COALESCE(
          CASE
            WHEN COALESCE(b.booking_metadata->>'payment_expires_at', '') <> ''
            THEN (b.booking_metadata->>'payment_expires_at')::timestamptz
            ELSE NULL
          END,
          b.created_at + INTERVAL '10 minutes'
        ) < NOW()
      )
  )
  SELECT COUNT(*) INTO v_conflicts
  FROM existing_intervals ei
  WHERE ei.ex_start < v_new_end
    AND v_new_start < (ei.ex_start + ei.ex_dur)
    AND (
      -- Kes 1: Gelanggang tertentu -> padan court_id tepat
      (v_court_id IS NOT NULL AND ei.b_court_id = v_court_id)
      -- Kes 2: Staf tertentu -> padan staff_id tepat
      OR (v_court_id IS NULL AND NEW.staff_id IS NOT NULL AND ei.staff_id = NEW.staff_id)
      -- Kes 3: "Mana-mana Staf" -> kira semua tempahan servis aktif pada selang masa itu
      OR (v_court_id IS NULL AND NEW.staff_id IS NULL AND ei.b_court_id IS NULL)
    );

  IF v_court_id IS NULL AND NEW.staff_id IS NULL THEN
    -- Semak kapasiti sebenar: bilangan staf boleh ditempah aktif (tidak bercuti) atau total_chairs
    SELECT COUNT(*) INTO v_capacity
    FROM public.team_members tm
    WHERE tm.business_id = NEW.business_id
      AND COALESCE(tm.is_bookable, TRUE) = TRUE
      AND LOWER(COALESCE(tm.status, 'active')) NOT IN ('inactive', 'terminated', 'suspended')
      AND NOT (
        tm.user_id IS NOT NULL AND EXISTS (
          SELECT 1 FROM public.staff_leaves sl
          WHERE sl.business_id = NEW.business_id
            AND sl.user_id = tm.user_id
            AND LOWER(COALESCE(sl.status, '')) = 'approved'
            AND NEW.booking_date BETWEEN sl.start_date AND sl.end_date
        )
      );
    IF COALESCE(v_capacity, 0) < 1 THEN
      v_capacity := GREATEST(1, COALESCE(v_total_chairs, 1));
    END IF;
  ELSE
    v_capacity := 1;
  END IF;

  IF v_conflicts >= v_capacity THEN
    RAISE EXCEPTION 'Slot masa ini telah ditempah. Sila pilih masa lain.'
      USING ERRCODE = '23P01';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_prevent_booking_overlap ON public.bookings;
CREATE TRIGGER trg_prevent_booking_overlap
BEFORE INSERT OR UPDATE OF business_id, booking_date, booking_time, staff_id, status, booking_metadata
ON public.bookings
FOR EACH ROW
EXECUTE FUNCTION public.prevent_booking_overlap();

-- ==============================================================================
-- 6. KEMAS KINI `guard_booking_payment_fields()` SOKONG `deposit_paid`
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.guard_booking_payment_fields()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid UUID := (SELECT auth.uid());
  v_is_merchant BOOLEAN := FALSE;
  v_old_meta JSONB := COALESCE(OLD.booking_metadata, '{}'::jsonb);
  v_new_meta JSONB := COALESCE(NEW.booking_metadata, '{}'::jsonb);
  v_auth_price JSONB;
  v_floor_total NUMERIC;
  v_locked BOOLEAN := FALSE;
  v_pay_method TEXT;
  v_old_pay_status TEXT;
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN NEW;
  END IF;

  IF v_uid IS NOT NULL THEN
    v_is_merchant := public.is_business_owner(NEW.business_id)
      OR public.is_business_manager(NEW.business_id)
      OR public.is_super_admin();
  END IF;

  IF v_is_merchant THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF COALESCE(NEW.total_price, 0) < 0 THEN
      RAISE EXCEPTION 'Harga tempahan tidak boleh negatif.';
    END IF;

    IF NEW.status NOT IN ('holding', 'pending') THEN
      NEW.status := 'holding';
    END IF;
    IF LOWER(COALESCE(v_new_meta->>'payment_status', '')) IN ('paid', 'deposit_paid') THEN
      v_new_meta := v_new_meta || jsonb_build_object('payment_status', 'pending', 'verified_by_webhook', false);
      NEW.booking_metadata := v_new_meta;
    END IF;

    v_auth_price := public.compute_stay_booking_authoritative_total(
      NEW.business_id, NEW.booking_date, v_new_meta, v_uid
    );
    IF COALESCE((v_auth_price->>'is_stay')::boolean, false)
       AND COALESCE((v_auth_price->>'room_found')::boolean, false) THEN
      v_floor_total := COALESCE((v_auth_price->>'floor_total_rm')::numeric, 0);
      IF v_floor_total > 0 AND COALESCE(NEW.total_price, 0) + 0.05 < v_floor_total THEN
        RAISE EXCEPTION 'Jumlah harga tempahan (RM %) tidak sepadan dengan kadar bilik sah (minima RM %).',
          ROUND(COALESCE(NEW.total_price, 0), 2), ROUND(v_floor_total, 2)
          USING ERRCODE = '22023';
      END IF;
    END IF;

    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    v_old_pay_status := LOWER(COALESCE(v_old_meta->>'payment_status', ''));
    v_pay_method := LOWER(COALESCE(v_new_meta->>'payment_method', v_old_meta->>'payment_method', ''));
    IF OLD.status = 'holding' AND NEW.status = 'pending'
       AND v_pay_method IN ('duitnow', 'duitnow_qr', 'fpx', 'card', 'chip_online', 'online')
       AND v_old_pay_status NOT IN ('paid', 'deposit_paid') THEN
      RAISE EXCEPTION 'Tempahan dalam talian hanya disahkan selepas bayaran disahkan oleh pelayan.'
        USING ERRCODE = '42501';
    END IF;

    v_locked := (
      v_old_pay_status IN ('paid', 'deposit_paid')
      OR COALESCE(v_old_meta->>'chip_purchase_id', '') <> ''
      OR COALESCE(v_old_meta->>'expected_amount_cents', '') <> ''
      OR OLD.status NOT IN ('holding', 'pending')
    );

    IF v_locked THEN
      IF NEW.business_id IS DISTINCT FROM OLD.business_id
         OR NEW.customer_id IS DISTINCT FROM OLD.customer_id
         OR NEW.booking_date IS DISTINCT FROM OLD.booking_date
         OR NEW.booking_time IS DISTINCT FROM OLD.booking_time
         OR NEW.service_name IS DISTINCT FROM OLD.service_name
         OR NEW.pax IS DISTINCT FROM OLD.pax
         OR NEW.staff_id IS DISTINCT FROM OLD.staff_id
         OR NEW.total_price IS DISTINCT FROM OLD.total_price
         OR (v_new_meta->>'room_id') IS DISTINCT FROM (v_old_meta->>'room_id')
         OR (v_new_meta->>'room_name') IS DISTINCT FROM (v_old_meta->>'room_name')
         OR (v_new_meta->>'nights_count') IS DISTINCT FROM (v_old_meta->>'nights_count')
         OR (v_new_meta->>'check_in_date') IS DISTINCT FROM (v_old_meta->>'check_in_date')
         OR (v_new_meta->>'check_out_date') IS DISTINCT FROM (v_old_meta->>'check_out_date')
         OR (v_new_meta->>'rooms_count') IS DISTINCT FROM (v_old_meta->>'rooms_count') THEN
        RAISE EXCEPTION 'Maklumat tarikh, bilik atau harga tidak boleh diubah secara langsung selepas pembayaran dimulakan. Sila guna aliran tukar masa rasmi.'
          USING ERRCODE = '42501';
      END IF;
    END IF;

    v_new_meta := v_new_meta
      || CASE WHEN v_old_meta ? 'payment_status' THEN jsonb_build_object('payment_status', v_old_meta->'payment_status') ELSE '{}'::jsonb END
      || CASE WHEN v_old_meta ? 'verified_by_webhook' THEN jsonb_build_object('verified_by_webhook', v_old_meta->'verified_by_webhook') ELSE '{}'::jsonb END
      || CASE WHEN v_old_meta ? 'chip_purchase_id' THEN jsonb_build_object('chip_purchase_id', v_old_meta->'chip_purchase_id') ELSE '{}'::jsonb END
      || CASE WHEN v_old_meta ? 'expected_amount_cents' THEN jsonb_build_object('expected_amount_cents', v_old_meta->'expected_amount_cents') ELSE '{}'::jsonb END
      || CASE WHEN v_old_meta ? 'paid_cents' THEN jsonb_build_object('paid_cents', v_old_meta->'paid_cents') ELSE '{}'::jsonb END
      || CASE WHEN v_old_meta ? 'deposit_paid_cents' THEN jsonb_build_object('deposit_paid_cents', v_old_meta->'deposit_paid_cents') ELSE '{}'::jsonb END
      || CASE WHEN v_old_meta ? 'balance_due_cents' THEN jsonb_build_object('balance_due_cents', v_old_meta->'balance_due_cents') ELSE '{}'::jsonb END
      || CASE WHEN v_old_meta ? 'paid_at' THEN jsonb_build_object('paid_at', v_old_meta->'paid_at') ELSE '{}'::jsonb END;

    IF NEW.status = 'cancelled' AND v_old_pay_status IN ('paid', 'deposit_paid') THEN
      RAISE EXCEPTION 'Sila gunakan aliran pembatalan rasmi untuk memproses pemulangan bayaran.'
        USING ERRCODE = '42501';
    END IF;

    NEW.booking_metadata := v_new_meta;
    RETURN NEW;
  END IF;

  RETURN NEW;
END;
$$;

-- ==============================================================================
-- 7. RPC TUKAR TARIKH / MASA SELAMAT (`reschedule_customer_booking`)
-- ==============================================================================
DROP FUNCTION IF EXISTS public.reschedule_customer_booking(UUID, DATE, TEXT, UUID);
CREATE OR REPLACE FUNCTION public.reschedule_customer_booking(
  p_booking_id UUID,
  p_new_date DATE,
  p_new_time TEXT,
  p_new_staff_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid UUID := (SELECT auth.uid());
  v_booking public.bookings%ROWTYPE;
  v_meta JSONB;
  v_is_merchant BOOLEAN := FALSE;
  v_is_stay BOOLEAN := FALSE;
  v_op_hours JSONB;
  v_cutoff_hours INTEGER := 2;
  v_max_reschedules INTEGER := 2;
  v_reschedule_count INTEGER := 0;
  v_existing_ts TIMESTAMPTZ;
  v_start_mins INTEGER;
  v_new_start_mins INTEGER;
  v_norm_time TEXT;
  v_updated_meta JSONB;
  v_biz_owner UUID;
  v_staff_name TEXT;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Sila log masuk untuk menukar masa tempahan.';
  END IF;

  IF p_new_date IS NULL OR NULLIF(TRIM(COALESCE(p_new_time, '')), '') IS NULL THEN
    RAISE EXCEPTION 'Tarikh dan masa baharu diperlukan.' USING ERRCODE = '22023';
  END IF;

  v_new_start_mins := public.booking_start_minutes(p_new_time);
  IF v_new_start_mins IS NULL THEN
    RAISE EXCEPTION 'Format masa tidak sah. Sila guna format 24-jam (cth: 14:30).' USING ERRCODE = '22023';
  END IF;
  v_norm_time := LPAD((v_new_start_mins / 60)::text, 2, '0') || ':' || LPAD((v_new_start_mins % 60)::text, 2, '0');

  SELECT * INTO v_booking
  FROM public.bookings
  WHERE id = p_booking_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Tempahan tidak dijumpai.';
  END IF;

  v_meta := COALESCE(v_booking.booking_metadata, '{}'::jsonb);

  v_is_merchant := public.is_business_owner(v_booking.business_id)
    OR public.is_business_manager(v_booking.business_id)
    OR public.is_super_admin();

  IF NOT v_is_merchant
     AND v_booking.customer_id IS DISTINCT FROM v_uid
     AND COALESCE(v_meta->>'customer_auth_id', '') <> v_uid::text THEN
    RAISE EXCEPTION 'Anda tidak mempunyai kebenaran untuk menukar tempahan ini.' USING ERRCODE = '42501';
  END IF;

  IF v_booking.status IN ('cancelled', 'rejected', 'completed', 'in_progress', 'no_show') THEN
    RAISE EXCEPTION 'Tempahan dengan status % tidak boleh ditukar masa.', v_booking.status;
  END IF;

  v_is_stay := COALESCE(NULLIF(TRIM(COALESCE(v_meta->>'nights_count', '')), '')::int, 0) > 0
               OR COALESCE(v_meta->>'check_out_date', '') ~ '^\d{4}-\d{2}-\d{2}';

  IF NOT v_is_merchant THEN
    SELECT operating_hours INTO v_op_hours
    FROM public.business_settings
    WHERE business_id = v_booking.business_id
    LIMIT 1;

    BEGIN
      v_reschedule_count := COALESCE(NULLIF(TRIM(COALESCE(v_meta->>'reschedule_count', '')), '')::integer, 0);
    EXCEPTION WHEN OTHERS THEN
      v_reschedule_count := 0;
    END;

    BEGIN
      v_max_reschedules := COALESCE(
        NULLIF(TRIM(COALESCE(v_op_hours->'appointment_policies'->>'max_reschedules', '')), '')::integer,
        2
      );
    EXCEPTION WHEN OTHERS THEN
      v_max_reschedules := 2;
    END;

    IF v_reschedule_count >= v_max_reschedules THEN
      RAISE EXCEPTION 'Had maksimum tukar masa (% kali) telah dicapai. Sila hubungi premis.', v_max_reschedules;
    END IF;

    BEGIN
      v_cutoff_hours := COALESCE(
        NULLIF(TRIM(COALESCE(v_op_hours->'appointment_policies'->>'reschedule_cutoff_hours', '')), '')::integer,
        CASE WHEN v_is_stay THEN 48 ELSE 2 END
      );
    EXCEPTION WHEN OTHERS THEN
      v_cutoff_hours := CASE WHEN v_is_stay THEN 48 ELSE 2 END;
    END;

    v_start_mins := COALESCE(public.booking_start_minutes(v_booking.booking_time), CASE WHEN v_is_stay THEN 900 ELSE 540 END);
    v_existing_ts := (
      v_booking.booking_date::text || ' ' ||
      LPAD((v_start_mins / 60)::text, 2, '0') || ':' ||
      LPAD((v_start_mins % 60)::text, 2, '0') || ':00+08'
    )::timestamptz;

    IF v_cutoff_hours > 0 AND NOW() > (v_existing_ts - make_interval(hours => v_cutoff_hours)) THEN
      RAISE EXCEPTION 'Tukar masa mesti dilakukan sekurang-kurangnya % jam sebelum waktu tempahan.', v_cutoff_hours;
    END IF;
  END IF;

  IF p_new_staff_id IS NOT NULL THEN
    SELECT name INTO v_staff_name
    FROM public.team_members
    WHERE id = p_new_staff_id
      AND business_id = v_booking.business_id
    LIMIT 1;
  END IF;

  v_updated_meta := v_meta || jsonb_build_object(
    'previous_date', v_booking.booking_date::text,
    'previous_time', v_booking.booking_time,
    'rescheduled_at', NOW(),
    'rescheduled_by', CASE WHEN v_is_merchant THEN 'merchant' ELSE 'customer' END,
    'reschedule_count', v_reschedule_count + 1
  );

  IF v_staff_name IS NOT NULL THEN
    v_updated_meta := v_updated_meta || jsonb_build_object('provider_name', v_staff_name);
  END IF;

  IF v_is_stay THEN
    v_updated_meta := v_updated_meta || jsonb_build_object(
      'check_in_date', p_new_date::text,
      'check_out_date', (p_new_date + GREATEST(1, COALESCE(NULLIF(TRIM(COALESCE(v_meta->>'nights_count', '')), '')::int, 1)))::text
    );
  END IF;

  -- UPDATE ini mencetuskan trg_prevent_booking_overlap secara automatik (menyekat slot penuh!)
  UPDATE public.bookings
  SET booking_date = p_new_date,
      booking_time = v_norm_time,
      staff_id = COALESCE(p_new_staff_id, staff_id),
      booking_metadata = v_updated_meta
  WHERE id = v_booking.id;

  IF NOT v_is_merchant THEN
    SELECT owner_user_id INTO v_biz_owner
    FROM public.businesses
    WHERE id = v_booking.business_id;

    IF v_biz_owner IS NOT NULL THEN
      BEGIN
        INSERT INTO public.notifications (user_id, business_id, title, body, type, data)
        VALUES (
          v_biz_owner,
          v_booking.business_id,
          'Tempahan Ditukar Masa',
          'Tempahan ' || COALESCE(v_meta->>'short_ref', v_booking.id::text) || ' ditukar ke ' || p_new_date::text || ' ' || v_norm_time || '.',
          'booking_rescheduled',
          jsonb_build_object('booking_id', v_booking.id, 'new_date', p_new_date::text, 'new_time', v_norm_time)
        );
      EXCEPTION WHEN OTHERS THEN NULL;
      END;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'booking_id', v_booking.id,
    'booking_date', p_new_date::text,
    'booking_time', v_norm_time,
    'staff_id', COALESCE(p_new_staff_id, v_booking.staff_id),
    'reschedule_count', v_reschedule_count + 1
  );
END;
$$;

REVOKE ALL ON FUNCTION public.reschedule_customer_booking(UUID, DATE, TEXT, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.reschedule_customer_booking(UUID, DATE, TEXT, UUID) TO authenticated, service_role;

-- ==============================================================================
-- 8. KEMAS KINI `cancel_customer_booking` (SOKONG DEPOSIT & POLISI CUTOFF SERVIS)
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.cancel_customer_booking(
  p_booking_id UUID,
  p_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid UUID := (SELECT auth.uid());
  v_booking public.bookings%ROWTYPE;
  v_meta JSONB;
  v_pay_status TEXT;
  v_was_paid BOOLEAN := FALSE;
  v_refund_eligible BOOLEAN := TRUE;
  v_is_stay BOOLEAN := FALSE;
  v_op_hours JSONB;
  v_cancel_policy TEXT := 'flexible';
  v_cancel_cutoff_hours INTEGER := 0;
  v_checkin_ts TIMESTAMPTZ;
  v_start_mins INTEGER;
  v_updated_meta JSONB;
  v_voucher_usage RECORD;
  v_biz_owner UUID;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Sila log masuk untuk membatalkan tempahan.';
  END IF;

  SELECT * INTO v_booking
  FROM public.bookings
  WHERE id = p_booking_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Tempahan tidak dijumpai.';
  END IF;

  v_meta := COALESCE(v_booking.booking_metadata, '{}'::jsonb);

  IF v_booking.customer_id IS DISTINCT FROM v_uid
     AND COALESCE(v_meta->>'customer_auth_id', '') <> v_uid::text THEN
    RAISE EXCEPTION 'Anda tidak mempunyai kebenaran untuk membatalkan tempahan ini.';
  END IF;

  IF v_booking.status IN ('cancelled', 'rejected', 'completed', 'in_progress') THEN
    RAISE EXCEPTION 'Tempahan ini tidak lagi boleh dibatalkan (status: %).', v_booking.status;
  END IF;

  v_pay_status := LOWER(COALESCE(v_meta->>'payment_status', ''));
  v_was_paid := v_pay_status IN ('paid', 'deposit_paid');
  v_is_stay := COALESCE(NULLIF(TRIM(COALESCE(v_meta->>'nights_count', '')), '')::int, 0) > 0
               OR COALESCE(v_meta->>'check_out_date', '') ~ '^\d{4}-\d{2}-\d{2}';

  SELECT operating_hours INTO v_op_hours
  FROM public.business_settings
  WHERE business_id = v_booking.business_id
  LIMIT 1;

  IF v_is_stay AND v_booking.status = 'confirmed' THEN
    v_cancel_policy := LOWER(COALESCE(v_op_hours->'stay_policies'->>'cancellation', 'flexible'));
    v_checkin_ts := (v_booking.booking_date::text || ' 15:00:00+08')::timestamptz;

    IF v_cancel_policy = 'strict' THEN
      RAISE EXCEPTION 'Polisi pembatalan ketat (Strict): Tempahan yang telah disahkan tidak boleh dibatalkan sendiri. Sila hubungi pemilik premis.';
    ELSIF v_cancel_policy = 'moderate' AND NOW() > (v_checkin_ts - INTERVAL '48 hours') THEN
      RAISE EXCEPTION 'Polisi pembatalan sederhana (Moderate): Pembatalan percuma hanya dibenarkan sekurang-kurangnya 48 jam sebelum daftar masuk.';
    END IF;
  ELSIF NOT v_is_stay AND v_was_paid AND v_op_hours IS NOT NULL THEN
    BEGIN
      v_cancel_cutoff_hours := COALESCE(
        NULLIF(TRIM(COALESCE(v_op_hours->'appointment_policies'->>'cancel_cutoff_hours', '')), '')::integer,
        0
      );
    EXCEPTION WHEN OTHERS THEN
      v_cancel_cutoff_hours := 0;
    END;

    IF v_cancel_cutoff_hours > 0 THEN
      v_start_mins := COALESCE(public.booking_start_minutes(v_booking.booking_time), 540);
      v_checkin_ts := (
        v_booking.booking_date::text || ' ' ||
        LPAD((v_start_mins / 60)::text, 2, '0') || ':' ||
        LPAD((v_start_mins % 60)::text, 2, '0') || ':00+08'
      )::timestamptz;
      IF NOW() > (v_checkin_ts - make_interval(hours => v_cancel_cutoff_hours)) THEN
        v_refund_eligible := FALSE;
      END IF;
    END IF;
  END IF;

  v_updated_meta := v_meta || jsonb_build_object(
    'cancelled_by', 'customer',
    'cancellation_reason', COALESCE(NULLIF(TRIM(p_reason), ''), 'Dibatalkan oleh pelanggan'),
    'cancelled_at', NOW(),
    'refund_eligible', v_refund_eligible
  );

  IF v_was_paid THEN
    IF v_refund_eligible THEN
      v_updated_meta := v_updated_meta || jsonb_build_object(
        'payment_status', 'refund_pending',
        'refund_requested_at', NOW()
      );
    ELSE
      v_updated_meta := v_updated_meta || jsonb_build_object(
        'payment_status', 'forfeited_late_cancel',
        'deposit_forfeited', true
      );
    END IF;
  END IF;

  UPDATE public.bookings
  SET status = 'cancelled',
      booking_metadata = v_updated_meta
  WHERE id = v_booking.id;

  FOR v_voucher_usage IN
    DELETE FROM public.voucher_usages
    WHERE booking_id = v_booking.id
    RETURNING voucher_id
  LOOP
    UPDATE public.vouchers
    SET times_used = GREATEST(0, COALESCE(times_used, 0) - 1)
    WHERE id = v_voucher_usage.voucher_id;
  END LOOP;

  SELECT owner_user_id INTO v_biz_owner
  FROM public.businesses
  WHERE id = v_booking.business_id;

  IF v_biz_owner IS NOT NULL THEN
    BEGIN
      INSERT INTO public.notifications (user_id, business_id, title, body, type, data)
      VALUES (
        v_biz_owner,
        v_booking.business_id,
        'Tempahan Dibatalkan Pelanggan',
        'Tempahan ' || COALESCE(v_meta->>'short_ref', v_booking.id::text) || ' telah dibatalkan oleh pelanggan.',
        'booking_cancelled',
        jsonb_build_object('booking_id', v_booking.id, 'was_paid', v_was_paid, 'refund_eligible', v_refund_eligible)
      );
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'booking_id', v_booking.id,
    'status', 'cancelled',
    'refund_pending', (v_was_paid AND v_refund_eligible),
    'refund_eligible', v_refund_eligible
  );
END;
$$;

REVOKE ALL ON FUNCTION public.cancel_customer_booking(UUID, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.cancel_customer_booking(UUID, TEXT) TO authenticated, service_role;

-- ==============================================================================
-- 9. HARGA BERWIBAWA GELANGGANG & SERVIS + MOD DEPOSIT UNTUK CHIP
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.compute_service_or_court_booking_authoritative(
  p_business_id UUID,
  p_booking_date DATE,
  p_booking_time TEXT,
  p_meta JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_meta JSONB := COALESCE(p_meta, '{}'::jsonb);
  v_court_id TEXT := NULLIF(TRIM(COALESCE(v_meta->>'court_id', '')), '');
  v_op_hours JSONB;
  v_court JSONB;
  v_matched_court JSONB := NULL;
  v_dur_hours NUMERIC := 1;
  v_start_mins INTEGER;
  v_night_start INTEGER := 19;
  v_day_rate NUMERIC := 0;
  v_night_rate NUMERIC := 0;
  v_weekend_rate NUMERIC := 0;
  v_weekend_night_rate NUMERIC := 0;
  v_is_weekend BOOLEAN := FALSE;
  v_step_idx INTEGER;
  v_steps INTEGER;
  v_slot_hr INTEGER;
  v_slot_rate NUMERIC;
  v_floor_rm NUMERIC := 0;
  v_deposit_rm NUMERIC := 0;
  v_sel_services JSONB;
  v_svc JSONB;
  v_svc_id UUID;
  v_bp RECORD;
  v_var JSONB;
  v_var_name TEXT;
  v_svc_price NUMERIC;
  v_matched_any BOOLEAN := FALSE;
BEGIN
  -- 1. Gelanggang Sukan (Courts)
  IF v_court_id IS NOT NULL THEN
    SELECT operating_hours INTO v_op_hours
    FROM public.business_settings
    WHERE business_id = p_business_id
    LIMIT 1;

    IF v_op_hours IS NOT NULL AND jsonb_typeof(v_op_hours->'courts') = 'array' THEN
      FOR v_court IN SELECT value FROM jsonb_array_elements(v_op_hours->'courts')
      LOOP
        IF LOWER(TRIM(COALESCE(v_court->>'id', ''))) = LOWER(v_court_id) THEN
          v_matched_court := v_court;
          EXIT;
        END IF;
      END LOOP;
    END IF;

    IF v_matched_court IS NOT NULL THEN
      v_matched_any := TRUE;
      BEGIN
        v_day_rate := GREATEST(0, COALESCE(NULLIF(TRIM(COALESCE(v_matched_court->>'hourly_rate', '')), '')::numeric, 0));
      EXCEPTION WHEN OTHERS THEN v_day_rate := 0;
      END;
      BEGIN
        v_night_rate := GREATEST(0, COALESCE(NULLIF(TRIM(COALESCE(v_matched_court->>'night_rate', '')), '')::numeric, 0));
      EXCEPTION WHEN OTHERS THEN v_night_rate := 0;
      END;
      BEGIN
        v_weekend_rate := GREATEST(0, COALESCE(NULLIF(TRIM(COALESCE(v_matched_court->>'weekend_rate', '')), '')::numeric, 0));
      EXCEPTION WHEN OTHERS THEN v_weekend_rate := 0;
      END;
      BEGIN
        v_weekend_night_rate := GREATEST(0, COALESCE(NULLIF(TRIM(COALESCE(v_matched_court->>'weekend_night_rate', '')), '')::numeric, 0));
      EXCEPTION WHEN OTHERS THEN v_weekend_night_rate := 0;
      END;
      BEGIN
        v_night_start := COALESCE(NULLIF(TRIM(COALESCE(v_matched_court->>'night_start_hour', '')), '')::integer, 19);
      EXCEPTION WHEN OTHERS THEN v_night_start := 19;
      END;

      BEGIN
        IF COALESCE(v_meta->>'duration_hours', '') ~ '^[0-9]+(\.[0-9]+)?$' THEN
          v_dur_hours := GREATEST(0.5, (v_meta->>'duration_hours')::numeric);
        ELSIF COALESCE(v_meta->>'estimated_duration_mins', '') ~ '^[0-9]+$' THEN
          v_dur_hours := GREATEST(0.5, (v_meta->>'estimated_duration_mins')::numeric / 60.0);
        END IF;
      EXCEPTION WHEN OTHERS THEN v_dur_hours := 1;
      END;

      v_is_weekend := EXTRACT(ISODOW FROM COALESCE(p_booking_date, CURRENT_DATE)) IN (6, 7);
      v_start_mins := COALESCE(public.booking_start_minutes(p_booking_time), 540);
      -- Kira ikut langkah 30 minit untuk sokong 1.5 jam tepat
      v_steps := GREATEST(1, ROUND(v_dur_hours * 2)::integer);
      FOR v_step_idx IN 0..(v_steps - 1) LOOP
        v_slot_hr := ((v_start_mins + v_step_idx * 30) / 60) % 24;
        IF v_slot_hr >= v_night_start OR v_slot_hr < 5 THEN
          IF v_is_weekend AND v_weekend_night_rate > 0 THEN
            v_slot_rate := v_weekend_night_rate;
          ELSIF v_night_rate > 0 THEN
            v_slot_rate := v_night_rate;
          ELSIF v_is_weekend AND v_weekend_rate > 0 THEN
            v_slot_rate := v_weekend_rate;
          ELSE
            v_slot_rate := v_day_rate;
          END IF;
        ELSE
          IF v_is_weekend AND v_weekend_rate > 0 THEN
            v_slot_rate := v_weekend_rate;
          ELSE
            v_slot_rate := v_day_rate;
          END IF;
        END IF;
        v_floor_rm := v_floor_rm + (v_slot_rate * 0.5);
      END LOOP;

      RETURN jsonb_build_object(
        'matched', TRUE,
        'kind', 'court',
        'floor_total_rm', ROUND(v_floor_rm, 2),
        'deposit_rm', 0
      );
    END IF;
  END IF;

  -- 2. Tempahan Perkhidmatan (Multi-servis `selected_services` atau `service_id`)
  v_sel_services := CASE
    WHEN jsonb_typeof(v_meta->'selected_services') = 'array' AND jsonb_array_length(v_meta->'selected_services') > 0
      THEN v_meta->'selected_services'
    WHEN COALESCE(v_meta->>'service_id', '') <> ''
      THEN jsonb_build_array(jsonb_build_object('service_id', v_meta->>'service_id', 'variant_name', v_meta->>'variant_name'))
    ELSE '[]'::jsonb
  END;

  IF jsonb_array_length(v_sel_services) > 0 THEN
    FOR v_svc IN SELECT value FROM jsonb_array_elements(v_sel_services)
    LOOP
      BEGIN
        v_svc_id := NULLIF(TRIM(COALESCE(v_svc->>'service_id', v_svc->>'id', '')), '')::uuid;
      EXCEPTION WHEN OTHERS THEN
        v_svc_id := NULL;
      END;

      IF v_svc_id IS NOT NULL THEN
        SELECT id, price, variants, deposit_amount
        INTO v_bp
        FROM public.business_products
        WHERE id = v_svc_id
          AND shop_id = p_business_id
          AND is_active = TRUE
        LIMIT 1;

        IF FOUND THEN
          v_matched_any := TRUE;
          v_svc_price := GREATEST(0, COALESCE(v_bp.price, 0));
          v_var_name := LOWER(TRIM(COALESCE(v_svc->>'variant_name', '')));
          IF v_var_name <> '' AND v_bp.variants IS NOT NULL AND jsonb_typeof(v_bp.variants) = 'array' THEN
            FOR v_var IN SELECT value FROM jsonb_array_elements(v_bp.variants)
            LOOP
              IF LOWER(TRIM(COALESCE(v_var->>'name', ''))) = v_var_name THEN
                BEGIN
                  IF NULLIF(TRIM(COALESCE(v_var->>'price', '')), '') IS NOT NULL THEN
                    v_svc_price := GREATEST(0, (v_var->>'price')::numeric);
                  END IF;
                EXCEPTION WHEN OTHERS THEN NULL;
                END;
                EXIT;
              END IF;
            END LOOP;
          END IF;

          v_floor_rm := v_floor_rm + v_svc_price;
          v_deposit_rm := v_deposit_rm + GREATEST(0, COALESCE(v_bp.deposit_amount, 0));
        END IF;
      END IF;
    END LOOP;
  END IF;

  RETURN jsonb_build_object(
    'matched', v_matched_any,
    'kind', CASE WHEN v_matched_any THEN 'service' ELSE 'none' END,
    'floor_total_rm', ROUND(v_floor_rm, 2),
    'deposit_rm', ROUND(v_deposit_rm, 2)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.compute_service_or_court_booking_authoritative(UUID, DATE, TEXT, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.compute_service_or_court_booking_authoritative(UUID, DATE, TEXT, JSONB) TO service_role;

-- Kemas kini `calculate_and_lock_order_for_chip` untuk sahkan harga servis/gelanggang + mod deposit
CREATE OR REPLACE FUNCTION public.calculate_and_lock_order_for_chip(
  p_order_id TEXT,
  p_payment_channel TEXT DEFAULT 'duitnow_qr'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_order public.orders%ROWTYPE;
  v_booking public.bookings%ROWTYPE;
  v_business RECORD;
  v_is_uuid BOOLEAN := false;
  v_is_order BOOLEAN := false;
  v_is_booking BOOLEAN := false;
  v_order_uuid UUID;
  v_calc_subtotal_cents BIGINT := 0;
  v_discount_cents BIGINT := 0;
  v_shipping_fee_cents BIGINT := 0;
  v_discounted_subtotal_cents BIGINT := 0;
  v_gateway_fee_cents BIGINT := 0;
  v_commission_rate NUMERIC(5,2) := 5.00;
  v_commission_cents BIGINT := 0;
  v_merchant_net_cents BIGINT := 0;
  v_customer_total_cents BIGINT := 0;
  v_full_booking_cents BIGINT := 0;
  v_deposit_cents BIGINT := 0;
  v_is_deposit_plan BOOLEAN := false;
  v_stay_auth JSONB;
  v_svc_auth JSONB;
  v_floor_cents BIGINT := 0;
  v_existing_meta JSONB;
  v_item RECORD;
  v_item_qty INTEGER;
  v_item_unit_price NUMERIC;
  v_bp_price NUMERIC;
  v_variants JSONB;
  v_var JSONB;
  v_var_name TEXT;
  v_var_opt1 TEXT;
  v_var_opt2 TEXT;
  v_var_price NUMERIC;
  v_matched_var_price NUMERIC;
  v_matched_var_len INTEGER;
  v_item_name_lower TEXT;
  v_floor_price NUMERIC;
  v_auth_unit_price NUMERIC;
  v_notes_pos_match TEXT[];
BEGIN
  BEGIN
    v_order_uuid := TRIM(p_order_id)::uuid;
    v_is_uuid := true;
  EXCEPTION WHEN OTHERS THEN
    v_is_uuid := false;
  END;

  IF p_order_id LIKE 'RZRV-%' OR p_order_id ~ '^NB[0-9]{6}[A-Z0-9]{6}$' THEN
    SELECT * INTO v_booking
    FROM public.bookings
    WHERE booking_metadata->>'booking_id' = p_order_id
       OR booking_metadata->>'short_ref' = p_order_id
    FOR UPDATE;
    IF FOUND THEN
      v_is_booking := true;
    END IF;
  ELSIF v_is_uuid THEN
    SELECT * INTO v_order
    FROM public.orders
    WHERE id = v_order_uuid
    FOR UPDATE;
    IF FOUND THEN
      v_is_order := true;
    ELSE
      SELECT * INTO v_booking
      FROM public.bookings
      WHERE id = v_order_uuid
      FOR UPDATE;
      IF FOUND THEN
        v_is_booking := true;
      END IF;
    END IF;
  END IF;

  -- CABANG 1: TEMPAHAN (BOOKING — STAY, GELANGGANG, SERVIS)
  IF v_is_booking THEN
    v_existing_meta := COALESCE(v_booking.booking_metadata, '{}'::jsonb);

    IF LOWER(COALESCE(v_existing_meta->>'payment_status', '')) IN ('paid', 'deposit_paid') THEN
      RAISE EXCEPTION 'Tempahan ini telah pun dibayar.';
    END IF;

    IF v_booking.status IN ('cancelled', 'rejected', 'no_show') THEN
      RAISE EXCEPTION 'Tempahan ini telah dibatalkan atau tamat tempoh.';
    END IF;

    IF v_booking.status = 'holding'
       AND COALESCE(
         CASE WHEN COALESCE(v_existing_meta->>'payment_expires_at', '') <> ''
              THEN (v_existing_meta->>'payment_expires_at')::timestamptz
              ELSE NULL END,
         v_booking.created_at + INTERVAL '10 minutes'
       ) < NOW() THEN
      UPDATE public.bookings SET status = 'cancelled' WHERE id = v_booking.id;
      RAISE EXCEPTION 'Tempoh pegangan tempahan telah tamat. Sila buat tempahan semula.';
    END IF;

    SELECT id, business_name, COALESCE(platform_fee_percent, 5.0) AS fee_pct
    INTO v_business
    FROM public.businesses
    WHERE id = v_booking.business_id;

    v_stay_auth := public.compute_stay_booking_authoritative_total(
      v_booking.business_id,
      v_booking.booking_date,
      v_existing_meta,
      v_booking.customer_id
    );

    v_calc_subtotal_cents := ROUND(COALESCE(v_booking.total_price, 0) * 100)::bigint;

    IF COALESCE((v_stay_auth->>'is_stay')::boolean, false)
       AND COALESCE((v_stay_auth->>'room_found')::boolean, false) THEN
      v_floor_cents := ROUND(COALESCE((v_stay_auth->>'floor_total_rm')::numeric, 0) * 100)::bigint;
      v_discount_cents := ROUND(COALESCE((v_stay_auth->>'discount_rm')::numeric, 0) * 100)::bigint;
      v_discounted_subtotal_cents := GREATEST(v_calc_subtotal_cents, v_floor_cents);
      v_calc_subtotal_cents := v_discounted_subtotal_cents + v_discount_cents;
    ELSE
      -- Sahkan harga lantai berwibawa untuk Gelanggang Sukan & Perkhidmatan
      v_svc_auth := public.compute_service_or_court_booking_authoritative(
        v_booking.business_id,
        v_booking.booking_date,
        v_booking.booking_time,
        v_existing_meta
      );
      IF COALESCE((v_svc_auth->>'matched')::boolean, false) THEN
        v_floor_cents := ROUND(COALESCE((v_svc_auth->>'floor_total_rm')::numeric, 0) * 100)::bigint;
        v_deposit_cents := ROUND(COALESCE((v_svc_auth->>'deposit_rm')::numeric, 0) * 100)::bigint;
        v_discount_cents := LEAST(
          GREATEST(ROUND(COALESCE(NULLIF(TRIM(COALESCE(v_existing_meta->>'discount_amount', '')), '')::numeric, 0) * 100)::bigint, 0),
          v_floor_cents
        );
        v_discounted_subtotal_cents := GREATEST(v_calc_subtotal_cents, GREATEST(0, v_floor_cents - v_discount_cents));
        v_calc_subtotal_cents := v_discounted_subtotal_cents + v_discount_cents;
      ELSE
        v_discounted_subtotal_cents := GREATEST(0, v_calc_subtotal_cents);
      END IF;
    END IF;

    v_full_booking_cents := v_discounted_subtotal_cents;

    -- Sokongan mod bayaran Deposit (untuk perkhidmatan yang tetapkan deposit_amount > 0)
    IF LOWER(COALESCE(v_existing_meta->>'payment_plan', 'full')) = 'deposit'
       AND v_deposit_cents > 0
       AND v_deposit_cents < v_full_booking_cents THEN
      v_is_deposit_plan := true;
      v_customer_total_cents := v_deposit_cents;
    ELSE
      v_is_deposit_plan := false;
      v_customer_total_cents := v_full_booking_cents;
    END IF;

    IF v_customer_total_cents < 1000 THEN
      v_commission_cents := 0;
    ELSE
      v_commission_rate := COALESCE(v_business.fee_pct, 5.00);
      v_commission_cents := ROUND((v_customer_total_cents * v_commission_rate) / 100.0)::bigint;
    END IF;

    IF LOWER(p_payment_channel) = 'fpx' THEN
      v_gateway_fee_cents := GREATEST(100, ROUND(v_customer_total_cents * 0.015)::bigint);
    ELSIF LOWER(p_payment_channel) = 'card' THEN
      v_gateway_fee_cents := ROUND(v_customer_total_cents * 0.024)::bigint;
    ELSE
      v_gateway_fee_cents := GREATEST(20, ROUND(v_customer_total_cents * 0.010)::bigint);
    END IF;

    v_merchant_net_cents := GREATEST(0, v_customer_total_cents - v_commission_cents - v_gateway_fee_cents);

    UPDATE public.bookings
    SET total_price = ROUND((v_full_booking_cents / 100.0)::numeric, 2),
        booking_metadata = v_existing_meta || jsonb_build_object(
          'expected_amount_cents', v_customer_total_cents,
          'full_total_cents', v_full_booking_cents,
          'payment_plan', CASE WHEN v_is_deposit_plan THEN 'deposit' ELSE 'full' END,
          'deposit_cents', CASE WHEN v_is_deposit_plan THEN v_customer_total_cents ELSE 0 END,
          'balance_due_cents', CASE WHEN v_is_deposit_plan THEN (v_full_booking_cents - v_customer_total_cents) ELSE 0 END,
          'payment_channel', LOWER(COALESCE(p_payment_channel, 'duitnow_qr')),
          'server_discount_cents', v_discount_cents
        )
    WHERE id = v_booking.id;

    RETURN jsonb_build_object(
      'target_type', 'booking',
      'order_id', p_order_id,
      'booking_uuid', v_booking.id,
      'business_id', v_booking.business_id,
      'business_name', v_business.business_name,
      'subtotal_cents', v_calc_subtotal_cents,
      'discount_cents', v_discount_cents,
      'shipping_fee_cents', 0,
      'gateway_fee_cents', v_gateway_fee_cents,
      'platform_commission_cents', v_commission_cents,
      'merchant_net_cents', v_merchant_net_cents,
      'total_cents', v_customer_total_cents,
      'full_total_cents', v_full_booking_cents,
      'payment_plan', CASE WHEN v_is_deposit_plan THEN 'deposit' ELSE 'full' END,
      'total_rm', ROUND((v_customer_total_cents / 100.0)::numeric, 2)
    );

  -- CABANG 2: PESANAN PRODUK / F&B (ORDER)
  ELSIF v_is_order THEN
    IF v_order.payment_status = 'paid' THEN
      RAISE EXCEPTION 'Pesanan ini telah pun dibayar.';
    END IF;

    IF v_order.status = 'cancelled' THEN
      RAISE EXCEPTION 'Pesanan ini telah dibatalkan.';
    END IF;

    SELECT id, business_name, COALESCE(platform_fee_percent, 5.0) AS fee_pct
    INTO v_business
    FROM public.businesses
    WHERE id = v_order.business_id;

    v_calc_subtotal_cents := 0;

    FOR v_item IN
      SELECT
        oi.product_id, oi.product_name, oi.quantity, oi.unit_price, oi.subtotal,
        bp.id AS bp_id, bp.price AS bp_price,
        CASE WHEN bp.id IS NOT NULL THEN to_jsonb(bp)->'variants' ELSE NULL END AS bp_variants
      FROM public.order_items oi
      LEFT JOIN public.business_products bp ON bp.id = oi.product_id
      WHERE oi.order_id = v_order.id
    LOOP
      v_item_qty := GREATEST(COALESCE(v_item.quantity, 1), 1);
      v_item_unit_price := COALESCE(v_item.unit_price, 0);
      IF v_item_unit_price <= 0 AND COALESCE(v_item.subtotal, 0) > 0 THEN
        v_item_unit_price := v_item.subtotal / v_item_qty;
      END IF;

      IF v_item.bp_id IS NOT NULL THEN
        v_bp_price := GREATEST(COALESCE(v_item.bp_price, 0), 0);
        v_variants := v_item.bp_variants;
        v_matched_var_price := 0;
        v_matched_var_len := 0;
        v_item_name_lower := LOWER(COALESCE(v_item.product_name, ''));

        IF v_variants IS NOT NULL AND jsonb_typeof(v_variants) = 'array' AND jsonb_array_length(v_variants) > 0 THEN
          FOR v_var IN SELECT value FROM jsonb_array_elements(v_variants)
          LOOP
            v_var_name := LOWER(TRIM(COALESCE(v_var->>'name', '')));
            v_var_opt1 := LOWER(TRIM(COALESCE(v_var->>'option1', '')));
            v_var_opt2 := LOWER(TRIM(COALESCE(v_var->>'option2', '')));
            BEGIN
              v_var_price := NULLIF(TRIM(COALESCE(v_var->>'price', '')), '')::numeric;
            EXCEPTION WHEN OTHERS THEN
              v_var_price := NULL;
            END;

            IF v_var_price IS NOT NULL AND v_var_price > 0 THEN
              IF v_var_name <> '' AND (
                   POSITION('(' || v_var_name || ')' IN v_item_name_lower) > 0
                OR POSITION('(' || v_var_name || ' •' IN v_item_name_lower) > 0
                OR POSITION('• ' || v_var_name || ')' IN v_item_name_lower) > 0
                OR POSITION('(' || v_var_name || ',' IN v_item_name_lower) > 0
                OR POSITION(v_var_name IN v_item_name_lower) > 0
              ) THEN
                IF LENGTH(v_var_name) >= v_matched_var_len THEN
                  v_matched_var_price := v_var_price;
                  v_matched_var_len := LENGTH(v_var_name);
                END IF;
              ELSIF v_var_opt1 <> '' AND v_var_opt2 <> ''
                AND POSITION(v_var_opt1 IN v_item_name_lower) > 0
                AND POSITION(v_var_opt2 IN v_item_name_lower) > 0 THEN
                IF (LENGTH(v_var_opt1) + LENGTH(v_var_opt2)) >= v_matched_var_len THEN
                  v_matched_var_price := v_var_price;
                  v_matched_var_len := LENGTH(v_var_opt1) + LENGTH(v_var_opt2);
                END IF;
              END IF;
            END IF;
          END LOOP;

          IF v_matched_var_price <= 0 AND v_item_unit_price > 0 THEN
            FOR v_var IN SELECT value FROM jsonb_array_elements(v_variants)
            LOOP
              BEGIN
                v_var_price := NULLIF(TRIM(COALESCE(v_var->>'price', '')), '')::numeric;
              EXCEPTION WHEN OTHERS THEN
                v_var_price := NULL;
              END;
              IF v_var_price IS NOT NULL AND v_var_price > 0 AND ABS(v_var_price - v_item_unit_price) < 0.02 THEN
                v_matched_var_price := v_var_price;
                EXIT;
              END IF;
            END LOOP;
          END IF;
        END IF;

        v_floor_price := CASE WHEN v_matched_var_price > 0 THEN v_matched_var_price ELSE v_bp_price END;
        v_auth_unit_price := GREATEST(v_floor_price, v_item_unit_price);
      ELSE
        v_auth_unit_price := GREATEST(0, v_item_unit_price);
      END IF;

      v_calc_subtotal_cents := v_calc_subtotal_cents + (ROUND(v_auth_unit_price * 100)::bigint * v_item_qty);
    END LOOP;

    IF v_calc_subtotal_cents <= 0 THEN
      v_calc_subtotal_cents := ROUND(COALESCE(v_order.total, 0) * 100)::bigint;
    END IF;

    v_shipping_fee_cents := GREATEST(0, ROUND(COALESCE(v_order.shipping_fee, 0) * 100)::bigint);
    IF v_shipping_fee_cents <= 0 AND COALESCE(v_order.notes, '') <> '' THEN
      v_notes_pos_match := regexp_match(v_order.notes, 'Pos:\s*RM\s*([0-9]+(?:\.[0-9]{1,2})?)', 'i');
      IF v_notes_pos_match IS NOT NULL AND v_notes_pos_match[1] IS NOT NULL THEN
        BEGIN
          v_shipping_fee_cents := GREATEST(0, ROUND((v_notes_pos_match[1]::numeric) * 100)::bigint);
        EXCEPTION WHEN OTHERS THEN
          v_shipping_fee_cents := 0;
        END;
      END IF;
    END IF;

    v_discount_cents := LEAST(GREATEST(COALESCE(v_order.discount_cents, 0), 0), v_calc_subtotal_cents);
    v_discounted_subtotal_cents := GREATEST(0, v_calc_subtotal_cents - v_discount_cents);
    v_customer_total_cents := v_discounted_subtotal_cents + v_shipping_fee_cents;

    IF v_discounted_subtotal_cents < 1000 THEN
      v_commission_cents := 0;
    ELSE
      v_commission_rate := COALESCE(v_business.fee_pct, 5.00);
      v_commission_cents := ROUND((v_discounted_subtotal_cents * v_commission_rate) / 100.0)::bigint;
    END IF;

    IF LOWER(p_payment_channel) = 'fpx' THEN
      v_gateway_fee_cents := GREATEST(100, ROUND(v_customer_total_cents * 0.015)::bigint);
    ELSIF LOWER(p_payment_channel) = 'card' THEN
      v_gateway_fee_cents := ROUND(v_customer_total_cents * 0.024)::bigint;
    ELSE
      v_gateway_fee_cents := GREATEST(20, ROUND(v_customer_total_cents * 0.010)::bigint);
    END IF;

    v_merchant_net_cents := GREATEST(0, v_customer_total_cents - v_commission_cents - v_gateway_fee_cents);

    UPDATE public.orders
    SET subtotal_cents = v_calc_subtotal_cents,
        discount_cents = v_discount_cents,
        shipping_fee = ROUND((v_shipping_fee_cents / 100.0)::numeric, 2),
        gateway_fee_cents = v_gateway_fee_cents,
        platform_commission_cents = v_commission_cents,
        merchant_net_cents = v_merchant_net_cents,
        total_cents = v_customer_total_cents,
        total = ROUND((v_customer_total_cents / 100.0)::numeric, 2),
        updated_at = NOW()
    WHERE id = v_order.id;

    RETURN jsonb_build_object(
      'target_type', 'order',
      'order_id', v_order.id,
      'business_id', v_order.business_id,
      'business_name', v_business.business_name,
      'subtotal_cents', v_calc_subtotal_cents,
      'discount_cents', v_discount_cents,
      'shipping_fee_cents', v_shipping_fee_cents,
      'gateway_fee_cents', v_gateway_fee_cents,
      'platform_commission_cents', v_commission_cents,
      'merchant_net_cents', v_merchant_net_cents,
      'total_cents', v_customer_total_cents,
      'total_rm', ROUND((v_customer_total_cents / 100.0)::numeric, 2)
    );
  ELSE
    RAISE EXCEPTION 'Pesanan atau tempahan tidak ditemui untuk rujukan: %', p_order_id;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.calculate_and_lock_order_for_chip(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.calculate_and_lock_order_for_chip(TEXT, TEXT) TO service_role;

-- Kemas kini `process_verified_chip_webhook` untuk sokongan `deposit_paid`
CREATE OR REPLACE FUNCTION public.process_verified_chip_webhook(
  p_chip_purchase_id TEXT,
  p_event_type TEXT,
  p_reference_id TEXT,
  p_paid_cents BIGINT,
  p_payment_method TEXT,
  p_raw_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_order public.orders%ROWTYPE;
  v_booking public.bookings%ROWTYPE;
  v_fee_pct NUMERIC(5, 2) := 5.00;
  v_is_uuid BOOLEAN := FALSE;
  v_is_order BOOLEAN := FALSE;
  v_is_booking BOOLEAN := FALSE;
  v_ref_uuid UUID;
  v_expected_cents BIGINT;
  v_full_total_cents BIGINT;
  v_is_deposit_plan BOOLEAN := FALSE;
  v_final_pay_status TEXT := 'paid';
  v_net_cents BIGINT;
  v_comm_cents BIGINT;
  v_gateway_cents BIGINT;
  v_new_balance_cents BIGINT;
  v_existing_meta JSONB;
  v_updated_meta JSONB;
  v_bound_purchase_id TEXT;
  v_pay_ch TEXT;
  v_voucher_code TEXT;
  v_voucher_id UUID;
BEGIN
  IF p_chip_purchase_id IS NULL OR TRIM(p_chip_purchase_id) = '' THEN
    RAISE EXCEPTION 'Missing chip_purchase_id';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.processed_payment_webhooks
    WHERE chip_purchase_id = p_chip_purchase_id
  ) THEN
    RETURN jsonb_build_object(
      'success', true,
      'idempotent_skip', true,
      'message', 'Webhook already processed for purchase ' || p_chip_purchase_id
    );
  END IF;

  BEGIN
    v_ref_uuid := TRIM(p_reference_id)::uuid;
    v_is_uuid := TRUE;
  EXCEPTION WHEN OTHERS THEN
    v_is_uuid := FALSE;
  END;

  IF p_reference_id LIKE 'RZRV-%' OR p_reference_id ~ '^NB[0-9]{6}[A-Z0-9]{6}$' THEN
    SELECT * INTO v_booking
    FROM public.bookings
    WHERE booking_metadata->>'booking_id' = p_reference_id
       OR booking_metadata->>'short_ref' = p_reference_id
    FOR UPDATE;
    IF FOUND THEN v_is_booking := TRUE; END IF;
  ELSIF v_is_uuid THEN
    SELECT * INTO v_order FROM public.orders WHERE id = v_ref_uuid FOR UPDATE;
    IF FOUND THEN
      v_is_order := TRUE;
    ELSE
      SELECT * INTO v_booking FROM public.bookings WHERE id = v_ref_uuid FOR UPDATE;
      IF FOUND THEN v_is_booking := TRUE; END IF;
    END IF;
  END IF;

  -- CABANG A: PENYELESAIAN TEMPAHAN (BOOKING)
  IF v_is_booking THEN
    v_existing_meta := CASE
      WHEN v_booking.booking_metadata IS NOT NULL AND jsonb_typeof(v_booking.booking_metadata) = 'object'
      THEN v_booking.booking_metadata
      ELSE '{}'::jsonb
    END;

    IF LOWER(COALESCE(v_existing_meta->>'payment_status', '')) IN ('paid', 'deposit_paid') THEN
      RETURN jsonb_build_object(
        'success', true, 'idempotent_skip', true,
        'type', 'booking', 'target_type', 'booking',
        'id', v_booking.id, 'booking_id', v_booking.id,
        'message', 'Booking already marked as paid'
      );
    END IF;

    IF v_booking.status IN ('cancelled', 'rejected', 'no_show') THEN
      RAISE EXCEPTION 'Booking % telah dibatalkan (status: %) — bayaran lewat memerlukan pemulangan wang.',
        v_booking.id, v_booking.status;
    END IF;

    v_bound_purchase_id := TRIM(COALESCE(v_existing_meta->>'chip_purchase_id', ''));
    IF v_bound_purchase_id <> '' AND v_bound_purchase_id <> TRIM(p_chip_purchase_id) THEN
      RAISE EXCEPTION 'Mismatch chip_purchase_id for booking %', v_booking.id;
    END IF;

    v_full_total_cents := GREATEST(
      ROUND(COALESCE(v_booking.total_price, 0) * 100)::bigint,
      COALESCE(NULLIF(TRIM(COALESCE(v_existing_meta->>'full_total_cents', '')), '')::bigint, 0)
    );
    v_is_deposit_plan := LOWER(COALESCE(v_existing_meta->>'payment_plan', 'full')) = 'deposit'
      AND COALESCE(NULLIF(TRIM(COALESCE(v_existing_meta->>'expected_amount_cents', '')), '')::bigint, 0) > 0
      AND COALESCE(NULLIF(TRIM(COALESCE(v_existing_meta->>'expected_amount_cents', '')), '')::bigint, 0) < v_full_total_cents;

    IF v_is_deposit_plan THEN
      v_expected_cents := (v_existing_meta->>'expected_amount_cents')::bigint;
      v_final_pay_status := 'deposit_paid';
    ELSE
      v_expected_cents := GREATEST(
        v_full_total_cents,
        COALESCE(NULLIF(TRIM(COALESCE(v_existing_meta->>'expected_amount_cents', '')), '')::bigint, 0)
      );
      v_final_pay_status := 'paid';
    END IF;

    IF p_paid_cents IS NULL OR p_paid_cents <= 0 OR p_paid_cents < v_expected_cents THEN
      RAISE EXCEPTION 'Amount mismatch for booking %: expected % cents, received % cents',
        v_booking.id, v_expected_cents, COALESCE(p_paid_cents, 0);
    END IF;

    SELECT COALESCE(b.platform_fee_percent, 5.00) INTO v_fee_pct
    FROM public.businesses b
    WHERE b.id = v_booking.business_id;

    v_comm_cents := CASE
      WHEN p_paid_cents < 1000 THEN 0
      ELSE ROUND((p_paid_cents * COALESCE(v_fee_pct, 5.00)) / 100.0)::bigint
    END;

    v_pay_ch := LOWER(COALESCE(p_payment_method, v_existing_meta->>'payment_channel', 'duitnow_qr'));
    IF v_pay_ch LIKE '%fpx%' THEN
      v_gateway_cents := GREATEST(100, ROUND(p_paid_cents * 0.015)::bigint);
    ELSIF v_pay_ch LIKE '%card%' OR v_pay_ch LIKE '%visa%' OR v_pay_ch LIKE '%master%' THEN
      v_gateway_cents := ROUND(p_paid_cents * 0.024)::bigint;
    ELSE
      v_gateway_cents := GREATEST(20, ROUND(p_paid_cents * 0.010)::bigint);
    END IF;
    v_net_cents := GREATEST(0, p_paid_cents - v_comm_cents - v_gateway_cents);

    INSERT INTO public.processed_payment_webhooks (
      chip_purchase_id, event_type, target_type, target_id, paid_cents, raw_payload
    ) VALUES (
      p_chip_purchase_id, COALESCE(p_event_type, 'purchase.paid'), 'booking',
      v_booking.id::text, p_paid_cents, COALESCE(p_raw_payload, '{}'::jsonb)
    );

    v_updated_meta := v_existing_meta || jsonb_build_object(
      'payment_status', v_final_pay_status,
      'payment_method', COALESCE(p_payment_method, 'chip_online'),
      'chip_purchase_id', p_chip_purchase_id,
      'transaction_ref', p_chip_purchase_id,
      'verified_by_webhook', true,
      'paid_cents', p_paid_cents,
      'deposit_paid_cents', CASE WHEN v_is_deposit_plan THEN p_paid_cents ELSE 0 END,
      'balance_due_cents', GREATEST(0, v_full_total_cents - p_paid_cents),
      'paid_at', NOW()
    );

    UPDATE public.bookings
    SET status = CASE WHEN status = 'holding' THEN 'pending' ELSE status END,
        booking_metadata = v_updated_meta
    WHERE id = v_booking.id;

    v_voucher_code := UPPER(TRIM(COALESCE(v_existing_meta->>'voucher_code', '')));
    IF v_voucher_code <> '' AND NOT EXISTS (
      SELECT 1 FROM public.voucher_usages WHERE booking_id = v_booking.id
    ) THEN
      SELECT id INTO v_voucher_id
      FROM public.vouchers
      WHERE business_id = v_booking.business_id
        AND UPPER(TRIM(code)) = v_voucher_code
      LIMIT 1;

      IF v_voucher_id IS NOT NULL THEN
        BEGIN
          INSERT INTO public.voucher_usages (
            voucher_id, business_id, user_id, booking_id, discount_amount, order_subtotal
          ) VALUES (
            v_voucher_id,
            v_booking.business_id,
            v_booking.customer_id,
            v_booking.id,
            COALESCE(NULLIF(TRIM(COALESCE(v_existing_meta->>'discount_amount', '')), '')::numeric, 0),
            COALESCE(NULLIF(TRIM(COALESCE(v_existing_meta->>'original_subtotal', '')), '')::numeric, COALESCE(v_booking.total_price, 0))
          );
        EXCEPTION WHEN OTHERS THEN NULL;
        END;
      END IF;
    END IF;

    INSERT INTO public.merchant_balances (
      business_id, available_balance_cents, lifetime_gross_cents, lifetime_net_cents, updated_at
    ) VALUES (
      v_booking.business_id, v_net_cents, p_paid_cents, v_net_cents, NOW()
    )
    ON CONFLICT (business_id) DO UPDATE
    SET available_balance_cents = public.merchant_balances.available_balance_cents + EXCLUDED.available_balance_cents,
        lifetime_gross_cents    = public.merchant_balances.lifetime_gross_cents + EXCLUDED.lifetime_gross_cents,
        lifetime_net_cents      = public.merchant_balances.lifetime_net_cents + EXCLUDED.lifetime_net_cents,
        updated_at              = NOW()
    RETURNING available_balance_cents INTO v_new_balance_cents;

    INSERT INTO public.merchant_ledger_entries (
      business_id, entry_type, amount_cents, balance_after_cents,
      reference_type, reference_id, chip_purchase_id, description, metadata
    ) VALUES (
      v_booking.business_id, 'sale_credit', v_net_cents, v_new_balance_cents,
      'booking', v_booking.id::text, p_chip_purchase_id,
      CASE WHEN v_is_deposit_plan THEN 'Kredit deposit tempahan #' ELSE 'Kredit bayaran tempahan #' END
        || COALESCE(v_existing_meta->>'short_ref', LEFT(v_booking.id::text, 8)),
      jsonb_build_object(
        'gross_cents', p_paid_cents,
        'platform_commission_cents', v_comm_cents,
        'gateway_fee_cents', v_gateway_cents,
        'payment_method', p_payment_method,
        'payment_status', v_final_pay_status
      )
    );

    RETURN jsonb_build_object(
      'success', true,
      'type', 'booking',
      'target_type', 'booking',
      'id', v_booking.id,
      'booking_id', v_booking.id,
      'payment_status', v_final_pay_status,
      'paid_cents', p_paid_cents,
      'balance_due_cents', GREATEST(0, v_full_total_cents - p_paid_cents),
      'merchant_net_cents', v_net_cents,
      'new_balance_cents', v_new_balance_cents
    );

  -- CABANG B: PENYELESAIAN PESANAN PRODUK / F&B (ORDER)
  ELSIF v_is_order THEN
    IF v_order.payment_status = 'paid' THEN
      RETURN jsonb_build_object(
        'success', true, 'idempotent_skip', true,
        'type', 'order', 'target_type', 'order',
        'id', v_order.id, 'order_id', v_order.id,
        'message', 'Order already marked as paid'
      );
    END IF;

    IF v_order.status = 'cancelled' THEN
      RAISE EXCEPTION 'Order % telah dibatalkan — bayaran lewat memerlukan pemulangan wang.', v_order.id;
    END IF;

    v_bound_purchase_id := TRIM(COALESCE(v_order.chip_purchase_id, ''));
    IF v_bound_purchase_id <> '' AND v_bound_purchase_id <> TRIM(p_chip_purchase_id) THEN
      RAISE EXCEPTION 'Mismatch chip_purchase_id for order %', v_order.id;
    END IF;

    v_expected_cents := COALESCE(v_order.total_cents, ROUND(COALESCE(v_order.total, 0) * 100)::bigint);
    IF p_paid_cents IS NULL OR p_paid_cents <= 0 OR p_paid_cents < v_expected_cents THEN
      RAISE EXCEPTION 'Amount mismatch for order %: expected % cents, received % cents',
        v_order.id, v_expected_cents, COALESCE(p_paid_cents, 0);
    END IF;

    SELECT COALESCE(b.platform_fee_percent, 5.00) INTO v_fee_pct
    FROM public.businesses b
    WHERE b.id = v_order.business_id;

    v_comm_cents := COALESCE(v_order.platform_commission_cents,
      CASE WHEN p_paid_cents < 1000 THEN 0 ELSE ROUND((p_paid_cents * COALESCE(v_fee_pct, 5.00)) / 100.0)::bigint END
    );

    v_pay_ch := LOWER(COALESCE(p_payment_method, 'duitnow_qr'));
    v_gateway_cents := COALESCE(v_order.gateway_fee_cents,
      CASE
        WHEN v_pay_ch LIKE '%fpx%' THEN GREATEST(100, ROUND(p_paid_cents * 0.015)::bigint)
        WHEN v_pay_ch LIKE '%card%' OR v_pay_ch LIKE '%visa%' OR v_pay_ch LIKE '%master%' THEN ROUND(p_paid_cents * 0.024)::bigint
        ELSE GREATEST(20, ROUND(p_paid_cents * 0.010)::bigint)
      END
    );
    v_net_cents := GREATEST(0, p_paid_cents - v_comm_cents - v_gateway_cents);

    INSERT INTO public.processed_payment_webhooks (
      chip_purchase_id, event_type, target_type, target_id, paid_cents, raw_payload
    ) VALUES (
      p_chip_purchase_id, COALESCE(p_event_type, 'purchase.paid'), 'order',
      v_order.id::text, p_paid_cents, COALESCE(p_raw_payload, '{}'::jsonb)
    );

    UPDATE public.orders
    SET payment_status = 'paid',
        payment_method = COALESCE(p_payment_method, payment_method),
        chip_purchase_id = p_chip_purchase_id,
        paid_at = NOW(),
        status = CASE WHEN status IN ('holding', 'awaiting_payment') THEN 'pending' ELSE status END,
        updated_at = NOW()
    WHERE id = v_order.id;

    INSERT INTO public.merchant_balances (
      business_id, available_balance_cents, lifetime_gross_cents, lifetime_net_cents, updated_at
    ) VALUES (
      v_order.business_id, v_net_cents, p_paid_cents, v_net_cents, NOW()
    )
    ON CONFLICT (business_id) DO UPDATE
    SET available_balance_cents = public.merchant_balances.available_balance_cents + EXCLUDED.available_balance_cents,
        lifetime_gross_cents    = public.merchant_balances.lifetime_gross_cents + EXCLUDED.lifetime_gross_cents,
        lifetime_net_cents      = public.merchant_balances.lifetime_net_cents + EXCLUDED.lifetime_net_cents,
        updated_at              = NOW()
    RETURNING available_balance_cents INTO v_new_balance_cents;

    INSERT INTO public.merchant_ledger_entries (
      business_id, entry_type, amount_cents, balance_after_cents,
      reference_type, reference_id, chip_purchase_id, description, metadata
    ) VALUES (
      v_order.business_id, 'sale_credit', v_net_cents, v_new_balance_cents,
      'order', v_order.id::text, p_chip_purchase_id,
      'Kredit jualan pesanan #' || LEFT(v_order.id::text, 8),
      jsonb_build_object(
        'gross_cents', p_paid_cents,
        'platform_commission_cents', v_comm_cents,
        'gateway_fee_cents', v_gateway_cents,
        'payment_method', p_payment_method
      )
    );

    RETURN jsonb_build_object(
      'success', true,
      'type', 'order',
      'target_type', 'order',
      'id', v_order.id,
      'order_id', v_order.id,
      'paid_cents', p_paid_cents,
      'merchant_net_cents', v_net_cents,
      'new_balance_cents', v_new_balance_cents
    );
  ELSE
    RAISE EXCEPTION 'Target booking or order not found for reference: %', p_reference_id;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.process_verified_chip_webhook(TEXT, TEXT, TEXT, BIGINT, TEXT, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.process_verified_chip_webhook(TEXT, TEXT, TEXT, BIGINT, TEXT, JSONB) TO service_role;

-- ==============================================================================
-- 10. GILIRAN WALK-IN ATOMIK & RINGKASAN AWAM TANPA PII (SIFAR DUPLIKAT A001)
-- ==============================================================================
DROP FUNCTION IF EXISTS public.get_public_queue_summary(UUID);
CREATE OR REPLACE FUNCTION public.get_public_queue_summary(p_business_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_today_start_myt TIMESTAMPTZ := ((NOW() AT TIME ZONE 'Asia/Kuala_Lumpur')::date::timestamp AT TIME ZONE 'Asia/Kuala_Lumpur');
  v_total_chairs INTEGER := 1;
  v_op_hours JSONB;
  v_avg_mins INTEGER := 15;
  v_allow_remote BOOLEAN := TRUE;
  v_waiting_count INTEGER := 0;
  v_serving_count INTEGER := 0;
  v_calling_count INTEGER := 0;
  v_now_serving TEXT := NULL;
  v_est_wait INTEGER := 0;
  v_staff_queues JSONB := '{}'::jsonb;
  v_board JSONB := '[]'::jsonb;
BEGIN
  SELECT
    GREATEST(1, COALESCE(total_chairs, 1)),
    operating_hours
  INTO v_total_chairs, v_op_hours
  FROM public.business_settings
  WHERE business_id = p_business_id
  LIMIT 1;

  IF v_op_hours IS NOT NULL THEN
    BEGIN
      v_avg_mins := GREATEST(5, COALESCE(NULLIF(TRIM(COALESCE(v_op_hours->>'estimated_wait_minutes', '')), '')::integer, 15));
    EXCEPTION WHEN OTHERS THEN
      v_avg_mins := 15;
    END;
    IF v_op_hours ? 'allow_remote_queue_join' THEN
      v_allow_remote := (v_op_hours->>'allow_remote_queue_join')::boolean;
    END IF;
  END IF;

  SELECT
    COUNT(*) FILTER (WHERE status = 'waiting'),
    COUNT(*) FILTER (WHERE status = 'serving'),
    COUNT(*) FILTER (WHERE status = 'calling')
  INTO v_waiting_count, v_serving_count, v_calling_count
  FROM public.queue_tickets
  WHERE business_id = p_business_id
    AND created_at >= v_today_start_myt
    AND status IN ('waiting', 'calling', 'serving');

  SELECT ticket_number INTO v_now_serving
  FROM public.queue_tickets
  WHERE business_id = p_business_id
    AND created_at >= v_today_start_myt
    AND status IN ('calling', 'serving')
  ORDER BY COALESCE(called_at, serving_at, created_at) DESC
  LIMIT 1;

  SELECT COALESCE(jsonb_object_agg(assigned_staff_id::text, cnt), '{}'::jsonb)
  INTO v_staff_queues
  FROM (
    SELECT assigned_staff_id, COUNT(*)::integer AS cnt
    FROM public.queue_tickets
    WHERE business_id = p_business_id
      AND created_at >= v_today_start_myt
      AND status IN ('waiting', 'calling')
      AND assigned_staff_id IS NOT NULL
    GROUP BY assigned_staff_id
  ) sq;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id', qt.id,
    'ticket_number', qt.ticket_number,
    'service_name', qt.service_name,
    'station_or_chair', qt.station_or_chair,
    'assigned_staff_id', qt.assigned_staff_id,
    'assigned_staff_name', qt.assigned_staff_name,
    'status', qt.status,
    'estimated_wait_minutes', qt.estimated_wait_minutes,
    'called_at', qt.called_at,
    'created_at', qt.created_at
  ) ORDER BY qt.created_at ASC), '[]'::jsonb)
  INTO v_board
  FROM public.queue_tickets qt
  WHERE qt.business_id = p_business_id
    AND qt.created_at >= v_today_start_myt
    AND qt.status IN ('waiting', 'calling', 'serving');

  v_est_wait := CEIL((v_waiting_count::numeric * v_avg_mins::numeric) / GREATEST(1, v_total_chairs))::integer;

  RETURN jsonb_build_object(
    'waiting_count', v_waiting_count,
    'serving_count', v_serving_count,
    'calling_count', v_calling_count,
    'now_serving_number', v_now_serving,
    'total_chairs', v_total_chairs,
    'avg_service_mins', v_avg_mins,
    'estimated_wait_mins', v_est_wait,
    'allow_remote_join', v_allow_remote,
    'staff_queues', v_staff_queues,
    'board', v_board
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_public_queue_summary(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_queue_summary(UUID) TO anon, authenticated, service_role;

DROP FUNCTION IF EXISTS public.join_walkin_queue(UUID, TEXT, TEXT, TEXT, UUID, UUID, TEXT, TEXT, BOOLEAN);
CREATE OR REPLACE FUNCTION public.join_walkin_queue(
  p_business_id UUID,
  p_customer_name TEXT,
  p_phone_number TEXT DEFAULT NULL,
  p_service_name TEXT DEFAULT NULL,
  p_service_id UUID DEFAULT NULL,
  p_assigned_staff_id UUID DEFAULT NULL,
  p_assigned_staff_name TEXT DEFAULT NULL,
  p_notes TEXT DEFAULT NULL,
  p_is_on_premise_qr BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_today_myt DATE := (NOW() AT TIME ZONE 'Asia/Kuala_Lumpur')::date;
  v_today_start_myt TIMESTAMPTZ := (v_today_myt::timestamp AT TIME ZONE 'Asia/Kuala_Lumpur');
  v_op_hours JSONB;
  v_total_chairs INTEGER := 1;
  v_allow_remote BOOLEAN := TRUE;
  v_avg_mins INTEGER := 15;
  v_svc_dur INTEGER;
  v_max_seq INTEGER := 0;
  v_next_seq INTEGER;
  v_ticket_number TEXT;
  v_waiting_ahead INTEGER := 0;
  v_est_wait INTEGER := 15;
  v_clean_name TEXT := TRIM(COALESCE(p_customer_name, ''));
  v_clean_phone TEXT := NULLIF(TRIM(COALESCE(p_phone_number, '')), '');
  v_staff_name TEXT := NULLIF(TRIM(COALESCE(p_assigned_staff_name, '')), '');
  v_is_merchant BOOLEAN := FALSE;
  v_inserted public.queue_tickets%ROWTYPE;
BEGIN
  IF p_business_id IS NULL THEN
    RAISE EXCEPTION 'ID perniagaan diperlukan.' USING ERRCODE = '22023';
  END IF;

  IF v_clean_name = '' THEN
    RAISE EXCEPTION 'Sila masukkan nama anda untuk menyertai giliran.' USING ERRCODE = '22023';
  END IF;

  IF (SELECT auth.uid()) IS NOT NULL THEN
    v_is_merchant := public.is_business_owner_or_staff(p_business_id);
  END IF;

  SELECT GREATEST(1, COALESCE(total_chairs, 1)), operating_hours
  INTO v_total_chairs, v_op_hours
  FROM public.business_settings
  WHERE business_id = p_business_id
  LIMIT 1;

  IF v_op_hours IS NOT NULL THEN
    IF v_op_hours ? 'allow_remote_queue_join' THEN
      v_allow_remote := (v_op_hours->>'allow_remote_queue_join')::boolean;
    END IF;
    BEGIN
      v_avg_mins := GREATEST(5, COALESCE(NULLIF(TRIM(COALESCE(v_op_hours->>'estimated_wait_minutes', '')), '')::integer, 15));
    EXCEPTION WHEN OTHERS THEN
      v_avg_mins := 15;
    END;
  END IF;

  IF NOT v_is_merchant AND NOT p_is_on_premise_qr AND NOT v_allow_remote THEN
    RAISE EXCEPTION 'Kedai ini hanya menerima pendaftaran giliran melalui imbasan QR di premis.'
      USING ERRCODE = '42501';
  END IF;

  IF p_service_id IS NOT NULL THEN
    SELECT duration_minutes INTO v_svc_dur
    FROM public.business_products
    WHERE id = p_service_id AND shop_id = p_business_id
    LIMIT 1;
    IF v_svc_dur IS NOT NULL AND v_svc_dur >= 5 THEN
      v_avg_mins := v_svc_dur;
    END IF;
  END IF;

  IF p_assigned_staff_id IS NOT NULL AND v_staff_name IS NULL THEN
    SELECT name INTO v_staff_name
    FROM public.team_members
    WHERE id = p_assigned_staff_id AND business_id = p_business_id
    LIMIT 1;
  END IF;

  -- Kunci transaksi harian bagi setiap kedai -> SIFAR nombor bertindih A001!
  PERFORM pg_advisory_xact_lock(hashtext(p_business_id::text || ':queue:' || v_today_myt::text));

  SELECT COALESCE(MAX(
    CASE
      WHEN regexp_replace(ticket_number, '[^0-9]', '', 'g') ~ '^[0-9]+$'
      THEN regexp_replace(ticket_number, '[^0-9]', '', 'g')::integer
      ELSE 0
    END
  ), 0)
  INTO v_max_seq
  FROM public.queue_tickets
  WHERE business_id = p_business_id
    AND created_at >= v_today_start_myt;

  v_next_seq := v_max_seq + 1;
  v_ticket_number := 'A' || LPAD(v_next_seq::text, 3, '0');

  SELECT COUNT(*) INTO v_waiting_ahead
  FROM public.queue_tickets
  WHERE business_id = p_business_id
    AND created_at >= v_today_start_myt
    AND status = 'waiting'
    AND (p_assigned_staff_id IS NULL OR assigned_staff_id = p_assigned_staff_id);

  v_est_wait := GREATEST(
    v_avg_mins,
    CEIL(((v_waiting_ahead + 1)::numeric * v_avg_mins::numeric) /
      CASE WHEN p_assigned_staff_id IS NOT NULL THEN 1 ELSE GREATEST(1, v_total_chairs) END
    )::integer
  );

  INSERT INTO public.queue_tickets (
    business_id,
    ticket_number,
    customer_name,
    phone_number,
    service_name,
    service_id,
    assigned_staff_id,
    assigned_staff_name,
    status,
    notes,
    estimated_wait_minutes
  ) VALUES (
    p_business_id,
    v_ticket_number,
    LEFT(v_clean_name, 80),
    LEFT(COALESCE(v_clean_phone, ''), 30),
    LEFT(COALESCE(NULLIF(TRIM(COALESCE(p_service_name, '')), ''), 'Walk-In'), 120),
    p_service_id,
    p_assigned_staff_id,
    v_staff_name,
    'waiting',
    NULLIF(LEFT(TRIM(COALESCE(p_notes, '')), 300), ''),
    v_est_wait
  )
  RETURNING * INTO v_inserted;

  RETURN to_jsonb(v_inserted);
END;
$$;

REVOKE ALL ON FUNCTION public.join_walkin_queue(UUID, TEXT, TEXT, TEXT, UUID, UUID, TEXT, TEXT, BOOLEAN) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.join_walkin_queue(UUID, TEXT, TEXT, TEXT, UUID, UUID, TEXT, TEXT, BOOLEAN) TO anon, authenticated, service_role;

DROP FUNCTION IF EXISTS public.get_my_queue_ticket(UUID);
CREATE OR REPLACE FUNCTION public.get_my_queue_ticket(p_ticket_id UUID)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT jsonb_build_object(
    'id', qt.id,
    'business_id', qt.business_id,
    'ticket_number', qt.ticket_number,
    'customer_name', qt.customer_name,
    'service_name', qt.service_name,
    'service_id', qt.service_id,
    'assigned_staff_id', qt.assigned_staff_id,
    'assigned_staff_name', qt.assigned_staff_name,
    'station_or_chair', qt.station_or_chair,
    'status', qt.status,
    'notes', qt.notes,
    'estimated_wait_minutes', qt.estimated_wait_minutes,
    'called_at', qt.called_at,
    'serving_at', qt.serving_at,
    'completed_at', qt.completed_at,
    'created_at', qt.created_at
  )
  FROM public.queue_tickets qt
  WHERE qt.id = p_ticket_id
  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.get_my_queue_ticket(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_my_queue_ticket(UUID) TO anon, authenticated, service_role;

DROP FUNCTION IF EXISTS public.cancel_my_queue_ticket(UUID);
CREATE OR REPLACE FUNCTION public.cancel_my_queue_ticket(p_ticket_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_updated public.queue_tickets%ROWTYPE;
BEGIN
  UPDATE public.queue_tickets
  SET status = 'cancelled',
      completed_at = NOW()
  WHERE id = p_ticket_id
    AND status IN ('waiting', 'calling')
  RETURNING * INTO v_updated;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'message', 'Tiket tidak dijumpai atau sudah selesai.');
  END IF;

  RETURN jsonb_build_object('success', true, 'ticket_id', v_updated.id, 'status', v_updated.status);
END;
$$;

REVOKE ALL ON FUNCTION public.cancel_my_queue_ticket(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.cancel_my_queue_ticket(UUID) TO anon, authenticated, service_role;
