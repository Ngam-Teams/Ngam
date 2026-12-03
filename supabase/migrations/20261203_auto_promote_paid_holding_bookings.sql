-- ==============================================================================
-- BOOKING: AUTO-PROMOTE PAID HOLDING BOOKINGS & ENABLE REALTIME
-- Tarikh : 2026-12-03
-- Fail   : 20261203_auto_promote_paid_holding_bookings.sql
-- ==============================================================================
-- Tujuan:
-- 1. Apabila webhook pembayaran CHIP mengesahkan bayaran tempahan (payment_status = 'paid')
--    tanpa menukar kolum status daripada 'holding' kepada 'pending', trigger ini secara
--    automatik menaiktaraf status tempahan kepada 'pending' supaya segera kelihatan di
--    aplikasi Ngam Business (tab Tempahan di halaman Pesanan & notifikasi peniaga).
-- 2. Membaiki semua rekod tempahan sedia ada yang sudah dibayar tetapi masih tersekat
--    pada status 'holding'.
-- 3. Memastikan jadual public.bookings mempunyai REPLICA IDENTITY FULL, didaftarkan dalam
--    penerbitan supabase_realtime, dan mempunyai kebenaran GRANT yang lengkap untuk authenticated.

-- 1. Trigger automatik: holding + payment_status='paid' -> pending
CREATE OR REPLACE FUNCTION public.auto_promote_paid_holding_booking()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_pay_status TEXT;
BEGIN
  v_pay_status := LOWER(COALESCE(NEW.booking_metadata->>'payment_status', ''));

  IF LOWER(COALESCE(NEW.status, '')) = 'holding' AND v_pay_status = 'paid' THEN
    NEW.status := 'pending';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_auto_promote_paid_holding_booking ON public.bookings;
CREATE TRIGGER trg_auto_promote_paid_holding_booking
  BEFORE INSERT OR UPDATE ON public.bookings
  FOR EACH ROW
  EXECUTE FUNCTION public.auto_promote_paid_holding_booking();

-- 2. Backfill satu kali: naiktaraf mana-mana tempahan sedia ada yang telah dibayar tetapi masih 'holding'
UPDATE public.bookings
SET status = 'pending'
WHERE LOWER(COALESCE(status, '')) = 'holding'
  AND LOWER(COALESCE(booking_metadata->>'payment_status', '')) = 'paid';

-- 3. Pastikan Realtime & kebenaran jadual public.bookings sentiasa aktif
ALTER TABLE public.bookings REPLICA IDENTITY FULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'bookings'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.bookings;
  END IF;
EXCEPTION WHEN OTHERS THEN
  NULL;
END $$;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.bookings TO authenticated;

NOTIFY pgrst, 'reload schema';
