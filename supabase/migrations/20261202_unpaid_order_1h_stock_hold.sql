-- ==============================================================================
-- INVENTORY: 1-HOUR UNPAID ORDER STOCK HOLD & AUTO-RESTOCK
-- Tarikh : 2026-12-02
-- Fail   : 20261202_unpaid_order_1h_stock_hold.sql
-- ==============================================================================
-- Tujuan:
--   1. Menyediakan RPC SECURITY DEFINER `public.expire_unpaid_orders(p_hold_minutes)`
--      untuk membatalkan pesanan dalam talian yang masih belum dibayar selepas
--      tempoh tahanan (lalai: 60 minit / 1 jam) dan memulangkan stok secara atomik
--      melalui `public.restore_order_stock(id)`.
--   2. Menjadualkan tugasan `pg_cron` setiap 5 minit secara automatik (jika
--      extension `pg_cron` tersedia) supaya stok tetap dipulangkan walaupun
--      pelanggan menutup aplikasi/pelayar.
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.expire_unpaid_orders(
  p_hold_minutes INTEGER DEFAULT 60
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order RECORD;
  v_expired_count INTEGER := 0;
  v_restored_count INTEGER := 0;
  v_restore_res JSONB;
  v_hold_mins INTEGER := GREATEST(5, COALESCE(p_hold_minutes, 60));
  v_clean_notes TEXT;
  v_new_notes TEXT;
BEGIN
  FOR v_order IN
    SELECT id, notes
    FROM public.orders
    WHERE LOWER(COALESCE(status, '')) = 'pending'
      AND LOWER(COALESCE(payment_status, 'pending')) IN ('pending', 'unpaid')
      AND LOWER(COALESCE(source, 'online')) <> 'pos'
      AND LOWER(COALESCE(payment_method, '')) NOT IN ('cash', 'tunai', 'cod')
      AND created_at < (NOW() - make_interval(mins => v_hold_mins))
    ORDER BY created_at ASC
    LIMIT 100
    FOR UPDATE SKIP LOCKED
  LOOP
    v_clean_notes := TRIM(
      REGEXP_REPLACE(COALESCE(v_order.notes, ''), '\[Sebab Batal:[^\]]*\]', '', 'gi')
    );
    v_new_notes := CASE
      WHEN v_clean_notes = '' THEN '[Sebab Batal: Tamat Tempoh Pembayaran 1 Jam (Auto-Expired)]'
      ELSE v_clean_notes || ' [Sebab Batal: Tamat Tempoh Pembayaran 1 Jam (Auto-Expired)]'
    END;

    UPDATE public.orders
    SET status = 'cancelled',
        notes = v_new_notes
    WHERE id = v_order.id
      AND LOWER(COALESCE(status, '')) = 'pending'
      AND LOWER(COALESCE(payment_status, 'pending')) <> 'paid';

    IF FOUND THEN
      v_expired_count := v_expired_count + 1;
      v_restore_res := public.restore_order_stock(v_order.id);
      IF COALESCE((v_restore_res->>'ok')::BOOLEAN, FALSE) = TRUE
         AND COALESCE((v_restore_res->>'restored_products')::INTEGER, 0) > 0 THEN
        v_restored_count := v_restored_count + 1;
      END IF;
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'ok', true,
    'hold_minutes', v_hold_mins,
    'expired_orders', v_expired_count,
    'restocked_orders', v_restored_count
  );
END;
$$;

REVOKE ALL ON FUNCTION public.expire_unpaid_orders(INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.expire_unpaid_orders(INTEGER) TO authenticated, service_role;

-- Optional: schedule automatic 5-minute sweep via pg_cron when available
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule('ngam_expire_unpaid_orders_1h')
    WHERE EXISTS (
      SELECT 1 FROM cron.job WHERE jobname = 'ngam_expire_unpaid_orders_1h'
    );

    PERFORM cron.schedule(
      'ngam_expire_unpaid_orders_1h',
      '*/5 * * * *',
      'SELECT public.expire_unpaid_orders(60);'
    );
  END IF;
EXCEPTION
  WHEN OTHERS THEN
    -- Ignore if pg_cron schema/permissions are unavailable on this tier
    NULL;
END $$;
