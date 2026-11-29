-- ==============================================================================
-- INVENTORY: SHARED-POOL PACK STOCK & MANUAL RETURN RESTOCK
-- Tarikh : 2026-11-29
-- Fail   : 20261129_shared_pack_stock_and_manual_return_restock.sql
-- ==============================================================================
-- Purpose:
--   1. Adds `pack_qty` (stock multiplier, default 1) to `public.order_items`
--      so multi-pack / bundle variants (e.g. Set 1 = 1x, Set 2 = 2x, Set 3 = 3x)
--      draw atomically from a SINGLE shared parent product stock pool.
--   2. Adds `return_received_at` & `return_received_by` to `public.orders`.
--   3. Updates `deduct_order_stock` and `restore_order_stock` to multiply
--      `quantity * GREATEST(1, pack_qty)`.
--   4. Updates `fn_orders_auto_stock_sync` trigger so REFUNDED orders (and
--      orders cancelled AFTER shipping/completion) do NOT auto-restock.
--   5. Adds `confirm_return_and_restock(p_order_id UUID)` RPC so merchants
--      manually confirm physical return receipt before restoring stock.
-- ==============================================================================

-- 1. Pack multiplier on order_items
ALTER TABLE public.order_items
  ADD COLUMN IF NOT EXISTS pack_qty INTEGER NOT NULL DEFAULT 1;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'order_items_pack_qty_positive'
  ) THEN
    ALTER TABLE public.order_items
      ADD CONSTRAINT order_items_pack_qty_positive CHECK (pack_qty >= 1);
  END IF;
END $$;

-- 2. Return receipt tracking on orders
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS stock_deducted BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS stock_restored BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS return_received_at TIMESTAMPTZ NULL,
  ADD COLUMN IF NOT EXISTS return_received_by UUID NULL;

-- 3. Pack-aware atomic stock deduction RPC
CREATE OR REPLACE FUNCTION public.deduct_order_stock(p_order_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order RECORD;
  v_item RECORD;
  v_cur_stock INTEGER;
  v_new_stock INTEGER;
  v_deducted_items INTEGER := 0;
  v_deducted_units INTEGER := 0;
BEGIN
  IF p_order_id IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'null_order_id');
  END IF;

  SELECT id, status, payment_status, stock_deducted
  INTO v_order
  FROM public.orders
  WHERE id = p_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'order_not_found');
  END IF;

  IF COALESCE(v_order.stock_deducted, FALSE) = TRUE THEN
    RETURN jsonb_build_object('ok', true, 'already_deducted', true);
  END IF;

  IF LOWER(COALESCE(v_order.status, '')) IN ('cancelled', 'refunded') THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'order_cancelled_or_refunded');
  END IF;

  -- Aggregate base units (quantity * pack_qty) per parent product_id
  FOR v_item IN
    SELECT
      oi.product_id,
      SUM(GREATEST(0, COALESCE(oi.quantity, 0)) * GREATEST(1, COALESCE(oi.pack_qty, 1)))::INTEGER AS total_units
    FROM public.order_items oi
    WHERE oi.order_id = p_order_id
      AND oi.product_id IS NOT NULL
    GROUP BY oi.product_id
    ORDER BY oi.product_id
  LOOP
    IF v_item.total_units <= 0 THEN
      CONTINUE;
    END IF;

    SELECT bp.stock
    INTO v_cur_stock
    FROM public.business_products bp
    WHERE bp.id = v_item.product_id
      AND LOWER(COALESCE(bp.item_type, 'product')) <> 'service'
      AND COALESCE(bp.track_inventory, TRUE) = TRUE
    FOR UPDATE;

    IF FOUND THEN
      v_new_stock := GREATEST(0, COALESCE(v_cur_stock, 0) - v_item.total_units);
      UPDATE public.business_products
      SET stock = v_new_stock
      WHERE id = v_item.product_id;
      v_deducted_items := v_deducted_items + 1;
      v_deducted_units := v_deducted_units + v_item.total_units;
    END IF;
  END LOOP;

  UPDATE public.orders
  SET stock_deducted = TRUE,
      stock_restored = FALSE
  WHERE id = p_order_id;

  RETURN jsonb_build_object(
    'ok', true,
    'deducted_products', v_deducted_items,
    'deducted_units', v_deducted_units
  );
END;
$$;

-- 4. Pack-aware atomic stock restoration RPC
CREATE OR REPLACE FUNCTION public.restore_order_stock(p_order_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order RECORD;
  v_item RECORD;
  v_cur_stock INTEGER;
  v_restored_items INTEGER := 0;
  v_restored_units INTEGER := 0;
BEGIN
  IF p_order_id IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'null_order_id');
  END IF;

  SELECT id, stock_deducted, stock_restored
  INTO v_order
  FROM public.orders
  WHERE id = p_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'order_not_found');
  END IF;

  IF COALESCE(v_order.stock_deducted, FALSE) = FALSE THEN
    RETURN jsonb_build_object('ok', true, 'skipped', 'never_deducted');
  END IF;

  IF COALESCE(v_order.stock_restored, FALSE) = TRUE THEN
    RETURN jsonb_build_object('ok', true, 'already_restored', true);
  END IF;

  FOR v_item IN
    SELECT
      oi.product_id,
      SUM(GREATEST(0, COALESCE(oi.quantity, 0)) * GREATEST(1, COALESCE(oi.pack_qty, 1)))::INTEGER AS total_units
    FROM public.order_items oi
    WHERE oi.order_id = p_order_id
      AND oi.product_id IS NOT NULL
    GROUP BY oi.product_id
    ORDER BY oi.product_id
  LOOP
    IF v_item.total_units <= 0 THEN
      CONTINUE;
    END IF;

    SELECT bp.stock
    INTO v_cur_stock
    FROM public.business_products bp
    WHERE bp.id = v_item.product_id
      AND LOWER(COALESCE(bp.item_type, 'product')) <> 'service'
      AND COALESCE(bp.track_inventory, TRUE) = TRUE
    FOR UPDATE;

    IF FOUND THEN
      UPDATE public.business_products
      SET stock = GREATEST(0, COALESCE(v_cur_stock, 0) + v_item.total_units)
      WHERE id = v_item.product_id;
      v_restored_items := v_restored_items + 1;
      v_restored_units := v_restored_units + v_item.total_units;
    END IF;
  END LOOP;

  UPDATE public.orders
  SET stock_restored = TRUE
  WHERE id = p_order_id;

  RETURN jsonb_build_object(
    'ok', true,
    'restored_products', v_restored_items,
    'restored_units', v_restored_units
  );
END;
$$;

-- 5. Merchant-verified manual return receipt & restock RPC
CREATE OR REPLACE FUNCTION public.confirm_return_and_restock(p_order_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_order RECORD;
  v_is_authorized BOOLEAN := FALSE;
  v_res JSONB;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'unauthenticated');
  END IF;

  IF p_order_id IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'null_order_id');
  END IF;

  SELECT id, business_id, owner_user_id, status, payment_status, stock_deducted, stock_restored
  INTO v_order
  FROM public.orders
  WHERE id = p_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'order_not_found');
  END IF;

  -- Verify merchant owner or active staff permission
  IF v_order.owner_user_id = v_uid THEN
    v_is_authorized := TRUE;
  ELSIF v_order.business_id IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = v_order.business_id AND b.owner_id = v_uid
    ) OR EXISTS (
      SELECT 1 FROM public.business_staff bs
      WHERE bs.business_id = v_order.business_id
        AND bs.user_id = v_uid
        AND LOWER(COALESCE(bs.status, 'active')) = 'active'
    ) INTO v_is_authorized;
  END IF;

  IF NOT v_is_authorized THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'forbidden');
  END IF;

  IF LOWER(COALESCE(v_order.status, '')) NOT IN ('refunded', 'cancelled')
     AND LOWER(COALESCE(v_order.payment_status, '')) <> 'refunded' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'order_not_refunded_or_cancelled');
  END IF;

  IF COALESCE(v_order.stock_restored, FALSE) = TRUE THEN
    RETURN jsonb_build_object('ok', true, 'already_restored', true);
  END IF;

  v_res := public.restore_order_stock(p_order_id);

  UPDATE public.orders
  SET return_received_at = NOW(),
      return_received_by = v_uid
  WHERE id = p_order_id;

  RETURN v_res || jsonb_build_object('return_received_at', NOW());
END;
$$;

REVOKE ALL ON FUNCTION public.deduct_order_stock(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.restore_order_stock(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.confirm_return_and_restock(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.deduct_order_stock(UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.restore_order_stock(UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.confirm_return_and_restock(UUID) TO authenticated, service_role;

-- 6. Update auto-stock trigger:
--    - Paid -> auto-deduct (pack-aware)
--    - Cancelled BEFORE leaving store (pending/preparing/ready & not refunded) -> auto-restore
--    - Refunded OR cancelled after shipped/completed -> DO NOT auto-restore (merchant must confirm receipt)
CREATE OR REPLACE FUNCTION public.fn_orders_auto_stock_sync()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Auto-deduct when order transitions to paid
  IF LOWER(COALESCE(NEW.payment_status, '')) = 'paid'
     AND LOWER(COALESCE(NEW.status, '')) NOT IN ('cancelled', 'refunded')
     AND COALESCE(NEW.stock_deducted, FALSE) = FALSE THEN
    PERFORM public.deduct_order_stock(NEW.id);
  END IF;

  -- Only auto-restore on pre-shipment cancellation (never on refund or post-shipment cancel)
  IF LOWER(COALESCE(NEW.status, '')) = 'cancelled'
     AND LOWER(COALESCE(OLD.status, '')) IN ('pending', 'preparing', 'ready')
     AND LOWER(COALESCE(NEW.payment_status, '')) <> 'refunded'
     AND COALESCE(NEW.stock_deducted, FALSE) = TRUE
     AND COALESCE(NEW.stock_restored, FALSE) = FALSE THEN
    PERFORM public.restore_order_stock(NEW.id);
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_orders_auto_stock_sync ON public.orders;
CREATE TRIGGER trg_orders_auto_stock_sync
  AFTER UPDATE OF status, payment_status ON public.orders
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_orders_auto_stock_sync();
