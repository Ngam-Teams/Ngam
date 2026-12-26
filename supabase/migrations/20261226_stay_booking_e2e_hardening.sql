-- ==============================================================================
-- BOOKING: STAY BOOKING E2E HARDENING, OVERLAP, PRICING, VOUCHERS & SECRETS
-- Tarikh : 2026-12-26
-- Fail   : 20261226_stay_booking_e2e_hardening.sql
-- ==============================================================================
-- Tujuan:
--   1. Tutup lompong overlap & sekat tarikh penginapan bermalam (multi-unit,
--      half-open [check_in, check_out), advisory lock anti-TOCTOU, buang bypass `?`).
--   2. Kemas kini `get_booked_slots` untuk pulangkan `rooms_count`, `assigned_units`,
--      `source`, `payment_expires_at`, dan tarikh zon masa `Asia/Kuala_Lumpur`.
--   3. Pengesahan harga pelayan bagi tempahan Stay + kunci mutasi pasca-bayaran
--      (tarikh, bilik, malam, jumlah bilik) + RPC pembatalan selamat `cancel_customer_booking`.
--   4. Sokongan `voucher_usages.booking_id`, kunci RLS anti-DoS `anon`, tebusan
--      baucar atomik pelayan, serta semakan `new_customers` merentasi `orders` & `bookings`.
--   5. Pengasingan mutlak rahsia bilik (`access_code`, `main_entrance_code`, PIN,
--      lockbox, Wi-Fi) via trigger `business_settings`, RLS pengurus staf, dan
--      penapisan ketat `get_booking_checkin_secrets` (sekat cancelled/completed/unit lain).
--   6. Kemas kini `calculate_and_lock_order_for_chip` & `process_verified_chip_webhook`
--      (sekat tempahan batal, caj gerbang tepat mengikut saluran, ikat `chip_purchase_id`).
-- ==============================================================================

BEGIN;

-- ==============================================================================
-- 1. VOUCHER USAGES: TAMBAH `booking_id` & TUTUP LOMPONG RLS ANON
-- ==============================================================================
ALTER TABLE public.voucher_usages
  ADD COLUMN IF NOT EXISTS booking_id UUID REFERENCES public.bookings(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_voucher_usages_booking_id
  ON public.voucher_usages(booking_id);

REVOKE INSERT, UPDATE, DELETE ON public.voucher_usages FROM anon;
DROP POLICY IF EXISTS "Voucher usages insert policy" ON public.voucher_usages;
DROP POLICY IF EXISTS "Authenticated users can record own voucher usage" ON public.voucher_usages;

CREATE POLICY "Authenticated users can record own voucher usage"
ON public.voucher_usages
FOR INSERT
TO authenticated
WITH CHECK (
  (user_id = auth.uid())
  OR EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = voucher_usages.business_id
      AND b.owner_user_id = auth.uid()
  )
  OR (
    to_regprocedure('public.is_business_manager(uuid)') IS NOT NULL
    AND public.is_business_manager(voucher_usages.business_id)
  )
);

-- Perketatkan trigger kuota baucar supaya sahkan business_id, min_spend & pemilikan
CREATE OR REPLACE FUNCTION public.enforce_voucher_quota_and_increment()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_voucher RECORD;
  v_user_count INTEGER := 0;
  v_role TEXT := COALESCE(current_setting('request.jwt.claim.role', true), '');
  v_uid UUID := auth.uid();
  v_is_merchant BOOLEAN := FALSE;
BEGIN
  IF NEW.voucher_id IS NULL THEN
    RAISE EXCEPTION 'voucher_id diperlukan untuk tebusan baucar.';
  END IF;

  SELECT id, business_id, code, is_active, start_date, end_date,
         min_spend, total_usage_limit, usage_limit_per_user, times_used
  INTO v_voucher
  FROM public.vouchers
  WHERE id = NEW.voucher_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Baucar tidak dijumpai.';
  END IF;

  IF NEW.business_id IS DISTINCT FROM v_voucher.business_id THEN
    RAISE EXCEPTION 'Baucar ini tidak sah untuk kedai ini.';
  END IF;

  -- Elak tebusan berganda untuk pesanan / tempahan yang sama
  IF NEW.booking_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.voucher_usages
    WHERE voucher_id = NEW.voucher_id AND booking_id = NEW.booking_id
  ) THEN
    RAISE EXCEPTION 'Baucar telah pun direkodkan untuk tempahan ini.';
  END IF;

  IF NEW.order_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.voucher_usages
    WHERE voucher_id = NEW.voucher_id AND order_id = NEW.order_id
  ) THEN
    RAISE EXCEPTION 'Baucar telah pun direkodkan untuk pesanan ini.';
  END IF;

  -- Bagi pemanggil bukan service_role, pastikan ada rujukan pesanan/tempahan sah atau staf kedai
  IF v_role <> 'service_role' AND v_uid IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = v_voucher.business_id AND b.owner_user_id = v_uid
    ) OR (
      to_regprocedure('public.is_business_manager(uuid)') IS NOT NULL
      AND public.is_business_manager(v_voucher.business_id)
    ) INTO v_is_merchant;

    IF NOT v_is_merchant THEN
      IF NEW.user_id IS DISTINCT FROM v_uid THEN
        RAISE EXCEPTION 'Tidak dibenarkan merekodkan tebusan bagi pengguna lain.';
      END IF;
      IF NEW.order_id IS NULL AND NEW.booking_id IS NULL THEN
        RAISE EXCEPTION 'Rujukan pesanan atau tempahan diperlukan untuk tebusan baucar.';
      END IF;
      IF NEW.booking_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.bookings bk
        WHERE bk.id = NEW.booking_id
          AND bk.business_id = v_voucher.business_id
          AND (bk.customer_id = v_uid OR bk.booking_metadata->>'customer_auth_id' = v_uid::text)
      ) THEN
        RAISE EXCEPTION 'Tempahan tidak sah bagi tebusan baucar ini.';
      END IF;
      IF NEW.order_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.orders ord
        WHERE ord.id = NEW.order_id
          AND ord.business_id = v_voucher.business_id
          AND ord.customer_id = v_uid
      ) THEN
        RAISE EXCEPTION 'Pesanan tidak sah bagi tebusan baucar ini.';
      END IF;
    END IF;
  END IF;

  IF COALESCE(v_voucher.is_active, false) IS NOT TRUE THEN
    RAISE EXCEPTION 'Baucar ini tidak lagi aktif.';
  END IF;

  IF v_voucher.start_date IS NOT NULL AND NOW() < v_voucher.start_date THEN
    RAISE EXCEPTION 'Baucar ini belum mula sah digunakan.';
  END IF;

  IF v_voucher.end_date IS NOT NULL AND NOW() > v_voucher.end_date THEN
    RAISE EXCEPTION 'Baucar ini telah tamat tempoh.';
  END IF;

  IF COALESCE(v_voucher.min_spend, 0) > 0
     AND COALESCE(NEW.order_subtotal, 0) < v_voucher.min_spend THEN
    RAISE EXCEPTION 'Perbelanjaan minima RM % diperlukan untuk baucar ini.', v_voucher.min_spend;
  END IF;

  IF v_voucher.total_usage_limit IS NOT NULL
     AND v_voucher.total_usage_limit > 0
     AND COALESCE(v_voucher.times_used, 0) >= v_voucher.total_usage_limit THEN
    RAISE EXCEPTION 'Kuota penggunaan baucar ini telah habis.';
  END IF;

  IF v_voucher.usage_limit_per_user IS NOT NULL
     AND v_voucher.usage_limit_per_user > 0 THEN
    IF NEW.user_id IS NULL AND COALESCE(TRIM(NEW.customer_phone), '') = '' THEN
      RAISE EXCEPTION 'Maklumat pengguna diperlukan untuk menyemak had penggunaan baucar.';
    END IF;
    SELECT COUNT(*) INTO v_user_count
    FROM public.voucher_usages vu
    WHERE vu.voucher_id = NEW.voucher_id
      AND (
        (NEW.user_id IS NOT NULL AND vu.user_id = NEW.user_id)
        OR (COALESCE(TRIM(NEW.customer_phone), '') <> '' AND vu.customer_phone = NEW.customer_phone)
      );
    IF v_user_count >= v_voucher.usage_limit_per_user THEN
      RAISE EXCEPTION 'Anda telah mencapai had penggunaan baucar ini.';
    END IF;
  END IF;

  UPDATE public.vouchers
  SET times_used = COALESCE(times_used, 0) + 1
  WHERE id = NEW.voucher_id;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_voucher_quota_and_increment ON public.voucher_usages;
CREATE TRIGGER trg_enforce_voucher_quota_and_increment
BEFORE INSERT ON public.voucher_usages
FOR EACH ROW
EXECUTE FUNCTION public.enforce_voucher_quota_and_increment();

-- Kemas kini `validate_voucher_discount` untuk semak `new_customers` pada orders + bookings
CREATE OR REPLACE FUNCTION public.validate_voucher_discount(
  p_business_id UUID,
  p_code TEXT,
  p_subtotal NUMERIC,
  p_user_id UUID DEFAULT NULL,
  p_customer_phone TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_voucher RECORD;
  v_user_uses INTEGER := 0;
  v_prior_count INTEGER := 0;
  v_discount NUMERIC := 0;
  v_code TEXT := UPPER(TRIM(COALESCE(p_code, '')));
BEGIN
  IF v_code = '' THEN
    RETURN jsonb_build_object('valid', false, 'error', 'Kod baucar kosong.');
  END IF;

  SELECT * INTO v_voucher
  FROM public.vouchers
  WHERE business_id = p_business_id
    AND UPPER(TRIM(code)) = v_code
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('valid', false, 'error', 'Kod baucar tidak dijumpai.');
  END IF;

  IF COALESCE(v_voucher.is_active, false) IS NOT TRUE THEN
    RETURN jsonb_build_object('valid', false, 'error', 'Baucar ini tidak lagi aktif.');
  END IF;

  IF v_voucher.start_date IS NOT NULL AND NOW() < v_voucher.start_date THEN
    RETURN jsonb_build_object('valid', false, 'error', 'Baucar ini belum mula sah digunakan.');
  END IF;

  IF v_voucher.end_date IS NOT NULL AND NOW() > v_voucher.end_date THEN
    RETURN jsonb_build_object('valid', false, 'error', 'Baucar ini telah tamat tempoh.');
  END IF;

  IF COALESCE(v_voucher.min_spend, 0) > 0 AND COALESCE(p_subtotal, 0) < v_voucher.min_spend THEN
    RETURN jsonb_build_object(
      'valid', false,
      'error', 'Perbelanjaan minima RM ' || ROUND(v_voucher.min_spend, 2)::text || ' diperlukan.'
    );
  END IF;

  IF v_voucher.total_usage_limit IS NOT NULL
     AND v_voucher.total_usage_limit > 0
     AND COALESCE(v_voucher.times_used, 0) >= v_voucher.total_usage_limit THEN
    RETURN jsonb_build_object('valid', false, 'error', 'Kuota baucar ini telah habis.');
  END IF;

  IF v_voucher.usage_limit_per_user IS NOT NULL
     AND v_voucher.usage_limit_per_user > 0
     AND (p_user_id IS NOT NULL OR COALESCE(TRIM(p_customer_phone), '') <> '') THEN
    SELECT COUNT(*) INTO v_user_uses
    FROM public.voucher_usages vu
    WHERE vu.voucher_id = v_voucher.id
      AND (
        (p_user_id IS NOT NULL AND vu.user_id = p_user_id)
        OR (COALESCE(TRIM(p_customer_phone), '') <> '' AND vu.customer_phone = p_customer_phone)
      );
    IF v_user_uses >= v_voucher.usage_limit_per_user THEN
      RETURN jsonb_build_object('valid', false, 'error', 'Anda telah mencapai had penggunaan baucar ini.');
    END IF;
  END IF;

  -- Semakan kelayakan pelanggan baharu (merentasi kedua-dua orders DAN bookings)
  IF COALESCE(v_voucher.customer_eligibility, 'all') = 'new_customers' AND p_user_id IS NOT NULL THEN
    SELECT (
      (SELECT COUNT(*) FROM public.orders o
        WHERE o.business_id = p_business_id
          AND o.customer_id = p_user_id
          AND o.status NOT IN ('cancelled', 'rejected'))
      +
      (SELECT COUNT(*) FROM public.bookings bk
        WHERE bk.business_id = p_business_id
          AND (bk.customer_id = p_user_id OR bk.booking_metadata->>'customer_auth_id' = p_user_id::text)
          AND bk.status NOT IN ('cancelled', 'rejected', 'holding'))
    ) INTO v_prior_count;

    IF v_prior_count > 0 THEN
      RETURN jsonb_build_object('valid', false, 'error', 'Baucar ini khas untuk pelanggan baharu sahaja.');
    END IF;
  END IF;

  IF v_voucher.discount_type = 'percentage' THEN
    v_discount := ROUND((GREATEST(COALESCE(p_subtotal, 0), 0) * COALESCE(v_voucher.discount_value, 0)) / 100.0, 2);
    IF v_voucher.max_discount_amount IS NOT NULL AND v_voucher.max_discount_amount > 0 THEN
      v_discount := LEAST(v_discount, v_voucher.max_discount_amount);
    END IF;
  ELSIF v_voucher.discount_type = 'fixed_amount' THEN
    v_discount := COALESCE(v_voucher.discount_value, 0);
  ELSE
    v_discount := 0;
  END IF;

  v_discount := LEAST(GREATEST(v_discount, 0), GREATEST(COALESCE(p_subtotal, 0), 0));

  RETURN jsonb_build_object(
    'valid', true,
    'voucher_id', v_voucher.id,
    'code', v_voucher.code,
    'discount_type', v_voucher.discount_type,
    'discount_amount', ROUND(v_discount, 2),
    'final_total', ROUND(GREATEST(COALESCE(p_subtotal, 0) - v_discount, 0), 2)
  );
END;
$$;

-- ==============================================================================
-- 2. FUNGSI KIRAAN HARGA BERWIBAWA STAY (SERVER-SIDE AUTHORITATIVE PRICING)
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.compute_stay_booking_authoritative_total(
  p_business_id UUID,
  p_booking_date DATE,
  p_meta JSONB,
  p_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_meta JSONB := COALESCE(p_meta, '{}'::jsonb);
  v_op_hours JSONB;
  v_rooms JSONB;
  v_room JSONB;
  v_matched_room JSONB := NULL;
  v_room_id TEXT := LOWER(TRIM(COALESCE(v_meta->>'room_id', '')));
  v_room_name TEXT := LOWER(TRIM(COALESCE(v_meta->>'room_name', '')));
  v_check_in DATE;
  v_check_out DATE;
  v_nights INTEGER := 0;
  v_rooms_count INTEGER := 1;
  v_night_rate NUMERIC := 0;
  v_weekend_rate NUMERIC := 0;
  v_day DATE;
  v_dow INTEGER;
  v_room_subtotal NUMERIC := 0;
  v_voucher_code TEXT := TRIM(COALESCE(v_meta->>'voucher_code', ''));
  v_voucher_res JSONB;
  v_discount NUMERIC := 0;
  v_voucher_id UUID := NULL;
  v_floor_total NUMERIC := 0;
  v_raw_checkout TEXT := TRIM(COALESCE(v_meta->>'check_out_date', ''));
  v_raw_checkin TEXT := TRIM(COALESCE(v_meta->>'check_in_date', ''));
BEGIN
  -- Kesan sama ada tempahan bermalam yang sah
  BEGIN
    v_nights := COALESCE(NULLIF(TRIM(COALESCE(v_meta->>'nights_count', '')), '')::integer, 0);
  EXCEPTION WHEN OTHERS THEN
    v_nights := 0;
  END;

  IF v_nights <= 0 AND v_raw_checkout = '' THEN
    RETURN jsonb_build_object('is_stay', false, 'room_found', false);
  END IF;

  BEGIN
    IF v_raw_checkin ~ '^\d{4}-\d{2}-\d{2}' THEN
      v_check_in := SUBSTRING(v_raw_checkin FROM 1 FOR 10)::date;
    ELSE
      v_check_in := p_booking_date;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    v_check_in := p_booking_date;
  END;

  BEGIN
    IF v_raw_checkout ~ '^\d{4}-\d{2}-\d{2}' THEN
      v_check_out := SUBSTRING(v_raw_checkout FROM 1 FOR 10)::date;
    ELSIF v_nights > 0 AND v_check_in IS NOT NULL THEN
      v_check_out := v_check_in + v_nights;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    v_check_out := NULL;
  END;

  IF v_check_in IS NULL OR v_check_out IS NULL OR v_check_out <= v_check_in THEN
    RETURN jsonb_build_object('is_stay', true, 'room_found', false, 'error', 'Julat tarikh penginapan tidak sah.');
  END IF;

  v_nights := GREATEST(1, (v_check_out - v_check_in));
  BEGIN
    v_rooms_count := GREATEST(1, COALESCE(NULLIF(TRIM(COALESCE(v_meta->>'rooms_count', '')), '')::integer, 1));
  EXCEPTION WHEN OTHERS THEN
    v_rooms_count := 1;
  END;

  SELECT operating_hours INTO v_op_hours
  FROM public.business_settings
  WHERE business_id = p_business_id
  LIMIT 1;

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

  IF v_matched_room IS NULL THEN
    RETURN jsonb_build_object('is_stay', true, 'room_found', false, 'nights', v_nights, 'rooms_count', v_rooms_count);
  END IF;

  BEGIN
    v_night_rate := GREATEST(0, COALESCE(NULLIF(TRIM(COALESCE(v_matched_room->>'night_rate', '')), '')::numeric, 0));
  EXCEPTION WHEN OTHERS THEN
    v_night_rate := 0;
  END;

  BEGIN
    v_weekend_rate := GREATEST(0, COALESCE(NULLIF(TRIM(COALESCE(v_matched_room->>'weekend_rate', '')), '')::numeric, 0));
  EXCEPTION WHEN OTHERS THEN
    v_weekend_rate := 0;
  END;

  v_day := v_check_in;
  WHILE v_day < v_check_out LOOP
    -- Postgres DOW: 5 = Jumaat, 6 = Sabtu (selari dengan BookingsView & StayDiscoveryHub)
    v_dow := EXTRACT(DOW FROM v_day)::integer;
    IF v_dow IN (5, 6) AND v_weekend_rate > 0 THEN
      v_room_subtotal := v_room_subtotal + v_weekend_rate;
    ELSE
      v_room_subtotal := v_room_subtotal + v_night_rate;
    END IF;
    v_day := v_day + 1;
  END LOOP;

  v_room_subtotal := ROUND(v_room_subtotal * v_rooms_count, 2);

  IF v_voucher_code <> '' AND v_room_subtotal > 0 THEN
    v_voucher_res := public.validate_voucher_discount(
      p_business_id,
      v_voucher_code,
      v_room_subtotal,
      p_user_id,
      NULL
    );
    IF COALESCE((v_voucher_res->>'valid')::boolean, false) THEN
      v_discount := COALESCE((v_voucher_res->>'discount_amount')::numeric, 0);
      BEGIN
        v_voucher_id := (v_voucher_res->>'voucher_id')::uuid;
      EXCEPTION WHEN OTHERS THEN
        v_voucher_id := NULL;
      END;
    END IF;
  END IF;

  v_floor_total := ROUND(GREATEST(v_room_subtotal - v_discount, 0), 2);

  RETURN jsonb_build_object(
    'is_stay', true,
    'room_found', true,
    'check_in', v_check_in::text,
    'check_out', v_check_out::text,
    'nights', v_nights,
    'rooms_count', v_rooms_count,
    'room_subtotal_rm', v_room_subtotal,
    'discount_rm', ROUND(v_discount, 2),
    'voucher_id', v_voucher_id,
    'floor_total_rm', v_floor_total
  );
END;
$$;

-- ==============================================================================
-- 3. SERVER-SIDE OVERLAP + KAPASITI MULTI-UNIT + SEKAT TARIKH (ANTI-TOCTOU)
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.prevent_booking_overlap()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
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
  v_court_id TEXT;
  v_conflicts INTEGER;
BEGIN
  -- Abaikan status batal / ditolak / tidak hadir / selesai awal
  IF NEW.status IN ('cancelled', 'rejected', 'no_show', 'completed') THEN
    RETURN NEW;
  END IF;

  -- Abaikan blok manual legasi (diurus oleh merchant)
  IF COALESCE(v_meta->>'source', '') = 'manual_block' THEN
    RETURN NEW;
  END IF;

  IF NEW.business_id IS NULL OR NEW.booking_date IS NULL THEN
    RETURN NEW;
  END IF;

  -- Kesan tempahan bermalam sebenar (BUKAN sekadar kewujudan kunci JSON `?`)
  BEGIN
    v_nights := COALESCE(NULLIF(TRIM(COALESCE(v_meta->>'nights_count', '')), '')::integer, 0);
  EXCEPTION WHEN OTHERS THEN
    v_nights := 0;
  END;

  v_is_stay := (v_nights > 0) OR (v_raw_checkout ~ '^\d{4}-\d{2}-\d{2}');

  -- ---------------------------------------------------------------------------
  -- LALUAN A: TEMPAHAN PENGINAPAN BERMALAM (STAY / HOMESTAY / HOTEL / CAT HOTEL)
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

    -- Kunci transaksi nasihat (elak race condition dua pelanggan tempah unit terakhir serentak)
    v_lock_key := NEW.business_id::text || ':stay:' || COALESCE(NULLIF(v_room_id, ''), NULLIF(v_room_name, ''), 'all');
    PERFORM pg_advisory_xact_lock(hashtext(v_lock_key));

    -- Muat tetapan bilik & sekat tarikh dari business_settings
    SELECT operating_hours INTO v_op_hours
    FROM public.business_settings
    WHERE business_id = NEW.business_id
    LIMIT 1;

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

      -- Kira unit fizikal aktif (tolak unit sedang dibersihkan/diselenggara)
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

      v_blocked_arr := CASE
        WHEN jsonb_typeof(v_matched_room->'blocked_dates') = 'array'
        THEN v_matched_room->'blocked_dates'
        ELSE '[]'::jsonb
      END;
      v_has_blocked_dates := jsonb_array_length(v_blocked_arr) > 0;
    ELSE
      v_blocked_arr := '[]'::jsonb;
      v_has_blocked_dates := FALSE;
    END IF;

    -- Semak setiap malam dalam julat separuh terbuka [v_check_in, v_check_out)
    -- (Tarikh check_out tempahan A == tarikh check_in tempahan B dibenarkan!)
    v_day := v_check_in;
    WHILE v_day < v_check_out LOOP
      -- 1) Kira unit disekat oleh peniaga pada malam v_day
      v_blocked_units := 0;
      FOR v_blk IN SELECT value FROM jsonb_array_elements(v_blocked_arr)
      LOOP
        BEGIN
          v_blk_start := SUBSTRING(COALESCE(v_blk->>'start', v_blk->>'from', '') FROM 1 FOR 10)::date;
          v_blk_end := SUBSTRING(COALESCE(v_blk->>'end', v_blk->>'to', v_blk->>'start', v_blk->>'from', '') FROM 1 FOR 10)::date;
        EXCEPTION WHEN OTHERS THEN
          CONTINUE;
        END;

        IF (v_blk_start = v_blk_end AND v_day = v_blk_start)
           OR (v_blk_start < v_blk_end AND v_day >= v_blk_start AND v_day < v_blk_end) THEN
          BEGIN
            v_blk_units := COALESCE(
              NULLIF(TRIM(COALESCE(v_blk->>'units', '')), '')::integer,
              NULLIF(TRIM(COALESCE(v_blk->>'units_blocked', '')), '')::integer,
              v_total_units
            );
          EXCEPTION WHEN OTHERS THEN
            v_blk_units := v_total_units;
          END;
          v_blocked_units := v_blocked_units + GREATEST(1, v_blk_units);
        END IF;
      END LOOP;

      -- 2) Kira unit telah ditempah oleh tempahan aktif lain pada malam v_day
      SELECT COALESCE(SUM(
        GREATEST(1, COALESCE(NULLIF(TRIM(COALESCE(b.booking_metadata->>'rooms_count', '')), '')::integer, 1))
      ), 0)
      INTO v_booked_units
      FROM public.bookings b
      WHERE b.business_id = NEW.business_id
        AND b.id IS DISTINCT FROM NEW.id
        AND b.status NOT IN ('cancelled', 'rejected', 'no_show', 'completed')
        AND NOT (
          b.status = 'holding'
          AND COALESCE(b.booking_metadata->>'payment_status', '') <> 'paid'
          AND COALESCE(
            CASE
              WHEN COALESCE(b.booking_metadata->>'payment_expires_at', '') <> ''
              THEN (b.booking_metadata->>'payment_expires_at')::timestamptz
              ELSE NULL
            END,
            b.created_at + INTERVAL '10 minutes'
          ) < NOW()
        )
        AND NOT (
          v_has_blocked_dates
          AND COALESCE(b.booking_metadata->>'source', '') = 'manual_block'
        )
        AND (
          -- Padanan room_id tepat, atau padanan nama bilik tepat, atau blok keseluruhan premis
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
  -- LALUAN B: TEMPAHAN SLOT MASA (SALON, GELANGGANG SUKAN, KLINIK, DLL.)
  -- ---------------------------------------------------------------------------
  IF NEW.booking_time IS NULL OR TRIM(NEW.booking_time) = '' THEN
    RETURN NEW;
  END IF;

  v_court_id := NULLIF(TRIM(COALESCE(v_meta->>'court_id', '')), '');
  v_lock_key := NEW.business_id::text || ':slot:' || NEW.booking_date::text || ':' || TRIM(NEW.booking_time) || ':' || COALESCE(v_court_id, NEW.staff_id::text, 'any');
  PERFORM pg_advisory_xact_lock(hashtext(v_lock_key));

  SELECT COUNT(*) INTO v_conflicts
  FROM public.bookings b
  WHERE b.business_id = NEW.business_id
    AND b.booking_date = NEW.booking_date
    AND TRIM(COALESCE(b.booking_time, '')) = TRIM(NEW.booking_time)
    AND b.id IS DISTINCT FROM NEW.id
    AND b.status NOT IN ('cancelled', 'rejected', 'no_show')
    AND NOT (
      b.status = 'holding'
      AND COALESCE(b.booking_metadata->>'payment_status', '') <> 'paid'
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
      (v_court_id IS NOT NULL AND NULLIF(TRIM(COALESCE(b.booking_metadata->>'court_id', '')), '') = v_court_id)
      OR (v_court_id IS NULL AND NEW.staff_id IS NOT NULL AND b.staff_id = NEW.staff_id)
      OR (v_court_id IS NULL AND NEW.staff_id IS NULL AND b.staff_id IS NULL AND NULLIF(TRIM(COALESCE(b.booking_metadata->>'court_id', '')), '') IS NULL)
    );

  IF v_conflicts > 0 THEN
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
-- 4. KEMAS KINI `get_booked_slots` (PULANGKAN rooms_count, source, assigned_units, MYT)
-- ==============================================================================
DROP FUNCTION IF EXISTS public.get_booked_slots(UUID);
CREATE OR REPLACE FUNCTION public.get_booked_slots(p_business_id UUID)
RETURNS TABLE (
  booking_date DATE,
  booking_time TEXT,
  staff_id UUID,
  service_name TEXT,
  status TEXT,
  booking_metadata JSONB
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_today_myt DATE := (NOW() AT TIME ZONE 'Asia/Kuala_Lumpur')::date;
BEGIN
  RETURN QUERY
  SELECT
    b.booking_date,
    b.booking_time::text,
    b.staff_id,
    b.service_name::text,
    b.status::text,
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
      'payment_expires_at', b.booking_metadata->'payment_expires_at'
    ) AS booking_metadata
  FROM public.bookings b
  WHERE b.business_id = p_business_id
    AND b.status NOT IN ('cancelled', 'rejected', 'no_show', 'completed')
    AND (
      b.booking_date >= v_today_myt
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
      AND COALESCE(b.booking_metadata->>'payment_status', '') <> 'paid'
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

-- ==============================================================================
-- 5. PENGAWAL INTEGRITI HARGA & KUNCI MUTASI PASCA-BAYARAN (`guard_booking_payment_fields`)
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.guard_booking_payment_fields()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_role TEXT := COALESCE(current_setting('request.jwt.claim.role', true), '');
  v_uid UUID := auth.uid();
  v_is_merchant BOOLEAN := FALSE;
  v_old_meta JSONB := COALESCE(OLD.booking_metadata, '{}'::jsonb);
  v_new_meta JSONB := COALESCE(NEW.booking_metadata, '{}'::jsonb);
  v_auth_price JSONB;
  v_floor_total NUMERIC;
  v_locked BOOLEAN := FALSE;
  v_pay_method TEXT;
BEGIN
  IF v_role = 'service_role' THEN
    RETURN NEW;
  END IF;

  IF v_uid IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = NEW.business_id AND b.owner_user_id = v_uid
    ) OR (
      to_regprocedure('public.is_business_manager(uuid)') IS NOT NULL
      AND public.is_business_manager(NEW.business_id)
    ) OR (
      to_regprocedure('public.is_super_admin()') IS NOT NULL
      AND public.is_super_admin()
    ) INTO v_is_merchant;
  END IF;

  IF v_is_merchant THEN
    RETURN NEW;
  END IF;

  -- PELANGGAN: INSERT
  IF TG_OP = 'INSERT' THEN
    IF COALESCE(NEW.total_price, 0) < 0 THEN
      RAISE EXCEPTION 'Harga tempahan tidak boleh negatif.';
    END IF;

    -- Pelanggan tidak boleh terus set status confirmed atau payment_status paid
    IF NEW.status NOT IN ('holding', 'pending') THEN
      NEW.status := 'holding';
    END IF;
    IF LOWER(COALESCE(v_new_meta->>'payment_status', '')) = 'paid' THEN
      v_new_meta := v_new_meta || jsonb_build_object('payment_status', 'pending', 'verified_by_webhook', false);
      NEW.booking_metadata := v_new_meta;
    END IF;

    -- Semakan harga pelayan bagi tempahan Stay (elak eksploitasi RM 0.01)
    v_auth_price := public.compute_stay_booking_authoritative_total(
      NEW.business_id,
      NEW.booking_date,
      v_new_meta,
      v_uid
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

  -- PELANGGAN: UPDATE
  IF TG_OP = 'UPDATE' THEN
    -- Sekat promosi status palsu holding -> pending jika kaedah online tetapi belum dibayar
    v_pay_method := LOWER(COALESCE(v_new_meta->>'payment_method', v_old_meta->>'payment_method', ''));
    IF OLD.status = 'holding' AND NEW.status = 'pending'
       AND v_pay_method IN ('duitnow', 'duitnow_qr', 'fpx', 'card', 'chip_online', 'online')
       AND LOWER(COALESCE(v_old_meta->>'payment_status', '')) <> 'paid' THEN
      RAISE EXCEPTION 'Tempahan dalam talian hanya disahkan selepas bayaran disahkan oleh pelayan.'
        USING ERRCODE = '42501';
    END IF;

    v_locked := (
      LOWER(COALESCE(v_old_meta->>'payment_status', '')) = 'paid'
      OR COALESCE(v_old_meta->>'chip_purchase_id', '') <> ''
      OR COALESCE(v_old_meta->>'expected_amount_cents', '') <> ''
      OR OLD.status NOT IN ('holding', 'pending')
    );

    -- Kunci medan penting selepas sesi pembayaran CHIP bermula atau selepas dibayar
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
        RAISE EXCEPTION 'Maklumat tarikh, bilik atau harga tidak boleh diubah selepas pembayaran dimulakan.'
          USING ERRCODE = '42501';
      END IF;
    END IF;

    -- Pelanggan tidak boleh memalsukan payment_status / verified_by_webhook / chip_purchase_id
    v_new_meta := v_new_meta
      || CASE WHEN v_old_meta ? 'payment_status' THEN jsonb_build_object('payment_status', v_old_meta->'payment_status') ELSE '{}'::jsonb END
      || CASE WHEN v_old_meta ? 'verified_by_webhook' THEN jsonb_build_object('verified_by_webhook', v_old_meta->'verified_by_webhook') ELSE '{}'::jsonb END
      || CASE WHEN v_old_meta ? 'chip_purchase_id' THEN jsonb_build_object('chip_purchase_id', v_old_meta->'chip_purchase_id') ELSE '{}'::jsonb END
      || CASE WHEN v_old_meta ? 'expected_amount_cents' THEN jsonb_build_object('expected_amount_cents', v_old_meta->'expected_amount_cents') ELSE '{}'::jsonb END
      || CASE WHEN v_old_meta ? 'paid_cents' THEN jsonb_build_object('paid_cents', v_old_meta->'paid_cents') ELSE '{}'::jsonb END
      || CASE WHEN v_old_meta ? 'paid_at' THEN jsonb_build_object('paid_at', v_old_meta->'paid_at') ELSE '{}'::jsonb END;

    -- Jika pelanggan batalkan tempahan yang sudah dibayar, mesti guna RPC `cancel_customer_booking`
    IF NEW.status = 'cancelled' AND LOWER(COALESCE(v_old_meta->>'payment_status', '')) = 'paid' THEN
      RAISE EXCEPTION 'Sila gunakan aliran pembatalan rasmi untuk memproses pemulangan bayaran.'
        USING ERRCODE = '42501';
    END IF;

    NEW.booking_metadata := v_new_meta;
    RETURN NEW;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_00_guard_booking_payment_fields ON public.bookings;
DROP TRIGGER IF EXISTS trg_guard_booking_payment_fields ON public.bookings;
CREATE TRIGGER trg_guard_booking_payment_fields
BEFORE INSERT OR UPDATE ON public.bookings
FOR EACH ROW
EXECUTE FUNCTION public.guard_booking_payment_fields();

-- Sekat pelanggan memadam rekod 'holding' yang sudah dibayar
DROP POLICY IF EXISTS "Users can delete own holds" ON public.bookings;
CREATE POLICY "Users can delete own holds"
ON public.bookings
FOR DELETE
TO authenticated
USING (
  customer_id = auth.uid()
  AND status = 'holding'
  AND LOWER(COALESCE(booking_metadata->>'payment_status', '')) <> 'paid'
);

-- ==============================================================================
-- 6. RPC PEMBATALAN SELAMAT PELANGGAN (`cancel_customer_booking`)
--    Menghormati polisi stay_policies, set refund_pending, dan pulihkan kuota baucar
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.cancel_customer_booking(
  p_booking_id UUID,
  p_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_booking public.bookings%ROWTYPE;
  v_meta JSONB;
  v_was_paid BOOLEAN := FALSE;
  v_is_stay BOOLEAN := FALSE;
  v_op_hours JSONB;
  v_cancel_policy TEXT := 'flexible';
  v_checkin_ts TIMESTAMPTZ;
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

  v_was_paid := LOWER(COALESCE(v_meta->>'payment_status', '')) = 'paid';
  v_is_stay := COALESCE(NULLIF(TRIM(COALESCE(v_meta->>'nights_count', '')), '')::int, 0) > 0
               OR COALESCE(v_meta->>'check_out_date', '') ~ '^\d{4}-\d{2}-\d{2}';

  -- Semak polisi pembatalan pemilik jika tempahan Stay sudah disahkan ('confirmed')
  IF v_is_stay AND v_booking.status = 'confirmed' THEN
    SELECT operating_hours INTO v_op_hours
    FROM public.business_settings
    WHERE business_id = v_booking.business_id
    LIMIT 1;

    v_cancel_policy := LOWER(COALESCE(v_op_hours->'stay_policies'->>'cancellation', 'flexible'));
    v_checkin_ts := (v_booking.booking_date::text || ' 15:00:00+08')::timestamptz;

    IF v_cancel_policy = 'strict' THEN
      RAISE EXCEPTION 'Polisi pembatalan ketat (Strict): Tempahan yang telah disahkan tidak boleh dibatalkan sendiri. Sila hubungi pemilik premis.';
    ELSIF v_cancel_policy = 'moderate' AND NOW() > (v_checkin_ts - INTERVAL '48 hours') THEN
      RAISE EXCEPTION 'Polisi pembatalan sederhana (Moderate): Pembatalan percuma hanya dibenarkan sekurang-kurangnya 48 jam sebelum daftar masuk.';
    END IF;
  END IF;

  v_updated_meta := v_meta || jsonb_build_object(
    'cancelled_by', 'customer',
    'cancellation_reason', COALESCE(NULLIF(TRIM(p_reason), ''), 'Dibatalkan oleh pelanggan'),
    'cancelled_at', NOW()
  );

  IF v_was_paid THEN
    v_updated_meta := v_updated_meta || jsonb_build_object(
      'payment_status', 'refund_pending',
      'refund_requested_at', NOW()
    );
  END IF;

  UPDATE public.bookings
  SET status = 'cancelled',
      booking_metadata = v_updated_meta
  WHERE id = v_booking.id;

  -- Pulihkan kuota baucar jika tempahan menggunakan baucar
  FOR v_voucher_usage IN
    DELETE FROM public.voucher_usages
    WHERE booking_id = v_booking.id
    RETURNING voucher_id
  LOOP
    UPDATE public.vouchers
    SET times_used = GREATEST(0, COALESCE(times_used, 0) - 1)
    WHERE id = v_voucher_usage.voucher_id;
  END LOOP;

  -- Maklumkan pemilik premis
  SELECT owner_user_id INTO v_biz_owner
  FROM public.businesses
  WHERE id = v_booking.business_id;

  IF v_biz_owner IS NOT NULL THEN
    BEGIN
      INSERT INTO public.notifications (user_id, title, body, type, data)
      VALUES (
        v_biz_owner,
        'Tempahan Dibatalkan Pelanggan',
        'Tempahan ' || COALESCE(v_meta->>'short_ref', v_booking.id::text) || ' telah dibatalkan oleh pelanggan.',
        'booking_cancelled',
        jsonb_build_object('booking_id', v_booking.id, 'was_paid', v_was_paid)
      );
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'booking_id', v_booking.id,
    'status', 'cancelled',
    'refund_pending', v_was_paid
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.cancel_customer_booking(UUID, TEXT) TO authenticated;

-- ==============================================================================
-- 7. PENGASINGAN MUTLAK RAHSIA BILIK (`stay_room_secrets` + TRIGGER + RPC)
-- ==============================================================================
-- A. Beri akses kepada pengurus/staf sah kedai pada `stay_room_secrets`
DROP POLICY IF EXISTS "stay_room_secrets_owner_manage" ON public.stay_room_secrets;
CREATE POLICY "stay_room_secrets_owner_manage"
ON public.stay_room_secrets
FOR ALL
TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = stay_room_secrets.business_id
      AND b.owner_user_id = auth.uid()
  )
  OR (
    to_regprocedure('public.is_business_manager(uuid)') IS NOT NULL
    AND public.is_business_manager(stay_room_secrets.business_id)
  )
  OR (
    to_regprocedure('public.is_super_admin()') IS NOT NULL
    AND public.is_super_admin()
  )
)
WITH CHECK (
  EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = stay_room_secrets.business_id
      AND b.owner_user_id = auth.uid()
  )
  OR (
    to_regprocedure('public.is_business_manager(uuid)') IS NOT NULL
    AND public.is_business_manager(stay_room_secrets.business_id)
  )
  OR (
    to_regprocedure('public.is_super_admin()') IS NOT NULL
    AND public.is_super_admin()
  )
);

-- B. Backfill & tapis `access_code` dan `main_entrance_code` sedia ada dari `business_settings`
DO $$
DECLARE
  rec RECORD;
  v_oh JSONB;
  v_cc JSONB;
  v_cc_sec JSONB;
  v_rooms JSONB;
  v_new_rooms JSONB;
  v_room JSONB;
  v_rid TEXT;
  v_room_sec JSONB;
  v_unit_list JSONB;
  v_new_units JSONB;
  v_unit JSONB;
  v_u_no TEXT;
  v_u_sec JSONB;
  v_existing_cc JSONB;
  v_existing_rs JSONB;
  v_had_secret BOOLEAN;
BEGIN
  FOR rec IN
    SELECT business_id, operating_hours
    FROM public.business_settings
    WHERE operating_hours IS NOT NULL
  LOOP
    v_oh := rec.operating_hours;
    v_had_secret := FALSE;

    SELECT COALESCE(checkin_secrets, '{}'::jsonb), COALESCE(room_secrets, '{}'::jsonb)
    INTO v_existing_cc, v_existing_rs
    FROM public.stay_room_secrets
    WHERE business_id = rec.business_id;

    v_cc_sec := COALESCE(v_existing_cc, '{}'::jsonb);
    v_room_sec := COALESCE(v_existing_rs, '{}'::jsonb);

    -- Checkin config secrets termasuk main_entrance_code
    IF jsonb_typeof(v_oh->'checkin_config') = 'object' THEN
      v_cc := v_oh->'checkin_config';
      IF v_cc ?| ARRAY['access_code', 'main_entrance_code', 'lockbox_code', 'lockbox_location', 'wifi_password'] THEN
        v_had_secret := TRUE;
        IF COALESCE(v_cc->>'access_code', '') <> '' THEN
          v_cc_sec := v_cc_sec || jsonb_build_object('access_code', v_cc->'access_code');
        END IF;
        IF COALESCE(v_cc->>'main_entrance_code', '') <> '' THEN
          v_cc_sec := v_cc_sec || jsonb_build_object('main_entrance_code', v_cc->'main_entrance_code');
        END IF;
        IF COALESCE(v_cc->>'lockbox_code', '') <> '' THEN
          v_cc_sec := v_cc_sec || jsonb_build_object('lockbox_code', v_cc->'lockbox_code');
        END IF;
        IF COALESCE(v_cc->>'lockbox_location', '') <> '' THEN
          v_cc_sec := v_cc_sec || jsonb_build_object('lockbox_location', v_cc->'lockbox_location');
        END IF;
        IF COALESCE(v_cc->>'wifi_password', '') <> '' THEN
          v_cc_sec := v_cc_sec || jsonb_build_object('wifi_password', v_cc->'wifi_password');
        END IF;
        v_oh := jsonb_set(
          v_oh,
          '{checkin_config}',
          v_cc - 'access_code' - 'main_entrance_code' - 'lockbox_code' - 'lockbox_location' - 'wifi_password'
        );
      END IF;
    END IF;

    -- Room-level & unit-level secrets termasuk access_code
    IF jsonb_typeof(v_oh->'rooms') = 'array' THEN
      v_rooms := v_oh->'rooms';
      v_new_rooms := '[]'::jsonb;
      FOR v_room IN SELECT value FROM jsonb_array_elements(v_rooms)
      LOOP
        v_rid := COALESCE(NULLIF(TRIM(COALESCE(v_room->>'id', '')), ''), TRIM(COALESCE(v_room->>'name', '')));
        IF v_room ?| ARRAY['pin', 'access_code', 'lockbox_code', 'lockbox_location'] THEN
          v_had_secret := TRUE;
          IF v_rid <> '' THEN
            v_room_sec := jsonb_set(
              v_room_sec,
              ARRAY[v_rid],
              COALESCE(v_room_sec->v_rid, '{}'::jsonb)
                || CASE WHEN COALESCE(v_room->>'pin', v_room->>'access_code', '') <> ''
                        THEN jsonb_build_object('pin', COALESCE(NULLIF(v_room->>'pin', ''), v_room->>'access_code'))
                        ELSE '{}'::jsonb END
                || CASE WHEN COALESCE(v_room->>'lockbox_code', '') <> ''
                        THEN jsonb_build_object('lockbox_code', v_room->'lockbox_code')
                        ELSE '{}'::jsonb END
                || CASE WHEN COALESCE(v_room->>'lockbox_location', '') <> ''
                        THEN jsonb_build_object('lockbox_location', v_room->'lockbox_location')
                        ELSE '{}'::jsonb END,
              true
            );
          END IF;
          v_room := v_room - 'pin' - 'access_code' - 'lockbox_code' - 'lockbox_location';
        END IF;

        IF jsonb_typeof(v_room->'unit_list') = 'array' THEN
          v_unit_list := v_room->'unit_list';
          v_new_units := '[]'::jsonb;
          FOR v_unit IN SELECT value FROM jsonb_array_elements(v_unit_list)
          LOOP
            IF v_unit ?| ARRAY['pin', 'access_code', 'lockbox_code', 'lockbox_location'] THEN
              v_had_secret := TRUE;
              v_u_no := TRIM(COALESCE(v_unit->>'unit_no', ''));
              IF v_rid <> '' AND v_u_no <> '' THEN
                v_u_sec := COALESCE(v_room_sec->v_rid->'units'->v_u_no, '{}'::jsonb)
                  || CASE WHEN COALESCE(v_unit->>'pin', v_unit->>'access_code', '') <> ''
                          THEN jsonb_build_object('pin', COALESCE(NULLIF(v_unit->>'pin', ''), v_unit->>'access_code'))
                          ELSE '{}'::jsonb END
                  || CASE WHEN COALESCE(v_unit->>'lockbox_code', '') <> ''
                          THEN jsonb_build_object('lockbox_code', v_unit->'lockbox_code')
                          ELSE '{}'::jsonb END
                  || CASE WHEN COALESCE(v_unit->>'lockbox_location', '') <> ''
                          THEN jsonb_build_object('lockbox_location', v_unit->'lockbox_location')
                          ELSE '{}'::jsonb END;
                v_room_sec := jsonb_set(
                  jsonb_set(v_room_sec, ARRAY[v_rid], COALESCE(v_room_sec->v_rid, '{}'::jsonb), true),
                  ARRAY[v_rid, 'units'],
                  COALESCE(v_room_sec->v_rid->'units', '{}'::jsonb) || jsonb_build_object(v_u_no, v_u_sec),
                  true
                );
              END IF;
              v_unit := v_unit - 'pin' - 'access_code' - 'lockbox_code' - 'lockbox_location';
            END IF;
            v_new_units := v_new_units || jsonb_build_array(v_unit);
          END LOOP;
          v_room := jsonb_set(v_room, '{unit_list}', v_new_units);
        END IF;

        v_new_rooms := v_new_rooms || jsonb_build_array(v_room);
      END LOOP;
      v_oh := jsonb_set(v_oh, '{rooms}', v_new_rooms);
    END IF;

    IF v_had_secret THEN
      INSERT INTO public.stay_room_secrets (business_id, checkin_secrets, room_secrets, updated_at)
      VALUES (rec.business_id, v_cc_sec, v_room_sec, NOW())
      ON CONFLICT (business_id) DO UPDATE
      SET checkin_secrets = public.stay_room_secrets.checkin_secrets || EXCLUDED.checkin_secrets,
          room_secrets    = public.stay_room_secrets.room_secrets || EXCLUDED.room_secrets,
          updated_at      = NOW();

      UPDATE public.business_settings
      SET operating_hours = v_oh
      WHERE business_id = rec.business_id;
    END IF;
  END LOOP;
END $$;

-- C. Trigger kekal pada `business_settings` memastikan rahsia TIDAK PERNAH bocor ke kolum awam
CREATE OR REPLACE FUNCTION public.strip_stay_secrets_from_business_settings()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_oh JSONB := NEW.operating_hours;
  v_new_rooms JSONB;
  v_room JSONB;
  v_new_units JSONB;
  v_unit JSONB;
BEGIN
  IF v_oh IS NULL OR jsonb_typeof(v_oh) <> 'object' THEN
    RETURN NEW;
  END IF;

  IF jsonb_typeof(v_oh->'checkin_config') = 'object' THEN
    v_oh := jsonb_set(
      v_oh,
      '{checkin_config}',
      (v_oh->'checkin_config') - 'access_code' - 'main_entrance_code' - 'lockbox_code' - 'lockbox_location' - 'wifi_password'
    );
  END IF;

  IF jsonb_typeof(v_oh->'rooms') = 'array' THEN
    v_new_rooms := '[]'::jsonb;
    FOR v_room IN SELECT value FROM jsonb_array_elements(v_oh->'rooms')
    LOOP
      v_room := v_room - 'pin' - 'access_code' - 'lockbox_code' - 'lockbox_location';
      IF jsonb_typeof(v_room->'unit_list') = 'array' THEN
        v_new_units := '[]'::jsonb;
        FOR v_unit IN SELECT value FROM jsonb_array_elements(v_room->'unit_list')
        LOOP
          v_new_units := v_new_units || jsonb_build_array(
            v_unit - 'pin' - 'access_code' - 'lockbox_code' - 'lockbox_location'
          );
        END LOOP;
        v_room := jsonb_set(v_room, '{unit_list}', v_new_units);
      END IF;
      v_new_rooms := v_new_rooms || jsonb_build_array(v_room);
    END LOOP;
    v_oh := jsonb_set(v_oh, '{rooms}', v_new_rooms);
  END IF;

  NEW.operating_hours := v_oh;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_strip_stay_secrets_from_settings ON public.business_settings;
CREATE TRIGGER trg_strip_stay_secrets_from_settings
BEFORE INSERT OR UPDATE OF operating_hours ON public.business_settings
FOR EACH ROW
EXECUTE FUNCTION public.strip_stay_secrets_from_business_settings();

-- D. Perketatkan `get_booking_checkin_secrets`:
--    - Tolak terminal status (cancelled/rejected/disputed/no_show/holding) dahulu
--    - Tamat akses 2 jam selepas tarikh & masa daftar keluar (completed tidak akses selamanya)
--    - Sokong `in_progress`, `customer_auth_id`, pengurus staf, dan format masa 12-jam AM/PM
--    - Tapis `unit_secrets` HANYA kepada unit yang ditetapkan kepada tempahan ini
CREATE OR REPLACE FUNCTION public.get_booking_checkin_secrets(p_booking_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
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

  -- Tolak status batal/ditolak/pertikaian/holding DAHULU walau sudah dibayar
  IF NOT v_is_owner AND v_booking.status IN ('cancelled', 'rejected', 'disputed', 'no_show', 'holding') THEN
    RETURN jsonb_build_object('unlocked', false, 'reason', 'cancelled_or_inactive');
  END IF;

  v_paid := LOWER(COALESCE(v_meta->>'payment_status', '')) = 'paid';

  IF NOT v_is_owner AND v_booking.status NOT IN ('confirmed', 'in_progress') AND NOT v_paid THEN
    RETURN jsonb_build_object('unlocked', false, 'reason', 'not_confirmed');
  END IF;

  -- Muat tetapan checkin_config
  SELECT operating_hours INTO v_op_hours
  FROM public.business_settings
  WHERE business_id = v_booking.business_id
  LIMIT 1;

  BEGIN
    v_unlock_mins := GREATEST(0, COALESCE((v_op_hours->'checkin_config'->>'unlock_before_minutes')::integer, 120));
  EXCEPTION WHEN OTHERS THEN
    v_unlock_mins := 120;
  END;

  -- Parse masa daftar masuk (sokong 12-jam "03:00 PM" & 24-jam "15:00")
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

  -- Semakan tetingkap masa: belum tiba ATAU sudah tamat tempoh selepas daftar keluar (+2 jam)
  IF NOT v_is_owner THEN
    IF v_booking.status = 'completed' OR v_now_my > (v_checkout_ts + INTERVAL '2 hours') THEN
      RETURN jsonb_build_object('unlocked', false, 'reason', 'expired_after_checkout');
    END IF;
    IF v_now_my < (v_checkin_ts - make_interval(mins => v_unlock_mins)) THEN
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

  v_room_id := COALESCE(NULLIF(TRIM(COALESCE(v_meta->>'room_id', '')), ''), TRIM(COALESCE(v_meta->>'room_name', '')));
  IF v_room_id <> '' AND jsonb_typeof(v_sec.room_secrets) = 'object' THEN
    v_room_sec := COALESCE(v_sec.room_secrets->v_room_id, '{}'::jsonb);
  END IF;

  -- Tapis `unit_secrets` HANYA kepada unit yang ditetapkan kepada tetamu ini (elak bocor PIN unit lain!)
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
$$;

GRANT EXECUTE ON FUNCTION public.get_booking_checkin_secrets(UUID) TO authenticated;

-- ==============================================================================
-- 8. KEMAS KINI `calculate_and_lock_order_for_chip` (STAY PRICING + REJECT CANCELLED)
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.calculate_and_lock_order_for_chip(
  p_order_id TEXT,
  p_payment_channel TEXT DEFAULT 'duitnow_qr'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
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
  v_stay_auth JSONB;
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

  -- CABANG 1: TEMPAHAN (BOOKING)
  IF v_is_booking THEN
    v_existing_meta := COALESCE(v_booking.booking_metadata, '{}'::jsonb);

    IF LOWER(COALESCE(v_existing_meta->>'payment_status', '')) = 'paid' THEN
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

    -- Kira harga berwibawa pelayan untuk tempahan Stay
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
      v_discounted_subtotal_cents := GREATEST(0, v_calc_subtotal_cents);
    END IF;

    IF v_discounted_subtotal_cents < 1000 THEN
      v_commission_cents := 0;
    ELSE
      v_commission_rate := COALESCE(v_business.fee_pct, 5.00);
      v_commission_cents := ROUND((v_discounted_subtotal_cents * v_commission_rate) / 100.0)::bigint;
    END IF;

    IF LOWER(p_payment_channel) = 'fpx' THEN
      v_gateway_fee_cents := GREATEST(100, ROUND(v_discounted_subtotal_cents * 0.015)::bigint);
    ELSIF LOWER(p_payment_channel) = 'card' THEN
      v_gateway_fee_cents := ROUND(v_discounted_subtotal_cents * 0.024)::bigint;
    ELSE
      v_gateway_fee_cents := GREATEST(20, ROUND(v_discounted_subtotal_cents * 0.010)::bigint);
    END IF;

    v_customer_total_cents := v_discounted_subtotal_cents;
    v_merchant_net_cents := GREATEST(0, v_customer_total_cents - v_commission_cents - v_gateway_fee_cents);

    -- Kunci `expected_amount_cents` & `payment_channel` dalam `bookings.booking_metadata`
    UPDATE public.bookings
    SET total_price = ROUND((v_customer_total_cents / 100.0)::numeric, 2),
        booking_metadata = v_existing_meta || jsonb_build_object(
          'expected_amount_cents', v_customer_total_cents,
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

-- ==============================================================================
-- 9. KEMAS KINI `process_verified_chip_webhook`
--    (SEKAT TEMPAHAN BATAL, IKAT chip_purchase_id, CAJ SALURAN TEPAT, REKOD BAUCAR)
-- ==============================================================================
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
SET search_path = public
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

    IF LOWER(COALESCE(v_existing_meta->>'payment_status', '')) = 'paid' THEN
      RETURN jsonb_build_object(
        'success', true, 'idempotent_skip', true,
        'type', 'booking', 'target_type', 'booking',
        'id', v_booking.id, 'booking_id', v_booking.id,
        'message', 'Booking already marked as paid'
      );
    END IF;

    -- Sekat pembayaran lewat terhadap tempahan yang telah dibatalkan/tamat tempoh
    IF v_booking.status IN ('cancelled', 'rejected', 'no_show') THEN
      RAISE EXCEPTION 'Booking % telah dibatalkan (status: %) — bayaran lewat memerlukan pemulangan wang.',
        v_booking.id, v_booking.status;
    END IF;

    -- Sahkan ikatan chip_purchase_id (elak cross-target payment redirection)
    v_bound_purchase_id := TRIM(COALESCE(v_existing_meta->>'chip_purchase_id', ''));
    IF v_bound_purchase_id <> '' AND v_bound_purchase_id <> TRIM(p_chip_purchase_id) THEN
      RAISE EXCEPTION 'Mismatch chip_purchase_id for booking %', v_booking.id;
    END IF;

    v_expected_cents := GREATEST(
      ROUND(COALESCE(v_booking.total_price, 0) * 100)::bigint,
      COALESCE(NULLIF(TRIM(COALESCE(v_existing_meta->>'expected_amount_cents', '')), '')::bigint, 0)
    );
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

    -- Caj gerbang tepat mengikut saluran pembayaran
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
      'payment_status', 'paid',
      'payment_method', COALESCE(p_payment_method, 'chip_online'),
      'chip_purchase_id', p_chip_purchase_id,
      'transaction_ref', p_chip_purchase_id,
      'verified_by_webhook', true,
      'paid_cents', p_paid_cents,
      'paid_at', NOW()
    );

    UPDATE public.bookings
    SET status = CASE WHEN status = 'holding' THEN 'pending' ELSE status END,
        booking_metadata = v_updated_meta
    WHERE id = v_booking.id;

    -- Rekodkan tebusan baucar secara atomik di pelayan (merangkumi redirect Web & resume)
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
      'Kredit tempahan bersih daripada CHIP (' || COALESCE(p_payment_method, 'online') || ')',
      jsonb_build_object(
        'gross_cents', p_paid_cents,
        'platform_commission_cents', v_comm_cents,
        'gateway_fee_cents', v_gateway_cents,
        'net_cents', v_net_cents
      )
    );

    INSERT INTO public.business_platform_transactions (
      business_id, customer_id, booking_id, amount, currency, platform_fee_amount, status
    ) VALUES (
      v_booking.business_id, v_booking.customer_id, v_booking.id,
      ROUND((p_paid_cents / 100.0)::numeric, 2), 'MYR',
      ROUND((v_comm_cents / 100.0)::numeric, 2), 'completed'
    );

    RETURN jsonb_build_object(
      'success', true, 'idempotent_skip', false,
      'type', 'booking', 'target_type', 'booking',
      'id', v_booking.id, 'booking_id', v_booking.id,
      'payment_status', 'paid', 'paid_cents', p_paid_cents,
      'merchant_net_cents', v_net_cents,
      'new_available_balance_cents', v_new_balance_cents
    );

  -- CABANG B: PENYELESAIAN PESANAN (ORDER)
  ELSIF v_is_order THEN
    IF v_order.payment_status = 'paid' THEN
      RETURN jsonb_build_object(
        'success', true, 'idempotent_skip', true,
        'type', 'order', 'target_type', 'order',
        'id', v_order.id, 'order_id', v_order.id,
        'message', 'Order already marked as paid: ' || p_reference_id
      );
    END IF;

    IF v_order.status = 'cancelled' THEN
      RAISE EXCEPTION 'Order % telah dibatalkan — bayaran lewat memerlukan pemulangan wang.', v_order.id;
    END IF;

    v_bound_purchase_id := TRIM(COALESCE(v_order.chip_purchase_id, ''));
    IF v_bound_purchase_id <> '' AND v_bound_purchase_id <> TRIM(p_chip_purchase_id) THEN
      RAISE EXCEPTION 'Mismatch chip_purchase_id for order %', v_order.id;
    END IF;

    v_expected_cents := CASE
      WHEN COALESCE(v_order.total_cents, 0) > 0 THEN v_order.total_cents
      ELSE ROUND(COALESCE(v_order.total, 0) * 100)::bigint
    END;

    IF p_paid_cents IS NULL OR p_paid_cents <= 0 OR p_paid_cents < v_expected_cents THEN
      RAISE EXCEPTION 'Amount mismatch for order %: expected % cents, received % cents',
        v_order.id, v_expected_cents, COALESCE(p_paid_cents, 0);
    END IF;

    v_comm_cents := COALESCE(v_order.platform_commission_cents, 0);
    v_gateway_cents := COALESCE(v_order.gateway_fee_cents, 0);
    v_net_cents := CASE
      WHEN COALESCE(v_order.merchant_net_cents, 0) > 0 THEN v_order.merchant_net_cents
      ELSE GREATEST(0, p_paid_cents - v_comm_cents - v_gateway_cents)
    END;

    INSERT INTO public.processed_payment_webhooks (
      chip_purchase_id, event_type, target_type, target_id, paid_cents, raw_payload
    ) VALUES (
      p_chip_purchase_id, COALESCE(p_event_type, 'purchase.paid'), 'order',
      v_order.id::text, p_paid_cents, COALESCE(p_raw_payload, '{}'::jsonb)
    );

    UPDATE public.orders
    SET payment_status = 'paid',
        payment_method = COALESCE(p_payment_method, payment_method, 'chip_online'),
        payment_ref = p_chip_purchase_id,
        chip_purchase_id = p_chip_purchase_id,
        paid_at = NOW(),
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
      'Kredit jualan bersih daripada CHIP (' || COALESCE(p_payment_method, 'online') || ')',
      jsonb_build_object(
        'gross_cents', p_paid_cents,
        'platform_commission_cents', v_comm_cents,
        'gateway_fee_cents', v_gateway_cents,
        'net_cents', v_net_cents
      )
    );

    INSERT INTO public.business_platform_transactions (
      business_id, customer_id, order_id, amount, currency, platform_fee_amount, status
    ) VALUES (
      v_order.business_id, v_order.customer_id, v_order.id,
      ROUND((p_paid_cents / 100.0)::numeric, 2), 'MYR',
      ROUND((v_comm_cents / 100.0)::numeric, 2), 'completed'
    );

    RETURN jsonb_build_object(
      'success', true, 'idempotent_skip', false,
      'type', 'order', 'target_type', 'order',
      'id', v_order.id, 'order_id', v_order.id,
      'payment_status', 'paid', 'paid_cents', p_paid_cents,
      'merchant_net_cents', v_net_cents,
      'new_available_balance_cents', v_new_balance_cents
    );
  ELSE
    RAISE EXCEPTION 'Order or Booking not found for reference: %', p_reference_id;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.process_verified_chip_webhook(TEXT, TEXT, TEXT, BIGINT, TEXT, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.process_verified_chip_webhook(TEXT, TEXT, TEXT, BIGINT, TEXT, JSONB) TO service_role;

-- ==============================================================================
-- 10. LINDUNGI SWEEPER HOLD DARIPADA PENYALAHGUNAAN MASA PENDEK
-- ==============================================================================
DROP FUNCTION IF EXISTS public.expire_unpaid_booking_holds(INTEGER);
CREATE OR REPLACE FUNCTION public.expire_unpaid_booking_holds(p_hold_minutes INTEGER DEFAULT 10)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_role TEXT := COALESCE(current_setting('request.jwt.claim.role', true), '');
  v_effective_mins INTEGER := CASE
    WHEN v_role = 'service_role' THEN GREATEST(5, COALESCE(p_hold_minutes, 10))
    ELSE GREATEST(10, COALESCE(p_hold_minutes, 10))
  END;
  v_expired_count INTEGER := 0;
BEGIN
  UPDATE public.bookings
  SET status = 'cancelled',
      booking_metadata = COALESCE(booking_metadata, '{}'::jsonb) || jsonb_build_object(
        'expired_reason', 'payment_hold_timeout',
        'expired_at', NOW()
      )
  WHERE status = 'holding'
    AND LOWER(COALESCE(booking_metadata->>'payment_status', '')) <> 'paid'
    AND COALESCE(
      CASE
        WHEN COALESCE(booking_metadata->>'payment_expires_at', '') <> ''
        THEN (booking_metadata->>'payment_expires_at')::timestamptz
        ELSE NULL
      END,
      created_at + make_interval(mins => v_effective_mins)
    ) < NOW();

  GET DIAGNOSTICS v_expired_count = ROW_COUNT;
  RETURN v_expired_count;
END;
$$;

-- Standardize EXECUTE ACLs for newly created/updated functions & triggers
REVOKE ALL ON FUNCTION public.enforce_voucher_quota_and_increment() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.prevent_booking_overlap() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_booking_payment_fields() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.strip_stay_secrets_from_business_settings() FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.compute_stay_booking_authoritative_total(UUID, DATE, JSONB, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.compute_stay_booking_authoritative_total(UUID, DATE, JSONB, UUID) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.cancel_customer_booking(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_customer_booking(UUID, TEXT) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_booking_checkin_secrets(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_booking_checkin_secrets(UUID) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.expire_unpaid_booking_holds(INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.expire_unpaid_booking_holds(INTEGER) TO authenticated, service_role;

COMMIT;

NOTIFY pgrst, 'reload schema';
