-- ==============================================================================
-- WALLET & POINTS: NGAM COINS LEDGER, ATOMIC RPC & CHECKOUT ACCOUNTING
-- Tarikh : 2026-12-31
-- Fail   : 20261231_ngam_coins_wallet_and_checkout.sql
-- ==============================================================================
-- Tujuan:
-- 1. Membina sistem dompet ganjaran "Ngam Coins" (gaya Shopee Coins) yang selamat:
--    - Kadar nilai: 100 Ngam Coins = RM 1.00 (1 Coin = RM 0.01)
--    - Kadar kumpul: RM 1 = 1 Coin (1% pulangan daripada pesanan / tempahan / e-resit)
--    - Had tebus checkout: Maksimum 10% daripada subtotal dan had siling 500 Coins (RM 5.00)
-- 2. Menyimpan baki & lejar transaksi dalam pangkalan data dengan RLS ketat
--    (pelanggan hanya boleh BACA rekod sendiri; semua penulisan melalui RPC atomik
--    SECURITY DEFINER).
-- 3. Menambah kolum perakaunan `coins_used` & `coin_discount_cents` pada `orders`
--    dan `bookings` supaya subsidi Coins platform diasingkan daripada payout peniaga.
-- Idempotent: selamat dijalankan berulang kali.

BEGIN;

-- ==============================================================================
-- 1. JADUAL BAKI & LEJAR NGAM COINS
-- ==============================================================================

CREATE TABLE IF NOT EXISTS public.user_coin_balances (
  user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  balance INTEGER NOT NULL DEFAULT 0,
  lifetime_earned INTEGER NOT NULL DEFAULT 0,
  lifetime_spent INTEGER NOT NULL DEFAULT 0,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'user_coin_balances_non_negative'
      AND conrelid = 'public.user_coin_balances'::regclass
  ) THEN
    ALTER TABLE public.user_coin_balances
      ADD CONSTRAINT user_coin_balances_non_negative
      CHECK (balance >= 0 AND lifetime_earned >= 0 AND lifetime_spent >= 0);
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.coin_transactions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  type TEXT NOT NULL,
  amount INTEGER NOT NULL,
  balance_after INTEGER NOT NULL,
  rm_value NUMERIC(10, 2) NOT NULL DEFAULT 0.00,
  reference_key TEXT,
  order_id UUID,
  booking_id UUID,
  business_id UUID,
  title TEXT NOT NULL,
  description TEXT,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  expires_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'coin_transactions_type_check'
      AND conrelid = 'public.coin_transactions'::regclass
  ) THEN
    ALTER TABLE public.coin_transactions
      ADD CONSTRAINT coin_transactions_type_check
      CHECK (type IN (
        'earn_order',
        'earn_booking',
        'earn_receipt',
        'redeem_checkout',
        'refund_checkout',
        'bonus',
        'expire',
        'adjustment'
      ));
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'coin_transactions_amount_nonzero'
      AND conrelid = 'public.coin_transactions'::regclass
  ) THEN
    ALTER TABLE public.coin_transactions
      ADD CONSTRAINT coin_transactions_amount_nonzero
      CHECK (amount <> 0 AND balance_after >= 0);
  END IF;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS idx_coin_transactions_reference_key
  ON public.coin_transactions (reference_key)
  WHERE reference_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_coin_transactions_user_created
  ON public.coin_transactions (user_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_coin_transactions_order_id
  ON public.coin_transactions (order_id)
  WHERE order_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_coin_transactions_booking_id
  ON public.coin_transactions (booking_id)
  WHERE booking_id IS NOT NULL;

-- ==============================================================================
-- 2. KOLUM PERAKAUNAN NGAM COINS PADA `orders` & `bookings`
-- ==============================================================================

ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS coins_used INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS coin_discount_cents INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS coin_subsidy_funded_by TEXT NOT NULL DEFAULT 'platform';

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'orders_coins_non_negative'
      AND conrelid = 'public.orders'::regclass
  ) THEN
    ALTER TABLE public.orders
      ADD CONSTRAINT orders_coins_non_negative
      CHECK (coins_used >= 0 AND coin_discount_cents >= 0);
  END IF;
END $$;

ALTER TABLE public.bookings
  ADD COLUMN IF NOT EXISTS coins_used INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS coin_discount_cents INTEGER NOT NULL DEFAULT 0;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'bookings_coins_non_negative'
      AND conrelid = 'public.bookings'::regclass
  ) THEN
    ALTER TABLE public.bookings
      ADD CONSTRAINT bookings_coins_non_negative
      CHECK (coins_used >= 0 AND coin_discount_cents >= 0);
  END IF;
END $$;

-- Kemas kini trigger pengawal kewangan `orders` supaya kolum coins tidak boleh diubah klien selepas insert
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
     OR NEW.coins_used IS DISTINCT FROM OLD.coins_used
     OR NEW.coin_discount_cents IS DISTINCT FROM OLD.coin_discount_cents
     OR NEW.gateway_fee_cents IS DISTINCT FROM OLD.gateway_fee_cents
     OR NEW.platform_commission_cents IS DISTINCT FROM OLD.platform_commission_cents
     OR NEW.merchant_net_cents IS DISTINCT FROM OLD.merchant_net_cents
     OR NEW.business_id IS DISTINCT FROM OLD.business_id
     OR NEW.chip_purchase_id IS DISTINCT FROM OLD.chip_purchase_id THEN
    RAISE EXCEPTION 'Pelanggaran Integriti Kewangan: Jumlah pesanan, diskaun, komisen, dan ID transaksi tidak boleh diubah dari klien.'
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

-- ==============================================================================
-- 3. RLS & HAK AKSES MINIMUM (BACA SAHAJA UNTUK PENGGUNA)
-- ==============================================================================

ALTER TABLE public.user_coin_balances ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.coin_transactions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users read own coin balance" ON public.user_coin_balances;
CREATE POLICY "Users read own coin balance"
  ON public.user_coin_balances
  FOR SELECT
  TO authenticated
  USING ((SELECT auth.uid()) = user_id);

DROP POLICY IF EXISTS "Users read own coin transactions" ON public.coin_transactions;
CREATE POLICY "Users read own coin transactions"
  ON public.coin_transactions
  FOR SELECT
  TO authenticated
  USING ((SELECT auth.uid()) = user_id);

REVOKE INSERT, UPDATE, DELETE, TRUNCATE
  ON public.user_coin_balances, public.coin_transactions
  FROM anon, authenticated;

GRANT SELECT ON public.user_coin_balances, public.coin_transactions TO authenticated;

-- ==============================================================================
-- 4. RPC ATOMIK PENGURUSAN NGAM COINS (SECURITY DEFINER)
-- ==============================================================================

-- 4A. Dapatkan ringkasan dompet Ngam Coins & sejarah transaksi terkini
CREATE OR REPLACE FUNCTION public.get_my_coin_wallet(
  p_limit INTEGER DEFAULT 30
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_balance INTEGER := 0;
  v_earned INTEGER := 0;
  v_spent INTEGER := 0;
  v_limit INTEGER := GREATEST(1, LEAST(COALESCE(p_limit, 30), 100));
  v_tx JSONB := '[]'::jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Sila log masuk untuk mengakses dompet Ngam Coins.'
      USING ERRCODE = '28000';
  END IF;

  SELECT
    COALESCE(balance, 0),
    COALESCE(lifetime_earned, 0),
    COALESCE(lifetime_spent, 0)
  INTO v_balance, v_earned, v_spent
  FROM public.user_coin_balances
  WHERE user_id = v_uid;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', t.id,
        'type', t.type,
        'amount', t.amount,
        'balance_after', t.balance_after,
        'rm_value', t.rm_value,
        'reference_key', t.reference_key,
        'order_id', t.order_id,
        'booking_id', t.booking_id,
        'business_id', t.business_id,
        'title', t.title,
        'description', t.description,
        'expires_at', t.expires_at,
        'created_at', t.created_at
      )
      ORDER BY t.created_at DESC
    ),
    '[]'::jsonb
  )
  INTO v_tx
  FROM (
    SELECT *
    FROM public.coin_transactions
    WHERE user_id = v_uid
    ORDER BY created_at DESC
    LIMIT v_limit
  ) t;

  RETURN jsonb_build_object(
    'balance', COALESCE(v_balance, 0),
    'lifetime_earned', COALESCE(v_earned, 0),
    'lifetime_spent', COALESCE(v_spent, 0),
    'rm_value', ROUND((COALESCE(v_balance, 0)::NUMERIC / 100.0), 2),
    'coins_per_rm', 100,
    'max_discount_pct', 10,
    'max_discount_coins', 500,
    'transactions', v_tx
  );
END;
$$;

-- 4B. Kreditkan Ngam Coins daripada pesanan / tempahan / e-resit (Idempoten + Anti-Manipulasi)
CREATE OR REPLACE FUNCTION public.earn_ngam_coins_from_receipt(
  p_reference_key TEXT,
  p_amount_rm NUMERIC,
  p_source TEXT DEFAULT 'receipt',
  p_order_id UUID DEFAULT NULL,
  p_booking_id UUID DEFAULT NULL,
  p_business_id UUID DEFAULT NULL,
  p_title TEXT DEFAULT NULL,
  p_description TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_ref TEXT := NULLIF(TRIM(COALESCE(p_reference_key, '')), '');
  v_existing RECORD;
  v_verified_rm NUMERIC := 0;
  v_coins INTEGER := 0;
  v_type TEXT := 'earn_receipt';
  v_new_balance INTEGER := 0;
  v_daily_receipt_claims INTEGER := 0;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Sila log masuk untuk menebus Ngam Coins.'
      USING ERRCODE = '28000';
  END IF;

  IF v_ref IS NULL THEN
    RAISE EXCEPTION 'Kunci rujukan transaksi diperlukan.'
      USING ERRCODE = '22023';
  END IF;

  -- Idempotency: jika rujukan telah dituntut, pulangkan rekod sedia ada
  SELECT amount, balance_after
  INTO v_existing
  FROM public.coin_transactions
  WHERE reference_key = v_ref
  LIMIT 1;

  IF FOUND THEN
    SELECT COALESCE(balance, 0)
    INTO v_new_balance
    FROM public.user_coin_balances
    WHERE user_id = v_uid;

    RETURN jsonb_build_object(
      'already_claimed', TRUE,
      'coins_earned', v_existing.amount,
      'balance', COALESCE(v_new_balance, v_existing.balance_after)
    );
  END IF;

  -- Pengesahan jumlah di peringkat pelayan
  IF p_order_id IS NOT NULL THEN
    v_type := 'earn_order';
    SELECT COALESCE(o.total, 0)
    INTO v_verified_rm
    FROM public.orders o
    WHERE o.id = p_order_id
      AND (o.owner_user_id = v_uid OR o.customer_id = v_uid)
      AND (LOWER(COALESCE(o.payment_status, '')) = 'paid' OR LOWER(COALESCE(o.status, '')) = 'completed')
      AND LOWER(COALESCE(o.status, '')) NOT IN ('cancelled', 'failed')
    LIMIT 1;

    IF NOT FOUND OR COALESCE(v_verified_rm, 0) <= 0 THEN
      RETURN jsonb_build_object(
        'already_claimed', FALSE,
        'coins_earned', 0,
        'balance', COALESCE((SELECT balance FROM public.user_coin_balances WHERE user_id = v_uid), 0),
        'reason', 'order_not_eligible'
      );
    END IF;
    v_coins := GREATEST(1, LEAST(FLOOR(v_verified_rm)::INTEGER, 500));

  ELSIF p_booking_id IS NOT NULL THEN
    v_type := 'earn_booking';
    SELECT COALESCE(b.total_price, 0)
    INTO v_verified_rm
    FROM public.bookings b
    WHERE b.id = p_booking_id
      AND (b.customer_id = v_uid OR b.user_id = v_uid)
      AND (
        LOWER(COALESCE(b.booking_metadata->>'payment_status', '')) IN ('paid', 'deposit_paid')
        OR LOWER(COALESCE(b.status, '')) = 'completed'
      )
      AND LOWER(COALESCE(b.status, '')) NOT IN ('cancelled', 'failed')
    LIMIT 1;

    IF NOT FOUND OR COALESCE(v_verified_rm, 0) <= 0 THEN
      RETURN jsonb_build_object(
        'already_claimed', FALSE,
        'coins_earned', 0,
        'balance', COALESCE((SELECT balance FROM public.user_coin_balances WHERE user_id = v_uid), 0),
        'reason', 'booking_not_eligible'
      );
    END IF;
    v_coins := GREATEST(1, LEAST(FLOOR(v_verified_rm)::INTEGER, 500));

  ELSE
    -- E-resit imbasan POS luar talian: had keselamatan 50 Coins per resit & 5 tuntutan sehari
    v_type := 'earn_receipt';
    SELECT COUNT(*)
    INTO v_daily_receipt_claims
    FROM public.coin_transactions
    WHERE user_id = v_uid
      AND type = 'earn_receipt'
      AND created_at >= now() - INTERVAL '24 hours';

    IF v_daily_receipt_claims >= 5 THEN
      RAISE EXCEPTION 'Had harian tuntutan e-resit (5 resit/hari) telah dicapai.'
        USING ERRCODE = 'P0001';
    END IF;

    v_verified_rm := GREATEST(0, COALESCE(p_amount_rm, 0));
    IF v_verified_rm <= 0 THEN
      RETURN jsonb_build_object(
        'already_claimed', FALSE,
        'coins_earned', 0,
        'balance', COALESCE((SELECT balance FROM public.user_coin_balances WHERE user_id = v_uid), 0)
      );
    END IF;
    v_coins := GREATEST(1, LEAST(FLOOR(v_verified_rm)::INTEGER, 50));
  END IF;

  -- Pastikan baris baki wujud & kunci secara atomik
  INSERT INTO public.user_coin_balances (user_id, balance, lifetime_earned, lifetime_spent)
  VALUES (v_uid, 0, 0, 0)
  ON CONFLICT (user_id) DO NOTHING;

  UPDATE public.user_coin_balances
  SET
    balance = balance + v_coins,
    lifetime_earned = lifetime_earned + v_coins,
    updated_at = now()
  WHERE user_id = v_uid
  RETURNING balance INTO v_new_balance;

  INSERT INTO public.coin_transactions (
    user_id,
    type,
    amount,
    balance_after,
    rm_value,
    reference_key,
    order_id,
    booking_id,
    business_id,
    title,
    description,
    expires_at
  )
  VALUES (
    v_uid,
    v_type,
    v_coins,
    v_new_balance,
    ROUND((v_coins::NUMERIC / 100.0), 2),
    v_ref,
    p_order_id,
    p_booking_id,
    p_business_id,
    COALESCE(NULLIF(TRIM(p_title), ''), 'Ganjaran Ngam Coins'),
    NULLIF(TRIM(COALESCE(p_description, '')), ''),
    now() + INTERVAL '180 days'
  );

  RETURN jsonb_build_object(
    'already_claimed', FALSE,
    'coins_earned', v_coins,
    'balance', v_new_balance
  );
END;
$$;

-- 4C. Tebus Ngam Coins semasa checkout (Atomik + Had Keselamatan 10% / Cap RM 5.00)
CREATE OR REPLACE FUNCTION public.redeem_ngam_coins_for_checkout(
  p_reference_key TEXT,
  p_coins_to_use INTEGER,
  p_subtotal_rm NUMERIC,
  p_order_id UUID DEFAULT NULL,
  p_booking_id UUID DEFAULT NULL,
  p_business_id UUID DEFAULT NULL,
  p_title TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_ref TEXT := NULLIF(TRIM(COALESCE(p_reference_key, '')), '');
  v_existing RECORD;
  v_balance INTEGER := 0;
  v_max_by_pct INTEGER := 0;
  v_coins_final INTEGER := 0;
  v_discount_rm NUMERIC(10, 2) := 0.00;
  v_new_balance INTEGER := 0;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Sila log masuk untuk menebus Ngam Coins.'
      USING ERRCODE = '28000';
  END IF;

  IF v_ref IS NULL THEN
    RAISE EXCEPTION 'Kunci rujukan penebusan diperlukan.'
      USING ERRCODE = '22023';
  END IF;

  -- Idempotency: jika pesanan/tempahan ini sudah menebus coins, pulangkan hasil asal
  SELECT amount, rm_value, balance_after
  INTO v_existing
  FROM public.coin_transactions
  WHERE reference_key = v_ref
  LIMIT 1;

  IF FOUND THEN
    SELECT COALESCE(balance, 0)
    INTO v_new_balance
    FROM public.user_coin_balances
    WHERE user_id = v_uid;

    RETURN jsonb_build_object(
      'already_redeemed', TRUE,
      'coins_used', ABS(v_existing.amount),
      'discount_rm', v_existing.rm_value,
      'balance', COALESCE(v_new_balance, v_existing.balance_after)
    );
  END IF;

  IF COALESCE(p_coins_to_use, 0) <= 0 OR COALESCE(p_subtotal_rm, 0) <= 0 THEN
    RETURN jsonb_build_object(
      'already_redeemed', FALSE,
      'coins_used', 0,
      'discount_rm', 0.00,
      'balance', COALESCE((SELECT balance FROM public.user_coin_balances WHERE user_id = v_uid), 0)
    );
  END IF;

  -- Had keselamatan pelayan: maksimum 10% daripada subtotal dan siling 500 Coins (RM 5.00)
  v_max_by_pct := FLOOR(p_subtotal_rm * 100.0 * 0.10)::INTEGER;
  v_coins_final := LEAST(p_coins_to_use, v_max_by_pct, 500);

  IF v_coins_final <= 0 THEN
    RETURN jsonb_build_object(
      'already_redeemed', FALSE,
      'coins_used', 0,
      'discount_rm', 0.00,
      'balance', COALESCE((SELECT balance FROM public.user_coin_balances WHERE user_id = v_uid), 0)
    );
  END IF;

  -- Kunci baris baki secara atomik (elak double-spend serentak)
  SELECT balance
  INTO v_balance
  FROM public.user_coin_balances
  WHERE user_id = v_uid
  FOR UPDATE;

  IF NOT FOUND OR COALESCE(v_balance, 0) < v_coins_final THEN
    RAISE EXCEPTION 'Baki Ngam Coins tidak mencukupi untuk penebusan ini.'
      USING ERRCODE = 'P0001';
  END IF;

  v_discount_rm := ROUND((v_coins_final::NUMERIC / 100.0), 2);

  UPDATE public.user_coin_balances
  SET
    balance = balance - v_coins_final,
    lifetime_spent = lifetime_spent + v_coins_final,
    updated_at = now()
  WHERE user_id = v_uid
  RETURNING balance INTO v_new_balance;

  INSERT INTO public.coin_transactions (
    user_id,
    type,
    amount,
    balance_after,
    rm_value,
    reference_key,
    order_id,
    booking_id,
    business_id,
    title,
    description
  )
  VALUES (
    v_uid,
    'redeem_checkout',
    -v_coins_final,
    v_new_balance,
    v_discount_rm,
    v_ref,
    p_order_id,
    p_booking_id,
    p_business_id,
    COALESCE(NULLIF(TRIM(p_title), ''), 'Diskaun Checkout Ngam Coins'),
    'Tebus ' || v_coins_final || ' Coins (-RM ' || TO_CHAR(v_discount_rm, 'FM999990.00') || ')'
  );

  RETURN jsonb_build_object(
    'already_redeemed', FALSE,
    'coins_used', v_coins_final,
    'discount_rm', v_discount_rm,
    'balance', v_new_balance
  );
END;
$$;

-- 4D. Pulangkan semula Ngam Coins jika checkout dibatalkan / gagal
CREATE OR REPLACE FUNCTION public.refund_ngam_coins_for_checkout(
  p_reference_key TEXT,
  p_reason TEXT DEFAULT 'Pembatalan pesanan'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_ref TEXT := NULLIF(TRIM(COALESCE(p_reference_key, '')), '');
  v_refund_ref TEXT;
  v_spend RECORD;
  v_coins INTEGER := 0;
  v_new_balance INTEGER := 0;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Sila log masuk.' USING ERRCODE = '28000';
  END IF;

  IF v_ref IS NULL THEN
    RETURN jsonb_build_object('refunded', FALSE, 'coins_refunded', 0);
  END IF;

  v_refund_ref := 'refund:' || v_ref;

  IF EXISTS (SELECT 1 FROM public.coin_transactions WHERE reference_key = v_refund_ref) THEN
    SELECT COALESCE(balance, 0) INTO v_new_balance FROM public.user_coin_balances WHERE user_id = v_uid;
    RETURN jsonb_build_object('refunded', FALSE, 'already_refunded', TRUE, 'balance', v_new_balance);
  END IF;

  SELECT *
  INTO v_spend
  FROM public.coin_transactions
  WHERE reference_key = v_ref
    AND user_id = v_uid
    AND type = 'redeem_checkout'
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('refunded', FALSE, 'coins_refunded', 0);
  END IF;

  v_coins := ABS(v_spend.amount);

  UPDATE public.user_coin_balances
  SET
    balance = balance + v_coins,
    lifetime_spent = GREATEST(0, lifetime_spent - v_coins),
    updated_at = now()
  WHERE user_id = v_uid
  RETURNING balance INTO v_new_balance;

  INSERT INTO public.coin_transactions (
    user_id,
    type,
    amount,
    balance_after,
    rm_value,
    reference_key,
    order_id,
    booking_id,
    business_id,
    title,
    description
  )
  VALUES (
    v_uid,
    'refund_checkout',
    v_coins,
    v_new_balance,
    ROUND((v_coins::NUMERIC / 100.0), 2),
    v_refund_ref,
    v_spend.order_id,
    v_spend.booking_id,
    v_spend.business_id,
    'Pulangan Ngam Coins',
    COALESCE(NULLIF(TRIM(p_reason), ''), 'Pembatalan pesanan')
  );

  RETURN jsonb_build_object(
    'refunded', TRUE,
    'coins_refunded', v_coins,
    'balance', v_new_balance
  );
END;
$$;

-- Hadkan kuasa pelaksanaan RPC hanya kepada pengguna log masuk
REVOKE ALL ON FUNCTION public.get_my_coin_wallet(INTEGER) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.earn_ngam_coins_from_receipt(TEXT, NUMERIC, TEXT, UUID, UUID, UUID, TEXT, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.redeem_ngam_coins_for_checkout(TEXT, INTEGER, NUMERIC, UUID, UUID, UUID, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.refund_ngam_coins_for_checkout(TEXT, TEXT) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.get_my_coin_wallet(INTEGER) TO authenticated;
GRANT EXECUTE ON FUNCTION public.earn_ngam_coins_from_receipt(TEXT, NUMERIC, TEXT, UUID, UUID, UUID, TEXT, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.redeem_ngam_coins_for_checkout(TEXT, INTEGER, NUMERIC, UUID, UUID, UUID, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.refund_ngam_coins_for_checkout(TEXT, TEXT) TO authenticated;

COMMIT;

NOTIFY pgrst, 'reload schema';
