-- ==============================================================================
-- SECURITY PATCH: STRICT FULL PAYMENT & SECURITY DEPOSIT GATE FOR CHECK-IN SECRETS
-- Tarikh : 2027-01-01
-- Fail   : 20270101_stay_strict_payment_checkin_secrets.sql
-- ==============================================================================
-- Memastikan PIN pintar, kod lockbox, dan kata laluan Wi-Fi HANYA dibuka kepada
-- pelanggan selepas:
--   1) Status tempahan ialah 'confirmed' atau 'in_progress' (bukan 'pending',
--      'holding', 'completed', 'cancelled', 'no_show').
--   2) payment_status = 'paid' (bayaran penuh dilunaskan, bukan 'unpaid' atau
--      sekadar 'deposit_paid').
--   3) Jika premis/bilik menetapkan security_deposit > 0, maka
--      security_deposit_status = 'collected'.
--   4) Sudah memasuki tetingkap masa unlock_before_minutes sebelum daftar masuk
--      (atau sudah didaftar masuk oleh peniaga: status = 'in_progress').
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.get_booking_checkin_secrets(p_booking_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_uid UUID := auth.uid();
  v_booking public.bookings%ROWTYPE;
  v_meta JSONB;
  v_is_owner BOOLEAN := FALSE;
  v_paid BOOLEAN := FALSE;
  v_sec RECORD;
  v_op_hours JSONB;
  v_unlock_mins INTEGER := 120;
  v_checkin_time_str TEXT := '15:00';
  v_checkout_time_str TEXT := '12:00';
  v_checkin_t TIME := TIME '15:00';
  v_checkout_t TIME := TIME '12:00';
  v_checkin_ts TIMESTAMP;
  v_checkout_date DATE;
  v_checkout_ts TIMESTAMP;
  v_now_my TIMESTAMP := (NOW() AT TIME ZONE 'Asia/Kuala_Lumpur');
  v_room_id TEXT;
  v_room_name TEXT;
  v_room JSONB;
  v_matched_room JSONB := NULL;
  v_sec_dep_amount NUMERIC := 0;
  v_sec_dep_status TEXT := '';
  v_room_sec JSONB := '{}'::jsonb;
  v_all_unit_secs JSONB := '{}'::jsonb;
  v_filtered_unit_secs JSONB := '{}'::jsonb;
  v_assigned_unit JSONB;
  v_unit_key TEXT;
  v_checkin_room_no TEXT;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('unlocked', false, 'reason', 'unauthenticated');
  END IF;

  SELECT * INTO v_booking
  FROM public.bookings
  WHERE id = p_booking_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('unlocked', false, 'reason', 'not_found');
  END IF;

  v_meta := COALESCE(v_booking.booking_metadata, '{}'::jsonb);

  SELECT EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = v_booking.business_id AND b.owner_user_id = v_uid
  ) OR (
    to_regprocedure('public.is_business_manager(uuid)') IS NOT NULL
    AND public.is_business_manager(v_booking.business_id)
  ) OR (
    to_regprocedure('public.is_super_admin()') IS NOT NULL
    AND public.is_super_admin()
  ) INTO v_is_owner;

  IF NOT v_is_owner
     AND v_booking.customer_id IS DISTINCT FROM v_uid
     AND COALESCE(v_meta->>'customer_auth_id', '') <> v_uid::text THEN
    RETURN jsonb_build_object('unlocked', false, 'reason', 'forbidden');
  END IF;

  IF NOT v_is_owner AND v_booking.status IN ('cancelled', 'rejected', 'disputed', 'no_show', 'holding') THEN
    RETURN jsonb_build_object('unlocked', false, 'reason', 'cancelled_or_inactive');
  END IF;

  SELECT operating_hours INTO v_op_hours
  FROM public.business_settings
  WHERE business_id = v_booking.business_id
  LIMIT 1;

  v_room_id := COALESCE(NULLIF(TRIM(COALESCE(v_meta->>'room_id', '')), ''), TRIM(COALESCE(v_meta->>'room_name', '')));
  v_room_name := LOWER(TRIM(COALESCE(v_meta->>'room_name', '')));

  -- Cari konfigurasi bilik untuk menyemak deposit keselamatan (jika tidak disimpan terus dalam metadata)
  IF v_op_hours IS NOT NULL AND jsonb_typeof(v_op_hours->'rooms') = 'array' THEN
    FOR v_room IN SELECT value FROM jsonb_array_elements(v_op_hours->'rooms') LOOP
      IF v_room_id <> '' AND LOWER(TRIM(COALESCE(v_room->>'id', ''))) = LOWER(v_room_id) THEN
        v_matched_room := v_room;
        EXIT;
      END IF;
      IF v_matched_room IS NULL AND v_room_name <> '' AND LOWER(TRIM(COALESCE(v_room->>'name', ''))) = v_room_name THEN
        v_matched_room := v_room;
      END IF;
    END LOOP;
  END IF;

  BEGIN
    v_sec_dep_amount := COALESCE(
      NULLIF(TRIM(COALESCE(v_meta->>'security_deposit', '')), '')::numeric,
      NULLIF(TRIM(COALESCE(v_matched_room->>'security_deposit', '')), '')::numeric,
      NULLIF(TRIM(COALESCE(v_op_hours->'stay_policies'->>'security_deposit', '')), '')::numeric,
      0
    );
  EXCEPTION WHEN OTHERS THEN
    v_sec_dep_amount := 0;
  END;

  v_paid := LOWER(COALESCE(v_meta->>'payment_status', '')) = 'paid';
  v_sec_dep_status := LOWER(TRIM(COALESCE(v_meta->>'security_deposit_status', '')));

  -- SEKATAN KETAT UNTUK PELANGGAN:
  -- 1. Mesti sudah disahkan / didaftar masuk
  -- 2. Mesti dibayar penuh (payment_status = 'paid')
  -- 3. Jika premis menetapkan deposit keselamatan (> 0), mesti sudah dikutip ('collected')
  IF NOT v_is_owner THEN
    IF v_booking.status = 'completed' THEN
      RETURN jsonb_build_object('unlocked', false, 'reason', 'expired_after_checkout');
    END IF;
    IF v_booking.status NOT IN ('confirmed', 'in_progress') THEN
      RETURN jsonb_build_object('unlocked', false, 'reason', 'not_confirmed');
    END IF;
    IF NOT v_paid THEN
      RETURN jsonb_build_object('unlocked', false, 'reason', 'payment_incomplete');
    END IF;
    IF v_sec_dep_amount > 0 AND v_sec_dep_status <> 'collected' THEN
      RETURN jsonb_build_object('unlocked', false, 'reason', 'security_deposit_pending');
    END IF;
  END IF;

  BEGIN
    v_unlock_mins := GREATEST(0, COALESCE((v_op_hours->'checkin_config'->>'unlock_before_minutes')::integer, 120));
  EXCEPTION WHEN OTHERS THEN
    v_unlock_mins := 120;
  END;

  v_checkin_time_str := COALESCE(
    NULLIF(TRIM(COALESCE(v_meta->>'check_in_time', '')), ''),
    NULLIF(TRIM(COALESCE(v_booking.booking_time, '')), ''),
    NULLIF(TRIM(COALESCE(v_op_hours->'checkin_config'->>'check_in_time', '')), ''),
    '15:00'
  );
  BEGIN
    v_checkin_t := v_checkin_time_str::time;
  EXCEPTION WHEN OTHERS THEN
    v_checkin_t := TIME '15:00';
  END;

  v_checkout_time_str := COALESCE(
    NULLIF(TRIM(COALESCE(v_meta->>'check_out_time', '')), ''),
    NULLIF(TRIM(COALESCE(v_op_hours->'checkin_config'->>'check_out_time', '')), ''),
    '12:00'
  );
  BEGIN
    v_checkout_t := v_checkout_time_str::time;
  EXCEPTION WHEN OTHERS THEN
    v_checkout_t := TIME '12:00';
  END;

  v_checkin_ts := v_booking.booking_date + v_checkin_t;

  BEGIN
    IF COALESCE(v_meta->>'check_out_date', '') ~ '^\d{4}-\d{2}-\d{2}' THEN
      v_checkout_date := SUBSTRING(v_meta->>'check_out_date' FROM 1 FOR 10)::date;
    ELSIF COALESCE(v_meta->>'nights_count', '') ~ '^\d+$' THEN
      v_checkout_date := v_booking.booking_date + GREATEST(1, (v_meta->>'nights_count')::integer);
    ELSE
      v_checkout_date := v_booking.booking_date + 1;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    v_checkout_date := v_booking.booking_date + 1;
  END;

  v_checkout_ts := v_checkout_date + v_checkout_t;

  IF NOT v_is_owner THEN
    IF v_now_my > (v_checkout_ts + INTERVAL '2 hours') THEN
      RETURN jsonb_build_object('unlocked', false, 'reason', 'expired_after_checkout');
    END IF;
    -- Jika peniaga sudah daftar masuk tetamu ('in_progress'), terus buka akses walaupun awal
    IF v_booking.status <> 'in_progress'
       AND v_now_my < (v_checkin_ts - make_interval(mins => v_unlock_mins)) THEN
      RETURN jsonb_build_object(
        'unlocked', false,
        'reason', 'too_early',
        'unlock_at', (v_checkin_ts - make_interval(mins => v_unlock_mins))
      );
    END IF;
  END IF;

  SELECT checkin_secrets, room_secrets INTO v_sec
  FROM public.stay_room_secrets
  WHERE business_id = v_booking.business_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('unlocked', true, 'wifi_password', '', 'access_code', '', 'main_entrance_code', '', 'unit_secrets', '{}'::jsonb);
  END IF;

  IF v_room_id <> '' AND jsonb_typeof(v_sec.room_secrets) = 'object' THEN
    v_room_sec := COALESCE(v_sec.room_secrets->v_room_id, '{}'::jsonb);
  END IF;

  v_all_unit_secs := CASE
    WHEN jsonb_typeof(v_room_sec->'units') = 'object' THEN v_room_sec->'units'
    ELSE '{}'::jsonb
  END;

  IF v_is_owner THEN
    v_filtered_unit_secs := v_all_unit_secs;
  ELSE
    IF jsonb_typeof(v_meta->'assigned_units') = 'array' THEN
      FOR v_assigned_unit IN SELECT value FROM jsonb_array_elements(v_meta->'assigned_units')
      LOOP
        v_unit_key := TRIM(COALESCE(
          CASE WHEN jsonb_typeof(v_assigned_unit) = 'object' THEN v_assigned_unit->>'unit_no'
               ELSE v_assigned_unit #>> '{}' END,
          ''
        ));
        IF v_unit_key <> '' AND v_all_unit_secs ? v_unit_key THEN
          v_filtered_unit_secs := v_filtered_unit_secs || jsonb_build_object(v_unit_key, v_all_unit_secs->v_unit_key);
        END IF;
      END LOOP;
    END IF;

    v_checkin_room_no := TRIM(COALESCE(v_meta->>'checkin_room_no', ''));
    IF v_checkin_room_no <> '' AND v_all_unit_secs ? v_checkin_room_no THEN
      v_filtered_unit_secs := v_filtered_unit_secs || jsonb_build_object(v_checkin_room_no, v_all_unit_secs->v_checkin_room_no);
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'unlocked', true,
    'wifi_password', COALESCE(v_sec.checkin_secrets->>'wifi_password', ''),
    'access_code', COALESCE(v_sec.checkin_secrets->>'access_code', ''),
    'main_entrance_code', COALESCE(v_sec.checkin_secrets->>'main_entrance_code', ''),
    'lockbox_code', COALESCE(v_sec.checkin_secrets->>'lockbox_code', ''),
    'lockbox_location', COALESCE(v_sec.checkin_secrets->>'lockbox_location', ''),
    'room_pin', COALESCE(v_room_sec->>'pin', ''),
    'room_lockbox_code', COALESCE(v_room_sec->>'lockbox_code', ''),
    'room_lockbox_location', COALESCE(v_room_sec->>'lockbox_location', ''),
    'unit_secrets', v_filtered_unit_secs
  );
END;
$function$;
