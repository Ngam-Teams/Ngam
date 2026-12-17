-- ==============================================================================
-- SECURITY PATCH: ATOMIC VOUCHER QUOTA ENFORCEMENT & ANTI OVER-REDEMPTION
-- Tarikh : 2026-12-17
-- Fail   : 20261217_security_atomic_voucher_redemption.sql
-- ==============================================================================
-- Tujuan:
-- 1. Menguatkuasakan kuota baucar (`total_usage_limit` & `usage_limit_per_user`)
--    dan menaikkan `times_used` secara ATOMIK (`FOR UPDATE`) di peringkat pelayan
--    apabila rekod dimasukkan ke `public.voucher_usages`.
-- 2. Memastikan pelanggan biasa TIDAK boleh memalsukan / mengubah `public.vouchers`
--    atau memadam rekod `public.voucher_usages`.
-- Idempotent: selamat dijalankan berulang kali.

CREATE OR REPLACE FUNCTION public.enforce_voucher_quota_and_increment()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_voucher RECORD;
  v_user_uses INT := 0;
BEGIN
  IF NEW.voucher_id IS NULL THEN
    RETURN NEW;
  END IF;

  -- Kunci baris baucar secara atomik supaya tiada race-condition penebusan serentak
  SELECT *
  INTO v_voucher
  FROM public.vouchers
  WHERE id = NEW.voucher_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Baucar tidak wujud.';
  END IF;

  IF v_voucher.is_active IS DISTINCT FROM TRUE THEN
    RAISE EXCEPTION 'Baucar ini telah dinyahaktifkan.';
  END IF;

  IF v_voucher.start_date IS NOT NULL AND v_voucher.start_date > NOW() THEN
    RAISE EXCEPTION 'Tempoh promosi baucar ini belum bermula.';
  END IF;

  IF v_voucher.end_date IS NOT NULL AND v_voucher.end_date < NOW() THEN
    RAISE EXCEPTION 'Baucar ini telah tamat tempoh.';
  END IF;

  IF COALESCE(v_voucher.total_usage_limit, 0) > 0
     AND COALESCE(v_voucher.times_used, 0) >= v_voucher.total_usage_limit THEN
    RAISE EXCEPTION 'Kuota keseluruhan baucar ini telah habis.';
  END IF;

  IF COALESCE(v_voucher.usage_limit_per_user, 0) > 0
     AND (NEW.user_id IS NOT NULL OR NULLIF(TRIM(COALESCE(NEW.customer_phone, '')), '') IS NOT NULL) THEN
    SELECT COUNT(*)
    INTO v_user_uses
    FROM public.voucher_usages vu
    WHERE vu.voucher_id = NEW.voucher_id
      AND (
        (NEW.user_id IS NOT NULL AND vu.user_id = NEW.user_id)
        OR (
          NULLIF(TRIM(COALESCE(NEW.customer_phone, '')), '') IS NOT NULL
          AND vu.customer_phone = TRIM(NEW.customer_phone)
        )
      );

    IF v_user_uses >= v_voucher.usage_limit_per_user THEN
      RAISE EXCEPTION 'Anda telah mencapai had penebusan untuk baucar ini.';
    END IF;
  END IF;

  -- Naikkan times_used secara atomik di pelayan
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

-- Sekat pelanggan daripada memadam atau mengubah sejarah penebusan baucar
REVOKE UPDATE, DELETE, TRUNCATE ON public.voucher_usages FROM anon, authenticated;

NOTIFY pgrst, 'reload schema';
