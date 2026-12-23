-- ==============================================================================
-- HOTFIX: SYNC PROD & STAGING PARITY, BUGFIXES, GRANTS & SECURITY HARDENING
-- Tarikh : 2026-12-23
-- Fail   : 20261223_sync_prod_staging_parity_and_fixes.sql
-- ==============================================================================
-- Tujuan:
--   Menyamakan 100% struktur, fungsi, trigger, RLS, indeks, Realtime, Cron &
--   kebenaran (GRANT) antara Ngam (Production) dan Ngam Staging mengikut versi
--   terbaik sambil membaiki semua pepijat kritikal & lubang keselamatan:
--   1. Tambah jadual hilang di Production (`reviews`, `user_addresses`, `transactions`)
--      serta lajur hilang (`businesses.*`, `loyalty_programs.stamps_required/reward_description`,
--      `order_items.pack_qty`, `orders.fulfillment_type/return_received_*`, `users.fcm_token`)
--      dan lajur hilang di Staging (`feed_post_reports.*`, `user_roles.id`).
--   2. Kemas kini view `admin_tenant_view` & `products` dengan `security_invoker = true`
--      (hapus ralat Security Advisor `security_definer_view`).
--   3. Baiki pepijat kritikal fungsi:
--      - `confirm_return_and_restock`: baiki `b.owner_id` -> `b.owner_user_id` &
--        `business_staff` -> `is_business_owner_or_staff` (sekat pelanggan restock sendiri).
--      - `get_ready_business_ids`: ganti versi rosak (`public.services`) dengan versi SQL
--        kalis-null `jsonb_typeof(...) = 'array'`.
--      - `fn_link_staff_by_code`: gabungkan semakan keselamatan `auth.uid() = p_user_id`
--        dengan penolakan staf `inactive` & peranan `tenant_admin`.
--      - `process_verified_chip_webhook`: kekalkan pengiraan komisen/yuran gerbang konsisten
--        untuk tempahan & pesanan, metadata `verified_by_webhook`, `payment_ref`, `paid_at`.
--      - `_deduct_order_stock_impl`, `_restore_order_stock_impl`, `fn_orders_auto_stock_sync`:
--        sokongan penuh `pack_qty` & sekat auto-restock selepas penghantaran/refund.
--      - `trg_fn_bookings_assign_share_token`: eksplisit `extensions.gen_random_bytes(12)`.
--      - Buang trigger duplikat (`trg_feed_comment_counter`, `trg_protect_business_settings`,
--        `trg_protect_user_sensitive_data`) & gabung kawalan status `suspended` ke
--        `guard_business_financial_columns`.
--   4. Hapus SEMUA amaran `function_search_path_mutable` & kunci `EXECUTE` pada fungsi
--      trigger / dalaman `SECURITY DEFINER` daripada `PUBLIC` / `anon`.
--   5. Baiki lubang keselamatan RLS (elak self-escalation `super_admin` & infinite recursion
--      pada `user_roles`, sekat spam `notifications` & `feed_comments` anon, pisahkan
--      polisi `anon` vs `authenticated`, baiki polisi `storage.objects`).
--   6. Baiki GRANT jadual/urutan/skema untuk `anon`, `authenticated`, dan `service_role`
--      pada kedua-dua projek (sebelum ini 30+ jadual di Staging & jadual payroll/cash_drawer/
--      products di Prod tiada GRANT `authenticated`/`service_role`).
--   7. Samakan `supabase_realtime` & jadual `pg_cron` (`generate-monthly-invoices`).
-- ==============================================================================

BEGIN;

-- ==============================================================================
-- 1. TABLES & COLUMNS PARITY
-- ==============================================================================

-- 1A. Tables missing in Production (present in Staging & actively used by Ngam app)
CREATE TABLE IF NOT EXISTS public.reviews (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  user_id UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  rating INTEGER NOT NULL CHECK (rating >= 1 AND rating <= 5),
  comment TEXT NULL DEFAULT ''::text,
  images JSONB NULL DEFAULT '[]'::jsonb,
  image_urls JSONB NULL DEFAULT '[]'::jsonb,
  service_name TEXT NULL DEFAULT ''::text,
  variant_name TEXT NULL DEFAULT ''::text,
  reviewer_name TEXT NULL DEFAULT ''::text,
  reviewer_avatar TEXT NULL DEFAULT ''::text,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.transactions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  customer_id UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  amount NUMERIC NOT NULL CHECK (amount >= 0),
  currency TEXT NOT NULL DEFAULT 'MYR'::text,
  platform_fee_percent NUMERIC NOT NULL DEFAULT 2.0,
  platform_fee_amount NUMERIC NOT NULL CHECK (platform_fee_amount >= 0),
  status TEXT NOT NULL DEFAULT 'completed'::text CHECK (status IN ('pending', 'completed', 'refunded', 'failed')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.user_addresses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  label TEXT NULL DEFAULT 'Rumah'::text,
  recipient_name TEXT NULL DEFAULT ''::text,
  phone TEXT NULL DEFAULT ''::text,
  address_line TEXT NULL DEFAULT ''::text,
  postcode TEXT NULL DEFAULT ''::text,
  city TEXT NULL DEFAULT ''::text,
  state TEXT NULL DEFAULT ''::text,
  is_default BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.reviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.transactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_addresses ENABLE ROW LEVEL SECURITY;

-- 1B. Missing columns on existing tables (Prod & Staging union)
ALTER TABLE public.businesses
  ADD COLUMN IF NOT EXISTS address TEXT NULL,
  ADD COLUMN IF NOT EXISTS is_open BOOLEAN NOT NULL DEFAULT TRUE,
  ADD COLUMN IF NOT EXISTS rating NUMERIC(3, 2) NOT NULL DEFAULT 0.00,
  ADD COLUMN IF NOT EXISTS total_reviews INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS trading_name TEXT NULL;

ALTER TABLE public.loyalty_programs
  ADD COLUMN IF NOT EXISTS reward_description TEXT NULL,
  ADD COLUMN IF NOT EXISTS stamps_required INTEGER NOT NULL DEFAULT 5;

ALTER TABLE public.order_items
  ADD COLUMN IF NOT EXISTS pack_qty INTEGER NOT NULL DEFAULT 1;

ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS fulfillment_type TEXT NULL,
  ADD COLUMN IF NOT EXISTS return_received_at TIMESTAMPTZ NULL,
  ADD COLUMN IF NOT EXISTS return_received_by UUID NULL;

ALTER TABLE public.users
  ADD COLUMN IF NOT EXISTS fcm_token TEXT NULL;

ALTER TABLE public.feed_post_reports
  ADD COLUMN IF NOT EXISTS business_id UUID NULL,
  ADD COLUMN IF NOT EXISTS report_type TEXT NOT NULL DEFAULT 'report'::text,
  ADD COLUMN IF NOT EXISTS post_caption TEXT NULL,
  ADD COLUMN IF NOT EXISTS post_media_url TEXT NULL,
  ADD COLUMN IF NOT EXISTS admin_note TEXT NULL,
  ADD COLUMN IF NOT EXISTS resolved_by UUID NULL,
  ADD COLUMN IF NOT EXISTS resolved_at TIMESTAMPTZ NULL;

ALTER TABLE public.user_roles
  ADD COLUMN IF NOT EXISTS id UUID DEFAULT gen_random_uuid();

UPDATE public.user_roles SET id = gen_random_uuid() WHERE id IS NULL;

-- Standardize defaults on feed_comments
ALTER TABLE public.feed_comments
  ALTER COLUMN comment_text SET DEFAULT ''::text,
  ALTER COLUMN user_avatar SET DEFAULT ''::text;

-- ==============================================================================
-- 2. CONSTRAINTS & INDEXES PARITY
-- ==============================================================================

-- Bookings status check (include in_progress & disputed)
ALTER TABLE public.bookings DROP CONSTRAINT IF EXISTS bookings_status_check;
ALTER TABLE public.bookings
  ADD CONSTRAINT bookings_status_check CHECK (
    (status)::text = ANY (ARRAY[
      'holding'::character varying,
      'pending'::character varying,
      'confirmed'::character varying,
      'in_progress'::character varying,
      'completed'::character varying,
      'cancelled'::character varying,
      'disputed'::character varying
    ]::text[])
  );

-- customer_loyalty_cards.user_id FK -> ON DELETE CASCADE (clean account deletion)
ALTER TABLE public.customer_loyalty_cards DROP CONSTRAINT IF EXISTS customer_loyalty_cards_user_id_fkey;
ALTER TABLE public.customer_loyalty_cards
  ADD CONSTRAINT customer_loyalty_cards_user_id_fkey
  FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;

-- monthly_payrolls checks
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'monthly_payrolls_month_check' AND conrelid = 'public.monthly_payrolls'::regclass) THEN
    ALTER TABLE public.monthly_payrolls ADD CONSTRAINT monthly_payrolls_month_check CHECK (month >= 1 AND month <= 12);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'monthly_payrolls_status_check' AND conrelid = 'public.monthly_payrolls'::regclass) THEN
    ALTER TABLE public.monthly_payrolls ADD CONSTRAINT monthly_payrolls_status_check CHECK (status = ANY (ARRAY['draft'::text, 'approved'::text, 'paid'::text]));
  END IF;
END $$;

-- order_items pack_qty check
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'order_items_pack_qty_positive' AND conrelid = 'public.order_items'::regclass) THEN
    ALTER TABLE public.order_items ADD CONSTRAINT order_items_pack_qty_positive CHECK (pack_qty >= 1);
  END IF;
END $$;

-- queue_tickets status check
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'queue_tickets_status_check' AND conrelid = 'public.queue_tickets'::regclass) THEN
    ALTER TABLE public.queue_tickets ADD CONSTRAINT queue_tickets_status_check CHECK (
      status = ANY (ARRAY['waiting'::text, 'calling'::text, 'serving'::text, 'completed'::text, 'cancelled'::text, 'no_show'::text])
    );
  END IF;
END $$;

-- staff_payroll_settings unique constraint (required for payroll upsert onConflict)
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'uq_staff_payroll_setting' AND conrelid = 'public.staff_payroll_settings'::regclass) THEN
    ALTER TABLE public.staff_payroll_settings ADD CONSTRAINT uq_staff_payroll_setting UNIQUE (business_id, staff_id);
  END IF;
END $$;

-- user_roles & users role checks (superset supporting super_admin & admin)
ALTER TABLE public.user_roles DROP CONSTRAINT IF EXISTS user_roles_role_check;
ALTER TABLE public.user_roles
  ADD CONSTRAINT user_roles_role_check CHECK (
    role = ANY (ARRAY['super_admin'::text, 'admin'::text, 'tenant_admin'::text, 'staff'::text, 'customer'::text])
  );

ALTER TABLE public.users DROP CONSTRAINT IF EXISTS users_role_check;
ALTER TABLE public.users
  ADD CONSTRAINT users_role_check CHECK (
    (role)::text = ANY (ARRAY['super_admin'::character varying, 'admin'::character varying, 'customer'::character varying, 'business'::character varying]::text[])
  );

-- vouchers discount_value check (>= 0 to support free_item / free_shipping rewards)
ALTER TABLE public.vouchers DROP CONSTRAINT IF EXISTS vouchers_discount_value_check;
ALTER TABLE public.vouchers
  ADD CONSTRAINT vouchers_discount_value_check CHECK (discount_value >= (0)::numeric);

-- Indexes parity across Prod & Staging
CREATE INDEX IF NOT EXISTS idx_bookings_biz_date_status ON public.bookings (business_id, booking_date, status);
CREATE INDEX IF NOT EXISTS idx_bookings_customer_biz ON public.bookings (customer_id, business_id);
CREATE INDEX IF NOT EXISTS idx_businesses_status ON public.businesses (status);
CREATE INDEX IF NOT EXISTS idx_feed_comments_created_at ON public.feed_comments (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_feed_comments_post_id ON public.feed_comments (post_id);
CREATE INDEX IF NOT EXISTS idx_feed_post_reports_post_id ON public.feed_post_reports (post_id);
CREATE INDEX IF NOT EXISTS idx_feed_post_reports_status_created ON public.feed_post_reports (status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_monthly_payrolls_lookup ON public.monthly_payrolls (business_id, year, month, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_orders_customer_biz ON public.orders (customer_id, business_id);
CREATE INDEX IF NOT EXISTS idx_reviews_business_id ON public.reviews (business_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_reviews_user_id ON public.reviews (user_id);
CREATE INDEX IF NOT EXISTS idx_user_addresses_user_id ON public.user_addresses (user_id);

-- ==============================================================================
-- 3. VIEWS PARITY & SECURITY INVOKER (FIX security_definer_view ERROR)
-- ==============================================================================

CREATE OR REPLACE VIEW public.admin_tenant_view
WITH (security_invoker = true) AS
SELECT
  b.id,
  b.owner_user_id,
  b.business_name,
  b.business_industry,
  b.business_registration_number,
  b.sst_number,
  b.business_logo_url,
  b.business_cover_url,
  b.address_line,
  b.postcode,
  b.business_city,
  b.state,
  b.business_country,
  b.business_email,
  b.business_phone,
  b.business_website,
  b.business_subscription_tier,
  b.latitude,
  b.longitude,
  b.platform_fee_percent,
  b.status,
  b.created_at,
  b.business_handle,
  b.category_group,
  b.business_type,
  b.booking_mode,
  b.kyc_status,
  b.trading_name,
  b.address,
  b.is_open,
  b.rating,
  b.total_reviews,
  b.is_published,
  b.published_at
FROM public.businesses b
JOIN public.user_roles ur ON ur.user_id = auth.uid()
WHERE ur.role = 'super_admin'::text;

ALTER VIEW public.products SET (security_invoker = true);

-- ==============================================================================
-- 4. CORE HELPER FUNCTIONS (SECURITY DEFINER + FIXED search_path)
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.is_super_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles ur
    WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
  );
$$;

CREATE OR REPLACE FUNCTION public.check_is_super_admin(p_user_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles
    WHERE user_id = p_user_id AND role = 'super_admin'
  );
$$;

CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles
    WHERE user_id = auth.uid() AND role IN ('super_admin', 'admin')
  );
$$;

CREATE OR REPLACE FUNCTION public.has_role(role_name TEXT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles
    WHERE user_id = auth.uid() AND (role = role_name OR role = 'super_admin')
  );
$$;

CREATE OR REPLACE FUNCTION public.is_business_owner(p_business_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT p_business_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = p_business_id AND b.owner_user_id = auth.uid()
  );
$$;

CREATE OR REPLACE FUNCTION public.is_business_staff(p_business_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT p_business_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.team_members tm
    WHERE tm.business_id = p_business_id
      AND tm.user_id = auth.uid()
      AND tm.status = 'active'
  );
$$;

CREATE OR REPLACE FUNCTION public.is_business_owner_or_staff(p_business_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.is_super_admin()
    OR (
      p_business_id IS NOT NULL AND (
        EXISTS (
          SELECT 1 FROM public.businesses b
          WHERE b.id = p_business_id AND b.owner_user_id = auth.uid()
        )
        OR EXISTS (
          SELECT 1 FROM public.team_members tm
          WHERE tm.business_id = p_business_id
            AND tm.user_id = auth.uid()
            AND tm.status <> 'inactive'
        )
      )
    );
$$;

CREATE OR REPLACE FUNCTION public.is_business_manager(p_business_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.is_super_admin()
    OR (
      p_business_id IS NOT NULL AND (
        EXISTS (
          SELECT 1 FROM public.businesses b
          WHERE b.id = p_business_id AND b.owner_user_id = auth.uid()
        )
        OR EXISTS (
          SELECT 1 FROM public.team_members tm
          WHERE tm.business_id = p_business_id
            AND tm.user_id = auth.uid()
            AND tm.status = 'active'
            AND tm.role IN ('tenant_admin', 'manager')
        )
      )
    );
$$;

CREATE OR REPLACE FUNCTION public.is_business_owner_by_text(p_business_id_text TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF p_business_id_text IS NULL OR TRIM(p_business_id_text) = '' THEN
    RETURN FALSE;
  END IF;

  IF public.is_super_admin() THEN
    RETURN TRUE;
  END IF;

  RETURN EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id::text = TRIM(p_business_id_text) AND b.owner_user_id = auth.uid()
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.is_business_in_grace_period(p_business_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_created_at TIMESTAMPTZ;
BEGIN
  SELECT created_at INTO v_created_at FROM public.businesses WHERE id = p_business_id;
  IF v_created_at IS NULL THEN
    RETURN FALSE;
  END IF;
  RETURN NOW() < (v_created_at + INTERVAL '1 month');
END;
$$;

-- ==============================================================================
-- 5. BUSINESS LOGIC FUNCTIONS & BUGFIXES
-- ==============================================================================

-- 5A. Pack-aware stock deduction & restoration (best version with pack_qty)
CREATE OR REPLACE FUNCTION public._deduct_order_stock_impl(p_order_id UUID)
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

CREATE OR REPLACE FUNCTION public._restore_order_stock_impl(p_order_id UUID)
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

-- 5B. FIXED confirm_return_and_restock (fixes non-existent b.owner_id & business_staff + prevents customer self-restock)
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

  -- Strictly require merchant owner, active staff, or super_admin (NOT customer owner_user_id)
  IF v_order.business_id IS NOT NULL THEN
    v_is_authorized := public.is_business_owner_or_staff(v_order.business_id);
  ELSE
    v_is_authorized := public.is_super_admin();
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

  v_res := public._restore_order_stock_impl(p_order_id);

  UPDATE public.orders
  SET return_received_at = NOW(),
      return_received_by = v_uid
  WHERE id = p_order_id;

  RETURN v_res || jsonb_build_object('return_received_at', NOW());
END;
$$;

-- 5C. Auto-stock trigger (pack-aware, no auto-restock after shipment/refund)
CREATE OR REPLACE FUNCTION public.fn_orders_auto_stock_sync()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF LOWER(COALESCE(NEW.payment_status, '')) = 'paid'
     AND LOWER(COALESCE(NEW.status, '')) NOT IN ('cancelled', 'refunded')
     AND COALESCE(NEW.stock_deducted, FALSE) = FALSE THEN
    PERFORM public._deduct_order_stock_impl(NEW.id);
  END IF;

  IF LOWER(COALESCE(NEW.status, '')) = 'cancelled'
     AND LOWER(COALESCE(OLD.status, '')) IN ('pending', 'preparing', 'ready')
     AND LOWER(COALESCE(NEW.payment_status, '')) <> 'refunded'
     AND COALESCE(NEW.stock_deducted, FALSE) = TRUE
     AND COALESCE(NEW.stock_restored, FALSE) = FALSE THEN
    PERFORM public._restore_order_stock_impl(NEW.id);
  END IF;

  RETURN NEW;
END;
$$;

-- 5D. FIXED get_ready_business_ids (replaces broken PROD public.services query + null-safe jsonb_array_length)
CREATE OR REPLACE FUNCTION public.get_ready_business_ids()
RETURNS TABLE(business_id UUID)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT DISTINCT b.id AS business_id
  FROM public.businesses b
  WHERE b.status = 'active'
    AND (
      EXISTS (
        SELECT 1 FROM public.business_products bp
        WHERE bp.shop_id = b.id AND COALESCE(bp.is_active, TRUE) = TRUE
      )
      OR EXISTS (
        SELECT 1 FROM public.business_settings bs
        WHERE bs.business_id = b.id
          AND (
            (CASE WHEN jsonb_typeof(bs.operating_hours->'rooms') = 'array' THEN jsonb_array_length(bs.operating_hours->'rooms') ELSE 0 END) > 0
            OR (CASE WHEN jsonb_typeof(bs.operating_hours->'courts') = 'array' THEN jsonb_array_length(bs.operating_hours->'courts') ELSE 0 END) > 0
            OR (CASE WHEN jsonb_typeof(bs.operating_hours->'services') = 'array' THEN jsonb_array_length(bs.operating_hours->'services') ELSE 0 END) > 0
          )
      )
    );
$$;

-- 5E. HARDENED fn_link_staff_by_code (caller identity guard + inactive guard + tenant_admin role sync)
CREATE OR REPLACE FUNCTION public.fn_link_staff_by_code(
  p_staff_code TEXT,
  p_user_id UUID,
  p_user_email TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_member RECORD;
  v_biz RECORD;
  v_global_role TEXT;
BEGIN
  -- Security guard: prevent linking another user's ID from client context
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND current_user NOT IN ('postgres', 'supabase_admin') THEN
    IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_user_id THEN
      RETURN jsonb_build_object(
        'success', false,
        'message', 'Security error: caller user ID mismatch.'
      );
    END IF;
  END IF;

  SELECT * INTO v_member
  FROM public.team_members
  WHERE UPPER(TRIM(staff_code)) = UPPER(TRIM(p_staff_code))
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Staff code "' || COALESCE(p_staff_code, '') || '" was not found. Please verify with your store owner.'
    );
  END IF;

  IF v_member.status = 'inactive' THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'This staff account has been deactivated. Please contact your store manager.'
    );
  END IF;

  IF v_member.user_id IS NOT NULL AND v_member.user_id <> p_user_id THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'This staff code is already linked to another user account.'
    );
  END IF;

  SELECT * INTO v_biz
  FROM public.businesses
  WHERE id = v_member.business_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Associated business not found.'
    );
  END IF;

  UPDATE public.team_members
  SET
    user_id = p_user_id,
    email = COALESCE(NULLIF(TRIM(p_user_email), ''), email),
    status = 'active'
  WHERE id = v_member.id;

  v_global_role := CASE WHEN v_member.role = 'tenant_admin' THEN 'tenant_admin' ELSE 'staff' END;

  INSERT INTO public.user_roles (user_id, role)
  VALUES (p_user_id, v_global_role)
  ON CONFLICT (user_id) DO UPDATE
  SET role = EXCLUDED.role
  WHERE public.user_roles.role = 'customer';

  RETURN jsonb_build_object(
    'success', true,
    'message', 'Successfully linked to ' || v_biz.business_name || '!',
    'business_id', v_biz.id,
    'business_name', v_biz.business_name,
    'role', v_member.role,
    'staff_code', v_member.staff_code,
    'name', v_member.name
  );
END;
$$;

-- 5F. handle_staff_auth_signup (inactive-safe + tenant_admin role + fixed search_path)
CREATE OR REPLACE FUNCTION public.handle_staff_auth_signup()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_matched_role TEXT;
BEGIN
  UPDATE public.team_members
  SET user_id = NEW.id,
      status = 'active'
  WHERE LOWER(email) = LOWER(NEW.email)
    AND status <> 'inactive'
    AND (user_id IS NULL OR user_id = NEW.id);

  IF FOUND THEN
    SELECT CASE WHEN role = 'tenant_admin' THEN 'tenant_admin' ELSE 'staff' END
    INTO v_matched_role
    FROM public.team_members
    WHERE user_id = NEW.id
      AND status <> 'inactive'
    ORDER BY created_at DESC
    LIMIT 1;

    INSERT INTO public.user_roles (user_id, role)
    VALUES (NEW.id, COALESCE(v_matched_role, 'staff'))
    ON CONFLICT (user_id) DO UPDATE
    SET role = EXCLUDED.role
    WHERE public.user_roles.role = 'customer';
  END IF;

  RETURN NEW;
END;
$$;

-- 5G. Standardized join_store_membership returning UUID card ID
DROP FUNCTION IF EXISTS public.join_store_membership(UUID);
CREATE OR REPLACE FUNCTION public.join_store_membership(p_business_id UUID)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_existing_id UUID;
  v_program_id UUID;
  v_stamps_req INT := 5;
  v_name TEXT := 'Pelanggan Ngam';
  v_phone TEXT := '';
  v_new_id UUID;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT id INTO v_existing_id
  FROM public.customer_loyalty_cards
  WHERE business_id = p_business_id AND user_id = v_uid
  LIMIT 1;

  IF v_existing_id IS NOT NULL THEN
    RETURN v_existing_id;
  END IF;

  SELECT COALESCE(NULLIF(TRIM(user_name), ''), 'Pelanggan Ngam'),
         COALESCE(TRIM(user_phone), '')
  INTO v_name, v_phone
  FROM public.users
  WHERE id = v_uid;

  SELECT id, COALESCE(stamps_required, 5)
  INTO v_program_id, v_stamps_req
  FROM public.loyalty_programs
  WHERE business_id = p_business_id
  ORDER BY created_at ASC
  LIMIT 1;

  INSERT INTO public.customer_loyalty_cards (
    program_id, business_id, user_id, customer_name, customer_phone,
    current_stamps, total_stamps_required
  ) VALUES (
    v_program_id, p_business_id, v_uid, COALESCE(v_name, 'Pelanggan Ngam'), COALESCE(v_phone, ''),
    0, COALESCE(v_stamps_req, 5)
  )
  RETURNING id INTO v_new_id;

  RETURN v_new_id;
END;
$$;

-- 5H. Standardized trg_fn_bookings_assign_share_token (explicit extensions.gen_random_bytes)
CREATE OR REPLACE FUNCTION public.trg_fn_bookings_assign_share_token()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_meta JSONB;
  v_token TEXT;
BEGIN
  v_meta := COALESCE(NEW.booking_metadata, '{}'::jsonb);
  IF jsonb_typeof(v_meta) <> 'object' THEN
    v_meta := '{}'::jsonb;
  END IF;

  v_token := NULLIF(TRIM(COALESCE(v_meta->>'share_token', '')), '');
  IF v_token IS NULL THEN
    v_token := encode(extensions.gen_random_bytes(12), 'hex');
    NEW.booking_metadata := v_meta || jsonb_build_object('share_token', v_token);
  END IF;

  RETURN NEW;
END;
$$;

-- 5I. Standardized process_verified_chip_webhook (consistent booking & order fees, verified_by_webhook, payment_ref, paid_at)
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
    IF FOUND THEN
      v_is_booking := TRUE;
    END IF;
  ELSIF v_is_uuid THEN
    SELECT * INTO v_order
    FROM public.orders
    WHERE id = v_ref_uuid
    FOR UPDATE;
    IF FOUND THEN
      v_is_order := TRUE;
    ELSE
      SELECT * INTO v_booking
      FROM public.bookings
      WHERE id = v_ref_uuid
      FOR UPDATE;
      IF FOUND THEN
        v_is_booking := TRUE;
      END IF;
    END IF;
  END IF;

  -- BRANCH A: BOOKING SETTLEMENT
  IF v_is_booking THEN
    v_existing_meta := CASE
      WHEN v_booking.booking_metadata IS NOT NULL AND jsonb_typeof(v_booking.booking_metadata) = 'object'
      THEN v_booking.booking_metadata
      ELSE '{}'::jsonb
    END;

    IF COALESCE(v_existing_meta->>'payment_status', '') = 'paid' THEN
      RETURN jsonb_build_object(
        'success', true,
        'idempotent_skip', true,
        'type', 'booking',
        'target_type', 'booking',
        'id', v_booking.id,
        'booking_id', v_booking.id,
        'message', 'Booking already marked as paid'
      );
    END IF;

    v_expected_cents := ROUND(COALESCE(v_booking.total_price, 0) * 100)::bigint;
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
    v_gateway_cents := GREATEST(20, ROUND(p_paid_cents * 0.015)::bigint);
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
    SET booking_metadata = v_updated_meta
    WHERE id = v_booking.id;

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
      'Kredit tempahan servis bersih daripada CHIP (' || COALESCE(p_payment_method, 'online') || ')',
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
      'success', true,
      'idempotent_skip', false,
      'type', 'booking',
      'target_type', 'booking',
      'id', v_booking.id,
      'booking_id', v_booking.id,
      'payment_status', 'paid',
      'paid_cents', p_paid_cents,
      'merchant_net_cents', v_net_cents,
      'new_available_balance_cents', v_new_balance_cents
    );

  -- BRANCH B: ORDER SETTLEMENT
  ELSIF v_is_order THEN
    IF v_order.payment_status = 'paid' THEN
      RETURN jsonb_build_object(
        'success', true,
        'idempotent_skip', true,
        'type', 'order',
        'target_type', 'order',
        'id', v_order.id,
        'order_id', v_order.id,
        'message', 'Order already marked as paid: ' || p_reference_id
      );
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
      'success', true,
      'idempotent_skip', false,
      'type', 'order',
      'target_type', 'order',
      'id', v_order.id,
      'order_id', v_order.id,
      'payment_status', 'paid',
      'paid_cents', p_paid_cents,
      'merchant_net_cents', v_net_cents,
      'new_available_balance_cents', v_new_balance_cents
    );
  ELSE
    RAISE EXCEPTION 'Order or Booking not found for reference: %', p_reference_id;
  END IF;
END;
$$;

-- 5J. Consolidate guard_business_financial_columns (includes anti-unsuspend guard) & drop legacy duplicates
CREATE OR REPLACE FUNCTION public.guard_business_financial_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND current_user NOT IN ('postgres', 'supabase_admin')
     AND NOT public.is_super_admin() THEN
    IF NEW.platform_fee_percent IS DISTINCT FROM OLD.platform_fee_percent
       OR NEW.business_subscription_tier IS DISTINCT FROM OLD.business_subscription_tier THEN
      RAISE EXCEPTION 'Pelanggaran Keselamatan: Kadar komisen platform dan pelan langganan hanya boleh diubah oleh Super Admin.';
    END IF;
    IF OLD.status = 'suspended' AND NEW.status IS DISTINCT FROM OLD.status THEN
      RAISE EXCEPTION 'Akses ditolak: Kedai yang digantung hanya boleh diaktifkan semula oleh Super Admin.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

-- Drop redundant / duplicate triggers & functions
DROP TRIGGER IF EXISTS trg_feed_comment_counter ON public.feed_comments;
DROP FUNCTION IF EXISTS public.handle_feed_comment_counter();

DROP TRIGGER IF EXISTS trg_protect_business_settings ON public.businesses;
DROP FUNCTION IF EXISTS public.fn_prevent_business_fee_tamper();

DROP TRIGGER IF EXISTS trg_protect_user_sensitive_data ON public.users;
DROP FUNCTION IF EXISTS public.fn_prevent_user_balance_tamper();

-- ==============================================================================
-- 6. FIX ALL MUTABLE search_path WARNINGS & STANDARDIZE FUNCTION EXECUTE ACLs
-- ==============================================================================

DO $$
DECLARE
  r RECORD;
BEGIN
  -- Set search_path = public on every public function that does not have search_path configured
  FOR r IN
    SELECT p.oid::regprocedure AS sig
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prokind IN ('f', 'p')
      AND (
        p.proconfig IS NULL
        OR NOT EXISTS (
          SELECT 1 FROM unnest(p.proconfig) cfg WHERE cfg LIKE 'search_path=%'
        )
      )
  LOOP
    EXECUTE format('ALTER FUNCTION %s SET search_path = public', r.sig);
  END LOOP;

  -- Revoke PUBLIC/anon/authenticated EXECUTE from all trigger functions (triggers execute internally as owner)
  FOR r IN
    SELECT p.oid::regprocedure AS sig
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    JOIN pg_type t ON t.oid = p.prorettype
    WHERE n.nspname = 'public'
      AND p.prokind = 'f'
      AND t.typname = 'trigger'
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', r.sig);
  END LOOP;
END $$;

-- Server-only / internal functions (service_role ONLY)
DO $$
DECLARE
  sig TEXT;
BEGIN
  FOREACH sig IN ARRAY ARRAY[
    'public._deduct_order_stock_impl(uuid)',
    'public._restore_order_stock_impl(uuid)',
    'public._record_system_audit_log(uuid, text, text, text, text, text, jsonb)',
    'public.calculate_and_lock_order_for_chip(text, text)',
    'public.process_verified_chip_webhook(text, text, text, bigint, text, jsonb)',
    'public.ensure_user_in_public_users(uuid)',
    'public.generate_monthly_invoices(date)',
    'public.top_up_wallet(uuid, numeric)',
    'public.withdraw_wallet(uuid, numeric)'
  ] LOOP
    BEGIN
      EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', sig);
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', sig);
    EXCEPTION WHEN undefined_function THEN NULL;
    END;
  END LOOP;
END $$;

-- Authenticated-only RPCs & RLS helper functions (authenticated + service_role; NO anon/PUBLIC)
DO $$
DECLARE
  sig TEXT;
BEGIN
  FOREACH sig IN ARRAY ARRAY[
    'public._can_manage_order_stock(uuid, boolean)',
    'public.acknowledge_my_payslip(uuid)',
    'public.can_request_payout(uuid)',
    'public.check_is_super_admin(uuid)',
    'public.confirm_return_and_restock(uuid)',
    'public.deduct_order_stock(uuid)',
    'public.delete_feed_comment_cascade(uuid)',
    'public.escalate_dispute_case(uuid, text)',
    'public.expire_unpaid_booking_holds(integer)',
    'public.expire_unpaid_orders(integer)',
    'public.fn_link_staff_by_code(text, uuid, text)',
    'public.get_booking_checkin_secrets(uuid)',
    'public.get_db_health_metrics()',
    'public.get_or_create_business_conversation(uuid, text, uuid)',
    'public.has_role(text)',
    'public.is_active_staff_of(uuid, text[])',
    'public.is_admin()',
    'public.is_business_in_grace_period(uuid)',
    'public.is_business_manager(uuid)',
    'public.is_business_owner(uuid)',
    'public.is_business_owner_by_text(text)',
    'public.is_business_owner_or_staff(uuid)',
    'public.is_business_payroll_manager(uuid)',
    'public.is_business_staff(uuid)',
    'public.is_super_admin()',
    'public.join_store_membership(uuid)',
    'public.lookup_user_id_by_email(text)',
    'public.mark_business_conversation_read(uuid, text)',
    'public.merchant_open_conversation(uuid, uuid, text, uuid)',
    'public.open_dispute_case(text, uuid, uuid, text, uuid, text, text, numeric, jsonb, text)',
    'public.request_merchant_payout(uuid, bigint)',
    'public.resolve_dispute_case(uuid, text, numeric, text)',
    'public.respond_dispute_case(uuid, text, text, jsonb)',
    'public.restore_order_stock(uuid)',
    'public.toggle_feed_comment_like(uuid, integer, boolean)',
    'public.update_conversation_task_message(uuid, uuid, text, uuid)',
    'public.withdraw_dispute_case(uuid)'
  ] LOOP
    BEGIN
      EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', sig);
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', sig);
    EXCEPTION WHEN undefined_function THEN NULL;
    END;
  END LOOP;
END $$;

-- Publicly callable RPCs (anon + authenticated + service_role; NO PUBLIC)
DO $$
DECLARE
  sig TEXT;
BEGIN
  FOREACH sig IN ARRAY ARRAY[
    'public.booking_duration_minutes(jsonb)',
    'public.booking_start_minutes(text)',
    'public.generate_feed_short_code(integer)',
    'public.get_booked_slots(uuid)',
    'public.get_booking_ticket_by_token(text)',
    'public.get_public_user_profiles(uuid[])',
    'public.get_ready_business_ids()',
    'public.increment_feed_post_shares(uuid)',
    'public.increment_feed_post_views(uuid)',
    'public.lookup_account_by_phone(text)',
    'public.toggle_feed_post_like(uuid, boolean)',
    'public.toggle_feed_post_save(uuid, boolean)',
    'public.validate_voucher_discount(uuid, text, numeric, uuid, text)'
  ] LOOP
    BEGIN
      EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', sig);
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO anon, authenticated, service_role', sig);
    EXCEPTION WHEN undefined_function THEN NULL;
    END;
  END LOOP;
END $$;

-- ==============================================================================
-- 7. RLS POLICIES PARITY & SECURITY HARDENING (ZERO RECURSION, EXPLICIT WITH CHECK)
-- ==============================================================================

-- 7A. user_roles (fix Staging super_admin escalation & recursion; fix Prod USING(true) exposure)
DROP POLICY IF EXISTS "Allow authenticated read user_roles" ON public.user_roles;
DROP POLICY IF EXISTS "Super admins all access user_roles" ON public.user_roles;
DROP POLICY IF EXISTS "Super admins manage user_roles" ON public.user_roles;
DROP POLICY IF EXISTS "Users insert own role" ON public.user_roles;
DROP POLICY IF EXISTS "Users read own role" ON public.user_roles;

CREATE POLICY "Users read own role"
  ON public.user_roles FOR SELECT TO authenticated
  USING (((SELECT auth.uid()) = user_id) OR public.is_super_admin());

CREATE POLICY "Users insert own role"
  ON public.user_roles FOR INSERT TO authenticated
  WITH CHECK (((SELECT auth.uid()) = user_id) AND (role = ANY (ARRAY['customer'::text, 'tenant_admin'::text])));

CREATE POLICY "Super admins manage user_roles"
  ON public.user_roles FOR ALL TO authenticated
  USING (public.is_super_admin())
  WITH CHECK (public.is_super_admin());

-- 7B. users (explicit authenticated role + WITH CHECK on update)
DROP POLICY IF EXISTS "Users can delete their own profile" ON public.users;
DROP POLICY IF EXISTS "Users can insert their own profile" ON public.users;
DROP POLICY IF EXISTS "Users can update their own profile" ON public.users;

CREATE POLICY "Users can insert their own profile"
  ON public.users FOR INSERT TO authenticated
  WITH CHECK ((SELECT auth.uid()) = id);

CREATE POLICY "Users can update their own profile"
  ON public.users FOR UPDATE TO authenticated
  USING ((SELECT auth.uid()) = id)
  WITH CHECK ((SELECT auth.uid()) = id);

CREATE POLICY "Users can delete their own profile"
  ON public.users FOR DELETE TO authenticated
  USING (((SELECT auth.uid()) = id) OR public.is_super_admin());

-- 7C. businesses (split anon vs authenticated so anon never invokes SECURITY DEFINER helpers)
DROP POLICY IF EXISTS "Public can view active businesses" ON public.businesses;
DROP POLICY IF EXISTS "Anon can view active businesses" ON public.businesses;
DROP POLICY IF EXISTS "Authenticated can view active or own businesses" ON public.businesses;
DROP POLICY IF EXISTS "Owners manage own business" ON public.businesses;
DROP POLICY IF EXISTS "Super admins manage all businesses" ON public.businesses;

CREATE POLICY "Anon can view active businesses"
  ON public.businesses FOR SELECT TO anon
  USING (status <> 'suspended'::text);

CREATE POLICY "Authenticated can view active or own businesses"
  ON public.businesses FOR SELECT TO authenticated
  USING (
    (status <> 'suspended'::text)
    OR ((SELECT auth.uid()) = owner_user_id)
    OR public.is_business_staff(id)
    OR public.is_super_admin()
  );

CREATE POLICY "Owners manage own business"
  ON public.businesses FOR ALL TO authenticated
  USING (((SELECT auth.uid()) = owner_user_id) OR public.is_super_admin())
  WITH CHECK (((SELECT auth.uid()) = owner_user_id) OR public.is_super_admin());

-- 7D. business_products (split anon vs authenticated + clean manager helper)
DROP POLICY IF EXISTS "Anon can view active products" ON public.business_products;
DROP POLICY IF EXISTS "Products select policy" ON public.business_products;
DROP POLICY IF EXISTS "Products insert policy" ON public.business_products;
DROP POLICY IF EXISTS "Products update policy" ON public.business_products;
DROP POLICY IF EXISTS "Products delete policy" ON public.business_products;

CREATE POLICY "Anon can view active products"
  ON public.business_products FOR SELECT TO anon
  USING (is_active = TRUE);

CREATE POLICY "Products select policy"
  ON public.business_products FOR SELECT TO authenticated
  USING ((is_active = TRUE) OR public.is_business_owner_or_staff(shop_id));

CREATE POLICY "Products insert policy"
  ON public.business_products FOR INSERT TO authenticated
  WITH CHECK (public.is_business_manager(shop_id));

CREATE POLICY "Products update policy"
  ON public.business_products FOR UPDATE TO authenticated
  USING (public.is_business_manager(shop_id))
  WITH CHECK (public.is_business_manager(shop_id));

CREATE POLICY "Products delete policy"
  ON public.business_products FOR DELETE TO authenticated
  USING (public.is_business_manager(shop_id));

-- 7E. billing_invoices
DROP POLICY IF EXISTS "Invoices read and manage" ON public.billing_invoices;
DROP POLICY IF EXISTS "owners_read_own_invoices" ON public.billing_invoices;
DROP POLICY IF EXISTS "super_admins_all_invoices" ON public.billing_invoices;
DROP POLICY IF EXISTS "Invoices read policy" ON public.billing_invoices;
DROP POLICY IF EXISTS "Invoices admin write policy" ON public.billing_invoices;

CREATE POLICY "Invoices read policy"
  ON public.billing_invoices FOR SELECT TO authenticated
  USING (public.is_business_owner(business_id) OR public.is_super_admin());

CREATE POLICY "Invoices admin write policy"
  ON public.billing_invoices FOR ALL TO authenticated
  USING (public.is_super_admin())
  WITH CHECK (public.is_super_admin());

-- 7F. bookings (standardize business management policy)
DROP POLICY IF EXISTS "Business manage bookings" ON public.bookings;
DROP POLICY IF EXISTS "Business owners can view and manage their bookings" ON public.bookings;

CREATE POLICY "Business manage bookings"
  ON public.bookings FOR ALL TO authenticated
  USING (public.is_business_owner_or_staff(business_id))
  WITH CHECK (public.is_business_owner_or_staff(business_id));

-- 7G. business_announcements (owners + managers can write; owners + staff can read)
DROP POLICY IF EXISTS "Announcements read" ON public.business_announcements;
DROP POLICY IF EXISTS "Announcements write" ON public.business_announcements;

CREATE POLICY "Announcements read"
  ON public.business_announcements FOR SELECT TO authenticated
  USING (public.is_business_owner_or_staff(business_id));

CREATE POLICY "Announcements write"
  ON public.business_announcements FOR ALL TO authenticated
  USING (public.is_business_manager(business_id))
  WITH CHECK (public.is_business_manager(business_id));

-- 7H. business_compliance & business_settings & business_platform_transactions
DROP POLICY IF EXISTS "Compliance owner and admin access" ON public.business_compliance;
CREATE POLICY "Compliance owner and admin access"
  ON public.business_compliance FOR ALL TO authenticated
  USING (public.is_business_owner(business_id) OR public.is_super_admin())
  WITH CHECK (public.is_business_owner(business_id) OR public.is_super_admin());

DROP POLICY IF EXISTS "Settings owner and admin access" ON public.business_settings;
CREATE POLICY "Settings owner and admin access"
  ON public.business_settings FOR ALL TO authenticated
  USING (public.is_business_manager(business_id))
  WITH CHECK (public.is_business_manager(business_id));

DROP POLICY IF EXISTS "Platform transactions read" ON public.business_platform_transactions;
DROP POLICY IF EXISTS "Platform transactions admin write" ON public.business_platform_transactions;
CREATE POLICY "Platform transactions read"
  ON public.business_platform_transactions FOR SELECT TO authenticated
  USING (public.is_business_owner(business_id) OR public.is_super_admin());
CREATE POLICY "Platform transactions admin write"
  ON public.business_platform_transactions FOR ALL TO authenticated
  USING (public.is_super_admin())
  WITH CHECK (public.is_super_admin());

-- 7I. conversations & messages (include super_admin read + user delete + WITH CHECK on update)
DROP POLICY IF EXISTS "Users view own conversations" ON public.conversations;
DROP POLICY IF EXISTS "Users update own conversations" ON public.conversations;
DROP POLICY IF EXISTS "Users delete own conversations" ON public.conversations;

CREATE POLICY "Users view own conversations"
  ON public.conversations FOR SELECT TO authenticated
  USING (((SELECT auth.uid()) = user1_id) OR ((SELECT auth.uid()) = user2_id) OR public.is_super_admin());

CREATE POLICY "Users update own conversations"
  ON public.conversations FOR UPDATE TO authenticated
  USING (((SELECT auth.uid()) = user1_id) OR ((SELECT auth.uid()) = user2_id))
  WITH CHECK (((SELECT auth.uid()) = user1_id) OR ((SELECT auth.uid()) = user2_id));

CREATE POLICY "Users delete own conversations"
  ON public.conversations FOR DELETE TO authenticated
  USING (((SELECT auth.uid()) = user1_id) OR ((SELECT auth.uid()) = user2_id) OR public.is_super_admin());

DROP POLICY IF EXISTS "Users view messages in own conversations" ON public.messages;
DROP POLICY IF EXISTS "Users update messages in own conversations" ON public.messages;

CREATE POLICY "Users view messages in own conversations"
  ON public.messages FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.conversations c
      WHERE c.id = messages.conversation_id
        AND (c.user1_id = (SELECT auth.uid()) OR c.user2_id = (SELECT auth.uid()))
    )
    OR public.is_super_admin()
  );

CREATE POLICY "Users update messages in own conversations"
  ON public.messages FOR UPDATE TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.conversations c
      WHERE c.id = messages.conversation_id
        AND (c.user1_id = (SELECT auth.uid()) OR c.user2_id = (SELECT auth.uid()))
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.conversations c
      WHERE c.id = messages.conversation_id
        AND (c.user1_id = (SELECT auth.uid()) OR c.user2_id = (SELECT auth.uid()))
    )
  );

-- 7J. customer_loyalty_cards & loyalty_programs
DROP POLICY IF EXISTS "Customer loyalty cards management" ON public.customer_loyalty_cards;
DROP POLICY IF EXISTS "Customers can join store membership" ON public.customer_loyalty_cards;
DROP POLICY IF EXISTS "Customers can view own loyalty cards" ON public.customer_loyalty_cards;
DROP POLICY IF EXISTS "Customers read own loyalty cards" ON public.customer_loyalty_cards;
DROP POLICY IF EXISTS "Customers join loyalty program" ON public.customer_loyalty_cards;

CREATE POLICY "Customer loyalty cards management"
  ON public.customer_loyalty_cards FOR ALL TO authenticated
  USING (public.is_business_owner_or_staff(business_id))
  WITH CHECK (public.is_business_owner_or_staff(business_id));

CREATE POLICY "Customers read own loyalty cards"
  ON public.customer_loyalty_cards FOR SELECT TO authenticated
  USING (user_id = (SELECT auth.uid()));

CREATE POLICY "Customers join loyalty program"
  ON public.customer_loyalty_cards FOR INSERT TO authenticated
  WITH CHECK (
    (user_id = (SELECT auth.uid()))
    AND COALESCE(current_stamps, 0) = 0
    AND COALESCE(total_rewards_redeemed, 0) = 0
  );

DROP POLICY IF EXISTS "Loyalty programs management" ON public.loyalty_programs;
CREATE POLICY "Loyalty programs management"
  ON public.loyalty_programs FOR ALL TO authenticated
  USING (public.is_business_manager(business_id))
  WITH CHECK (public.is_business_manager(business_id));

-- 7K. feed_comments & feed_posts & feed_post_reports
DROP POLICY IF EXISTS "Feed comments delete policy" ON public.feed_comments;
DROP POLICY IF EXISTS "Feed comments insert policy" ON public.feed_comments;
DROP POLICY IF EXISTS "Feed comments select policy" ON public.feed_comments;
DROP POLICY IF EXISTS "feed_comments_delete_author_or_owner" ON public.feed_comments;
DROP POLICY IF EXISTS "feed_comments_insert_auth" ON public.feed_comments;
DROP POLICY IF EXISTS "feed_comments_select_all" ON public.feed_comments;
DROP POLICY IF EXISTS "feed_comments_update_author" ON public.feed_comments;

CREATE POLICY "feed_comments_select_all"
  ON public.feed_comments FOR SELECT TO anon, authenticated
  USING (TRUE);

CREATE POLICY "feed_comments_insert_auth"
  ON public.feed_comments FOR INSERT TO authenticated
  WITH CHECK ((SELECT auth.uid()) = user_id);

CREATE POLICY "feed_comments_update_author"
  ON public.feed_comments FOR UPDATE TO authenticated
  USING ((SELECT auth.uid()) = user_id)
  WITH CHECK ((SELECT auth.uid()) = user_id);

CREATE POLICY "feed_comments_delete_author_or_owner"
  ON public.feed_comments FOR DELETE TO authenticated
  USING (
    ((SELECT auth.uid()) = user_id)
    OR EXISTS (
      SELECT 1 FROM public.feed_posts fp
      WHERE fp.id = feed_comments.post_id
        AND public.is_business_owner_or_staff(fp.business_id)
    )
  );

DROP POLICY IF EXISTS "Feed posts owner read own" ON public.feed_posts;
DROP POLICY IF EXISTS "Feed posts public read published" ON public.feed_posts;
DROP POLICY IF EXISTS "Owners and staff can view all their feed posts" ON public.feed_posts;
DROP POLICY IF EXISTS "Public can view published feed posts" ON public.feed_posts;

CREATE POLICY "Public can view published feed posts"
  ON public.feed_posts FOR SELECT TO anon, authenticated
  USING (status = 'published'::text);

CREATE POLICY "Owners and staff can view all their feed posts"
  ON public.feed_posts FOR SELECT TO authenticated
  USING (public.is_business_owner_or_staff(business_id));

DROP POLICY IF EXISTS "Admins can update feed post reports" ON public.feed_post_reports;
DROP POLICY IF EXISTS "Admins can view all feed post reports" ON public.feed_post_reports;
DROP POLICY IF EXISTS "Admins can view and manage feed reports" ON public.feed_post_reports;
DROP POLICY IF EXISTS "Anyone authenticated or anon can submit feed report" ON public.feed_post_reports;
DROP POLICY IF EXISTS "Users can submit feed post reports" ON public.feed_post_reports;

CREATE POLICY "Anon can submit feed post reports"
  ON public.feed_post_reports FOR INSERT TO anon
  WITH CHECK (reporter_id IS NULL);

CREATE POLICY "Users can submit feed post reports"
  ON public.feed_post_reports FOR INSERT TO authenticated
  WITH CHECK (reporter_id IS NULL OR reporter_id = (SELECT auth.uid()));

CREATE POLICY "Admins can view all feed post reports"
  ON public.feed_post_reports FOR SELECT TO authenticated
  USING (reporter_id = (SELECT auth.uid()) OR public.is_admin());

CREATE POLICY "Admins can manage feed post reports"
  ON public.feed_post_reports FOR ALL TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

-- 7L. notifications (FIX PROD WITH CHECK(true) spam hole)
DROP POLICY IF EXISTS "System insert notifications" ON public.notifications;
DROP POLICY IF EXISTS "Business owners and managers can insert notifications" ON public.notifications;
DROP POLICY IF EXISTS "Users can update own notifications" ON public.notifications;
DROP POLICY IF EXISTS "Users can view own notifications" ON public.notifications;

CREATE POLICY "Users can view own notifications"
  ON public.notifications FOR SELECT TO authenticated
  USING ((user_id = (SELECT auth.uid())) OR public.is_super_admin());

CREATE POLICY "Users can update own notifications"
  ON public.notifications FOR UPDATE TO authenticated
  USING (user_id = (SELECT auth.uid()))
  WITH CHECK (user_id = (SELECT auth.uid()));

CREATE POLICY "Business owners and managers can insert notifications"
  ON public.notifications FOR INSERT TO authenticated
  WITH CHECK (
    (user_id = (SELECT auth.uid()))
    OR (business_id IS NOT NULL AND public.is_business_manager(business_id))
    OR public.is_super_admin()
  );

-- 7M. orders & order_items (PROD merchant+staff policies + restricted customer cancel)
DROP POLICY IF EXISTS "Customers can cancel pending orders" ON public.orders;
DROP POLICY IF EXISTS "Orders insert policy" ON public.orders;
DROP POLICY IF EXISTS "Orders merchant update policy" ON public.orders;
DROP POLICY IF EXISTS "Orders read policy" ON public.orders;
DROP POLICY IF EXISTS "Orders update policy" ON public.orders;

CREATE POLICY "Orders read policy"
  ON public.orders FOR SELECT TO authenticated
  USING (
    (owner_user_id = (SELECT auth.uid()))
    OR (customer_id = (SELECT auth.uid()))
    OR public.is_business_owner_or_staff(business_id)
  );

CREATE POLICY "Orders insert policy"
  ON public.orders FOR INSERT TO authenticated
  WITH CHECK (
    (owner_user_id = (SELECT auth.uid()))
    OR public.is_business_owner_or_staff(business_id)
  );

CREATE POLICY "Customers can cancel pending orders"
  ON public.orders FOR UPDATE TO authenticated
  USING ((owner_user_id = (SELECT auth.uid())) AND (status = 'pending'::text))
  WITH CHECK ((owner_user_id = (SELECT auth.uid())) AND (status = 'cancelled'::text));

CREATE POLICY "Orders merchant update policy"
  ON public.orders FOR UPDATE TO authenticated
  USING (public.is_business_owner_or_staff(business_id))
  WITH CHECK (public.is_business_owner_or_staff(business_id));

DROP POLICY IF EXISTS "Order items insert" ON public.order_items;
DROP POLICY IF EXISTS "Order items read" ON public.order_items;

CREATE POLICY "Order items read"
  ON public.order_items FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id = order_items.order_id
        AND (
          o.owner_user_id = (SELECT auth.uid())
          OR o.customer_id = (SELECT auth.uid())
          OR public.is_business_owner_or_staff(o.business_id)
        )
    )
  );

CREATE POLICY "Order items insert"
  ON public.order_items FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id = order_items.order_id
        AND (
          o.owner_user_id = (SELECT auth.uid())
          OR o.customer_id = (SELECT auth.uid())
          OR public.is_business_owner_or_staff(o.business_id)
        )
    )
  );

-- 7N. payment_methods, wallet_transactions, queue_tickets
DROP POLICY IF EXISTS "Users manage own payment methods" ON public.payment_methods;
CREATE POLICY "Users manage own payment methods"
  ON public.payment_methods FOR ALL TO authenticated
  USING (((SELECT auth.uid()) = user_id) OR public.is_super_admin())
  WITH CHECK (((SELECT auth.uid()) = user_id) OR public.is_super_admin());

DROP POLICY IF EXISTS "Users read own wallet transactions" ON public.wallet_transactions;
DROP POLICY IF EXISTS "Super admin manage wallet transactions" ON public.wallet_transactions;
CREATE POLICY "Users read own wallet transactions"
  ON public.wallet_transactions FOR SELECT TO authenticated
  USING (((SELECT auth.uid()) = user_id) OR public.is_super_admin());
CREATE POLICY "Super admin manage wallet transactions"
  ON public.wallet_transactions FOR ALL TO authenticated
  USING (public.is_super_admin())
  WITH CHECK (public.is_super_admin());

DROP POLICY IF EXISTS "Customers cancel own ticket" ON public.queue_tickets;
DROP POLICY IF EXISTS "Queue tickets management" ON public.queue_tickets;
CREATE POLICY "Queue tickets management"
  ON public.queue_tickets FOR ALL TO authenticated
  USING (public.is_business_owner_or_staff(business_id))
  WITH CHECK (public.is_business_owner_or_staff(business_id));

-- Customers may cancel only their own active ticket (matched by normalized phone in public.users)
CREATE POLICY "Customers cancel own ticket"
  ON public.queue_tickets FOR UPDATE TO authenticated
  USING (
    status = ANY (ARRAY['waiting'::text, 'calling'::text])
    AND EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.id = (SELECT auth.uid())
        AND NULLIF(regexp_replace(COALESCE(u.user_phone, ''), '[^0-9]', '', 'g'), '') IS NOT NULL
        AND RIGHT(regexp_replace(COALESCE(u.user_phone, ''), '[^0-9]', '', 'g'), 9)
          = RIGHT(regexp_replace(COALESCE(queue_tickets.phone_number, ''), '[^0-9]', '', 'g'), 9)
    )
  )
  WITH CHECK (status = 'cancelled'::text);

-- 7O. HR / Payroll / Teams (secure manager-scoped policies, prevents staff self-approving leaves!)
DROP POLICY IF EXISTS "Monthly payrolls read" ON public.monthly_payrolls;
DROP POLICY IF EXISTS "Monthly payrolls write" ON public.monthly_payrolls;
CREATE POLICY "Monthly payrolls read"
  ON public.monthly_payrolls FOR SELECT TO authenticated
  USING (public.is_business_owner_or_staff(business_id));
CREATE POLICY "Monthly payrolls write"
  ON public.monthly_payrolls FOR ALL TO authenticated
  USING (public.is_business_manager(business_id))
  WITH CHECK (public.is_business_manager(business_id));

DROP POLICY IF EXISTS "Attendance read" ON public.staff_attendance;
DROP POLICY IF EXISTS "Attendance write" ON public.staff_attendance;
CREATE POLICY "Attendance read"
  ON public.staff_attendance FOR SELECT TO authenticated
  USING ((user_id = (SELECT auth.uid())) OR public.is_business_manager(business_id));
CREATE POLICY "Attendance write"
  ON public.staff_attendance FOR ALL TO authenticated
  USING (
    ((user_id = (SELECT auth.uid())) AND public.is_active_staff_of(business_id))
    OR public.is_business_manager(business_id)
  )
  WITH CHECK (
    ((user_id = (SELECT auth.uid())) AND public.is_active_staff_of(business_id))
    OR public.is_business_manager(business_id)
  );

DROP POLICY IF EXISTS "Leaves read and manage" ON public.staff_leaves;
DROP POLICY IF EXISTS "Leaves read" ON public.staff_leaves;
DROP POLICY IF EXISTS "Leaves staff insert" ON public.staff_leaves;
DROP POLICY IF EXISTS "Leaves manager manage" ON public.staff_leaves;
DROP POLICY IF EXISTS "Leaves manager delete" ON public.staff_leaves;

CREATE POLICY "Leaves read"
  ON public.staff_leaves FOR SELECT TO authenticated
  USING ((user_id = (SELECT auth.uid())) OR public.is_business_manager(business_id));

CREATE POLICY "Leaves staff insert"
  ON public.staff_leaves FOR INSERT TO authenticated
  WITH CHECK (
    ((user_id = (SELECT auth.uid())) AND public.is_active_staff_of(business_id) AND (status = 'Pending'::text))
    OR public.is_business_manager(business_id)
  );

CREATE POLICY "Leaves manager manage"
  ON public.staff_leaves FOR UPDATE TO authenticated
  USING (public.is_business_manager(business_id))
  WITH CHECK (public.is_business_manager(business_id));

CREATE POLICY "Leaves manager delete"
  ON public.staff_leaves FOR DELETE TO authenticated
  USING (
    ((user_id = (SELECT auth.uid())) AND (status = 'Pending'::text))
    OR public.is_business_manager(business_id)
  );

DROP POLICY IF EXISTS "Staff payroll settings read" ON public.staff_payroll_settings;
DROP POLICY IF EXISTS "Staff payroll settings write" ON public.staff_payroll_settings;
CREATE POLICY "Staff payroll settings read"
  ON public.staff_payroll_settings FOR SELECT TO authenticated
  USING (
    public.is_business_manager(business_id)
    OR EXISTS (
      SELECT 1 FROM public.team_members tm
      WHERE tm.id = staff_payroll_settings.staff_id
        AND tm.user_id = (SELECT auth.uid())
    )
  );
CREATE POLICY "Staff payroll settings write"
  ON public.staff_payroll_settings FOR ALL TO authenticated
  USING (public.is_business_manager(business_id))
  WITH CHECK (public.is_business_manager(business_id));

DROP POLICY IF EXISTS "Staff can update own details" ON public.team_members;
DROP POLICY IF EXISTS "Team members read" ON public.team_members;
DROP POLICY IF EXISTS "Team members write" ON public.team_members;

CREATE POLICY "Team members read"
  ON public.team_members FOR SELECT TO authenticated
  USING (
    (user_id = (SELECT auth.uid()))
    OR (LOWER(email) = LOWER(COALESCE((SELECT auth.jwt() ->> 'email'::text), ''::text)))
    OR public.is_business_owner_or_staff(business_id)
  );

CREATE POLICY "Staff can update own details"
  ON public.team_members FOR UPDATE TO authenticated
  USING (
    (status <> 'inactive'::text)
    AND (
      (user_id = (SELECT auth.uid()))
      OR ((user_id IS NULL) AND (LOWER(email) = LOWER(COALESCE((SELECT auth.jwt() ->> 'email'::text), ''::text))))
    )
  )
  WITH CHECK (
    (status <> 'inactive'::text)
    AND (
      (user_id = (SELECT auth.uid()))
      OR (LOWER(email) = LOWER(COALESCE((SELECT auth.jwt() ->> 'email'::text), ''::text)))
    )
  );

CREATE POLICY "Team members write"
  ON public.team_members FOR ALL TO authenticated
  USING (public.is_business_manager(business_id))
  WITH CHECK (public.is_business_manager(business_id));

-- 7P. reviews, user_addresses, transactions (identical policies on both Prod & Staging)
DROP POLICY IF EXISTS "Public can read reviews" ON public.reviews;
DROP POLICY IF EXISTS "Users can create own reviews" ON public.reviews;
DROP POLICY IF EXISTS "Users can update own reviews" ON public.reviews;
DROP POLICY IF EXISTS "Users can delete own reviews" ON public.reviews;

CREATE POLICY "Public can read reviews"
  ON public.reviews FOR SELECT TO anon, authenticated
  USING (TRUE);
CREATE POLICY "Users can create own reviews"
  ON public.reviews FOR INSERT TO authenticated
  WITH CHECK (user_id = (SELECT auth.uid()));
CREATE POLICY "Users can update own reviews"
  ON public.reviews FOR UPDATE TO authenticated
  USING (user_id = (SELECT auth.uid()))
  WITH CHECK (user_id = (SELECT auth.uid()));
CREATE POLICY "Users can delete own reviews"
  ON public.reviews FOR DELETE TO authenticated
  USING (user_id = (SELECT auth.uid()) OR public.is_super_admin());

DROP POLICY IF EXISTS "Users manage own addresses" ON public.user_addresses;
CREATE POLICY "Users manage own addresses"
  ON public.user_addresses FOR ALL TO authenticated
  USING (user_id = (SELECT auth.uid()))
  WITH CHECK (user_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS "customers_read_own_transactions" ON public.transactions;
DROP POLICY IF EXISTS "owners_read_own_transactions" ON public.transactions;
DROP POLICY IF EXISTS "super_admins_all_transactions" ON public.transactions;

CREATE POLICY "customers_read_own_transactions"
  ON public.transactions FOR SELECT TO authenticated
  USING ((SELECT auth.uid()) = customer_id);
CREATE POLICY "owners_read_own_transactions"
  ON public.transactions FOR SELECT TO authenticated
  USING (public.is_business_owner(business_id));
CREATE POLICY "super_admins_all_transactions"
  ON public.transactions FOR ALL TO authenticated
  USING (public.is_super_admin())
  WITH CHECK (public.is_super_admin());

-- 7P2. vouchers, voucher_usages, cash_drawer_shifts, feed_music_tracks (fix anon permission crash on team_members & remove deprecated auth.role())
DROP POLICY IF EXISTS "Vouchers select policy" ON public.vouchers;
DROP POLICY IF EXISTS "Anon can view active vouchers" ON public.vouchers;
CREATE POLICY "Anon can view active vouchers"
  ON public.vouchers FOR SELECT TO anon
  USING (is_active = TRUE AND NOW() >= start_date AND (end_date IS NULL OR NOW() <= end_date));
CREATE POLICY "Vouchers select policy"
  ON public.vouchers FOR SELECT TO authenticated
  USING (
    (is_active = TRUE AND NOW() >= start_date AND (end_date IS NULL OR NOW() <= end_date))
    OR public.is_business_owner_or_staff(business_id)
  );

DROP POLICY IF EXISTS "Voucher usages select policy" ON public.voucher_usages;
CREATE POLICY "Voucher usages select policy"
  ON public.voucher_usages FOR SELECT TO authenticated
  USING (((SELECT auth.uid()) = user_id) OR public.is_business_owner_or_staff(business_id));

DROP POLICY IF EXISTS "cash_drawer_shifts_biz_access" ON public.cash_drawer_shifts;
CREATE POLICY "cash_drawer_shifts_biz_access"
  ON public.cash_drawer_shifts FOR ALL TO authenticated
  USING (public.is_business_owner_or_staff(business_id))
  WITH CHECK (public.is_business_owner_or_staff(business_id));

DROP POLICY IF EXISTS "Public can view active feed music tracks" ON public.feed_music_tracks;
DROP POLICY IF EXISTS "Anon can view active feed music tracks" ON public.feed_music_tracks;
DROP POLICY IF EXISTS "Authenticated can view feed music tracks" ON public.feed_music_tracks;
CREATE POLICY "Anon can view active feed music tracks"
  ON public.feed_music_tracks FOR SELECT TO anon
  USING (is_active = TRUE);
CREATE POLICY "Authenticated can view feed music tracks"
  ON public.feed_music_tracks FOR SELECT TO authenticated
  USING (TRUE);

-- 7Q. storage.objects (remove duplicate & over-permissive policies; scope avatars & business-assets cleanly)
DROP POLICY IF EXISTS "Allow authenticated deletes" ON storage.objects;
DROP POLICY IF EXISTS "Allow authenticated updates" ON storage.objects;
DROP POLICY IF EXISTS "Allow authenticated uploads" ON storage.objects;
DROP POLICY IF EXISTS "Avatar Public View" ON storage.objects;
DROP POLICY IF EXISTS "Avatar User Upload" ON storage.objects;
DROP POLICY IF EXISTS "Public Access" ON storage.objects;
DROP POLICY IF EXISTS "Auth Delete Avatars" ON storage.objects;
DROP POLICY IF EXISTS "Auth Update Avatars" ON storage.objects;
DROP POLICY IF EXISTS "Auth Upload Avatars" ON storage.objects;
DROP POLICY IF EXISTS "Public View Avatars" ON storage.objects;
DROP POLICY IF EXISTS "Auth Delete Business Assets" ON storage.objects;
DROP POLICY IF EXISTS "Auth Update Business Assets" ON storage.objects;
DROP POLICY IF EXISTS "Auth Upload Business Assets" ON storage.objects;
DROP POLICY IF EXISTS "Public View Business Assets" ON storage.objects;
DROP POLICY IF EXISTS "Auth Delete Chat Images" ON storage.objects;
DROP POLICY IF EXISTS "Auth Update Chat Images" ON storage.objects;
DROP POLICY IF EXISTS "Auth Upload Chat Images" ON storage.objects;
DROP POLICY IF EXISTS "Public View Chat Images" ON storage.objects;

-- Avatars bucket
CREATE POLICY "Public View Avatars"
  ON storage.objects FOR SELECT TO public
  USING (bucket_id = 'avatars'::text);
CREATE POLICY "Auth Upload Avatars"
  ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'avatars'::text AND (storage.foldername(name))[1] = ((SELECT auth.uid()))::text);
CREATE POLICY "Auth Update Avatars"
  ON storage.objects FOR UPDATE TO authenticated
  USING (bucket_id = 'avatars'::text AND (storage.foldername(name))[1] = ((SELECT auth.uid()))::text)
  WITH CHECK (bucket_id = 'avatars'::text AND (storage.foldername(name))[1] = ((SELECT auth.uid()))::text);
CREATE POLICY "Auth Delete Avatars"
  ON storage.objects FOR DELETE TO authenticated
  USING (bucket_id = 'avatars'::text AND (storage.foldername(name))[1] = ((SELECT auth.uid()))::text);

-- Business Assets bucket (supports both <businessId>/... and logos/<businessId>_... / covers/<businessId>_...)
CREATE POLICY "Public View Business Assets"
  ON storage.objects FOR SELECT TO public
  USING (bucket_id = 'business-assets'::text);
CREATE POLICY "Auth Upload Business Assets"
  ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'business-assets'::text
    AND (
      public.is_business_owner_by_text((storage.foldername(name))[1])
      OR public.is_business_owner_by_text(split_part(storage.filename(name), '_', 1))
      OR public.is_super_admin()
    )
  );
CREATE POLICY "Auth Update Business Assets"
  ON storage.objects FOR UPDATE TO authenticated
  USING (
    bucket_id = 'business-assets'::text
    AND (
      public.is_business_owner_by_text((storage.foldername(name))[1])
      OR public.is_business_owner_by_text(split_part(storage.filename(name), '_', 1))
      OR public.is_super_admin()
    )
  )
  WITH CHECK (
    bucket_id = 'business-assets'::text
    AND (
      public.is_business_owner_by_text((storage.foldername(name))[1])
      OR public.is_business_owner_by_text(split_part(storage.filename(name), '_', 1))
      OR public.is_super_admin()
    )
  );
CREATE POLICY "Auth Delete Business Assets"
  ON storage.objects FOR DELETE TO authenticated
  USING (
    bucket_id = 'business-assets'::text
    AND (
      public.is_business_owner_by_text((storage.foldername(name))[1])
      OR public.is_business_owner_by_text(split_part(storage.filename(name), '_', 1))
      OR public.is_super_admin()
    )
  );

-- Chat Images bucket (also serves as authenticated R2 fallback)
CREATE POLICY "Public View Chat Images"
  ON storage.objects FOR SELECT TO public
  USING (bucket_id = 'chat_images'::text);
CREATE POLICY "Auth Upload Chat Images"
  ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'chat_images'::text);
CREATE POLICY "Auth Update Chat Images"
  ON storage.objects FOR UPDATE TO authenticated
  USING (bucket_id = 'chat_images'::text)
  WITH CHECK (bucket_id = 'chat_images'::text);
CREATE POLICY "Auth Delete Chat Images"
  ON storage.objects FOR DELETE TO authenticated
  USING (bucket_id = 'chat_images'::text);

-- ==============================================================================
-- 8. UNIFIED LEAST-PRIVILEGE SCHEMA, SEQUENCE & TABLE GRANTS
-- ==============================================================================

-- Schema privileges (revoke CREATE from PUBLIC/anon/authenticated)
REVOKE CREATE ON SCHEMA public FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

-- Sequences
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated, service_role;

-- First reset table/view grants cleanly for anon, authenticated, service_role
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon, authenticated;
GRANT ALL ON ALL TABLES IN SCHEMA public TO service_role;

-- 8A. Public-readable catalog, feed, reviews & vouchers
GRANT SELECT ON
  public.businesses,
  public.business_products,
  public.business_settings,
  public.products,
  public.feed_posts,
  public.feed_comments,
  public.feed_music_tracks,
  public.loyalty_programs,
  public.reviews,
  public.vouchers
TO anon;

-- 8B. Column-restricted anon reads (PDPA protection)
GRANT SELECT (id, user_name, user_avatar_url) ON public.users TO anon;
GRANT SELECT (id, business_id, ticket_number, status, created_at) ON public.queue_tickets TO anon;

-- 8C. Public guest forms & guest voucher usage
GRANT INSERT ON public.feed_post_reports, public.support_tickets TO anon;
GRANT SELECT, INSERT ON public.voucher_usages TO anon;

-- 8D. Authenticated CRUD tables (governed by RLS)
GRANT SELECT, INSERT, UPDATE, DELETE ON
  public.billing_invoices,
  public.bookings,
  public.business_announcements,
  public.business_compliance,
  public.business_integrations,
  public.business_products,
  public.business_settings,
  public.businesses,
  public.cash_drawer_shifts,
  public.conversations,
  public.feed_comments,
  public.feed_music_tracks,
  public.feed_post_reports,
  public.feed_posts,
  public.loyalty_programs,
  public.messages,
  public.monthly_payrolls,
  public.notifications,
  public.order_items,
  public.order_shipments,
  public.orders,
  public.payment_methods,
  public.queue_tickets,
  public.reviews,
  public.saved_feed_music,
  public.staff_attendance,
  public.staff_leaves,
  public.staff_payroll_settings,
  public.staff_payslips,
  public.stay_room_secrets,
  public.support_tickets,
  public.team_members,
  public.transactions,
  public.user_addresses,
  public.user_personalization_profiles,
  public.user_roles,
  public.users,
  public.vouchers
TO authenticated;

-- 8E. Authenticated scoped-verb tables & views
GRANT SELECT ON public.admin_tenant_view, public.products TO authenticated;
GRANT SELECT, INSERT ON public.audit_logs, public.dispute_messages, public.voucher_usages TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.business_kyc, public.customer_loyalty_cards, public.disputes TO authenticated;
GRANT SELECT, INSERT, DELETE ON
  public.feed_comment_likes,
  public.feed_post_likes,
  public.feed_post_saves,
  public.feed_post_shares
TO authenticated;

-- 8F. Financial ledger tables: authenticated READ-ONLY (writes strictly via service_role / SECURITY DEFINER RPC)
GRANT SELECT ON
  public.business_platform_transactions,
  public.merchant_balances,
  public.merchant_ledger_entries,
  public.payout_requests,
  public.wallet_transactions
TO authenticated;

-- Note: public.platform_integrations & public.processed_payment_webhooks have ZERO grants for anon/authenticated (service_role ONLY).

-- ==============================================================================
-- 9. REALTIME PUBLICATION PARITY
-- ==============================================================================

DO $$
DECLARE
  t TEXT;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'billing_invoices',
    'bookings',
    'business_announcements',
    'businesses',
    'conversations',
    'customer_loyalty_cards',
    'loyalty_programs',
    'messages',
    'notifications',
    'orders',
    'queue_tickets',
    'staff_attendance',
    'staff_leaves'
  ] LOOP
    IF NOT EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = t
    ) THEN
      EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', t);
    END IF;
  END LOOP;
END $$;

-- ==============================================================================
-- 10. PG_CRON JOBS PARITY
-- ==============================================================================

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.schemata WHERE schema_name = 'cron') THEN
    IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'generate-monthly-invoices') THEN
      PERFORM cron.schedule('generate-monthly-invoices', '1 0 1 * *', 'SELECT public.generate_monthly_invoices(CURRENT_DATE);');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'ngam_expire_unpaid_booking_holds') THEN
      PERFORM cron.schedule('ngam_expire_unpaid_booking_holds', '*/5 * * * *', 'SELECT public.expire_unpaid_booking_holds(10);');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'ngam_expire_unpaid_orders_1h') THEN
      PERFORM cron.schedule('ngam_expire_unpaid_orders_1h', '*/5 * * * *', 'SELECT public.expire_unpaid_orders(60);');
    END IF;
  END IF;
END $$;

COMMIT;

NOTIFY pgrst, 'reload schema';
