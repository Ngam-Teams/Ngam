-- ==============================================================================
-- HOTFIX: STAGING BOOTSTRAP PART 5/6
-- Tarikh : 2026-12-21
-- Fail   : STAGING_PART_5_OF_6.sql
-- ==============================================================================
SET search_path = public, extensions;

-- >>> START: Ngam/supabase/migrations/20261128_feed_comments_rls_rpc_and_sync.sql <<<
-- ==============================================================================
-- HOTFIX: FEED COMMENTS TABLE SCHEMA, RLS POLICIES, ATOMIC LIKES RPC & COUNT SYNC
-- Tarikh : 2026-11-28
-- Fail   : 20261128_feed_comments_rls_rpc_and_sync.sql
-- ==============================================================================

-- 1. Pastikan jadual feed_comments & semua kolum penting wujud
CREATE TABLE IF NOT EXISTS public.feed_comments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  user_name TEXT NOT NULL DEFAULT 'Pelanggan Ngam',
  user_avatar TEXT DEFAULT '',
  comment_text TEXT NOT NULL DEFAULT '',
  likes_count INTEGER NOT NULL DEFAULT 0,
  liked_by_owner BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.feed_comments
  ADD COLUMN IF NOT EXISTS user_name TEXT NOT NULL DEFAULT 'Pelanggan Ngam',
  ADD COLUMN IF NOT EXISTS user_avatar TEXT DEFAULT '',
  ADD COLUMN IF NOT EXISTS comment_text TEXT NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS likes_count INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS liked_by_owner BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT now();

CREATE INDEX IF NOT EXISTS idx_feed_comments_post_created
  ON public.feed_comments (post_id, created_at ASC);

CREATE INDEX IF NOT EXISTS idx_feed_comments_user_id
  ON public.feed_comments (user_id);

-- 2. Aktifkan RLS dan tetapkan polisi bersih (baca awam, komen pengguna log masuk, padam penulis/pemilik kedai)
ALTER TABLE public.feed_comments ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "feed_comments_select_all" ON public.feed_comments;
DROP POLICY IF EXISTS "feed_comments_insert_auth" ON public.feed_comments;
DROP POLICY IF EXISTS "feed_comments_update_author" ON public.feed_comments;
DROP POLICY IF EXISTS "feed_comments_delete_author_or_owner" ON public.feed_comments;
DROP POLICY IF EXISTS "Anyone can read feed comments" ON public.feed_comments;
DROP POLICY IF EXISTS "Authenticated users can insert feed comments" ON public.feed_comments;
DROP POLICY IF EXISTS "Users can delete own comments" ON public.feed_comments;
DROP POLICY IF EXISTS "Enable read access for all users" ON public.feed_comments;
DROP POLICY IF EXISTS "Enable insert for authenticated users only" ON public.feed_comments;

DROP POLICY IF EXISTS "feed_comments_select_all" ON public.feed_comments;
CREATE POLICY "feed_comments_select_all"
  ON public.feed_comments
  FOR SELECT
  TO anon, authenticated
  USING (TRUE);

DROP POLICY IF EXISTS "feed_comments_insert_auth" ON public.feed_comments;
CREATE POLICY "feed_comments_insert_auth"
  ON public.feed_comments
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "feed_comments_update_author" ON public.feed_comments;
CREATE POLICY "feed_comments_update_author"
  ON public.feed_comments
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "feed_comments_delete_author_or_owner" ON public.feed_comments;
CREATE POLICY "feed_comments_delete_author_or_owner"
  ON public.feed_comments
  FOR DELETE
  TO authenticated
  USING (
    auth.uid() = user_id
    OR EXISTS (
      SELECT 1
      FROM public.feed_posts fp
      JOIN public.businesses b ON b.id = fp.business_id
      WHERE fp.id = feed_comments.post_id
        AND b.owner_user_id = auth.uid()
    )
  );

-- 3. RPC SECURITY DEFINER: Like/Unlike komen secara atomik (selamat RLS untuk semua pengguna)
CREATE OR REPLACE FUNCTION public.toggle_feed_comment_like(
  p_comment_id UUID,
  p_delta INTEGER,
  p_is_owner BOOLEAN DEFAULT FALSE
)
RETURNS TABLE(likes_count INTEGER, liked_by_owner BOOLEAN)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_step INTEGER;
  v_actual_owner BOOLEAN := FALSE;
  v_new_likes INTEGER;
  v_new_owner_like BOOLEAN;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  -- Hadkan delta kepada -1 atau +1 sahaja untuk elak manipulasi
  v_step := CASE WHEN p_delta >= 0 THEN 1 ELSE -1 END;

  IF p_is_owner THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.feed_comments fc
      JOIN public.feed_posts fp ON fp.id = fc.post_id
      JOIN public.businesses b ON b.id = fp.business_id
      WHERE fc.id = p_comment_id
        AND b.owner_user_id = v_uid
    ) INTO v_actual_owner;
  END IF;

  UPDATE public.feed_comments fc
  SET
    likes_count = GREATEST(0, COALESCE(fc.likes_count, 0) + v_step),
    liked_by_owner = CASE
      WHEN v_actual_owner THEN (v_step > 0)
      ELSE COALESCE(fc.liked_by_owner, FALSE)
    END
  WHERE fc.id = p_comment_id
  RETURNING fc.likes_count, fc.liked_by_owner
  INTO v_new_likes, v_new_owner_like;

  RETURN QUERY SELECT COALESCE(v_new_likes, 0), COALESCE(v_new_owner_like, FALSE);
END;
$$;

REVOKE ALL ON FUNCTION public.toggle_feed_comment_like(UUID, INTEGER, BOOLEAN) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.toggle_feed_comment_like(UUID, INTEGER, BOOLEAN) TO authenticated;

-- 4. RPC SECURITY DEFINER: Padam komen bersama semua balasan (elak komen anak jadi orphan)
CREATE OR REPLACE FUNCTION public.delete_feed_comment_cascade(
  p_comment_id UUID
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_post_id UUID;
  v_author_id UUID;
  v_is_owner BOOLEAN := FALSE;
  v_deleted INTEGER := 0;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT fc.post_id, fc.user_id
  INTO v_post_id, v_author_id
  FROM public.feed_comments fc
  WHERE fc.id = p_comment_id;

  IF v_post_id IS NULL THEN
    RETURN 0;
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM public.feed_posts fp
    JOIN public.businesses b ON b.id = fp.business_id
    WHERE fp.id = v_post_id
      AND b.owner_user_id = v_uid
  ) INTO v_is_owner;

  IF v_author_id IS DISTINCT FROM v_uid AND NOT v_is_owner THEN
    RAISE EXCEPTION 'Not authorized to delete this comment';
  END IF;

  -- Padam semua balasan (replies) bagi komen induk ini terlebih dahulu
  DELETE FROM public.feed_comments
  WHERE post_id = v_post_id
    AND comment_text LIKE ('[[REPLY:' || p_comment_id::TEXT || '|%');

  GET DIAGNOSTICS v_deleted = ROW_COUNT;

  -- Padam komen itu sendiri
  DELETE FROM public.feed_comments
  WHERE id = p_comment_id;

  RETURN v_deleted + 1;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_feed_comment_cascade(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.delete_feed_comment_cascade(UUID) TO authenticated;

-- 5. Trigger automatik untuk pastikan feed_posts.comments_count sentiasa 100% tepat
CREATE OR REPLACE FUNCTION public.sync_feed_post_comments_count()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_post_id UUID;
BEGIN
  v_post_id := COALESCE(NEW.post_id, OLD.post_id);
  IF v_post_id IS NOT NULL THEN
    UPDATE public.feed_posts
    SET comments_count = (
      SELECT COUNT(*)::INTEGER
      FROM public.feed_comments
      WHERE post_id = v_post_id
    )
    WHERE id = v_post_id;
  END IF;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_feed_post_comments_count ON public.feed_comments;
CREATE TRIGGER trg_sync_feed_post_comments_count
  AFTER INSERT OR DELETE ON public.feed_comments
  FOR EACH ROW
  EXECUTE FUNCTION public.sync_feed_post_comments_count();

-- 6. Selaraskan semula semua comments_count sedia ada pada feed_posts
UPDATE public.feed_posts fp
SET comments_count = COALESCE((
  SELECT COUNT(*)::INTEGER
  FROM public.feed_comments fc
  WHERE fc.post_id = fp.id
), 0);
-- <<< END: Ngam/supabase/migrations/20261128_feed_comments_rls_rpc_and_sync.sql >>>



-- >>> START: Ngam/supabase/migrations/20261128_hotfix_audit_products_trigger_shop_id.sql <<<
-- ==============================================================================
-- HOTFIX: FIX AUDIT PRODUCTS TRIGGER SHOP_ID FIELD
-- Tarikh : 2026-11-28
-- Fail   : 20261128_hotfix_audit_products_trigger_shop_id.sql
-- ==============================================================================
-- Punca: `public.business_products` menggunakan kolum `shop_id` (bukan `business_id`),
-- menyebabkan ralat PostgreSQL 42703 (`record "new" has no field "business_id"`)
-- setiap kali harga produk diubah atau produk dipadam.
-- Penyelesaian: Guna `to_jsonb(NEW/OLD)` dengan fallback `business_id` -> `shop_id`
-- supaya trigger sentiasa selamat tanpa ralat kolum.
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.trg_audit_products_critical_fn()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_business_id UUID;
  v_old_price TEXT;
  v_new_price TEXT;
BEGIN
  IF TG_OP = 'DELETE' THEN
    v_business_id := COALESCE(
      NULLIF(to_jsonb(OLD)->>'business_id', '')::UUID,
      NULLIF(to_jsonb(OLD)->>'shop_id', '')::UUID
    );

    IF v_business_id IS NOT NULL THEN
      PERFORM public._record_system_audit_log(
        v_business_id,
        'PRODUCT_DELETED',
        'critical',
        'product',
        OLD.id::TEXT,
        format('Item "%s" telah dipadam daripada katalog.', COALESCE(OLD.name, 'Item')),
        jsonb_build_object(
          'target_label', COALESCE(OLD.name, 'Item'),
          'details', jsonb_build_object(
            'name', COALESCE(OLD.name, 'Item'),
            'price', COALESCE(OLD.price, 0)
          )
        )
      );
    END IF;
    RETURN OLD;

  ELSIF TG_OP = 'UPDATE' THEN
    IF OLD.price IS DISTINCT FROM NEW.price THEN
      v_business_id := COALESCE(
        NULLIF(to_jsonb(NEW)->>'business_id', '')::UUID,
        NULLIF(to_jsonb(NEW)->>'shop_id', '')::UUID
      );

      IF v_business_id IS NOT NULL THEN
        v_old_price := 'RM ' || TO_CHAR(COALESCE(OLD.price, 0), 'FM999999990.00');
        v_new_price := 'RM ' || TO_CHAR(COALESCE(NEW.price, 0), 'FM999999990.00');
        PERFORM public._record_system_audit_log(
          v_business_id,
          'PRODUCT_PRICE_CHANGED',
          'warning',
          'product',
          NEW.id::TEXT,
          format('Harga "%s" diubah: Harga Jualan (%s → %s).', COALESCE(NEW.name, 'Item'), v_old_price, v_new_price),
          jsonb_build_object(
            'target_label', COALESCE(NEW.name, 'Item'),
            'changes', jsonb_build_array(
              jsonb_build_object(
                'field', 'price',
                'label', 'Harga Jualan',
                'from', v_old_price,
                'to', v_new_price
              )
            )
          )
        );
      END IF;
    END IF;
    RETURN NEW;
  END IF;

  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_audit_products_critical ON public.business_products;
CREATE TRIGGER trg_audit_products_critical
  AFTER UPDATE OR DELETE ON public.business_products
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_audit_products_critical_fn();
-- <<< END: Ngam/supabase/migrations/20261128_hotfix_audit_products_trigger_shop_id.sql >>>



-- >>> START: Ngam/supabase/migrations/20261129_feed_comments_table_grants.sql <<<
-- ==============================================================================
-- SECURITY PATCH: FEED COMMENTS TABLE GRANTS FOR ANON & AUTHENTICATED
-- Tarikh : 2026-11-29
-- Fail   : 20261129_feed_comments_table_grants.sql
-- ==============================================================================

-- Ralat 42501 "permission denied for table feed_comments" = role tiada GRANT asas
-- (RLS hanya berfungsi selepas GRANT wujud).
GRANT USAGE ON SCHEMA public TO anon, authenticated;

GRANT SELECT ON public.feed_comments TO anon, authenticated;
GRANT INSERT, UPDATE, DELETE ON public.feed_comments TO authenticated;

-- Polisi delete merujuk feed_posts & businesses; pastikan boleh dibaca
GRANT SELECT ON public.feed_posts TO anon, authenticated;
GRANT SELECT ON public.businesses TO anon, authenticated;

-- Pastikan fungsi RPC boleh dipanggil
GRANT EXECUTE ON FUNCTION public.toggle_feed_comment_like(UUID, INTEGER, BOOLEAN) TO authenticated;
GRANT EXECUTE ON FUNCTION public.delete_feed_comment_cascade(UUID) TO authenticated;

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261129_feed_comments_table_grants.sql >>>



-- >>> START: Ngam/supabase/migrations/20261129_shared_pack_stock_and_manual_return_restock.sql <<<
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
-- <<< END: Ngam/supabase/migrations/20261129_shared_pack_stock_and_manual_return_restock.sql >>>



-- >>> START: Ngam/supabase/migrations/20261130_fix_chip_variant_price_and_shipping_fee.sql <<<
-- ==============================================================================
-- PAYMENT: FIX VARIANT PRICE & SHIPPING FEE IN CHIP SERVER CALCULATION
-- Tarikh : 2026-11-30
-- Fail   : 20261130_fix_chip_variant_price_and_shipping_fee.sql
-- ==============================================================================
-- Membaiki dua pepijat kritikal dalam `calculate_and_lock_order_for_chip`:
--  1. Sebelum ini fungsi hanya menggunakan `COALESCE(bp.price, oi.unit_price)` yang
--     menimpa harga varian/saiz produk (cth. 2kg = RM72.00) dengan harga asas
--     `business_products.price` (cth. RM22.50).
--     Kini fungsi menyemak array JSONB `business_products.variants` secara selamat
--     (padanan nama varian & harga) dan hanya mengenakan lantai harga minimum
--     supaya harga varian & add-on/modifier sentiasa tepat dan tidak boleh dimanipulasi.
--  2. Sebelum ini `orders.shipping_fee` (kos pos kurier EasyParcel) tidak ditambah
--     ke dalam `total_cents` & `orders.total`, lalu hilang semasa pembayaran CHIP.
--     Kini `shipping_fee` ditambah ke jumlah pelanggan (`total_cents`), manakala
--     komisen platform kekal dikira atas jualan produk sahaja (bukan kos pos).
-- ==============================================================================
-- [bootstrap] stripped top-level BEGIN;
-- Pastikan lajur shipping_fee wujud pada jadual orders
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS shipping_fee NUMERIC(10, 2) NOT NULL DEFAULT 0.00;

DROP FUNCTION IF EXISTS public.calculate_and_lock_order_for_chip(TEXT, TEXT);

DROP FUNCTION IF EXISTS public.calculate_and_lock_order_for_chip(TEXT, TEXT);
CREATE OR REPLACE FUNCTION public.calculate_and_lock_order_for_chip(
  p_order_id TEXT,
  p_payment_channel TEXT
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
  v_discounted_subtotal_cents BIGINT := 0;
  v_shipping_fee_cents BIGINT := 0;
  v_notes_pos_match TEXT[];
  v_gateway_fee_cents BIGINT := 0;
  v_commission_rate NUMERIC(5, 2) := 5.00;
  v_commission_cents BIGINT := 0;
  v_customer_total_cents BIGINT := 0;
  v_merchant_net_cents BIGINT := 0;

  -- Pemboleh ubah gelung pengiraan item & varian
  v_item RECORD;
  v_item_qty BIGINT;
  v_item_unit_price NUMERIC;
  v_bp_price NUMERIC;
  v_variants JSONB;
  v_var JSONB;
  v_var_name TEXT;
  v_var_opt1 TEXT;
  v_var_opt2 TEXT;
  v_var_price NUMERIC;
  v_item_name_lower TEXT;
  v_matched_var_price NUMERIC;
  v_matched_var_len INTEGER;
  v_floor_price NUMERIC;
  v_auth_unit_price NUMERIC;
BEGIN
  IF p_order_id IS NULL OR TRIM(p_order_id) = '' THEN
    RAISE EXCEPTION 'Order/Booking reference is required.';
  END IF;

  -- Semak sama ada p_order_id ialah UUID yang sah
  BEGIN
    v_order_uuid := TRIM(p_order_id)::uuid;
    v_is_uuid := true;
  EXCEPTION WHEN OTHERS THEN
    v_is_uuid := false;
  END;

  -- KES A: Rujukan tempahan ('RZRV-' / 'NB...') atau sepadan dalam jadual `bookings`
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
    -- Kunci rekod dalam `orders` dahulu
    SELECT * INTO v_order
    FROM public.orders
    WHERE id = v_order_uuid
    FOR UPDATE;
    IF FOUND THEN
      v_is_order := true;
    ELSE
      -- Jika tiada dalam `orders`, semak dalam `bookings` mengikut UUID
      SELECT * INTO v_booking
      FROM public.bookings
      WHERE id = v_order_uuid
      FOR UPDATE;
      IF FOUND THEN
        v_is_booking := true;
      END IF;
    END IF;
  END IF;

  -- ===========================================================================
  -- CABANG 1: TEMPAHAN (BOOKING)
  -- ===========================================================================
  IF v_is_booking THEN
    IF COALESCE(v_booking.booking_metadata->>'payment_status', '') = 'paid' THEN
      RAISE EXCEPTION 'Tempahan ini telah pun dibayar.';
    END IF;

    SELECT id, business_name, COALESCE(platform_fee_percent, 5.0) AS fee_pct
    INTO v_business
    FROM public.businesses
    WHERE id = v_booking.business_id;

    v_calc_subtotal_cents := ROUND(COALESCE(v_booking.total_price, 0) * 100)::bigint;
    v_discounted_subtotal_cents := GREATEST(0, v_calc_subtotal_cents);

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

    RETURN jsonb_build_object(
      'target_type', 'booking',
      'order_id', p_order_id,
      'booking_uuid', v_booking.id,
      'business_id', v_booking.business_id,
      'business_name', v_business.business_name,
      'subtotal_cents', v_calc_subtotal_cents,
      'discount_cents', 0,
      'shipping_fee_cents', 0,
      'gateway_fee_cents', v_gateway_fee_cents,
      'platform_commission_cents', v_commission_cents,
      'merchant_net_cents', v_merchant_net_cents,
      'total_cents', v_customer_total_cents,
      'total_rm', ROUND((v_customer_total_cents / 100.0)::numeric, 2)
    );

  -- ===========================================================================
  -- CABANG 2: PESANAN PRODUK / F&B (ORDER)
  -- ===========================================================================
  ELSIF v_is_order THEN
    IF v_order.payment_status = 'paid' THEN
      RAISE EXCEPTION 'Pesanan ini telah pun dibayar.';
    END IF;

    SELECT id, business_name, COALESCE(platform_fee_percent, 5.0) AS fee_pct
    INTO v_business
    FROM public.businesses
    WHERE id = v_order.business_id;

    -- 1. Kira semula subjumlah item secara tepat termasuk harga VARIAN & MODIFIER
    v_calc_subtotal_cents := 0;

    FOR v_item IN
      SELECT
        oi.product_id,
        oi.product_name,
        oi.quantity,
        oi.unit_price,
        oi.subtotal,
        bp.id AS bp_id,
        bp.price AS bp_price,
        CASE
          WHEN bp.id IS NOT NULL THEN to_jsonb(bp)->'variants'
          ELSE NULL
        END AS bp_variants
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

        IF v_variants IS NOT NULL
           AND jsonb_typeof(v_variants) = 'array'
           AND jsonb_array_length(v_variants) > 0 THEN

          -- A. Cuba padankan nama varian dalam `oi.product_name` (cth. "Royal Canin INDOOR 27 (2kg)")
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

          -- B. Jika tiada padanan nama, cuba padanan harga tepat dengan mana-mana varian sah
          IF v_matched_var_price <= 0 AND v_item_unit_price > 0 THEN
            FOR v_var IN SELECT value FROM jsonb_array_elements(v_variants)
            LOOP
              BEGIN
                v_var_price := NULLIF(TRIM(COALESCE(v_var->>'price', '')), '')::numeric;
              EXCEPTION WHEN OTHERS THEN
                v_var_price := NULL;
              END;
              IF v_var_price IS NOT NULL
                 AND v_var_price > 0
                 AND ABS(v_var_price - v_item_unit_price) < 0.02 THEN
                v_matched_var_price := v_var_price;
                EXIT;
              END IF;
            END LOOP;
          END IF;
        END IF;

        -- Lantai harga sah: harga varian dipadankan (jika ada), selain itu harga asas produk.
        -- GREATEST membenarkan harga add-on/modifier sah tetapi menyekat cubaan menurunkan harga.
        v_floor_price := CASE
          WHEN v_matched_var_price > 0 THEN v_matched_var_price
          ELSE v_bp_price
        END;
        v_auth_unit_price := GREATEST(v_floor_price, v_item_unit_price);
      ELSE
        -- Item tersuai tanpa product_id
        v_auth_unit_price := GREATEST(0, v_item_unit_price);
      END IF;

      v_calc_subtotal_cents := v_calc_subtotal_cents
        + (ROUND(v_auth_unit_price * 100)::bigint * v_item_qty);
    END LOOP;

    -- Sandaran jika tiada baris `order_items`
    IF v_calc_subtotal_cents <= 0 THEN
      v_calc_subtotal_cents := ROUND(COALESCE(v_order.total, 0) * 100)::bigint;
    END IF;

    -- 2. Kos penghantaran kurier (`orders.shipping_fee`, atau sandaran dari tag nota `[Kurier: ... | Pos: RMx.xx]`)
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

    -- 3. Diskaun baucar (terhad kepada subjumlah produk, bukan kos pos)
    v_discount_cents := LEAST(GREATEST(COALESCE(v_order.discount_cents, 0), 0), v_calc_subtotal_cents);
    v_discounted_subtotal_cents := GREATEST(0, v_calc_subtotal_cents - v_discount_cents);

    -- 4. Jumlah sebenar pelanggan = (Subjumlah Produk - Diskaun) + Kos Penghantaran
    v_customer_total_cents := v_discounted_subtotal_cents + v_shipping_fee_cents;

    -- 5. Komisen Platform dikira atas jualan produk bersih (bawah RM 10.00 = 0%)
    IF v_discounted_subtotal_cents < 1000 THEN
      v_commission_cents := 0;
    ELSE
      v_commission_rate := COALESCE(v_business.fee_pct, 5.00);
      v_commission_cents := ROUND((v_discounted_subtotal_cents * v_commission_rate) / 100.0)::bigint;
    END IF;

    -- 6. Caj Gerbang Pembayaran dikira atas jumlah sebenar yang dibayar melalui CHIP
    IF LOWER(p_payment_channel) = 'fpx' THEN
      v_gateway_fee_cents := GREATEST(100, ROUND(v_customer_total_cents * 0.015)::bigint);
    ELSIF LOWER(p_payment_channel) = 'card' THEN
      v_gateway_fee_cents := ROUND(v_customer_total_cents * 0.024)::bigint;
    ELSE
      v_gateway_fee_cents := GREATEST(20, ROUND(v_customer_total_cents * 0.010)::bigint);
    END IF;

    v_merchant_net_cents := GREATEST(0, v_customer_total_cents - v_commission_cents - v_gateway_fee_cents);

    -- 7. Simpan nilai berwibawa kembali ke `public.orders`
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
-- [bootstrap] stripped top-level COMMIT;
NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261130_fix_chip_variant_price_and_shipping_fee.sql >>>



-- >>> START: Ngam/supabase/migrations/20261201_booking_overlap_server_guard.sql <<<
-- ==============================================================================
-- BOOKING: SERVER-SIDE OVERLAP GUARD (SAME SLOT + SAME STAFF) & DURATION IN SLOT RPC
-- Tarikh : 2026-12-01
-- Fail   : 20261201_booking_overlap_server_guard.sql
-- ==============================================================================
-- MASALAH:
--  1. Semakan slot hanya dibuat di app (client). Dua tempahan berasingan boleh
--     lepas untuk masa + staf yang sama (race / app lama / tempahan duration panjang).
--  2. RPC `get_booked_slots` tidak memulangkan `estimated_duration_mins`,
--     jadi tempahan 3 jam hanya dikira menghalang 1 jam oleh pelanggan lain.
-- PENYELESAIAN:
--  A. RPC kini memulangkan duration / nights / check-out (masih tanpa nama/telefon).
--  B. Trigger `trg_prevent_booking_overlap` menolak (ERRCODE 23505) tempahan pelanggan
--     yang bertindih masa dengan tempahan aktif lain bagi staf yang sama.
--     Perniagaan tanpa staf berdaftar (1 sumber) turut dilindungi.
--     Tempahan penginapan (overnight) & tempahan merchant/walk-in tidak disekat.
-- ==============================================================================

-- A. RPC with duration info -----------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_booked_slots(p_business_id uuid)
RETURNS TABLE (
  id               uuid,
  booking_date     date,
  booking_time     varchar,
  staff_id         uuid,
  status           varchar,
  created_at       timestamptz,
  booking_metadata jsonb
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    b.id,
    b.booking_date,
    b.booking_time::varchar,
    b.staff_id,
    b.status::varchar,
    b.created_at,
    jsonb_build_object(
      'provider_name',            b.booking_metadata->>'provider_name',
      'staff_id',                 b.booking_metadata->>'staff_id',
      'estimated_duration_mins',  b.booking_metadata->'estimated_duration_mins',
      'duration_hours',           b.booking_metadata->'duration_hours',
      'nights_count',             b.booking_metadata->'nights_count',
      'check_out_date',           b.booking_metadata->>'check_out_date'
    )
  FROM public.bookings b
  WHERE b.business_id = p_business_id
    AND b.booking_date >= CURRENT_DATE
    AND b.status NOT IN ('cancelled', 'rejected', 'declined', 'no_show')
    AND NOT (b.status = 'holding' AND b.created_at < now() - interval '10 minutes');
$$;

REVOKE ALL ON FUNCTION public.get_booked_slots(uuid) FROM public;
GRANT EXECUTE ON FUNCTION public.get_booked_slots(uuid) TO anon, authenticated;

-- B. Overlap guard trigger ------------------------------------------------------
CREATE OR REPLACE FUNCTION public.booking_start_minutes(p_time text)
RETURNS integer
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE
    WHEN p_time ~ '^\s*\d{1,2}:\d{2}'
    THEN (substring(p_time from '^\s*(\d{1,2}):')::int * 60)
       + substring(p_time from '^\s*\d{1,2}:(\d{2})')::int
    ELSE NULL
  END;
$$;

CREATE OR REPLACE FUNCTION public.booking_duration_minutes(p_meta jsonb)
RETURNS integer
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT GREATEST(
    60,
    COALESCE(
      NULLIF(p_meta->>'estimated_duration_mins', '')::numeric,
      NULLIF(p_meta->>'duration_hours', '')::numeric * 60,
      60
    )::int
  );
$$;

CREATE OR REPLACE FUNCTION public.prevent_booking_overlap()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid       uuid := auth.uid();
  v_staff     uuid;
  v_start     integer;
  v_end       integer;
  v_conflicts integer;
  v_has_staff boolean;
BEGIN
  -- Only guard active bookings.
  IF NEW.status NOT IN ('holding', 'pending', 'confirmed', 'in_progress') THEN
    RETURN NEW;
  END IF;

  -- Skip: service role / merchant-created (walk-ins, manual) bookings.
  IF v_uid IS NULL THEN RETURN NEW; END IF;
  IF NOT (
    NEW.customer_id = v_uid
    OR (NEW.booking_metadata->>'customer_auth_id') = v_uid::text
  ) THEN
    RETURN NEW;
  END IF;

  -- Skip: overnight stays (date-range based, handled by the app).
  IF NEW.booking_metadata ? 'nights_count' OR NEW.booking_metadata ? 'check_out_date' THEN
    RETURN NEW;
  END IF;

  v_start := public.booking_start_minutes(NEW.booking_time);
  IF v_start IS NULL THEN RETURN NEW; END IF;
  v_end := v_start + public.booking_duration_minutes(NEW.booking_metadata);

  v_staff := COALESCE(
    NEW.staff_id,
    NULLIF(NEW.booking_metadata->>'staff_id', '')::uuid
  );

  IF v_staff IS NULL THEN
    -- "Any staff": only enforce when the business has no registered staff (single resource).
    SELECT EXISTS (
      SELECT 1 FROM public.team_members tm
      WHERE tm.business_id = NEW.business_id AND tm.status = 'active'
    ) INTO v_has_staff;
    IF v_has_staff THEN RETURN NEW; END IF;
  END IF;

  SELECT count(*) INTO v_conflicts
  FROM public.bookings b
  WHERE b.business_id = NEW.business_id
    AND b.booking_date = NEW.booking_date
    AND b.id <> NEW.id
    AND b.status IN ('holding', 'pending', 'confirmed', 'in_progress')
    AND NOT (b.status = 'holding' AND b.created_at < now() - interval '10 minutes')
    AND NOT (b.booking_metadata ? 'nights_count')
    AND (
      v_staff IS NULL
      OR COALESCE(b.staff_id, NULLIF(b.booking_metadata->>'staff_id', '')::uuid) = v_staff
    )
    AND public.booking_start_minutes(b.booking_time) IS NOT NULL
    AND public.booking_start_minutes(b.booking_time) < v_end
    AND public.booking_start_minutes(b.booking_time)
        + public.booking_duration_minutes(b.booking_metadata) > v_start;

  IF v_conflicts > 0 THEN
    RAISE EXCEPTION 'SLOT_ALREADY_BOOKED: this time slot (and staff) is already taken'
      USING ERRCODE = '23505';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_prevent_booking_overlap ON public.bookings;
CREATE TRIGGER trg_prevent_booking_overlap
  BEFORE INSERT OR UPDATE OF status, booking_date, booking_time, staff_id, booking_metadata
  ON public.bookings
  FOR EACH ROW
  EXECUTE FUNCTION public.prevent_booking_overlap();
-- <<< END: Ngam/supabase/migrations/20261201_booking_overlap_server_guard.sql >>>



-- >>> START: Ngam/supabase/migrations/20261201_feed_music_library.sql <<<
-- ==============================================================================
-- FEED & MUSIC: CREATE FEED MUSIC LIBRARY, SAVED SOUNDS & POST MUSIC COLUMNS
-- Tarikh : 2026-12-01
-- Fail   : 20261201_feed_music_library.sql
-- ==============================================================================
-- Membina jadual pustaka muzik bebas royalti untuk Ngam Feed:
--  1. `public.feed_music_tracks` — katalog lagu latar (MP3/M4A di Cloudflare R2)
--     yang diuruskan oleh admin dan boleh dipilih oleh peniaga/pengguna.
--  2. `public.saved_feed_music`  — senarai muzik/bunyi asal yang disimpan pengguna.
--  3. Lajur muzik pilihan pada `public.feed_posts` supaya setiap post boleh
--     memautkan lagu pustaka atau bunyi asal.
-- ==============================================================================

-- 1. Feed Music Tracks (Royalty-free / R2 catalog)
CREATE TABLE IF NOT EXISTS public.feed_music_tracks (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  title            TEXT NOT NULL,
  artist           TEXT NOT NULL DEFAULT 'Ngam Audio',
  audio_url        TEXT NOT NULL,
  cover_url        TEXT,
  duration_seconds INTEGER NOT NULL DEFAULT 30,
  mood             TEXT NOT NULL DEFAULT 'trending',
  is_active        BOOLEAN NOT NULL DEFAULT true,
  use_count        INTEGER NOT NULL DEFAULT 0,
  created_by       UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_feed_music_tracks_active_uses
  ON public.feed_music_tracks (is_active, use_count DESC, created_at DESC);

ALTER TABLE public.feed_music_tracks ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Public can view active feed music tracks" ON public.feed_music_tracks;
CREATE POLICY "Public can view active feed music tracks"
  ON public.feed_music_tracks FOR SELECT
  USING (is_active = true OR auth.role() = 'authenticated');

DROP POLICY IF EXISTS "Admins can manage feed music tracks" ON public.feed_music_tracks;
CREATE POLICY "Admins can manage feed music tracks"
  ON public.feed_music_tracks FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.id = auth.uid()
        AND LOWER(COALESCE(u.role, '')) IN ('admin', 'super_admin', 'superadmin')
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.id = auth.uid()
        AND LOWER(COALESCE(u.role, '')) IN ('admin', 'super_admin', 'superadmin')
    )
  );

-- 2. Saved Feed Music (per-user bookmarks for library tracks & original sounds)
CREATE TABLE IF NOT EXISTS public.saved_feed_music (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  track_id    TEXT NOT NULL,
  track_title TEXT NOT NULL,
  track_artist TEXT NOT NULL DEFAULT 'Ngam Audio',
  audio_url   TEXT,
  cover_url   TEXT,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  UNIQUE (user_id, track_id)
);

CREATE INDEX IF NOT EXISTS idx_saved_feed_music_user
  ON public.saved_feed_music (user_id, created_at DESC);

ALTER TABLE public.saved_feed_music ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users manage own saved feed music" ON public.saved_feed_music;
CREATE POLICY "Users manage own saved feed music"
  ON public.saved_feed_music FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- 3. Optional music metadata columns on feed_posts
ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS music_track_id UUID REFERENCES public.feed_music_tracks(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS music_title    TEXT,
  ADD COLUMN IF NOT EXISTS music_artist   TEXT,
  ADD COLUMN IF NOT EXISTS music_audio_url TEXT;

CREATE INDEX IF NOT EXISTS idx_feed_posts_music_track_id
  ON public.feed_posts (music_track_id)
  WHERE music_track_id IS NOT NULL;

-- 4. Table privileges for anon & authenticated (RLS enforces row-level access)
GRANT SELECT ON public.feed_music_tracks TO anon, authenticated;
GRANT INSERT, UPDATE, DELETE ON public.feed_music_tracks TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.saved_feed_music TO authenticated;
-- <<< END: Ngam/supabase/migrations/20261201_feed_music_library.sql >>>



-- >>> START: Ngam/supabase/migrations/20261202_expire_unpaid_booking_holds.sql <<<
-- ==============================================================================
-- BOOKING: AUTO-EXPIRE UNPAID PREPAID BOOKING HOLDS
-- Tarikh : 2026-12-02
-- Fail   : 20261202_expire_unpaid_booking_holds.sql
-- ==============================================================================
-- Tujuan:
--   1. Menyediakan RPC SECURITY DEFINER `public.expire_unpaid_booking_holds(p_hold_minutes)`
--      untuk menukar tempahan prabayar (`status = 'holding'` yang mempunyai `short_ref`)
--      yang telah melebihi tempoh bayaran (lalai: 10 minit) kepada `status = 'cancelled'`
--      supaya rekod dipindahkan kemas ke Sejarah pelanggan dan slot dilepaskan.
--   2. Memadam kunci sementara Step 1 (tanpa `short_ref`) yang terbiar melebihi tempoh.
--   3. Menjadualkan tugasan `pg_cron` setiap 5 minit secara automatik (jika tersedia).
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.expire_unpaid_booking_holds(
  p_hold_minutes INTEGER DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_hold_mins INTEGER := GREATEST(5, COALESCE(p_hold_minutes, 10));
  v_cancelled_count INTEGER := 0;
  v_deleted_drafts INTEGER := 0;
BEGIN
  -- 1. Cancel expired prepaid bookings (those that reached payment & have a short_ref/booking_id)
  UPDATE public.bookings
  SET status = 'cancelled',
      booking_metadata = COALESCE(booking_metadata, '{}'::jsonb) || jsonb_build_object(
        'cancellation_reason', 'Tamat Tempoh Pembayaran (Auto-Expired)',
        'cancelled_at', NOW()
      )
  WHERE status = 'holding'
    AND LOWER(COALESCE(booking_metadata->>'payment_status', 'pending')) <> 'paid'
    AND (
      NULLIF(TRIM(COALESCE(booking_metadata->>'short_ref', '')), '') IS NOT NULL
      OR NULLIF(TRIM(COALESCE(booking_metadata->>'booking_id', '')), '') IS NOT NULL
    )
    AND (
      (
        NULLIF(TRIM(COALESCE(booking_metadata->>'payment_expires_at', '')), '') IS NOT NULL
        AND (booking_metadata->>'payment_expires_at')::timestamptz < NOW()
      )
      OR (
        NULLIF(TRIM(COALESCE(booking_metadata->>'payment_expires_at', '')), '') IS NULL
        AND created_at < (NOW() - make_interval(mins => v_hold_mins))
      )
    );
  GET DIAGNOSTICS v_cancelled_count = ROW_COUNT;

  -- 2. Clean up abandoned Step 1 browsing holds (never reached payment, no short_ref)
  DELETE FROM public.bookings
  WHERE status = 'holding'
    AND NULLIF(TRIM(COALESCE(booking_metadata->>'short_ref', '')), '') IS NULL
    AND NULLIF(TRIM(COALESCE(booking_metadata->>'booking_id', '')), '') IS NULL
    AND created_at < (NOW() - make_interval(mins => v_hold_mins));
  GET DIAGNOSTICS v_deleted_drafts = ROW_COUNT;

  RETURN jsonb_build_object(
    'ok', true,
    'hold_minutes', v_hold_mins,
    'expired_prepaid_bookings', v_cancelled_count,
    'cleaned_browsing_holds', v_deleted_drafts
  );
END;
$$;

REVOKE ALL ON FUNCTION public.expire_unpaid_booking_holds(INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.expire_unpaid_booking_holds(INTEGER) TO authenticated, service_role;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule('ngam_expire_unpaid_booking_holds')
    WHERE EXISTS (
      SELECT 1 FROM cron.job WHERE jobname = 'ngam_expire_unpaid_booking_holds'
    );

    PERFORM cron.schedule(
      'ngam_expire_unpaid_booking_holds',
      '*/5 * * * *',
      'SELECT public.expire_unpaid_booking_holds(10);'
    );
  END IF;
EXCEPTION
  WHEN OTHERS THEN
    NULL;
END $$;
-- <<< END: Ngam/supabase/migrations/20261202_expire_unpaid_booking_holds.sql >>>



-- >>> START: Ngam/supabase/migrations/20261202_feed_interactions_per_user.sql <<<
-- ==============================================================================
-- FEED & MUSIC: PER-USER DEDUPLICATED LIKES, SAVES & SHARES FOR FEED POSTS
-- Tarikh : 2026-12-02
-- Fail   : 20261202_feed_interactions_per_user.sql
-- ==============================================================================
-- Membaiki pepijat kiraan Like, Simpan & Kongsi yang berganda apabila akaun sama
-- dibuka di peranti berbeza (telefon + laptop):
--  1. Tambah lajur `saves_count` pada `public.feed_posts`.
--  2. Bina jadual `feed_post_likes` & `feed_post_saves` dengan kekangan
--     PRIMARY KEY (post_id, user_id) supaya 1 akaun = maksimum 1 like & 1 simpan
--     merentas semua peranti.
--  3. Kemas kini RPC `toggle_feed_post_like`, tambah `toggle_feed_post_save` dan
--     `increment_feed_post_shares` untuk simpan & segerak kiraan tepat di server.
-- ==============================================================================

-- 1. Pastikan lajur saves_count & shares_count wujud pada feed_posts
ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS saves_count INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS shares_count INTEGER NOT NULL DEFAULT 0;

-- 2. Jadual per-user likes
CREATE TABLE IF NOT EXISTS public.feed_post_likes (
  post_id    UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  PRIMARY KEY (post_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_feed_post_likes_user ON public.feed_post_likes (user_id);

ALTER TABLE public.feed_post_likes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users manage own feed post likes" ON public.feed_post_likes;
CREATE POLICY "Users manage own feed post likes"
  ON public.feed_post_likes FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- 3. Jadual per-user saves
CREATE TABLE IF NOT EXISTS public.feed_post_saves (
  post_id    UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  PRIMARY KEY (post_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_feed_post_saves_user ON public.feed_post_saves (user_id);

ALTER TABLE public.feed_post_saves ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users manage own feed post saves" ON public.feed_post_saves;
CREATE POLICY "Users manage own feed post saves"
  ON public.feed_post_saves FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

GRANT SELECT, INSERT, DELETE ON public.feed_post_likes TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.feed_post_saves TO authenticated;

-- 4. RPC: Deduplicated per-user Like toggle
DROP FUNCTION IF EXISTS public.toggle_feed_post_like(uuid, boolean);
DROP FUNCTION IF EXISTS public.toggle_feed_post_like(UUID, BOOLEAN);
CREATE OR REPLACE FUNCTION public.toggle_feed_post_like(
  p_post_id   UUID,
  p_increment BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid   UUID := auth.uid();
  v_count INTEGER;
BEGIN
  IF v_uid IS NOT NULL THEN
    IF p_increment THEN
      INSERT INTO public.feed_post_likes (post_id, user_id)
      VALUES (p_post_id, v_uid)
      ON CONFLICT (post_id, user_id) DO NOTHING;
    ELSE
      DELETE FROM public.feed_post_likes
      WHERE post_id = p_post_id AND user_id = v_uid;
    END IF;

    SELECT COUNT(*)::int INTO v_count
    FROM public.feed_post_likes
    WHERE post_id = p_post_id;

    UPDATE public.feed_posts
    SET likes_count = v_count
    WHERE id = p_post_id;

    RETURN jsonb_build_object('liked', p_increment, 'likes_count', v_count);
  ELSE
    UPDATE public.feed_posts
    SET likes_count = GREATEST(0, COALESCE(likes_count, 0) + CASE WHEN p_increment THEN 1 ELSE -1 END)
    WHERE id = p_post_id
    RETURNING likes_count INTO v_count;

    RETURN jsonb_build_object('liked', p_increment, 'likes_count', COALESCE(v_count, 0));
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.toggle_feed_post_like(uuid, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.toggle_feed_post_like(uuid, boolean) TO anon, authenticated;

-- 5. RPC: Deduplicated per-user Save toggle
DROP FUNCTION IF EXISTS public.toggle_feed_post_save(uuid, boolean);
CREATE OR REPLACE FUNCTION public.toggle_feed_post_save(
  p_post_id UUID,
  p_save    BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid   UUID := auth.uid();
  v_count INTEGER;
BEGIN
  IF v_uid IS NOT NULL THEN
    IF p_save THEN
      INSERT INTO public.feed_post_saves (post_id, user_id)
      VALUES (p_post_id, v_uid)
      ON CONFLICT (post_id, user_id) DO NOTHING;
    ELSE
      DELETE FROM public.feed_post_saves
      WHERE post_id = p_post_id AND user_id = v_uid;
    END IF;

    SELECT COUNT(*)::int INTO v_count
    FROM public.feed_post_saves
    WHERE post_id = p_post_id;

    UPDATE public.feed_posts
    SET saves_count = v_count
    WHERE id = p_post_id;

    RETURN jsonb_build_object('saved', p_save, 'saves_count', v_count);
  ELSE
    UPDATE public.feed_posts
    SET saves_count = GREATEST(0, COALESCE(saves_count, 0) + CASE WHEN p_save THEN 1 ELSE -1 END)
    WHERE id = p_post_id
    RETURNING saves_count INTO v_count;

    RETURN jsonb_build_object('saved', p_save, 'saves_count', COALESCE(v_count, 0));
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.toggle_feed_post_save(uuid, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.toggle_feed_post_save(uuid, boolean) TO anon, authenticated;

-- 6. RPC: Persist Share count increment
DROP FUNCTION IF EXISTS public.increment_feed_post_shares(uuid);
CREATE OR REPLACE FUNCTION public.increment_feed_post_shares(
  p_post_id UUID
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count INTEGER;
BEGIN
  UPDATE public.feed_posts
  SET shares_count = COALESCE(shares_count, 0) + 1
  WHERE id = p_post_id
  RETURNING shares_count INTO v_count;

  RETURN COALESCE(v_count, 0);
END;
$$;

REVOKE ALL ON FUNCTION public.increment_feed_post_shares(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.increment_feed_post_shares(uuid) TO anon, authenticated;
-- <<< END: Ngam/supabase/migrations/20261202_feed_interactions_per_user.sql >>>



-- >>> START: Ngam/supabase/migrations/20261202_feed_music_clip_trim.sql <<<
-- ==============================================================================
-- FEED & MUSIC: ADD CLIP START & DURATION TRIM COLUMNS FOR FEED MUSIC
-- Tarikh : 2026-12-02
-- Fail   : 20261202_feed_music_clip_trim.sql
-- ==============================================================================
-- Membolehkan admin & peniaga memilih bahagian lagu (start second + duration)
-- supaya lagu sama boleh digunakan pada bahagian & tempoh berbeza seperti TikTok.
-- ==============================================================================

ALTER TABLE public.feed_music_tracks
  ADD COLUMN IF NOT EXISTS clip_start_seconds INTEGER NOT NULL DEFAULT 0;

ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS music_start_seconds    INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS music_duration_seconds INTEGER;
-- <<< END: Ngam/supabase/migrations/20261202_feed_music_clip_trim.sql >>>



-- >>> START: Ngam/supabase/migrations/20261202_feed_short_code_and_reports.sql <<<
-- ==============================================================================
-- FEED & MUSIC: TIKTOK-STYLE SHORT VIDEO LINKS, MUSIC TRIM & POST REPORTS
-- Tarikh : 2026-12-02
-- Fail   : 20261202_feed_short_code_and_reports.sql
-- ==============================================================================
-- 1. Menambah kod pendek unik (`short_code`, cth: 7kP9mX2a) pada `feed_posts`
--    supaya pautan kongsi menjadi pendek & kemas seperti TikTok:
--    https://ngam.dev/v/7kP9mX2a (bukan UUID 36 aksara).
-- 2. Menjana automatik `short_code` untuk semua siaran baharu & sedia ada.
-- 3. Menambah lajur sokongan trim muzik & bisu audio asal video.
-- 4. Membina jadual `feed_post_reports` supaya butang Laporkan berfungsi penuh.
-- ==============================================================================

-- 1. Short code + music clip columns on feed_posts
ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS short_code             TEXT,
  ADD COLUMN IF NOT EXISTS music_start_seconds    INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS music_duration_seconds INTEGER,
  ADD COLUMN IF NOT EXISTS music_mute_original    BOOLEAN NOT NULL DEFAULT false;

ALTER TABLE public.feed_music_tracks
  ADD COLUMN IF NOT EXISTS clip_start_seconds INTEGER NOT NULL DEFAULT 0;

-- 2. Helper function to generate clean 8-char alphanumeric TikTok-like short codes
--    (omits confusing characters: 0, O, I, l)
CREATE OR REPLACE FUNCTION public.generate_feed_short_code(p_len INTEGER DEFAULT 8)
RETURNS TEXT
LANGUAGE plpgsql
VOLATILE
AS $$
DECLARE
  v_chars CONSTANT TEXT := '23456789abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ';
  v_code  TEXT := '';
  v_idx   INTEGER;
  v_tries INTEGER := 0;
BEGIN
  LOOP
    v_code := '';
    FOR i IN 1..p_len LOOP
      v_idx := 1 + floor(random() * length(v_chars))::int;
      v_code := v_code || substr(v_chars, v_idx, 1);
    END LOOP;

    IF NOT EXISTS (SELECT 1 FROM public.feed_posts WHERE short_code = v_code) THEN
      RETURN v_code;
    END IF;

    v_tries := v_tries + 1;
    IF v_tries > 20 THEN
      p_len := p_len + 1;
    END IF;
  END LOOP;
END;
$$;

-- Trigger to auto-assign short_code on INSERT if empty
CREATE OR REPLACE FUNCTION public.set_feed_post_short_code()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.short_code IS NULL OR btrim(NEW.short_code) = '' THEN
    NEW.short_code := public.generate_feed_short_code(8);
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_feed_posts_short_code ON public.feed_posts;
CREATE TRIGGER trg_feed_posts_short_code
  BEFORE INSERT ON public.feed_posts
  FOR EACH ROW
  EXECUTE FUNCTION public.set_feed_post_short_code();

-- Backfill short_code for all existing feed_posts
UPDATE public.feed_posts
SET short_code = public.generate_feed_short_code(8)
WHERE short_code IS NULL OR btrim(short_code) = '';

CREATE UNIQUE INDEX IF NOT EXISTS uq_feed_posts_short_code
  ON public.feed_posts (short_code)
  WHERE short_code IS NOT NULL;

-- 3. Feed Post Reports table (real persistence for Share Sheet -> Report)
CREATE TABLE IF NOT EXISTS public.feed_post_reports (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id     UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  reporter_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  reason      TEXT NOT NULL,
  details     TEXT,
  status      TEXT NOT NULL DEFAULT 'open',
  created_at  TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_feed_post_reports_post ON public.feed_post_reports (post_id, created_at DESC);

ALTER TABLE public.feed_post_reports ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Anyone authenticated or anon can submit feed report" ON public.feed_post_reports;
CREATE POLICY "Anyone authenticated or anon can submit feed report"
  ON public.feed_post_reports FOR INSERT TO anon, authenticated
  WITH CHECK (true);

DROP POLICY IF EXISTS "Admins can view and manage feed reports" ON public.feed_post_reports;
CREATE POLICY "Admins can view and manage feed reports"
  ON public.feed_post_reports FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.id = auth.uid()
        AND LOWER(COALESCE(u.role, '')) IN ('admin', 'super_admin', 'superadmin')
    )
  );

GRANT INSERT ON public.feed_post_reports TO anon, authenticated;
GRANT SELECT, UPDATE, DELETE ON public.feed_post_reports TO authenticated;
-- <<< END: Ngam/supabase/migrations/20261202_feed_short_code_and_reports.sql >>>



-- >>> START: Ngam/supabase/migrations/20261202_fix_booking_overlap_court_id.sql <<<
-- ==============================================================================
-- HOTFIX: COURT BOOKING OVERLAP GUARD & NON-UUID STAFF_ID SAFE CAST
-- Tarikh : 2026-12-02
-- Fail   : 20261202_fix_booking_overlap_court_id.sql
-- ==============================================================================
-- Punca ralat:
--   Trigger `prevent_booking_overlap()` menjalankan `NULLIF(booking_metadata->>'staff_id', '')::uuid`.
--   Apabila tempahan gelanggang (Futsal/Badminton/Sukan) menghantar ID gelanggang bukan-UUID
--   (cth. `court_1764...`), Postgres melempar ralat `22P02: invalid input syntax for type uuid`
--   dan menyekat semua tempahan gelanggang.
--
-- Pembaikan:
--   1. Tambah `court_id` & `court_name` ke dalam RPC `get_booked_slots`.
--   2. Guna perbandingan teks selamat (tanpa paksaan `::uuid`) dalam `prevent_booking_overlap()`
--      serta asingkan semakan pertindihan mengikut gelanggang (`court_id` / `court_name`)
--      supaya Court 1 dan Court 2 pada masa yang sama tidak saling menyekat.
-- ==============================================================================

-- 1. Kemas kini RPC get_booked_slots untuk memulangkan court_id & court_name
CREATE OR REPLACE FUNCTION public.get_booked_slots(p_business_id uuid)
RETURNS TABLE (
  id               uuid,
  booking_date     date,
  booking_time     varchar,
  staff_id         uuid,
  status           varchar,
  created_at       timestamptz,
  booking_metadata jsonb
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    b.id,
    b.booking_date,
    b.booking_time::varchar,
    b.staff_id,
    b.status::varchar,
    b.created_at,
    jsonb_build_object(
      'provider_name',            b.booking_metadata->>'provider_name',
      'court_id',                 b.booking_metadata->>'court_id',
      'court_name',               b.booking_metadata->>'court_name',
      'staff_id',                 b.booking_metadata->>'staff_id',
      'estimated_duration_mins',  b.booking_metadata->'estimated_duration_mins',
      'duration_hours',           b.booking_metadata->'duration_hours',
      'nights_count',             b.booking_metadata->'nights_count',
      'check_out_date',           b.booking_metadata->>'check_out_date'
    )
  FROM public.bookings b
  WHERE b.business_id = p_business_id
    AND b.booking_date >= CURRENT_DATE
    AND b.status NOT IN ('cancelled', 'rejected', 'declined', 'no_show')
    AND NOT (b.status = 'holding' AND b.created_at < now() - interval '10 minutes');
$$;

REVOKE ALL ON FUNCTION public.get_booked_slots(uuid) FROM public;
GRANT EXECUTE ON FUNCTION public.get_booked_slots(uuid) TO anon, authenticated;

-- 2. Kemas kini trigger prevent_booking_overlap agar selamat untuk gelanggang & bukan-UUID
CREATE OR REPLACE FUNCTION public.prevent_booking_overlap()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid         uuid := auth.uid();
  v_resource_id text;
  v_start       integer;
  v_end         integer;
  v_conflicts   integer;
  v_has_staff   boolean;
  v_is_court    boolean;
BEGIN
  -- Only guard active bookings.
  IF NEW.status NOT IN ('holding', 'pending', 'confirmed', 'in_progress') THEN
    RETURN NEW;
  END IF;

  -- Skip: service role / merchant-created (walk-ins, manual) bookings.
  IF v_uid IS NULL THEN RETURN NEW; END IF;
  IF NOT (
    NEW.customer_id = v_uid
    OR (NEW.booking_metadata->>'customer_auth_id') = v_uid::text
  ) THEN
    RETURN NEW;
  END IF;

  -- Skip: overnight stays (date-range based, handled by the app).
  IF NEW.booking_metadata ? 'nights_count' OR NEW.booking_metadata ? 'check_out_date' THEN
    RETURN NEW;
  END IF;

  v_start := public.booking_start_minutes(NEW.booking_time);
  IF v_start IS NULL THEN RETURN NEW; END IF;
  v_end := v_start + public.booking_duration_minutes(NEW.booking_metadata);

  -- Safe text resource key: court_id > staff_id (UUID or metadata text) > lower(court_name)
  v_is_court := (NEW.booking_metadata ? 'court_id') OR (NEW.booking_metadata ? 'court_name');
  v_resource_id := NULLIF(TRIM(COALESCE(
    NEW.booking_metadata->>'court_id',
    NEW.staff_id::text,
    NEW.booking_metadata->>'staff_id',
    CASE WHEN v_is_court THEN LOWER(COALESCE(NEW.booking_metadata->>'court_name', '')) ELSE NULL END
  )), '');

  IF v_resource_id IS NULL THEN
    -- "Any staff": only enforce when the business has no registered staff (single resource).
    SELECT EXISTS (
      SELECT 1 FROM public.team_members tm
      WHERE tm.business_id = NEW.business_id AND tm.status = 'active'
    ) INTO v_has_staff;
    IF v_has_staff THEN RETURN NEW; END IF;
  END IF;

  SELECT count(*) INTO v_conflicts
  FROM public.bookings b
  WHERE b.business_id = NEW.business_id
    AND b.booking_date = NEW.booking_date
    AND b.id <> NEW.id
    AND b.status IN ('holding', 'pending', 'confirmed', 'in_progress')
    AND NOT (b.status = 'holding' AND b.created_at < now() - interval '10 minutes')
    AND NOT (b.booking_metadata ? 'nights_count')
    AND (
      v_resource_id IS NULL
      OR NULLIF(TRIM(COALESCE(
          b.booking_metadata->>'court_id',
          b.staff_id::text,
          b.booking_metadata->>'staff_id',
          CASE
            WHEN (b.booking_metadata ? 'court_id') OR (b.booking_metadata ? 'court_name')
            THEN LOWER(COALESCE(b.booking_metadata->>'court_name', ''))
            ELSE NULL
          END
        )), '') = v_resource_id
    )
    AND public.booking_start_minutes(b.booking_time) IS NOT NULL
    AND public.booking_start_minutes(b.booking_time) < v_end
    AND public.booking_start_minutes(b.booking_time)
        + public.booking_duration_minutes(b.booking_metadata) > v_start;

  IF v_conflicts > 0 THEN
    RAISE EXCEPTION 'SLOT_ALREADY_BOOKED: this time slot (and staff/court) is already taken'
      USING ERRCODE = '23505';
  END IF;

  RETURN NEW;
END;
$$;
-- <<< END: Ngam/supabase/migrations/20261202_fix_booking_overlap_court_id.sql >>>



-- >>> START: Ngam/supabase/migrations/20261202_fix_orders_source_delivery_constraint.sql <<<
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
-- <<< END: Ngam/supabase/migrations/20261202_fix_orders_source_delivery_constraint.sql >>>



-- >>> START: Ngam/supabase/migrations/20261202_unpaid_order_1h_stock_hold.sql <<<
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
-- <<< END: Ngam/supabase/migrations/20261202_unpaid_order_1h_stock_hold.sql >>>



-- >>> START: Ngam/supabase/migrations/20261202_user_personalization_profiles.sql <<<
-- ==============================================================================
-- USER & AUTH: USER PERSONALIZATION PROFILES TABLE & RLS SYNC
-- Tarikh : 2026-12-02
-- Fail   : 20261202_user_personalization_profiles.sql
-- ==============================================================================

-- 1. Jadual profil minat pengguna untuk sync susunan Home merentas peranti
CREATE TABLE IF NOT EXISTS public.user_personalization_profiles (
  user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  category_scores JSONB NOT NULL DEFAULT '{}'::jsonb,
  shop_scores JSONB NOT NULL DEFAULT '{}'::jsonb,
  item_type_scores JSONB NOT NULL DEFAULT '{}'::jsonb,
  recent_products JSONB NOT NULL DEFAULT '{}'::jsonb,
  last_decay_ms BIGINT NOT NULL DEFAULT 0,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 2. GRANT asas untuk role authenticated (elak ralat 42501 permission denied)
GRANT USAGE ON SCHEMA public TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.user_personalization_profiles TO authenticated;

-- 3. Aktifkan RLS & polisi ketat (pengguna hanya boleh baca/ubah profil sendiri)
ALTER TABLE public.user_personalization_profiles ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "user_personalization_select_own" ON public.user_personalization_profiles;
DROP POLICY IF EXISTS "user_personalization_insert_own" ON public.user_personalization_profiles;
DROP POLICY IF EXISTS "user_personalization_update_own" ON public.user_personalization_profiles;
DROP POLICY IF EXISTS "user_personalization_delete_own" ON public.user_personalization_profiles;

DROP POLICY IF EXISTS "user_personalization_select_own" ON public.user_personalization_profiles;
CREATE POLICY "user_personalization_select_own"
  ON public.user_personalization_profiles
  FOR SELECT
  TO authenticated
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "user_personalization_insert_own" ON public.user_personalization_profiles;
CREATE POLICY "user_personalization_insert_own"
  ON public.user_personalization_profiles
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "user_personalization_update_own" ON public.user_personalization_profiles;
CREATE POLICY "user_personalization_update_own"
  ON public.user_personalization_profiles
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "user_personalization_delete_own" ON public.user_personalization_profiles;
CREATE POLICY "user_personalization_delete_own"
  ON public.user_personalization_profiles
  FOR DELETE
  TO authenticated
  USING (auth.uid() = user_id);

-- 4. Trigger kemas kini updated_at automatik
CREATE OR REPLACE FUNCTION public.touch_user_personalization_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_touch_user_personalization_updated_at
  ON public.user_personalization_profiles;

CREATE TRIGGER trg_touch_user_personalization_updated_at
  BEFORE UPDATE ON public.user_personalization_profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.touch_user_personalization_updated_at();

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261202_user_personalization_profiles.sql >>>



-- >>> START: Ngam/supabase/migrations/20261203_auto_promote_paid_holding_bookings.sql <<<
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
-- <<< END: Ngam/supabase/migrations/20261203_auto_promote_paid_holding_bookings.sql >>>

