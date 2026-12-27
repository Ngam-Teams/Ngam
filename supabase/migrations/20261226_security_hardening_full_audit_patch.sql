-- ==============================================================================
-- SECURITY PATCH: FULL-STACK SUPABASE HARDENING (GUARDS, INSERTS, DISPUTES, RLS, RPC & SEARCH_PATH)
-- Tarikh : 2026-12-26
-- Fail   : 20261226_security_hardening_full_audit_patch.sql
-- ==============================================================================
-- Merangkumi pengukuhan penuh pangkalan data Supabase ekosistem Ngam (Gelombang 1):
--   1. Pembetulan bug `SECURITY DEFINER` + `current_user` pada trigger pengawal
--      kewangan & profil (`orders`, `businesses`, `users`, `bookings`) -> `SECURITY INVOKER`.
--   2. Pengawal `BEFORE INSERT` pada `orders` & `businesses`, serta pengawal
--      `BEFORE INSERT OR UPDATE` pada `disputes`.
--   3. Penutupan eksploitasi cetakan wang dompet (`open_dispute_case`, `respond_dispute_case`).
--   4. Pengawal kolum `team_members` & `messages`, serta ketatkan `fn_link_staff_by_code`.
--   5. Pengukuhan RPC kritikal (`update_conversation_task_message`, `expire_unpaid_orders`,
--      `request_merchant_payout`, `get_db_health_metrics`, `check_is_super_admin`,
--      `toggle_feed_post_like`/`save`, `lookup_account_by_phone`).
--   6. Pengukuhan polisi RLS & Storage (`queue_tickets` + `get_public_queue_board`,
--      `chat_images`, `notifications`, `audit_logs`, `business_integrations`,
--      `monthly_payrolls`, `voucher_usages`).
--   7. Penyeragaman `SET search_path = ..., pg_temp` bagi semua fungsi dalam skema `public`.
-- ==============================================================================

BEGIN;

-- ==============================================================================
-- 1. [C1] BETULKAN BUG `SECURITY DEFINER` + `current_user` PADA TRIGGER PENGAWAL
--    + TAMBAHAN WAJIB (A) & (B): PENGAWAL `BEFORE INSERT` `orders` & `businesses`
-- ==============================================================================

-- 1A. `guard_order_financial_integrity` (BEFORE UPDATE ON public.orders)
CREATE OR REPLACE FUNCTION public.guard_order_financial_integrity()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_is_merchant BOOLEAN := false;
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    NEW.updated_at := now();
    RETURN NEW;
  END IF;

  IF NEW.total IS DISTINCT FROM OLD.total
     OR NEW.total_cents IS DISTINCT FROM OLD.total_cents
     OR NEW.subtotal_cents IS DISTINCT FROM OLD.subtotal_cents
     OR NEW.discount_cents IS DISTINCT FROM OLD.discount_cents
     OR NEW.gateway_fee_cents IS DISTINCT FROM OLD.gateway_fee_cents
     OR NEW.platform_commission_cents IS DISTINCT FROM OLD.platform_commission_cents
     OR NEW.merchant_net_cents IS DISTINCT FROM OLD.merchant_net_cents
     OR NEW.business_id IS DISTINCT FROM OLD.business_id
     OR NEW.chip_purchase_id IS DISTINCT FROM OLD.chip_purchase_id THEN
    RAISE EXCEPTION 'Pelanggaran Integriti Kewangan: Jumlah pesanan, komisen, dan ID transaksi tidak boleh diubah dari klien.'
      USING ERRCODE = '42501';
  END IF;

  IF NEW.payment_status = 'paid' AND OLD.payment_status IS DISTINCT FROM 'paid' THEN
    IF OLD.chip_purchase_id IS NOT NULL
       OR COALESCE(OLD.source, '') <> 'pos'
       OR COALESCE(NEW.payment_method, '') NOT IN ('cash', 'split') THEN
      RAISE EXCEPTION 'Pelanggaran Keselamatan: Status bayaran dalam talian (CHIP) hanya boleh disahkan oleh Webhook CHIP rasmi.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  IF OLD.payment_status = 'paid' AND NEW.payment_status IS DISTINCT FROM 'paid' THEN
    RAISE EXCEPTION 'Pelanggaran Keselamatan: Status pesanan yang telah dibayar tidak boleh diubah secara manual dari klien.'
      USING ERRCODE = '42501';
  END IF;

  v_is_merchant := public.is_business_owner_or_staff(OLD.business_id);

  IF NOT v_is_merchant THEN
    IF NEW.payment_status IS DISTINCT FROM OLD.payment_status THEN
      RAISE EXCEPTION 'Pelanggaran Keselamatan: Pelanggan tidak dibenarkan mengubah status pembayaran.'
        USING ERRCODE = '42501';
    END IF;

    IF NEW.status = 'cancelled' AND OLD.status NOT IN ('pending', 'holding') THEN
      RAISE EXCEPTION 'Pesanan sedang disediakan oleh kedai dan tidak boleh dibatalkan sendiri.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

-- 1A-INSERT. [TAMBAHAN A] Pengawal `BEFORE INSERT` (`SECURITY INVOKER`) pada `public.orders`
CREATE OR REPLACE FUNCTION public.guard_order_insert_integrity()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_is_pos_staff BOOLEAN := FALSE;
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN NEW;
  END IF;

  IF NEW.business_id IS NOT NULL AND LOWER(COALESCE(NEW.source, '')) = 'pos' THEN
    v_is_pos_staff := public.is_business_owner_or_staff(NEW.business_id);
  END IF;

  IF NOT v_is_pos_staff THEN
    IF LOWER(COALESCE(NEW.payment_method, '')) IN ('cash', 'tunai', 'cod') THEN
      NEW.payment_status := 'unpaid';
    ELSE
      NEW.payment_status := 'pending';
    END IF;

    NEW.paid_at := NULL;
    NEW.chip_purchase_id := NULL;
    NEW.payment_ref := NULL;
    NEW.stock_deducted := FALSE;
    NEW.stock_restored := FALSE;

    IF LOWER(COALESCE(NEW.status, '')) NOT IN ('pending', 'holding') THEN
      NEW.status := 'pending';
    ELSE
      NEW.status := LOWER(NEW.status);
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_order_insert_integrity ON public.orders;
CREATE TRIGGER trg_guard_order_insert_integrity
BEFORE INSERT ON public.orders
FOR EACH ROW
EXECUTE FUNCTION public.guard_order_insert_integrity();

-- 1B. [TAMBAHAN B] Pengawal `BEFORE INSERT` & `BEFORE UPDATE` (`SECURITY INVOKER`) pada `public.businesses`
CREATE OR REPLACE FUNCTION public.guard_business_insert_defaults()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF current_user IN ('authenticated', 'anon')
     AND NOT public.is_super_admin() THEN
    NEW.kyc_status := 'unverified';
    NEW.platform_fee_percent := 5.00;
    NEW.business_subscription_tier := 'starter';
    NEW.rating := 0.00;
    NEW.total_reviews := 0;
    NEW.rating_average := 0.00;
    NEW.review_count := 0;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_business_insert_defaults ON public.businesses;
CREATE TRIGGER trg_guard_business_insert_defaults
BEFORE INSERT ON public.businesses
FOR EACH ROW
EXECUTE FUNCTION public.guard_business_insert_defaults();

CREATE OR REPLACE FUNCTION public.guard_business_financial_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF current_user IN ('authenticated', 'anon')
     AND NOT public.is_super_admin() THEN
    IF NEW.platform_fee_percent IS DISTINCT FROM OLD.platform_fee_percent
       OR NEW.business_subscription_tier IS DISTINCT FROM OLD.business_subscription_tier THEN
      RAISE EXCEPTION 'Pelanggaran Keselamatan: Kadar komisen platform dan pelan langganan hanya boleh diubah oleh Super Admin.'
        USING ERRCODE = '42501';
    END IF;
    IF NEW.owner_user_id IS DISTINCT FROM OLD.owner_user_id THEN
      RAISE EXCEPTION 'Pelanggaran Keselamatan: Pemilikan perniagaan tidak boleh diubah terus dari klien.'
        USING ERRCODE = '42501';
    END IF;
    IF NEW.rating IS DISTINCT FROM OLD.rating
       OR NEW.total_reviews IS DISTINCT FROM OLD.total_reviews
       OR NEW.rating_average IS DISTINCT FROM OLD.rating_average
       OR NEW.review_count IS DISTINCT FROM OLD.review_count THEN
      RAISE EXCEPTION 'Pelanggaran Keselamatan: Rating dan bilangan ulasan hanya dikemas kini secara automatik oleh sistem ulasan.'
        USING ERRCODE = '42501';
    END IF;
    IF OLD.status = 'suspended' AND NEW.status IS DISTINCT FROM OLD.status THEN
      RAISE EXCEPTION 'Akses ditolak: Kedai yang digantung hanya boleh diaktifkan semula oleh Super Admin.'
        USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

-- 1C. `guard_user_sensitive_columns` (users)
CREATE OR REPLACE FUNCTION public.guard_user_sensitive_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF current_user IN ('authenticated', 'anon') THEN
    IF NEW.user_balance IS DISTINCT FROM OLD.user_balance THEN
      RAISE EXCEPTION 'Pelanggaran Keselamatan: Baki dompet tidak boleh diubah secara terus dari klien.'
        USING ERRCODE = '42501';
    END IF;
    IF NEW.role IS DISTINCT FROM OLD.role THEN
      RAISE EXCEPTION 'Pelanggaran Keselamatan: Peranan pengguna tidak boleh diubah secara terus dari klien.'
        USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

-- 1D. `guard_booking_payment_fields` (bookings -> SECURITY INVOKER)
CREATE OR REPLACE FUNCTION public.guard_booking_payment_fields()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_is_merchant BOOLEAN := FALSE;
  v_old_meta JSONB := COALESCE(OLD.booking_metadata, '{}'::jsonb);
  v_new_meta JSONB := COALESCE(NEW.booking_metadata, '{}'::jsonb);
  v_auth_price JSONB;
  v_floor_total NUMERIC;
  v_locked BOOLEAN := FALSE;
  v_pay_method TEXT;
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN NEW;
  END IF;

  IF v_uid IS NOT NULL THEN
    v_is_merchant := public.is_business_owner(NEW.business_id)
      OR public.is_business_manager(NEW.business_id)
      OR public.is_super_admin();
  END IF;

  IF v_is_merchant THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF COALESCE(NEW.total_price, 0) < 0 THEN
      RAISE EXCEPTION 'Harga tempahan tidak boleh negatif.';
    END IF;

    IF NEW.status NOT IN ('holding', 'pending') THEN
      NEW.status := 'holding';
    END IF;
    IF LOWER(COALESCE(v_new_meta->>'payment_status', '')) = 'paid' THEN
      v_new_meta := v_new_meta || jsonb_build_object('payment_status', 'pending', 'verified_by_webhook', false);
      NEW.booking_metadata := v_new_meta;
    END IF;

    v_auth_price := public.compute_stay_booking_authoritative_total(
      NEW.business_id, NEW.booking_date, v_new_meta, v_uid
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

  IF TG_OP = 'UPDATE' THEN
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

    v_new_meta := v_new_meta
      || CASE WHEN v_old_meta ? 'payment_status' THEN jsonb_build_object('payment_status', v_old_meta->'payment_status') ELSE '{}'::jsonb END
      || CASE WHEN v_old_meta ? 'verified_by_webhook' THEN jsonb_build_object('verified_by_webhook', v_old_meta->'verified_by_webhook') ELSE '{}'::jsonb END
      || CASE WHEN v_old_meta ? 'chip_purchase_id' THEN jsonb_build_object('chip_purchase_id', v_old_meta->'chip_purchase_id') ELSE '{}'::jsonb END
      || CASE WHEN v_old_meta ? 'expected_amount_cents' THEN jsonb_build_object('expected_amount_cents', v_old_meta->'expected_amount_cents') ELSE '{}'::jsonb END
      || CASE WHEN v_old_meta ? 'paid_cents' THEN jsonb_build_object('paid_cents', v_old_meta->'paid_cents') ELSE '{}'::jsonb END
      || CASE WHEN v_old_meta ? 'paid_at' THEN jsonb_build_object('paid_at', v_old_meta->'paid_at') ELSE '{}'::jsonb END;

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

-- 1E. `fn_link_staff_by_code`
CREATE OR REPLACE FUNCTION public.fn_link_staff_by_code(
  p_staff_code TEXT,
  p_user_id UUID,
  p_user_email TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_member RECORD;
  v_biz RECORD;
  v_global_role TEXT;
  v_jwt_role TEXT := COALESCE(current_setting('request.jwt.claim.role', true), '');
  v_jwt_email TEXT := LOWER(TRIM(COALESCE(auth.jwt()->>'email', '')));
BEGIN
  IF v_jwt_role <> 'service_role' THEN
    IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_user_id THEN
      RETURN jsonb_build_object('success', false, 'message', 'Security error: caller user ID mismatch.');
    END IF;
  END IF;

  SELECT * INTO v_member
  FROM public.team_members
  WHERE UPPER(TRIM(staff_code)) = UPPER(TRIM(p_staff_code))
  FOR UPDATE
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'message', 'Staff code not found. Please verify with your store owner.');
  END IF;

  IF v_member.status = 'inactive' THEN
    RETURN jsonb_build_object('success', false, 'message', 'This staff account has been deactivated.');
  END IF;

  IF v_member.user_id IS NOT NULL AND v_member.user_id <> p_user_id THEN
    RETURN jsonb_build_object('success', false, 'message', 'This staff code is already linked to another user account.');
  END IF;

  IF v_jwt_role <> 'service_role'
     AND NULLIF(TRIM(COALESCE(v_member.email, '')), '') IS NOT NULL
     AND LOWER(TRIM(v_member.email)) <> v_jwt_email THEN
    RETURN jsonb_build_object('success', false, 'message', 'This staff code is assigned to a different email address.');
  END IF;

  SELECT * INTO v_biz FROM public.businesses WHERE id = v_member.business_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'message', 'Associated business not found.');
  END IF;

  UPDATE public.team_members
  SET user_id = p_user_id,
      email = COALESCE(NULLIF(v_jwt_email, ''), NULLIF(TRIM(p_user_email), ''), email),
      status = 'active'
  WHERE id = v_member.id;

  v_global_role := CASE WHEN v_member.role = 'tenant_admin' THEN 'tenant_admin' ELSE 'staff' END;
  INSERT INTO public.user_roles (user_id, role)
  VALUES (p_user_id, v_global_role)
  ON CONFLICT (user_id) DO UPDATE SET role = EXCLUDED.role WHERE public.user_roles.role = 'customer';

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

-- ==============================================================================
-- 2. [C2, H2 & TAMBAHAN C] PENGAWAL `BEFORE INSERT OR UPDATE` PADA `disputes`
--    + PERKETAT `open_dispute_case` & `respond_dispute_case`
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.guard_disputes_direct_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') OR public.is_super_admin() THEN
    RETURN NEW;
  END IF;

  RAISE EXCEPTION 'Pelanggaran Keselamatan: Pertikaian hanya boleh dicipta atau diubah melalui aliran RPC rasmi.'
    USING ERRCODE = '42501';
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_disputes_direct_mutation ON public.disputes;
CREATE TRIGGER trg_guard_disputes_direct_mutation
BEFORE INSERT OR UPDATE ON public.disputes
FOR EACH ROW
EXECUTE FUNCTION public.guard_disputes_direct_mutation();

CREATE OR REPLACE FUNCTION public.open_dispute_case(
  p_target_type TEXT,
  p_order_id UUID DEFAULT NULL,
  p_booking_id UUID DEFAULT NULL,
  p_booking_ref TEXT DEFAULT NULL,
  p_business_id UUID DEFAULT NULL,
  p_reason_code TEXT DEFAULT 'other',
  p_reason_text TEXT DEFAULT '',
  p_requested_refund_amount NUMERIC DEFAULT NULL,
  p_evidence_urls JSONB DEFAULT '[]'::jsonb,
  p_item_summary TEXT DEFAULT NULL
)
RETURNS public.disputes
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_customer_id   UUID := auth.uid();
  v_business_id   UUID := NULL;
  v_order         RECORD;
  v_booking       RECORD;
  v_booking_id    UUID := NULL;
  v_booking_ref   TEXT := p_booking_ref;
  v_existing      public.disputes;
  v_conv_id       UUID;
  v_total_amt     NUMERIC(12, 2) := 0.00;
  v_req_refund    NUMERIC(12, 2) := 0.00;
  v_cust_name     TEXT;
  v_biz_name      TEXT;
  v_owner_id      UUID;
  v_case_no       TEXT;
  v_dispute       public.disputes;
  v_meta          JSONB;
BEGIN
  IF v_customer_id IS NULL THEN
    RAISE EXCEPTION 'Log masuk diperlukan untuk memfailkan pertikaian.';
  END IF;

  IF TRIM(COALESCE(p_reason_text, '')) = '' THEN
    RAISE EXCEPTION 'Sila nyatakan sebab pertikaian dengan jelas.';
  END IF;

  PERFORM public.ensure_user_in_public_users(v_customer_id);
  SELECT COALESCE(NULLIF(TRIM(user_name), ''), user_email, 'Pelanggan Ngam')
  INTO v_cust_name
  FROM public.users WHERE id = v_customer_id;

  IF p_target_type = 'order' THEN
    IF p_order_id IS NULL THEN
      RAISE EXCEPTION 'ID pesanan diperlukan.';
    END IF;
    SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Pesanan tidak ditemui.';
    END IF;
    IF NULLIF(to_jsonb(v_order)->>'owner_user_id', '') IS DISTINCT FROM v_customer_id::TEXT
       AND NULLIF(to_jsonb(v_order)->>'customer_id', '') IS DISTINCT FROM v_customer_id::TEXT
       AND NOT public.is_super_admin() THEN
      RAISE EXCEPTION 'Akses ditolak: Ini bukan pesanan anda.';
    END IF;
    IF LOWER(COALESCE(v_order.payment_status, '')) <> 'paid' THEN
      RAISE EXCEPTION 'Hanya pesanan yang telah dibayar secara sah boleh difailkan pertikaian refund.';
    END IF;
    SELECT * INTO v_existing FROM public.disputes
    WHERE order_id = p_order_id
      AND status IN ('open', 'business_responded', 'escalated', 'under_review')
    LIMIT 1;
    IF FOUND THEN RETURN v_existing; END IF;
    v_business_id := v_order.business_id;
    v_total_amt := GREATEST(0, COALESCE(v_order.total, 0));

    UPDATE public.orders SET status = 'disputed' WHERE id = p_order_id;

  ELSIF p_target_type = 'booking' THEN
    IF p_booking_id IS NOT NULL THEN
      SELECT * INTO v_booking FROM public.bookings WHERE id = p_booking_id FOR UPDATE;
    ELSIF p_booking_ref IS NOT NULL AND TRIM(p_booking_ref) <> '' THEN
      SELECT * INTO v_booking FROM public.bookings
      WHERE booking_metadata->>'booking_id' = TRIM(p_booking_ref)
         OR booking_metadata->>'short_ref' = TRIM(p_booking_ref)
      FOR UPDATE;
    END IF;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Tempahan tidak ditemui. Pertikaian memerlukan rekod tempahan yang sah.';
    END IF;

    IF v_booking.customer_id IS DISTINCT FROM v_customer_id
       AND NULLIF(v_booking.booking_metadata->>'customer_auth_id', '') IS DISTINCT FROM v_customer_id::TEXT
       AND NOT public.is_super_admin() THEN
      RAISE EXCEPTION 'Akses ditolak: Ini bukan tempahan anda.';
    END IF;

    v_meta := COALESCE(v_booking.booking_metadata, '{}'::jsonb);
    IF LOWER(COALESCE(v_meta->>'payment_status', '')) <> 'paid' THEN
      RAISE EXCEPTION 'Hanya tempahan yang telah dibayar secara sah boleh difailkan pertikaian refund.';
    END IF;

    v_booking_id := v_booking.id;
    v_booking_ref := COALESCE(NULLIF(TRIM(p_booking_ref), ''), v_meta->>'short_ref', v_meta->>'booking_id');
    SELECT * INTO v_existing FROM public.disputes
    WHERE booking_id = v_booking.id
      AND status IN ('open', 'business_responded', 'escalated', 'under_review')
    LIMIT 1;
    IF FOUND THEN RETURN v_existing; END IF;

    v_business_id := v_booking.business_id;
    v_total_amt := GREATEST(0, COALESCE(v_booking.total_price, 0));

    UPDATE public.bookings
    SET status = 'disputed',
        booking_metadata = v_meta || jsonb_build_object(
          'is_disputed', true,
          'dispute_type', p_reason_code,
          'dispute_reason', p_reason_text,
          'dispute_date', NOW()
        )
    WHERE id = v_booking.id;
  ELSE
    RAISE EXCEPTION 'Jenis pertikaian tidak sah: %', p_target_type;
  END IF;

  v_req_refund := LEAST(GREATEST(COALESCE(p_requested_refund_amount, v_total_amt), 0), v_total_amt);

  SELECT business_name, owner_user_id INTO v_biz_name, v_owner_id
  FROM public.businesses WHERE id = v_business_id;

  IF v_owner_id IS NOT NULL THEN
    PERFORM public.ensure_user_in_public_users(v_owner_id);
  END IF;

  SELECT c.id INTO v_conv_id
  FROM public.conversations c
  WHERE (
    (c.user1_id = v_customer_id AND (c.user2_id = v_owner_id OR EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = v_business_id AND tm.user_id = c.user2_id)))
    OR
    (c.user2_id = v_customer_id AND (c.user1_id = v_owner_id OR EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = v_business_id AND tm.user_id = c.user1_id)))
  )
  ORDER BY c.updated_at DESC
  LIMIT 1;

  IF v_conv_id IS NULL AND v_owner_id IS NOT NULL AND v_owner_id <> v_customer_id THEN
    INSERT INTO public.conversations (user1_id, user2_id, updated_at)
    VALUES (v_customer_id, v_owner_id, NOW())
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_conv_id;
  END IF;

  v_case_no := 'DSP-' || TO_CHAR(NOW(), 'YYMMDD') || '-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::text, '-', ''), 1, 5));

  INSERT INTO public.disputes (
    case_number, target_type, order_id, booking_id, booking_ref, business_id,
    customer_id, conversation_id, customer_name, business_name, item_summary,
    reason_code, reason_text, total_amount, requested_refund_amount,
    customer_evidence_urls, status, response_deadline_at
  ) VALUES (
    v_case_no, p_target_type, p_order_id, v_booking_id, v_booking_ref, v_business_id,
    v_customer_id, v_conv_id, COALESCE(v_cust_name, 'Pelanggan Ngam'),
    COALESCE(v_biz_name, 'Peniaga Ngam'),
    COALESCE(NULLIF(TRIM(p_item_summary), ''), CASE WHEN p_target_type = 'order' THEN 'Pesanan Produk' ELSE 'Tempahan Servis' END),
    p_reason_code, TRIM(p_reason_text), v_total_amt, v_req_refund,
    COALESCE(p_evidence_urls, '[]'::jsonb), 'open', NOW() + INTERVAL '48 hours'
  )
  RETURNING * INTO v_dispute;

  INSERT INTO public.dispute_messages (dispute_id, sender_id, sender_role, sender_name, message, attachments)
  VALUES
    (v_dispute.id, NULL, 'system', 'Ngam Dispute Center',
     'Kes pertikaian #' || v_case_no || ' dibuka. Dana pesanan/tempahan sebanyak RM ' || TO_CHAR(v_req_refund, 'FM999990.00') || ' dibekukan sementara. Pihak kedai mempunyai 48 jam untuk memberi maklum balas.', '[]'::jsonb),
    (v_dispute.id, v_customer_id, 'customer', COALESCE(v_cust_name, 'Pelanggan'), TRIM(p_reason_text), COALESCE(p_evidence_urls, '[]'::jsonb));

  RETURN v_dispute;
END;
$$;

CREATE OR REPLACE FUNCTION public.respond_dispute_case(
  p_dispute_id UUID,
  p_action TEXT,
  p_response_text TEXT DEFAULT '',
  p_evidence_urls JSONB DEFAULT '[]'::jsonb
)
RETURNS public.disputes
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid           UUID := auth.uid();
  v_dispute       public.disputes;
  v_biz_name      TEXT;
  v_refund_amt    NUMERIC(12, 2);
  v_refund_cents  BIGINT;
  v_curr_cents    BIGINT := 0;
  v_new_cents     BIGINT := 0;
  v_paid_verified BOOLEAN := FALSE;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT * INTO v_dispute FROM public.disputes WHERE id = p_dispute_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Kes pertikaian tidak ditemui.';
  END IF;

  IF NOT public.is_active_staff_of(v_dispute.business_id)
     AND NOT EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = v_dispute.business_id AND b.owner_user_id = v_uid)
     AND NOT public.is_super_admin() THEN
    RAISE EXCEPTION 'Akses ditolak: Hanya pemilik atau staf kedai boleh membalas kes ini.';
  END IF;

  IF v_dispute.status NOT IN ('open', 'business_responded', 'escalated', 'under_review') THEN
    RAISE EXCEPTION 'Kes pertikaian ini telah pun diselesaikan.';
  END IF;

  v_biz_name := COALESCE(v_dispute.business_name, 'Pihak Kedai');

  IF p_action = 'agree_refund' THEN
    IF v_dispute.order_id IS NOT NULL THEN
      SELECT EXISTS (
        SELECT 1 FROM public.orders
        WHERE id = v_dispute.order_id AND LOWER(COALESCE(payment_status, '')) = 'paid'
      ) INTO v_paid_verified;
    ELSIF v_dispute.booking_id IS NOT NULL THEN
      SELECT EXISTS (
        SELECT 1 FROM public.bookings
        WHERE id = v_dispute.booking_id AND LOWER(COALESCE(booking_metadata->>'payment_status', '')) = 'paid'
      ) INTO v_paid_verified;
    END IF;

    IF NOT v_paid_verified THEN
      RAISE EXCEPTION 'Refund automatik tidak dibenarkan kerana transaksi asal belum disahkan dibayar.';
    END IF;

    v_refund_amt := LEAST(
      GREATEST(0, COALESCE(v_dispute.requested_refund_amount, v_dispute.total_amount, 0)),
      GREATEST(0, COALESCE(v_dispute.total_amount, 0))
    );
    v_refund_cents := ROUND(v_refund_amt * 100)::bigint;

    IF v_refund_amt > 0 THEN
      SELECT COALESCE(available_balance_cents, 0) INTO v_curr_cents
      FROM public.merchant_balances
      WHERE business_id = v_dispute.business_id
      FOR UPDATE;

      IF NOT FOUND OR v_curr_cents < v_refund_cents THEN
        RAISE EXCEPTION 'Baki tersedia kedai tidak mencukupi untuk refund automatik. Sila eskalasi kes kepada Mediator Admin Ngam.';
      END IF;

      v_new_cents := v_curr_cents - v_refund_cents;
      UPDATE public.merchant_balances
      SET available_balance_cents = v_new_cents, updated_at = NOW()
      WHERE business_id = v_dispute.business_id;

      INSERT INTO public.merchant_ledger_entries (
        business_id, entry_type, amount_cents, balance_after_cents,
        reference_type, reference_id, description, metadata
      ) VALUES (
        v_dispute.business_id, 'dispute_refund', -v_refund_cents, v_new_cents,
        v_dispute.target_type, COALESCE(v_dispute.order_id::text, v_dispute.booking_id::text, v_dispute.id::text),
        'Peniaga bersetuju refund pertikaian #' || v_dispute.case_number,
        jsonb_build_object('case_number', v_dispute.case_number, 'refund_cents', v_refund_cents)
      );

      UPDATE public.users
      SET user_balance = COALESCE(user_balance, 0) + v_refund_amt
      WHERE id = v_dispute.customer_id;

      INSERT INTO public.wallet_transactions (user_id, type, amount, reference_id)
      VALUES (v_dispute.customer_id, 'refund', v_refund_amt, v_dispute.case_number);
    END IF;

    IF v_dispute.order_id IS NOT NULL THEN
      UPDATE public.orders SET status = 'refunded', payment_status = 'refunded' WHERE id = v_dispute.order_id;
    END IF;
    IF v_dispute.booking_id IS NOT NULL THEN
      UPDATE public.bookings
      SET status = 'cancelled',
          booking_metadata = COALESCE(booking_metadata, '{}'::jsonb) || jsonb_build_object(
            'payment_status', 'refunded',
            'dispute_resolution', 'merchant_agreed_refund',
            'resolved_at', NOW()
          )
      WHERE id = v_dispute.booking_id;
    END IF;

    UPDATE public.disputes
    SET status = 'resolved_refund_full',
        resolution_type = 'merchant_agreed_refund',
        approved_refund_amount = v_refund_amt,
        merchant_release_amount = 0.00,
        business_response_text = COALESCE(NULLIF(TRIM(p_response_text), ''), business_response_text),
        business_responded_at = NOW(),
        resolved_at = NOW()
    WHERE id = p_dispute_id
    RETURNING * INTO v_dispute;

    INSERT INTO public.dispute_messages (dispute_id, sender_id, sender_role, sender_name, message)
    VALUES (p_dispute_id, NULL, 'system', 'Ngam Dispute Center',
      v_biz_name || ' bersetuju dengan bayaran balik penuh RM ' || TO_CHAR(v_refund_amt, 'FM999990.00') || ' ke Ngam Wallet pelanggan. Kes ditutup.');
    RETURN v_dispute;

  ELSIF p_action = 'escalate' THEN
    UPDATE public.disputes
    SET status = 'escalated',
        escalated_by = v_uid,
        escalated_at = NOW(),
        business_response_text = COALESCE(NULLIF(TRIM(p_response_text), ''), business_response_text),
        business_evidence_urls = COALESCE(business_evidence_urls, '[]'::jsonb) || COALESCE(p_evidence_urls, '[]'::jsonb),
        business_responded_at = COALESCE(business_responded_at, NOW())
    WHERE id = p_dispute_id
    RETURNING * INTO v_dispute;

    INSERT INTO public.dispute_messages (dispute_id, sender_id, sender_role, sender_name, message)
    VALUES (p_dispute_id, NULL, 'system', 'Ngam Dispute Center',
      v_biz_name || ' telah memanggil Admin Ngam (Mediator) untuk menyemak bukti dan membuat keputusan muktamad.');
    RETURN v_dispute;

  ELSE
    IF TRIM(COALESCE(p_response_text, '')) = '' AND jsonb_array_length(COALESCE(p_evidence_urls, '[]'::jsonb)) = 0 THEN
      RAISE EXCEPTION 'Sila masukkan penjelasan atau muat naik bukti balas.';
    END IF;

    UPDATE public.disputes
    SET status = CASE WHEN status IN ('escalated', 'under_review') THEN status ELSE 'business_responded' END,
        business_response_text = TRIM(COALESCE(p_response_text, '')),
        business_evidence_urls = COALESCE(business_evidence_urls, '[]'::jsonb) || COALESCE(p_evidence_urls, '[]'::jsonb),
        business_responded_at = NOW()
    WHERE id = p_dispute_id
    RETURNING * INTO v_dispute;

    INSERT INTO public.dispute_messages (dispute_id, sender_id, sender_role, sender_name, message, attachments)
    VALUES (p_dispute_id, v_uid, 'business', v_biz_name,
      COALESCE(NULLIF(TRIM(p_response_text), ''), 'Mengemukakan bukti balas pihak kedai.'),
      COALESCE(p_evidence_urls, '[]'::jsonb));
    RETURN v_dispute;
  END IF;
END;
$$;

-- ==============================================================================
-- 3. [C4 & H7] PENGAWAL KOLUM `team_members` & `messages`
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.guard_team_member_self_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN NEW;
  END IF;

  IF NOT public.is_business_manager(OLD.business_id) THEN
    IF NEW.role IS DISTINCT FROM OLD.role
       OR NEW.business_id IS DISTINCT FROM OLD.business_id
       OR NEW.status IS DISTINCT FROM OLD.status
       OR NEW.staff_code IS DISTINCT FROM OLD.staff_code
       OR (OLD.user_id IS NOT NULL AND NEW.user_id IS DISTINCT FROM OLD.user_id)
       OR (OLD.user_id IS NULL AND NEW.user_id IS DISTINCT FROM auth.uid()) THEN
      RAISE EXCEPTION 'Pelanggaran Keselamatan: Staf tidak dibenarkan mengubah peranan, status, kod staf, atau perniagaan sendiri.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_team_member_self_update ON public.team_members;
CREATE TRIGGER trg_guard_team_member_self_update
BEFORE UPDATE ON public.team_members
FOR EACH ROW
EXECUTE FUNCTION public.guard_team_member_self_update();

CREATE OR REPLACE FUNCTION public.guard_message_content_immutability()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') OR public.is_super_admin() THEN
    RETURN NEW;
  END IF;

  IF NEW.conversation_id IS DISTINCT FROM OLD.conversation_id
     OR NEW.sender_id IS DISTINCT FROM OLD.sender_id
     OR (OLD.sender_id IS DISTINCT FROM auth.uid() AND (
       NEW.content IS DISTINCT FROM OLD.content
       OR NEW.image_url IS DISTINCT FROM OLD.image_url
       OR NEW.message_type IS DISTINCT FROM OLD.message_type
       OR NEW.file_name IS DISTINCT FROM OLD.file_name
       OR NEW.file_size IS DISTINCT FROM OLD.file_size
       OR NEW.reply_to_message IS DISTINCT FROM OLD.reply_to_message
     )) THEN
    RAISE EXCEPTION 'Pelanggaran Keselamatan: Kandungan mesej pihak lain tidak boleh dipinda.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_message_content_immutability ON public.messages;
CREATE TRIGGER trg_guard_message_content_immutability
BEFORE UPDATE ON public.messages
FOR EACH ROW
EXECUTE FUNCTION public.guard_message_content_immutability();

-- ==============================================================================
-- 4. [C3, C7, H5, H6, H8, M2] PERKETAT FUNGSI RPC BERISIKO TINGGI
-- ==============================================================================

-- 4A. [C7] `update_conversation_task_message`
CREATE OR REPLACE FUNCTION public.update_conversation_task_message(
  p_conversation_id UUID,
  p_sender_id UUID,
  p_message_content TEXT,
  p_gig_id UUID DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid UUID := auth.uid();
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  IF p_sender_id IS DISTINCT FROM v_uid AND NOT public.is_super_admin() THEN
    RAISE EXCEPTION 'Forbidden: sender mismatch' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.conversations c
    WHERE c.id = p_conversation_id
      AND (
        c.user1_id = v_uid
        OR c.user2_id = v_uid
        OR (c.business_id IS NOT NULL AND public.is_active_staff_of(c.business_id))
        OR public.is_super_admin()
      )
  ) THEN
    RAISE EXCEPTION 'Forbidden: not a participant of this conversation' USING ERRCODE = '42501';
  END IF;

  UPDATE public.conversations
  SET last_message = p_message_content,
      last_message_sender_id = v_uid,
      last_message_is_read = false,
      updated_at = NOW()
  WHERE id = p_conversation_id;
END;
$$;

-- 4B. [H5] `expire_unpaid_orders`
CREATE OR REPLACE FUNCTION public.expire_unpaid_orders(p_hold_minutes INTEGER DEFAULT 60)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_role TEXT := COALESCE(current_setting('request.jwt.claim.role', true), '');
  v_hold_mins INTEGER := CASE
    WHEN v_role = 'service_role' THEN GREATEST(5, COALESCE(p_hold_minutes, 60))
    ELSE GREATEST(60, COALESCE(p_hold_minutes, 60))
  END;
  v_order RECORD;
  v_expired_count INTEGER := 0;
  v_restored_count INTEGER := 0;
  v_restore_res JSONB;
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
    v_clean_notes := TRIM(REGEXP_REPLACE(COALESCE(v_order.notes, ''), '\[Sebab Batal:[^\]]*\]', '', 'gi'));
    v_new_notes := CASE
      WHEN v_clean_notes = '' THEN '[Sebab Batal: Tamat Tempoh Pembayaran 1 Jam (Auto-Expired)]'
      ELSE v_clean_notes || ' [Sebab Batal: Tamat Tempoh Pembayaran 1 Jam (Auto-Expired)]'
    END;

    UPDATE public.orders
    SET status = 'cancelled', notes = v_new_notes
    WHERE id = v_order.id
      AND LOWER(COALESCE(status, '')) = 'pending'
      AND LOWER(COALESCE(payment_status, 'pending')) <> 'paid';

    IF FOUND THEN
      v_expired_count := v_expired_count + 1;
      v_restore_res := public._restore_order_stock_impl(v_order.id);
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

-- 4C. [H6] `request_merchant_payout`: wajib `kyc_status = 'verified'`
CREATE OR REPLACE FUNCTION public.request_merchant_payout(
  p_business_id UUID,
  p_amount_cents BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_owner_id UUID;
  v_kyc_status TEXT;
  v_avail_cents BIGINT;
  v_new_avail_cents BIGINT;
  v_bank_name TEXT;
  v_acc_no TEXT;
  v_acc_holder TEXT;
  v_payout_id UUID;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Pengesahan diperlukan (Unauthenticated).';
  END IF;

  IF p_amount_cents IS NULL OR p_amount_cents < 1000 THEN
    RAISE EXCEPTION 'Amaun pengeluaran minimum ialah RM 10.00 (1000 sen).';
  END IF;

  SELECT owner_user_id, kyc_status INTO v_owner_id, v_kyc_status
  FROM public.businesses
  WHERE id = p_business_id AND status = 'active';

  IF v_owner_id IS NULL OR v_owner_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Akses ditolak: Hanya pemilik sah perniagaan boleh memohon pengeluaran dana.';
  END IF;

  IF COALESCE(v_kyc_status, '') <> 'verified' THEN
    RAISE EXCEPTION 'Pengesahan KYC (e-KYC) yang diluluskan diperlukan sebelum memohon pengeluaran dana.';
  END IF;

  SELECT bank_name, account_number, account_holder
  INTO v_bank_name, v_acc_no, v_acc_holder
  FROM public.business_compliance
  WHERE business_id = p_business_id;

  IF v_bank_name IS NULL OR TRIM(v_bank_name) = '' OR v_acc_no IS NULL OR TRIM(v_acc_no) = '' THEN
    RAISE EXCEPTION 'Sila lengkapkan maklumat akaun bank perniagaan sebelum memohon pengeluaran.';
  END IF;

  INSERT INTO public.merchant_balances (business_id)
  VALUES (p_business_id)
  ON CONFLICT (business_id) DO NOTHING;

  SELECT available_balance_cents INTO v_avail_cents
  FROM public.merchant_balances
  WHERE business_id = p_business_id
  FOR UPDATE;

  IF NOT FOUND OR v_avail_cents < p_amount_cents THEN
    RAISE EXCEPTION 'Baki tidak mencukupi.';
  END IF;

  v_new_avail_cents := v_avail_cents - p_amount_cents;

  UPDATE public.merchant_balances
  SET available_balance_cents = v_new_avail_cents,
      pending_payout_cents = pending_payout_cents + p_amount_cents,
      updated_at = NOW()
  WHERE business_id = p_business_id;

  INSERT INTO public.payout_requests (
    business_id, requested_by_user_id, amount_cents,
    bank_name, bank_account_number, bank_account_holder, status
  ) VALUES (
    p_business_id, auth.uid(), p_amount_cents,
    v_bank_name, v_acc_no, COALESCE(v_acc_holder, ''), 'pending_approval'
  ) RETURNING id INTO v_payout_id;

  INSERT INTO public.merchant_ledger_entries (
    business_id, entry_type, amount_cents, balance_after_cents,
    reference_type, reference_id, description
  ) VALUES (
    p_business_id, 'payout_hold', -p_amount_cents, v_new_avail_cents,
    'payout_request', v_payout_id::text,
    'Permohonan pengeluaran dana (Menunggu semakan & pindahan manual Super Admin)'
  );

  RETURN jsonb_build_object(
    'success', true,
    'payout_request_id', v_payout_id,
    'status', 'pending_approval',
    'amount_cents', p_amount_cents,
    'remaining_balance_cents', v_new_avail_cents
  );
END;
$$;

-- 4D. [H8] Sekat `anon` daripada memanipulasi counter feed (`like` & `save`)
REVOKE EXECUTE ON FUNCTION public.toggle_feed_post_like(UUID, BOOLEAN) FROM anon;
REVOKE EXECUTE ON FUNCTION public.toggle_feed_post_save(UUID, BOOLEAN) FROM anon;

-- 4E. [M2] Kunci `get_db_health_metrics` & `check_is_super_admin`
CREATE OR REPLACE FUNCTION public.get_db_health_metrics()
RETURNS JSON
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_active_conn INT;
  v_max_conn INT;
  v_db_size BIGINT;
  v_cache_hit NUMERIC;
BEGIN
  IF NOT public.is_super_admin() THEN
    RAISE EXCEPTION 'Forbidden: Super Admin required' USING ERRCODE = '42501';
  END IF;

  SELECT count(*) INTO v_active_conn FROM pg_stat_activity WHERE state = 'active';
  SELECT setting::INT INTO v_max_conn FROM pg_settings WHERE name = 'max_connections';
  SELECT pg_database_size(current_database()) INTO v_db_size;

  SELECT CASE WHEN (sum(heap_blks_hit) + sum(heap_blks_read)) > 0
         THEN round((sum(heap_blks_hit)::numeric / (sum(heap_blks_hit) + sum(heap_blks_read))) * 100, 2)
         ELSE 99.5 END
  INTO v_cache_hit
  FROM pg_statio_user_tables;

  RETURN json_build_object(
    'active_connections', COALESCE(v_active_conn, 8),
    'max_connections', COALESCE(v_max_conn, 60),
    'db_size_bytes', COALESCE(v_db_size, 15000000),
    'cache_hit_rate', COALESCE(v_cache_hit, 99.5)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.check_is_super_admin(p_user_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT (p_user_id = auth.uid() OR public.is_super_admin())
    AND EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = p_user_id AND role = 'super_admin');
$$;

-- 4F. [C3 - Persediaan Zero-Downtime] Perketat `lookup_account_by_phone` kepada padanan telefon tepat & buang `name`
--     (Kunci penuh `REVOKE` dijalankan dalam Gelombang 3 selepas Edge Function & klien Flutter siap)
CREATE OR REPLACE FUNCTION public.lookup_account_by_phone(phone_input TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  clean_phone TEXT;
  target_email TEXT;
  masked_email TEXT;
  user_part TEXT;
  domain_part TEXT;
  masked_user TEXT;
BEGIN
  IF phone_input IS NULL OR trim(phone_input) = '' THEN
    RETURN jsonb_build_object('success', false, 'message', 'Sila masukkan nombor telefon yang sah.');
  END IF;

  clean_phone := regexp_replace(phone_input, '[^0-9]', '', 'g');
  IF clean_phone LIKE '60%' THEN
    clean_phone := substring(clean_phone from 3);
  END IF;
  IF clean_phone LIKE '0%' THEN
    clean_phone := substring(clean_phone from 2);
  END IF;

  IF length(clean_phone) < 8 OR length(clean_phone) > 12 THEN
    RETURN jsonb_build_object('success', false, 'message', 'Format nombor telefon tidak sah.');
  END IF;

  SELECT u.user_email INTO target_email
  FROM public.users u
  WHERE u.user_email IS NOT NULL AND u.user_email <> ''
    AND regexp_replace(regexp_replace(COALESCE(u.user_phone, ''), '[^0-9]', '', 'g'), '^(60|0)', '') = clean_phone
  LIMIT 1;

  IF target_email IS NULL THEN
    SELECT COALESCE(NULLIF(au.email, ''), NULLIF(b.business_email, '')) INTO target_email
    FROM public.businesses b
    LEFT JOIN auth.users au ON au.id = b.owner_user_id
    WHERE regexp_replace(regexp_replace(COALESCE(b.business_phone, ''), '[^0-9]', '', 'g'), '^(60|0)', '') = clean_phone
    LIMIT 1;
  END IF;

  IF target_email IS NULL THEN
    SELECT au.email INTO target_email
    FROM auth.users au
    WHERE regexp_replace(regexp_replace(COALESCE(au.phone, ''), '[^0-9]', '', 'g'), '^(60|0)', '') = clean_phone
    LIMIT 1;
  END IF;

  IF target_email IS NULL OR target_email = '' THEN
    RETURN jsonb_build_object('success', false, 'message', 'Tiada akaun dijumpai untuk nombor telefon tersebut.');
  END IF;

  user_part := split_part(target_email, '@', 1);
  domain_part := split_part(target_email, '@', 2);

  IF length(user_part) <= 2 THEN
    masked_user := substring(user_part from 1 for 1) || '***';
  ELSIF length(user_part) <= 4 THEN
    masked_user := substring(user_part from 1 for 1) || '***' || substring(user_part from length(user_part) for 1);
  ELSE
    masked_user := substring(user_part from 1 for 2) || '*****' || substring(user_part from length(user_part) - 1 for 2);
  END IF;

  masked_email := masked_user || '@' || domain_part;

  RETURN jsonb_build_object(
    'success', true,
    'email', target_email,
    'masked_email', masked_email
  );
END;
$$;

-- ==============================================================================
-- 5. [H1, H4, M3, M4, M5/TAMBAHAN D, M7] PERKETAT POLISI RLS & STORAGE
-- ==============================================================================

-- 5A. [H1] Hadkan UPDATE/DELETE pada bucket `chat_images` kepada pemilik objek sahaja + had MIME/saiz
DROP POLICY IF EXISTS "Auth Update Chat Images" ON storage.objects;
DROP POLICY IF EXISTS "Auth Delete Chat Images" ON storage.objects;
DROP POLICY IF EXISTS "Auth Update Own Chat Images" ON storage.objects;
DROP POLICY IF EXISTS "Auth Delete Own Chat Images" ON storage.objects;

CREATE POLICY "Auth Update Own Chat Images"
ON storage.objects FOR UPDATE TO authenticated
USING (bucket_id = 'chat_images' AND owner = auth.uid())
WITH CHECK (bucket_id = 'chat_images' AND owner = auth.uid());

CREATE POLICY "Auth Delete Own Chat Images"
ON storage.objects FOR DELETE TO authenticated
USING (bucket_id = 'chat_images' AND owner = auth.uid());

UPDATE storage.buckets
SET file_size_limit = 10485760,
    allowed_mime_types = ARRAY['image/jpeg', 'image/png', 'image/webp', 'image/gif']
WHERE id IN ('avatars', 'chat_images');

UPDATE storage.buckets
SET file_size_limit = 52428800,
    allowed_mime_types = ARRAY['image/jpeg', 'image/png', 'image/webp', 'image/gif', 'video/mp4', 'video/quicktime', 'application/pdf']
WHERE id = 'business-assets';

-- 5B. [H4] Tutup kebocoran nombor telefon & nama pelanggan pada `queue_tickets` + RPC papan giliran awam tanpa PII
DROP POLICY IF EXISTS "Queue tickets public select" ON public.queue_tickets;
DROP POLICY IF EXISTS "Queue tickets owner staff or own phone select" ON public.queue_tickets;

CREATE POLICY "Queue tickets owner staff or own phone select"
ON public.queue_tickets
FOR SELECT
TO authenticated
USING (
  public.is_business_owner_or_staff(business_id)
  OR EXISTS (
    SELECT 1 FROM public.users u
    WHERE u.id = (SELECT auth.uid())
      AND NULLIF(regexp_replace(COALESCE(u.user_phone, '')::text, '[^0-9]', '', 'g'), '') IS NOT NULL
      AND right(regexp_replace(COALESCE(u.user_phone, '')::text, '[^0-9]', '', 'g'), 9)
        = right(regexp_replace(COALESCE(queue_tickets.phone_number, ''), '[^0-9]', '', 'g'), 9)
  )
);

CREATE OR REPLACE FUNCTION public.get_public_queue_board(p_business_id UUID)
RETURNS TABLE (
  id UUID,
  ticket_number TEXT,
  service_name TEXT,
  station_or_chair TEXT,
  status TEXT,
  estimated_wait_minutes INTEGER,
  called_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT qt.id, qt.ticket_number, qt.service_name, qt.station_or_chair,
         qt.status, qt.estimated_wait_minutes, qt.called_at, qt.created_at
  FROM public.queue_tickets qt
  WHERE qt.business_id = p_business_id
    AND qt.status IN ('waiting', 'calling', 'serving')
    AND qt.created_at >= (NOW() - INTERVAL '24 hours')
  ORDER BY qt.created_at ASC;
$$;

REVOKE ALL ON FUNCTION public.get_public_queue_board(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_queue_board(UUID) TO anon, authenticated, service_role;

-- 5C. [M3] Buang polisi duplikat longgar pada `audit_logs`
DROP POLICY IF EXISTS "Business owner and staff can view own audit logs" ON public.audit_logs;
DROP POLICY IF EXISTS "Business owner and staff can insert own audit logs" ON public.audit_logs;

-- 5D. [M4] Sekat staf biasa daripada membaca `business_integrations` & `monthly_payrolls`
DROP POLICY IF EXISTS "Business integrations owner and staff read" ON public.business_integrations;
DROP POLICY IF EXISTS "Business integrations owner and manager read" ON public.business_integrations;

CREATE POLICY "Business integrations owner and manager read"
ON public.business_integrations
FOR SELECT
TO authenticated
USING (
  public.is_business_manager(business_id)
);

DROP POLICY IF EXISTS "Monthly payrolls read" ON public.monthly_payrolls;
DROP POLICY IF EXISTS "Monthly payrolls manager read" ON public.monthly_payrolls;

CREATE POLICY "Monthly payrolls manager read"
ON public.monthly_payrolls
FOR SELECT
TO authenticated
USING (
  public.is_business_payroll_manager(business_id) OR public.is_super_admin()
);

-- 5E. [M5 / TAMBAHAN D] Ketatkan polisi `INSERT` pada `public.notifications`
DROP POLICY IF EXISTS "Business owners and managers can insert notifications" ON public.notifications;

CREATE POLICY "Business owners and managers can insert notifications"
ON public.notifications
FOR INSERT
TO authenticated
WITH CHECK (
  user_id = (SELECT auth.uid())
  OR public.is_super_admin()
  OR (
    business_id IS NOT NULL
    AND public.is_business_manager(business_id)
    AND (
      EXISTS (
        SELECT 1 FROM public.orders o
        WHERE o.business_id = notifications.business_id
          AND (o.customer_id = notifications.user_id OR o.owner_user_id = notifications.user_id)
      )
      OR EXISTS (
        SELECT 1 FROM public.bookings b
        WHERE b.business_id = notifications.business_id
          AND b.customer_id = notifications.user_id
      )
      OR EXISTS (
        SELECT 1 FROM public.conversations c
        WHERE c.business_id = notifications.business_id
          AND (c.user1_id = notifications.user_id OR c.user2_id = notifications.user_id)
      )
      OR EXISTS (
        SELECT 1 FROM public.team_members tm
        WHERE tm.business_id = notifications.business_id
          AND tm.user_id = notifications.user_id
      )
      OR EXISTS (
        SELECT 1 FROM public.businesses biz
        WHERE biz.id = notifications.business_id
          AND biz.owner_user_id = notifications.user_id
      )
    )
  )
);

-- 5F. [M7] Buang GRANT SELECT `anon` yang tidak diperlukan pada `voucher_usages`
REVOKE SELECT ON public.voucher_usages FROM anon;

-- ==============================================================================
-- 6. [M1] STANDARDKAN `SET search_path = ..., pg_temp` PADA SEMUA FUNGSI `public`
-- ==============================================================================
DO $$
DECLARE
  r RECORD;
  v_new_sp TEXT;
BEGIN
  FOR r IN
    SELECT
      p.oid,
      p.oid::regprocedure AS sig,
      p.proname,
      COALESCE(
        (SELECT substring(cfg FROM '^search_path=(.*)$')
         FROM unnest(COALESCE(p.proconfig, ARRAY[]::text[])) cfg
         WHERE cfg LIKE 'search_path=%'
         LIMIT 1),
        'public'
      ) AS curr_sp
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prokind = 'f'
  LOOP
    IF position('pg_temp' IN r.curr_sp) = 0 THEN
      v_new_sp := r.curr_sp || ', pg_temp';
      EXECUTE format('ALTER FUNCTION %s SET search_path = %s', r.sig, v_new_sp);
    END IF;
  END LOOP;
END $$;

COMMIT;

NOTIFY pgrst, 'reload schema';
