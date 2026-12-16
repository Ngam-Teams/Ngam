-- ==============================================================================
-- SECURITY PATCH: BOOKING PRICE INTEGRITY GUARD (ANTI TAMPERING & NEGATIVE PRICE)
-- Tarikh : 2026-12-16
-- Fail   : 20261216_security_booking_price_integrity_guard.sql
-- ==============================================================================
-- Tujuan:
-- 1. Pastikan kolum `public.bookings.total_price` tidak boleh bernilai negatif (`>= 0`).
-- 2. Kemas kini trigger `guard_booking_payment_fields()` supaya pelanggan TIDAK boleh
--    mengubah `total_price` selepas sesi bayaran CHIP dimulakan (`chip_purchase_id` /
--    `expected_amount_cents` wujud) atau selepas `payment_status = 'paid'`.
-- Idempotent: selamat dijalankan berulang kali.

-- 1. Kekangan harga tidak negatif pada jadual bookings
DO $$
BEGIN
  ALTER TABLE public.bookings DROP CONSTRAINT IF EXISTS bookings_total_price_non_negative;
  ALTER TABLE public.bookings
    ADD CONSTRAINT bookings_total_price_non_negative CHECK (COALESCE(total_price, 0) >= 0);
EXCEPTION WHEN OTHERS THEN NULL;
END $$;

-- 2. Kemas kini trigger keselamatan tempahan untuk lindungi `total_price` daripada diubah pelanggan
CREATE OR REPLACE FUNCTION public.guard_booking_payment_fields()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_is_merchant BOOLEAN := FALSE;
  v_old_meta JSONB;
  v_new_meta JSONB;
  k TEXT;
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN NEW; -- webhook / fungsi server / SQL Editor
  END IF;

  v_is_merchant :=
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = NEW.business_id AND b.owner_user_id = auth.uid())
    OR public.is_active_staff_of(NEW.business_id)
    OR EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin');

  IF v_is_merchant THEN
    RETURN NEW;
  END IF;

  IF COALESCE(NEW.total_price, 0) < 0 THEN
    RAISE EXCEPTION 'Pelanggaran Integriti Kewangan: Jumlah harga tempahan tidak boleh negatif.';
  END IF;

  v_new_meta := COALESCE(NEW.booking_metadata, '{}'::jsonb);

  IF TG_OP = 'INSERT' THEN
    FOREACH k IN ARRAY ARRAY['paid_at', 'chip_purchase_id', 'expected_amount_cents'] LOOP
      v_new_meta := v_new_meta - k;
    END LOOP;
    IF LOWER(COALESCE(v_new_meta->>'payment_status', '')) = 'paid' THEN
      v_new_meta := jsonb_set(v_new_meta, '{payment_status}', '"pending"'::jsonb, true);
    END IF;
    NEW.booking_metadata := v_new_meta;
    RETURN NEW;
  END IF;

  v_old_meta := COALESCE(OLD.booking_metadata, '{}'::jsonb);

  -- Sekat perubahan `total_price` sebaik sahaja pembayaran dimulakan atau telah dibayar
  IF (
    v_old_meta ? 'chip_purchase_id'
    OR v_old_meta ? 'expected_amount_cents'
    OR LOWER(COALESCE(v_old_meta->>'payment_status', '')) = 'paid'
  ) AND NEW.total_price IS DISTINCT FROM OLD.total_price THEN
    NEW.total_price := OLD.total_price;
  END IF;

  FOREACH k IN ARRAY ARRAY['payment_status', 'paid_at', 'chip_purchase_id', 'expected_amount_cents'] LOOP
    IF v_old_meta ? k THEN
      v_new_meta := jsonb_set(v_new_meta, ARRAY[k], v_old_meta->k, true);
    ELSE
      v_new_meta := v_new_meta - k;
    END IF;
  END LOOP;
  NEW.booking_metadata := v_new_meta;

  NEW.business_id := OLD.business_id;
  NEW.customer_id := OLD.customer_id;

  IF NEW.status IS DISTINCT FROM OLD.status
     AND NEW.status NOT IN ('holding', 'pending', 'cancelled') THEN
    NEW.status := OLD.status;
  END IF;

  RETURN NEW;
END;
$$;

NOTIFY pgrst, 'reload schema';
