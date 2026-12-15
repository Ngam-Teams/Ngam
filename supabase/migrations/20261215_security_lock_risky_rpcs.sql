-- ==============================================================================
-- SECURITY PATCH: LOCK RISKY RPCS (STOCK MANIPULATION, INVOICES, USER BOOTSTRAP)
-- Tarikh : 2026-12-15
-- Fail   : 20261215_security_lock_risky_rpcs.sql
-- ==============================================================================
-- Masalah: deduct_order_stock / restore_order_stock adalah SECURITY DEFINER dan
-- boleh dipanggil oleh sesiapa yang log masuk dengan UUID pesanan MANA-MANA kedai
-- (boleh kosongkan / tambah stok kedai orang lain). generate_monthly_invoices dan
-- ensure_user_in_public_users pula boleh dipanggil melalui API awam.
-- Penyelesaian: bungkus (wrapper) dengan semakan pemilik, kekalkan nama & tandatangan
-- fungsi supaya app, trigger dan webhook sedia ada tidak terjejas.
-- Idempotent: selamat dijalankan berulang kali.

-- 1. Pembantu: adakah pemanggil dibenarkan mengurus stok pesanan ini?
CREATE OR REPLACE FUNCTION public._can_manage_order_stock(p_order_id UUID, p_allow_customer BOOLEAN)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
BEGIN
  -- Konteks server (webhook service_role, pg_cron, SQL Editor, trigger dalaman): dibenarkan
  IF COALESCE(auth.role(), '') NOT IN ('authenticated', 'anon') THEN
    RETURN TRUE;
  END IF;
  IF v_uid IS NULL THEN
    RETURN FALSE;
  END IF;

  RETURN EXISTS (
    SELECT 1
    FROM public.orders o
    WHERE o.id = p_order_id
      AND (
        o.owner_user_id = v_uid
        OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = o.business_id AND b.owner_user_id = v_uid)
        OR public.is_active_staff_of(o.business_id)
        OR EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = v_uid AND ur.role = 'super_admin')
        OR (p_allow_customer AND o.customer_id = v_uid)
      )
  );
END;
$$;
REVOKE ALL ON FUNCTION public._can_manage_order_stock(UUID, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public._can_manage_order_stock(UUID, BOOLEAN) TO authenticated, service_role;

-- 2. Pindahkan fungsi asal kepada *_impl (sekali sahaja) & pasang wrapper berpengawal
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                 WHERE n.nspname = 'public' AND p.proname = '_deduct_order_stock_impl') THEN
    ALTER FUNCTION public.deduct_order_stock(UUID) RENAME TO _deduct_order_stock_impl;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                 WHERE n.nspname = 'public' AND p.proname = '_restore_order_stock_impl') THEN
    ALTER FUNCTION public.restore_order_stock(UUID) RENAME TO _restore_order_stock_impl;
  END IF;
END $$;

REVOKE ALL ON FUNCTION public._deduct_order_stock_impl(UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._restore_order_stock_impl(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public._deduct_order_stock_impl(UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public._restore_order_stock_impl(UUID) TO service_role;

CREATE OR REPLACE FUNCTION public.deduct_order_stock(p_order_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT public._can_manage_order_stock(p_order_id, FALSE) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'forbidden');
  END IF;
  RETURN public._deduct_order_stock_impl(p_order_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.restore_order_stock(p_order_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Pelanggan dibenarkan kerana pembatalan pesanan sendiri mencetuskan trigger auto-restore
  IF NOT public._can_manage_order_stock(p_order_id, TRUE) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'forbidden');
  END IF;
  RETURN public._restore_order_stock_impl(p_order_id);
END;
$$;

REVOKE ALL ON FUNCTION public.deduct_order_stock(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.restore_order_stock(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.deduct_order_stock(UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.restore_order_stock(UUID) TO authenticated, service_role;

-- 3. Fungsi dalaman: bukan untuk dipanggil melalui API client
DO $$
BEGIN
  EXECUTE 'REVOKE ALL ON FUNCTION public.generate_monthly_invoices(DATE) FROM PUBLIC, anon, authenticated';
  EXECUTE 'GRANT EXECUTE ON FUNCTION public.generate_monthly_invoices(DATE) TO service_role';
EXCEPTION WHEN undefined_function THEN NULL;
END $$;

DO $$
BEGIN
  EXECUTE 'REVOKE ALL ON FUNCTION public.ensure_user_in_public_users(UUID) FROM PUBLIC, anon, authenticated';
  EXECUTE 'GRANT EXECUTE ON FUNCTION public.ensure_user_in_public_users(UUID) TO service_role';
EXCEPTION WHEN undefined_function THEN NULL;
END $$;

NOTIFY pgrst, 'reload schema';
