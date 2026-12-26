-- ==============================================================================
-- SECURITY PATCH: ACCOUNT DELETION & CLIENT ERROR MONITORING
-- Tarikh : 2026-12-26
-- Fail   : 20261226_prelaunch_account_deletion_and_error_logs.sql
-- ==============================================================================
-- Merangkumi 2 komponen wajib pra-pelancaran untuk ekosistem Ngam:
--   1. `public.prepare_user_account_deletion(p_user_id UUID)`
--      - RPC SECURITY DEFINER (eksklusif untuk `service_role` melalui Edge Function
--        `delete-account`) untuk pemadaman akaun mematuhi PDPA, Google Play &
--        Apple App Store sambil melindungi rekod lejar kewangan (fintech-safe).
--   2. `public.client_error_logs` + `public.log_client_error(...)`
--      - Sistem pemantauan ralat / crash terbina dalam (Flutter Web, Android & iOS)
--        dengan sekatan saiz, RLS ketat (hanya Super Admin boleh baca), dan had
--        kadar (rate limit) supaya bebas spam.
-- ==============================================================================

-- ==============================================================================
-- BAHAGIAN 1: PEMADAMAN AKAUN SELAMAT (PDPA + FINTECH-SAFE)
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.prepare_user_account_deletion(p_user_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_biz_ids UUID[];
  v_has_active_money BOOLEAN := FALSE;
  v_has_pending_payout BOOLEAN := FALSE;
  v_has_active_bookings BOOLEAN := FALSE;
  v_has_active_orders BOOLEAN := FALSE;
  v_has_financial_history BOOLEAN := FALSE;
  v_has_is_published BOOLEAN := FALSE;
BEGIN
  IF p_user_id IS NULL THEN
    RETURN jsonb_build_object(
      'ok', FALSE,
      'code', 'invalid_user',
      'message', 'ID pengguna tidak sah.'
    );
  END IF;

  -- Kumpul semua kedai milik pengguna (jika ada)
  SELECT COALESCE(array_agg(id), ARRAY[]::UUID[])
  INTO v_biz_ids
  FROM public.businesses
  WHERE owner_user_id = p_user_id;

  -- 1. Sekat jika ada baki kewangan atau payout belum selesai (Fintech Guard)
  IF array_length(v_biz_ids, 1) IS NOT NULL THEN
    IF to_regclass('public.merchant_balances') IS NOT NULL THEN
      SELECT EXISTS (
        SELECT 1
        FROM public.merchant_balances
        WHERE business_id = ANY(v_biz_ids)
          AND (available_balance_cents > 0 OR pending_payout_cents > 0)
      ) INTO v_has_active_money;
    END IF;

    IF to_regclass('public.payout_requests') IS NOT NULL THEN
      SELECT EXISTS (
        SELECT 1
        FROM public.payout_requests
        WHERE (business_id = ANY(v_biz_ids) OR requested_by_user_id = p_user_id)
          AND status IN ('pending_approval', 'approved_processing')
      ) INTO v_has_pending_payout;
    END IF;
  END IF;

  IF v_has_active_money OR v_has_pending_payout THEN
    RETURN jsonb_build_object(
      'ok', FALSE,
      'code', 'active_balance',
      'message', 'Akaun masih mempunyai baki jualan atau pengeluaran (payout) yang belum selesai. Sila keluarkan baki terlebih dahulu sebelum memadam akaun.'
    );
  END IF;

  -- 2. Sekat jika ada tempahan Penginapan/Servis yang masih aktif
  IF to_regclass('public.bookings') IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.bookings
      WHERE (
        customer_id = p_user_id
        OR (array_length(v_biz_ids, 1) IS NOT NULL AND business_id = ANY(v_biz_ids))
      )
      AND status IN ('holding', 'pending', 'confirmed', 'in_progress')
      AND booking_date >= (CURRENT_DATE - INTERVAL '1 day')
    ) INTO v_has_active_bookings;

    IF v_has_active_bookings THEN
      RETURN jsonb_build_object(
        'ok', FALSE,
        'code', 'active_bookings',
        'message', 'Akaun masih mempunyai tempahan aktif. Sila selesaikan atau batalkan tempahan tersebut terlebih dahulu.'
      );
    END IF;
  END IF;

  -- 3. Sekat jika ada pesanan sedang diproses
  IF to_regclass('public.orders') IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.orders
      WHERE (
        customer_id = p_user_id
        OR owner_user_id = p_user_id
        OR (array_length(v_biz_ids, 1) IS NOT NULL AND business_id = ANY(v_biz_ids))
      )
      AND status IN ('pending', 'preparing', 'ready')
    ) INTO v_has_active_orders;

    IF v_has_active_orders THEN
      RETURN jsonb_build_object(
        'ok', FALSE,
        'code', 'active_orders',
        'message', 'Akaun masih mempunyai pesanan yang belum selesai. Sila selesaikan pesanan terlebih dahulu.'
      );
    END IF;
  END IF;

  -- 4. Semak sama ada peniaga mempunyai sejarah lejar kewangan / payout (wajib disimpan untuk audit/cukai)
  IF array_length(v_biz_ids, 1) IS NOT NULL THEN
    IF to_regclass('public.merchant_ledger_entries') IS NOT NULL THEN
      SELECT EXISTS (
        SELECT 1
        FROM public.merchant_ledger_entries
        WHERE business_id = ANY(v_biz_ids)
      ) INTO v_has_financial_history;
    END IF;

    IF NOT v_has_financial_history AND to_regclass('public.payout_requests') IS NOT NULL THEN
      SELECT EXISTS (
        SELECT 1
        FROM public.payout_requests
        WHERE business_id = ANY(v_biz_ids) OR requested_by_user_id = p_user_id
      ) INTO v_has_financial_history;
    END IF;
  END IF;

  -- 5. Anonymize sejarah pesanan & tempahan pelanggan supaya rekod peniaga kekal utuh
  IF to_regclass('public.orders') IS NOT NULL THEN
    UPDATE public.orders
    SET customer_id = NULL,
        customer_name = 'Pengguna Dipadam'
    WHERE customer_id = p_user_id;
  END IF;

  IF to_regclass('public.bookings') IS NOT NULL THEN
    UPDATE public.bookings
    SET customer_id = NULL,
        customer_name = 'Pengguna Dipadam'
    WHERE customer_id = p_user_id;
  END IF;

  -- 6. Bersihkan maklumat peribadi (PII) & token notifikasi pada `public.users`
  IF to_regclass('public.users') IS NOT NULL THEN
    UPDATE public.users
    SET user_name = 'Pengguna Dipadam',
        user_email = NULL,
        user_phone = NULL,
        user_bio = NULL,
        user_address = NULL,
        user_address_lat = NULL,
        user_address_lng = NULL,
        user_avatar_url = NULL,
        user_fcm_token = NULL,
        updated_at = NOW()
    WHERE id = p_user_id;
  END IF;

  -- 7. Urus rekod kedai milik pengguna
  IF array_length(v_biz_ids, 1) IS NOT NULL THEN
    IF v_has_financial_history THEN
      -- Kekalkan baris lejar kewangan tetapi gantung & nyahsiar kedai + buang PII
      SELECT EXISTS (
        SELECT 1
        FROM information_schema.columns
        WHERE table_schema = 'public'
          AND table_name = 'businesses'
          AND column_name = 'is_published'
      ) INTO v_has_is_published;

      UPDATE public.businesses
      SET status = 'suspended',
          business_email = NULL,
          business_phone = NULL,
          business_logo_url = NULL,
          business_cover_url = NULL
      WHERE id = ANY(v_biz_ids);

      IF v_has_is_published THEN
        EXECUTE 'UPDATE public.businesses SET is_published = FALSE WHERE id = ANY($1)'
        USING v_biz_ids;
      END IF;

      RETURN jsonb_build_object(
        'ok', TRUE,
        'mode', 'anonymize_and_ban',
        'message', 'Data peribadi dibersihkan dan akaun sedia dinyahaktifkan secara kekal.'
      );
    ELSE
      -- Kedai kosong tanpa sejarah kewangan: padam baki RM 0 & baris kedai
      IF to_regclass('public.merchant_balances') IS NOT NULL THEN
        DELETE FROM public.merchant_balances WHERE business_id = ANY(v_biz_ids);
      END IF;
      DELETE FROM public.businesses WHERE id = ANY(v_biz_ids);
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'mode', 'hard_delete',
    'message', 'Akaun sedia untuk dipadamkan secara kekal.'
  );
END;
$$;

REVOKE ALL ON FUNCTION public.prepare_user_account_deletion(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.prepare_user_account_deletion(UUID) TO service_role;


-- ==============================================================================
-- BAHAGIAN 2: PEMANTAUAN RALAT & CRASH KLIEN (`client_error_logs`)
-- ==============================================================================

CREATE TABLE IF NOT EXISTS public.client_error_logs (
  id            BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  app_name      TEXT NOT NULL CHECK (app_name IN ('ngam', 'ngam_business', 'ngam_admin', 'ngam_teams')),
  app_version   TEXT NOT NULL DEFAULT '',
  platform      TEXT NOT NULL DEFAULT 'unknown' CHECK (platform IN ('web', 'android', 'ios', 'macos', 'windows', 'linux', 'unknown')),
  error_type    TEXT NOT NULL DEFAULT 'runtime',
  error_message TEXT NOT NULL,
  stack_trace   TEXT,
  route         TEXT,
  user_id       UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  metadata      JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_client_error_logs_created_at
  ON public.client_error_logs(created_at DESC);

CREATE INDEX IF NOT EXISTS idx_client_error_logs_app_created
  ON public.client_error_logs(app_name, created_at DESC);

ALTER TABLE public.client_error_logs ENABLE ROW LEVEL SECURITY;

-- Hanya Super Admin / service_role boleh melihat & mengurus log ralat
DO $$ BEGIN
  DROP POLICY IF EXISTS "Super admins can view client error logs" ON public.client_error_logs;
  DROP POLICY IF EXISTS "Super admins can delete client error logs" ON public.client_error_logs;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

CREATE POLICY "Super admins can view client error logs"
  ON public.client_error_logs FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.id = auth.uid() AND u.role = 'admin'
    )
    OR COALESCE((auth.jwt() -> 'app_metadata' ->> 'role'), '') IN ('admin', 'super_admin')
  );

CREATE POLICY "Super admins can delete client error logs"
  ON public.client_error_logs FOR DELETE TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.id = auth.uid() AND u.role = 'admin'
    )
    OR COALESCE((auth.jwt() -> 'app_metadata' ->> 'role'), '') IN ('admin', 'super_admin')
  );

-- RPC selamat untuk klien log ralat (terkawal saiz & rate-limited 100/minit)
CREATE OR REPLACE FUNCTION public.log_client_error(
  p_app_name      TEXT,
  p_app_version   TEXT DEFAULT '',
  p_platform      TEXT DEFAULT 'unknown',
  p_error_type    TEXT DEFAULT 'runtime',
  p_error_message TEXT DEFAULT '',
  p_stack_trace   TEXT DEFAULT NULL,
  p_route         TEXT DEFAULT NULL,
  p_metadata      JSONB DEFAULT '{}'::jsonb
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_app TEXT;
  v_plat TEXT;
  v_recent_count INTEGER := 0;
BEGIN
  v_app := LOWER(TRIM(COALESCE(p_app_name, '')));
  IF v_app NOT IN ('ngam', 'ngam_business', 'ngam_admin', 'ngam_teams') THEN
    RETURN FALSE;
  END IF;

  IF TRIM(COALESCE(p_error_message, '')) = '' THEN
    RETURN FALSE;
  END IF;

  v_plat := LOWER(TRIM(COALESCE(p_platform, 'unknown')));
  IF v_plat NOT IN ('web', 'android', 'ios', 'macos', 'windows', 'linux', 'unknown') THEN
    v_plat := 'unknown';
  END IF;

  -- Had kadar global ringan untuk elak lambakan log daripada gelung ralat
  SELECT COUNT(*)
  INTO v_recent_count
  FROM public.client_error_logs
  WHERE created_at >= NOW() - INTERVAL '1 minute';

  IF v_recent_count >= 120 THEN
    RETURN FALSE;
  END IF;

  INSERT INTO public.client_error_logs (
    app_name,
    app_version,
    platform,
    error_type,
    error_message,
    stack_trace,
    route,
    user_id,
    metadata
  ) VALUES (
    v_app,
    LEFT(COALESCE(p_app_version, ''), 40),
    v_plat,
    LEFT(COALESCE(p_error_type, 'runtime'), 40),
    LEFT(p_error_message, 1000),
    CASE WHEN p_stack_trace IS NULL THEN NULL ELSE LEFT(p_stack_trace, 4000) END,
    CASE WHEN p_route IS NULL THEN NULL ELSE LEFT(p_route, 255) END,
    auth.uid(),
    COALESCE(p_metadata, '{}'::jsonb)
  );

  RETURN TRUE;
END;
$$;

REVOKE ALL ON FUNCTION public.log_client_error(TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.log_client_error(TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, JSONB) TO anon, authenticated, service_role;

-- Indeks pantas untuk carian token FCM dalam `send-notification`
CREATE INDEX IF NOT EXISTS idx_users_fcm_token_not_null
  ON public.users(id)
  WHERE user_fcm_token IS NOT NULL;
