-- ==============================================================================
-- PAYMENT: FIX ORDERS SOURCE DELIVERY CHECK CONSTRAINT FOR VOUCHER DISCOUNTS
-- Tarikh : 2026-12-02
-- Fail   : 20261202_fix_orders_source_delivery_constraint.sql
-- ==============================================================================
-- Punca bug:
--   `orders_source_check` sebelum ini hanya membenarkan:
--   ('pos', 'online', 'table', 'pre_order', 'takeaway').
--   Bila pelanggan membuat pesanan penghantaran kurier (`source = 'delivery'`),
--   INSERT gagal kekangan CHECK lalu klien jatuh ke fallback yang membuang
--   `discount_cents` & kolum penghantaran — menyebabkan DuitNow QR mengenakan
--   harga tanpa potongan baucar (cth: RM 22.63 bukannya RM 17.63).
-- ==============================================================================

DO $$
BEGIN
  ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS orders_source_check;

  ALTER TABLE public.orders
    ADD CONSTRAINT orders_source_check
    CHECK (source IN ('pos', 'online', 'table', 'pre_order', 'takeaway', 'delivery'));
EXCEPTION
  WHEN OTHERS THEN
    RAISE NOTICE 'Could not update orders_source_check: %', SQLERRM;
END $$;

-- Pastikan kolum diskaun & penghantaran wujud pada jadual orders
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS discount_cents BIGINT NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS shipping_fee NUMERIC(10, 2) NOT NULL DEFAULT 0.00,
  ADD COLUMN IF NOT EXISTS courier_name TEXT,
  ADD COLUMN IF NOT EXISTS shipping_service_id TEXT,
  ADD COLUMN IF NOT EXISTS shipping_courier_id TEXT;

NOTIFY pgrst, 'reload schema';
