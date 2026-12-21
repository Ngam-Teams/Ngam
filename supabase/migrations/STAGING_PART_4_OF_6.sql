-- ==============================================================================
-- HOTFIX: STAGING BOOTSTRAP PART 4/6
-- Tarikh : 2026-12-21
-- Fail   : STAGING_PART_4_OF_6.sql
-- ==============================================================================
SET search_path = public, extensions;

-- >>> START: Ngam/supabase/migrations/20261118_dispute_mediation_system.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM: SHOPEE-STYLE DISPUTE RESOLUTION & 3-WAY MEDIATION SYSTEM ("PEMERHATI & PENENTU")
-- Date: 2026-11-18
-- Systems: Ngam (Customer) | Ngam Business (Merchant) | Ngam Admin (Observer & Adjudicator)
-- Idempotent migration: safe to run multiple times in Supabase SQL Editor.
-- =========================================================================================
-- [bootstrap] stripped top-level BEGIN;
-- 1. Ensure `orders.status` allows 'preparing', 'in_progress', 'ready', 'disputed', 'refunded'
DO $$
DECLARE
  v_con RECORD;
BEGIN
  FOR v_con IN
    SELECT conname
    FROM pg_constraint
    WHERE conrelid = 'public.orders'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) ILIKE '%status%'
  LOOP
    EXECUTE format('ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS %I', v_con.conname);
  END LOOP;

  ALTER TABLE public.orders
    ADD CONSTRAINT orders_status_check
    CHECK (status IN ('pending', 'preparing', 'in_progress', 'ready', 'completed', 'cancelled', 'disputed', 'refunded'));
EXCEPTION WHEN OTHERS THEN
  NULL;
END $$;

-- 2. Main `public.disputes` Table (Supports both Product Orders & Service Bookings)
CREATE TABLE IF NOT EXISTS public.disputes (
  id                       UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  case_number              TEXT NOT NULL UNIQUE,
  target_type              TEXT NOT NULL CHECK (target_type IN ('order', 'booking')),
  order_id                 UUID NULL REFERENCES public.orders(id) ON DELETE SET NULL,
  booking_id               UUID NULL REFERENCES public.bookings(id) ON DELETE SET NULL,
  booking_ref              TEXT NULL,
  business_id              UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  customer_id              UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  conversation_id          UUID NULL REFERENCES public.conversations(id) ON DELETE SET NULL,
  customer_name            TEXT,
  business_name            TEXT,
  item_summary             TEXT,
  reason_code              TEXT NOT NULL,
  reason_text              TEXT NOT NULL,
  total_amount             NUMERIC(12, 2) NOT NULL DEFAULT 0.00 CHECK (total_amount >= 0),
  requested_refund_amount  NUMERIC(12, 2) NOT NULL DEFAULT 0.00 CHECK (requested_refund_amount >= 0),
  approved_refund_amount   NUMERIC(12, 2) NULL CHECK (approved_refund_amount >= 0),
  merchant_release_amount  NUMERIC(12, 2) NULL CHECK (merchant_release_amount >= 0),
  customer_evidence_urls   JSONB NOT NULL DEFAULT '[]'::jsonb,
  business_evidence_urls   JSONB NOT NULL DEFAULT '[]'::jsonb,
  business_response_text   TEXT NULL,
  business_responded_at    TIMESTAMPTZ NULL,
  status                   TEXT NOT NULL DEFAULT 'open' CHECK (
    status IN (
      'open',
      'business_responded',
      'escalated',
      'under_review',
      'resolved_refund_full',
      'resolved_refund_partial',
      'resolved_release_business',
      'withdrawn'
    )
  ),
  resolution_type          TEXT NULL CHECK (
    resolution_type IS NULL OR resolution_type IN (
      'refund_full',
      'refund_partial',
      'release_business',
      'merchant_agreed_refund',
      'customer_withdrawn'
    )
  ),
  escalated_by             UUID NULL,
  escalated_at             TIMESTAMPTZ NULL,
  moderator_id             UUID NULL,
  moderator_note           TEXT NULL,
  response_deadline_at     TIMESTAMPTZ NULL,
  resolved_at              TIMESTAMPTZ NULL,
  created_at               TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at               TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_disputes_customer_created ON public.disputes (customer_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_disputes_business_created ON public.disputes (business_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_disputes_status_created ON public.disputes (status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_disputes_order_id ON public.disputes (order_id) WHERE order_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_disputes_booking_id ON public.disputes (booking_id) WHERE booking_id IS NOT NULL;

-- Prevent multiple simultaneous active disputes on the exact same order or booking
CREATE UNIQUE INDEX IF NOT EXISTS uq_active_dispute_per_order
  ON public.disputes (order_id)
  WHERE order_id IS NOT NULL AND status IN ('open', 'business_responded', 'escalated', 'under_review');

CREATE UNIQUE INDEX IF NOT EXISTS uq_active_dispute_per_booking
  ON public.disputes (booking_id)
  WHERE booking_id IS NOT NULL AND status IN ('open', 'business_responded', 'escalated', 'under_review');

-- Auto-touch updated_at
CREATE OR REPLACE FUNCTION public.fn_touch_disputes_updated_at()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at := NOW();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_disputes_updated_at ON public.disputes;
CREATE TRIGGER trg_disputes_updated_at
  BEFORE UPDATE ON public.disputes
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_touch_disputes_updated_at();

-- 3. `public.dispute_messages` Table (3-Way Mediation Room: Customer + Business + Moderator + System)
CREATE TABLE IF NOT EXISTS public.dispute_messages (
  id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  dispute_id   UUID NOT NULL REFERENCES public.disputes(id) ON DELETE CASCADE,
  sender_id    UUID NULL,
  sender_role  TEXT NOT NULL CHECK (sender_role IN ('customer', 'business', 'moderator', 'system')),
  sender_name  TEXT NOT NULL DEFAULT 'Pengguna Ngam',
  message      TEXT NOT NULL,
  attachments  JSONB NOT NULL DEFAULT '[]'::jsonb,
  created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_dispute_messages_dispute_created
  ON public.dispute_messages (dispute_id, created_at ASC);

-- 4. Row Level Security (RLS) for `disputes`, `dispute_messages`, and Admin Observer Access
ALTER TABLE public.disputes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.dispute_messages ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Disputes participant & admin select" ON public.disputes;
  DROP POLICY IF EXISTS "Customer insert own dispute" ON public.disputes;
  DROP POLICY IF EXISTS "Customer withdraw own dispute" ON public.disputes;
  DROP POLICY IF EXISTS "Business staff update dispute" ON public.disputes;
  DROP POLICY IF EXISTS "Super admin manage all disputes" ON public.disputes;

  DROP POLICY IF EXISTS "Dispute messages participant & admin select" ON public.dispute_messages;
  DROP POLICY IF EXISTS "Dispute messages participant insert" ON public.dispute_messages;

  DROP POLICY IF EXISTS "Super admin observe conversations" ON public.conversations;
  DROP POLICY IF EXISTS "Super admin observe messages" ON public.messages;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

DROP POLICY IF EXISTS "Disputes participant & admin select" ON public.disputes;
CREATE POLICY "Disputes participant & admin select"
  ON public.disputes FOR SELECT TO authenticated
  USING (
    customer_id = auth.uid()
    OR public.is_active_staff_of(business_id)
    OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_id AND b.owner_user_id = auth.uid())
    OR public.is_super_admin()
  );

DROP POLICY IF EXISTS "Customer insert own dispute" ON public.disputes;
CREATE POLICY "Customer insert own dispute"
  ON public.disputes FOR INSERT TO authenticated
  WITH CHECK (
    customer_id = auth.uid()
  );

DROP POLICY IF EXISTS "Customer withdraw own dispute" ON public.disputes;
CREATE POLICY "Customer withdraw own dispute"
  ON public.disputes FOR UPDATE TO authenticated
  USING (customer_id = auth.uid())
  WITH CHECK (customer_id = auth.uid());

DROP POLICY IF EXISTS "Business staff update dispute" ON public.disputes;
CREATE POLICY "Business staff update dispute"
  ON public.disputes FOR UPDATE TO authenticated
  USING (
    public.is_active_staff_of(business_id)
    OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_id AND b.owner_user_id = auth.uid())
  )
  WITH CHECK (
    public.is_active_staff_of(business_id)
    OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_id AND b.owner_user_id = auth.uid())
  );

DROP POLICY IF EXISTS "Super admin manage all disputes" ON public.disputes;
CREATE POLICY "Super admin manage all disputes"
  ON public.disputes FOR ALL TO authenticated
  USING (public.is_super_admin())
  WITH CHECK (public.is_super_admin());

DROP POLICY IF EXISTS "Dispute messages participant & admin select" ON public.dispute_messages;
CREATE POLICY "Dispute messages participant & admin select"
  ON public.dispute_messages FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.disputes d
      WHERE d.id = dispute_messages.dispute_id
        AND (
          d.customer_id = auth.uid()
          OR public.is_active_staff_of(d.business_id)
          OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = d.business_id AND b.owner_user_id = auth.uid())
          OR public.is_super_admin()
        )
    )
  );

DROP POLICY IF EXISTS "Dispute messages participant insert" ON public.dispute_messages;
CREATE POLICY "Dispute messages participant insert"
  ON public.dispute_messages FOR INSERT TO authenticated
  WITH CHECK (
    (sender_id IS NULL OR sender_id = auth.uid())
    AND EXISTS (
      SELECT 1 FROM public.disputes d
      WHERE d.id = dispute_messages.dispute_id
        AND (
          (d.customer_id = auth.uid() AND sender_role = 'customer')
          OR ((public.is_active_staff_of(d.business_id) OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = d.business_id AND b.owner_user_id = auth.uid())) AND sender_role = 'business')
          OR (public.is_super_admin() AND sender_role IN ('moderator', 'system'))
        )
    )
  );

-- Observer Mode: Allow Super Admin to inspect original Customer <-> Business chats
DROP POLICY IF EXISTS "Super admin observe conversations" ON public.conversations;
CREATE POLICY "Super admin observe conversations"
  ON public.conversations FOR SELECT TO authenticated
  USING (public.is_super_admin());

DROP POLICY IF EXISTS "Super admin observe messages" ON public.messages;
CREATE POLICY "Super admin observe messages"
  ON public.messages FOR SELECT TO authenticated
  USING (public.is_super_admin());

GRANT SELECT, INSERT, UPDATE ON public.disputes TO authenticated;
GRANT SELECT, INSERT ON public.dispute_messages TO authenticated;

-- 5. RPC: Open Dispute Case (`open_dispute_case`)
CREATE OR REPLACE FUNCTION public.open_dispute_case(
  p_target_type             TEXT,
  p_order_id                UUID DEFAULT NULL,
  p_booking_id              UUID DEFAULT NULL,
  p_booking_ref             TEXT DEFAULT NULL,
  p_business_id             UUID DEFAULT NULL,
  p_reason_code             TEXT DEFAULT 'other',
  p_reason_text             TEXT DEFAULT '',
  p_requested_refund_amount NUMERIC DEFAULT NULL,
  p_evidence_urls           JSONB DEFAULT '[]'::jsonb,
  p_item_summary            TEXT DEFAULT NULL
)
RETURNS public.disputes
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_customer_id   UUID := auth.uid();
  v_business_id   UUID := p_business_id;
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
    SELECT * INTO v_existing FROM public.disputes
    WHERE order_id = p_order_id
      AND status IN ('open', 'business_responded', 'escalated', 'under_review')
    LIMIT 1;
    IF FOUND THEN
      RETURN v_existing;
    END IF;
    v_business_id := v_order.business_id;
    v_total_amt := GREATEST(0, COALESCE(v_order.total, 0));

    UPDATE public.orders
    SET status = 'disputed'
    WHERE id = p_order_id;
  ELSIF p_target_type = 'booking' THEN
    IF p_booking_id IS NOT NULL THEN
      SELECT * INTO v_booking FROM public.bookings WHERE id = p_booking_id FOR UPDATE;
    ELSIF p_booking_ref IS NOT NULL AND p_booking_ref <> '' THEN
      SELECT * INTO v_booking FROM public.bookings WHERE booking_metadata->>'booking_id' = p_booking_ref FOR UPDATE;
    END IF;

    IF FOUND THEN
      IF v_booking.customer_id IS DISTINCT FROM v_customer_id
         AND NULLIF(v_booking.booking_metadata->>'customer_auth_id', '') IS DISTINCT FROM v_customer_id::TEXT
         AND NOT public.is_super_admin() THEN
        RAISE EXCEPTION 'Akses ditolak: Ini bukan tempahan anda.';
      END IF;
      v_booking_id := v_booking.id;
      v_booking_ref := COALESCE(p_booking_ref, v_booking.booking_metadata->>'booking_id');
      SELECT * INTO v_existing FROM public.disputes
      WHERE booking_id = v_booking.id
        AND status IN ('open', 'business_responded', 'escalated', 'under_review')
      LIMIT 1;
      IF FOUND THEN
        RETURN v_existing;
      END IF;
      v_business_id := v_booking.business_id;
      v_total_amt := GREATEST(0, COALESCE(v_booking.total_price, 0));
      v_meta := CASE
        WHEN v_booking.booking_metadata IS NOT NULL AND jsonb_typeof(v_booking.booking_metadata) = 'object'
        THEN v_booking.booking_metadata
        ELSE '{}'::jsonb
      END;
      UPDATE public.bookings
      SET status = 'disputed',
          booking_metadata = v_meta || jsonb_build_object(
            'is_disputed', true,
            'dispute_type', p_reason_code,
            'dispute_reason', p_reason_text,
            'dispute_date', NOW()
          )
      WHERE id = v_booking.id;
    END IF;
  ELSE
    RAISE EXCEPTION 'Jenis pertikaian tidak sah: %', p_target_type;
  END IF;

  IF v_business_id IS NULL THEN
    RAISE EXCEPTION 'ID perniagaan diperlukan.';
  END IF;

  SELECT business_name, owner_user_id INTO v_biz_name, v_owner_id
  FROM public.businesses WHERE id = v_business_id;

  IF v_owner_id IS NOT NULL THEN
    PERFORM public.ensure_user_in_public_users(v_owner_id);
  END IF;

  v_req_refund := LEAST(
    GREATEST(COALESCE(p_requested_refund_amount, v_total_amt), 0),
    GREATEST(v_total_amt, COALESCE(p_requested_refund_amount, 0))
  );

  -- Link Customer <-> Business conversation (using real user1_id / user2_id columns) so Admin Mediator can inspect original chat logs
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
    INSERT INTO public.conversations (
      user1_id, user2_id, updated_at
    ) VALUES (
      v_customer_id,
      v_owner_id,
      NOW()
    )
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_conv_id;

    IF v_conv_id IS NULL THEN
      SELECT id INTO v_conv_id
      FROM public.conversations
      WHERE (user1_id = v_customer_id AND user2_id = v_owner_id)
         OR (user1_id = v_owner_id AND user2_id = v_customer_id)
      ORDER BY updated_at DESC
      LIMIT 1;
    END IF;
  END IF;

  v_case_no := 'DSP-' || TO_CHAR(NOW(), 'YYMMDD') || '-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::text, '-', ''), 1, 5));

  INSERT INTO public.disputes (
    case_number,
    target_type,
    order_id,
    booking_id,
    booking_ref,
    business_id,
    customer_id,
    conversation_id,
    customer_name,
    business_name,
    item_summary,
    reason_code,
    reason_text,
    total_amount,
    requested_refund_amount,
    customer_evidence_urls,
    status,
    response_deadline_at
  ) VALUES (
    v_case_no,
    p_target_type,
    p_order_id,
    v_booking_id,
    v_booking_ref,
    v_business_id,
    v_customer_id,
    v_conv_id,
    COALESCE(v_cust_name, 'Pelanggan Ngam'),
    COALESCE(v_biz_name, 'Peniaga Ngam'),
    COALESCE(NULLIF(TRIM(p_item_summary), ''), CASE WHEN p_target_type = 'order' THEN 'Pesanan Produk' ELSE 'Tempahan Servis' END),
    p_reason_code,
    TRIM(p_reason_text),
    v_total_amt,
    v_req_refund,
    COALESCE(p_evidence_urls, '[]'::jsonb),
    'open',
    NOW() + INTERVAL '48 hours'
  )
  RETURNING * INTO v_dispute;

  -- Post initial system & customer statement into 3-way mediation timeline
  INSERT INTO public.dispute_messages (
    dispute_id, sender_id, sender_role, sender_name, message, attachments
  ) VALUES
  (
    v_dispute.id,
    NULL,
    'system',
    'Ngam Dispute Center',
    'Kes pertikaian #' || v_case_no || ' dibuka. Dana pesanan/tempahan sebanyak RM ' || TO_CHAR(v_req_refund, 'FM999990.00') || ' dibekukan sementara. Pihak kedai mempunyai 48 jam untuk memberi maklum balas.',
    '[]'::jsonb
  ),
  (
    v_dispute.id,
    v_customer_id,
    'customer',
    COALESCE(v_cust_name, 'Pelanggan'),
    TRIM(p_reason_text),
    COALESCE(p_evidence_urls, '[]'::jsonb)
  );

  RETURN v_dispute;
END;
$$;

-- 6. RPC: Business Responds to Dispute (`respond_dispute_case`)
CREATE OR REPLACE FUNCTION public.respond_dispute_case(
  p_dispute_id     UUID,
  p_action         TEXT, -- 'counter', 'agree_refund', 'escalate'
  p_response_text  TEXT DEFAULT '',
  p_evidence_urls  JSONB DEFAULT '[]'::jsonb
)
RETURNS public.disputes
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid           UUID := auth.uid();
  v_dispute       public.disputes;
  v_biz_name      TEXT;
  v_refund_amt    NUMERIC(12, 2);
  v_refund_cents  BIGINT;
  v_curr_cents    BIGINT;
  v_debit_cents   BIGINT;
  v_new_cents     BIGINT;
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
    v_refund_amt := GREATEST(0, COALESCE(v_dispute.requested_refund_amount, v_dispute.total_amount, 0));
    v_refund_cents := ROUND(v_refund_amt * 100)::bigint;

    -- Credit customer wallet
    IF v_refund_amt > 0 THEN
      UPDATE public.users
      SET user_balance = COALESCE(user_balance, 0) + v_refund_amt
      WHERE id = v_dispute.customer_id;

      INSERT INTO public.wallet_transactions (user_id, type, amount, reference_id)
      VALUES (v_dispute.customer_id, 'refund', v_refund_amt, v_dispute.case_number);

      SELECT available_balance_cents INTO v_curr_cents
      FROM public.merchant_balances
      WHERE business_id = v_dispute.business_id
      FOR UPDATE;

      IF FOUND AND v_curr_cents > 0 THEN
        v_debit_cents := LEAST(v_curr_cents, v_refund_cents);
        v_new_cents := v_curr_cents - v_debit_cents;
        UPDATE public.merchant_balances
        SET available_balance_cents = v_new_cents, updated_at = NOW()
        WHERE business_id = v_dispute.business_id;

        INSERT INTO public.merchant_ledger_entries (
          business_id, entry_type, amount_cents, balance_after_cents,
          reference_type, reference_id, description, metadata
        ) VALUES (
          v_dispute.business_id, 'dispute_refund', -v_debit_cents, v_new_cents,
          v_dispute.target_type, COALESCE(v_dispute.order_id::text, v_dispute.booking_id::text, v_dispute.id::text),
          'Peniaga bersetuju refund pertikaian #' || v_dispute.case_number,
          jsonb_build_object('case_number', v_dispute.case_number, 'requested_cents', v_refund_cents)
        );
      END IF;
    END IF;

    IF v_dispute.order_id IS NOT NULL THEN
      UPDATE public.orders
      SET status = 'refunded', payment_status = 'refunded'
      WHERE id = v_dispute.order_id;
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

    INSERT INTO public.dispute_messages (
      dispute_id, sender_id, sender_role, sender_name, message
    ) VALUES (
      p_dispute_id, NULL, 'system', 'Ngam Dispute Center',
      v_biz_name || ' bersetuju dengan bayaran balik penuh RM ' || TO_CHAR(v_refund_amt, 'FM999990.00') || ' ke Ngam Wallet pelanggan. Kes ditutup.'
    );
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

    INSERT INTO public.dispute_messages (
      dispute_id, sender_id, sender_role, sender_name, message
    ) VALUES (
      p_dispute_id, NULL, 'system', 'Ngam Dispute Center',
      v_biz_name || ' telah memanggil Admin Ngam (Mediator) untuk menyemak bukti dan membuat keputusan muktamad.'
    );
    RETURN v_dispute;

  ELSE
    -- 'counter': Business submits rebuttal & evidence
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

    INSERT INTO public.dispute_messages (
      dispute_id, sender_id, sender_role, sender_name, message, attachments
    ) VALUES (
      p_dispute_id,
      v_uid,
      'business',
      v_biz_name,
      COALESCE(NULLIF(TRIM(p_response_text), ''), 'Mengemukakan bukti balas pihak kedai.'),
      COALESCE(p_evidence_urls, '[]'::jsonb)
    );
    RETURN v_dispute;
  END IF;
END;
$$;

-- 7. RPC: Escalate Dispute to Admin Mediator (`escalate_dispute_case`)
CREATE OR REPLACE FUNCTION public.escalate_dispute_case(
  p_dispute_id UUID,
  p_note       TEXT DEFAULT ''
)
RETURNS public.disputes
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid      UUID := auth.uid();
  v_dispute  public.disputes;
  v_actor    TEXT := 'Pengguna';
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT * INTO v_dispute FROM public.disputes WHERE id = p_dispute_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Kes pertikaian tidak ditemui.';
  END IF;

  IF v_dispute.customer_id = v_uid THEN
    v_actor := COALESCE(v_dispute.customer_name, 'Pelanggan');
  ELSIF public.is_active_staff_of(v_dispute.business_id)
     OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = v_dispute.business_id AND b.owner_user_id = v_uid) THEN
    v_actor := COALESCE(v_dispute.business_name, 'Pihak Kedai');
  ELSIF public.is_super_admin() THEN
    v_actor := 'Admin Ngam';
  ELSE
    RAISE EXCEPTION 'Akses ditolak.';
  END IF;

  IF v_dispute.status NOT IN ('open', 'business_responded', 'escalated', 'under_review') THEN
    RAISE EXCEPTION 'Kes pertikaian sudah ditutup.';
  END IF;

  UPDATE public.disputes
  SET status = CASE WHEN public.is_super_admin() THEN 'under_review' ELSE 'escalated' END,
      escalated_by = COALESCE(escalated_by, v_uid),
      escalated_at = COALESCE(escalated_at, NOW())
  WHERE id = p_dispute_id
  RETURNING * INTO v_dispute;

  INSERT INTO public.dispute_messages (
    dispute_id, sender_id, sender_role, sender_name, message
  ) VALUES (
    p_dispute_id, NULL, 'system', 'Ngam Dispute Center',
    v_actor || ' telah melibatkan Mediator Admin Ngam untuk semakan & keputusan rasmi.' ||
    CASE WHEN TRIM(COALESCE(p_note, '')) <> '' THEN E'\nNota: ' || TRIM(p_note) ELSE '' END
  );

  RETURN v_dispute;
END;
$$;

-- 7.5 RPC: Customer Withdraws Dispute Atomically (`withdraw_dispute_case`)
CREATE OR REPLACE FUNCTION public.withdraw_dispute_case(
  p_dispute_id UUID
)
RETURNS public.disputes
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid     UUID := auth.uid();
  v_dispute public.disputes;
  v_actor   TEXT;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT * INTO v_dispute FROM public.disputes WHERE id = p_dispute_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Kes pertikaian tidak ditemui.';
  END IF;

  IF v_dispute.customer_id IS DISTINCT FROM v_uid AND NOT public.is_super_admin() THEN
    RAISE EXCEPTION 'Akses ditolak: Hanya pelanggan yang memfailkan kes boleh menarik balik pertikaian ini.';
  END IF;

  IF v_dispute.status NOT IN ('open', 'business_responded', 'escalated', 'under_review') THEN
    RAISE EXCEPTION 'Kes ini telah pun ditutup.';
  END IF;

  v_actor := COALESCE(NULLIF(TRIM(v_dispute.customer_name), ''), 'Pelanggan');

  IF v_dispute.order_id IS NOT NULL THEN
    UPDATE public.orders
    SET status = CASE WHEN status = 'disputed' THEN 'completed' ELSE status END
    WHERE id = v_dispute.order_id;
  END IF;

  IF v_dispute.booking_id IS NOT NULL THEN
    UPDATE public.bookings
    SET status = CASE WHEN status = 'disputed' THEN 'completed' ELSE status END,
        booking_metadata = COALESCE(booking_metadata, '{}'::jsonb) || jsonb_build_object(
          'is_disputed', false,
          'dispute_resolution', 'customer_withdrawn',
          'resolved_at', NOW()
        )
    WHERE id = v_dispute.booking_id;
  END IF;

  UPDATE public.disputes
  SET status = 'withdrawn',
      resolution_type = 'customer_withdrawn',
      resolved_at = NOW()
  WHERE id = p_dispute_id
  RETURNING * INTO v_dispute;

  INSERT INTO public.dispute_messages (
    dispute_id, sender_id, sender_role, sender_name, message
  ) VALUES (
    p_dispute_id,
    NULL,
    'system',
    'Ngam Dispute Center',
    v_actor || ' telah menarik balik pertikaian dan menandakan isu selesai.'
  );

  RETURN v_dispute;
END;
$$;

-- 8. RPC: Super Admin Final Adjudication ("Penentu") (`resolve_dispute_case`)
CREATE OR REPLACE FUNCTION public.resolve_dispute_case(
  p_dispute_id      UUID,
  p_decision        TEXT, -- 'refund_full', 'refund_partial', 'release_business'
  p_refund_amount   NUMERIC DEFAULT 0.00,
  p_moderator_note  TEXT DEFAULT ''
)
RETURNS public.disputes
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_admin_id      UUID := auth.uid();
  v_dispute       public.disputes;
  v_total         NUMERIC(12, 2);
  v_refund_amt    NUMERIC(12, 2) := 0.00;
  v_release_amt   NUMERIC(12, 2) := 0.00;
  v_refund_cents  BIGINT := 0;
  v_curr_cents    BIGINT := 0;
  v_debit_cents   BIGINT := 0;
  v_new_cents     BIGINT := 0;
  v_new_status    TEXT;
  v_verdict_text  TEXT;
BEGIN
  IF v_admin_id IS NULL OR NOT public.is_super_admin() THEN
    RAISE EXCEPTION 'Akses ditolak: Hanya Super Admin (Penentu Ngam) boleh membuat keputusan muktamad.';
  END IF;

  IF TRIM(COALESCE(p_moderator_note, '')) = '' THEN
    RAISE EXCEPTION 'Sila masukkan nota keputusan rasmi Admin.';
  END IF;

  SELECT * INTO v_dispute FROM public.disputes WHERE id = p_dispute_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Kes pertikaian tidak ditemui.';
  END IF;

  IF v_dispute.status NOT IN ('open', 'business_responded', 'escalated', 'under_review') THEN
    RAISE EXCEPTION 'Kes ini telah pun ditutup dengan status %.', v_dispute.status;
  END IF;

  v_total := GREATEST(0, COALESCE(v_dispute.total_amount, v_dispute.requested_refund_amount, 0));

  IF p_decision = 'refund_full' THEN
    v_refund_amt := GREATEST(0, COALESCE(NULLIF(p_refund_amount, 0), v_dispute.requested_refund_amount, v_total));
    v_release_amt := GREATEST(0, v_total - v_refund_amt);
    v_new_status := 'resolved_refund_full';
    v_verdict_text := 'KEPUTUSAN MEDIATOR NGAM: Bayaran balik penuh sebanyak RM ' || TO_CHAR(v_refund_amt, 'FM999990.00') || ' diluluskan kepada Ngam Wallet pelanggan.';
  ELSIF p_decision = 'refund_partial' THEN
    v_refund_amt := LEAST(GREATEST(0, COALESCE(p_refund_amount, 0)), v_total);
    IF v_refund_amt <= 0 THEN
      RAISE EXCEPTION 'Jumlah refund separa mesti lebih daripada RM 0.00.';
    END IF;
    v_release_amt := GREATEST(0, v_total - v_refund_amt);
    v_new_status := 'resolved_refund_partial';
    v_verdict_text := 'KEPUTUSAN MEDIATOR NGAM: Bayaran balik separa RM ' || TO_CHAR(v_refund_amt, 'FM999990.00') || ' kepada pelanggan dan baki RM ' || TO_CHAR(v_release_amt, 'FM999990.00') || ' dilepaskan kepada pihak kedai.';
  ELSIF p_decision = 'release_business' THEN
    v_refund_amt := 0.00;
    v_release_amt := v_total;
    v_new_status := 'resolved_release_business';
    v_verdict_text := 'KEPUTUSAN MEDIATOR NGAM: Tuntutan bayaran balik ditolak. Dana RM ' || TO_CHAR(v_release_amt, 'FM999990.00') || ' dilepaskan kepada pihak kedai.';
  ELSE
    RAISE EXCEPTION 'Jenis keputusan tidak sah: %', p_decision;
  END IF;

  -- Execute wallet refund & merchant ledger entry atomically
  IF v_refund_amt > 0 THEN
    UPDATE public.users
    SET user_balance = COALESCE(user_balance, 0) + v_refund_amt
    WHERE id = v_dispute.customer_id;

    INSERT INTO public.wallet_transactions (user_id, type, amount, reference_id)
    VALUES (v_dispute.customer_id, 'refund', v_refund_amt, v_dispute.case_number);

    v_refund_cents := ROUND(v_refund_amt * 100)::bigint;
    SELECT available_balance_cents INTO v_curr_cents
    FROM public.merchant_balances
    WHERE business_id = v_dispute.business_id
    FOR UPDATE;

    IF FOUND AND v_curr_cents > 0 THEN
      v_debit_cents := LEAST(v_curr_cents, v_refund_cents);
      v_new_cents := v_curr_cents - v_debit_cents;

      UPDATE public.merchant_balances
      SET available_balance_cents = v_new_cents, updated_at = NOW()
      WHERE business_id = v_dispute.business_id;

      INSERT INTO public.merchant_ledger_entries (
        business_id, entry_type, amount_cents, balance_after_cents,
        reference_type, reference_id, description, metadata
      ) VALUES (
        v_dispute.business_id, 'dispute_refund', -v_debit_cents, v_new_cents,
        v_dispute.target_type, COALESCE(v_dispute.order_id::text, v_dispute.booking_id::text, v_dispute.id::text),
        'Potongan keputusan pertikaian #' || v_dispute.case_number || ' oleh Super Admin',
        jsonb_build_object(
          'case_number', v_dispute.case_number,
          'decision', p_decision,
          'refund_cents', v_refund_cents,
          'moderator_id', v_admin_id
        )
      );
    END IF;
  END IF;

  -- Sync linked Order / Booking final state
  IF v_dispute.order_id IS NOT NULL THEN
    UPDATE public.orders
    SET status = CASE
          WHEN p_decision = 'refund_full' THEN 'refunded'
          ELSE 'completed'
        END,
        payment_status = CASE
          WHEN p_decision = 'refund_full' THEN 'refunded'
          WHEN p_decision = 'refund_partial' THEN 'partial_refund'
          ELSE payment_status
        END
    WHERE id = v_dispute.order_id;
  END IF;

  IF v_dispute.booking_id IS NOT NULL THEN
    UPDATE public.bookings
    SET status = CASE
          WHEN p_decision = 'refund_full' THEN 'cancelled'
          ELSE 'completed'
        END,
        booking_metadata = COALESCE(booking_metadata, '{}'::jsonb) || jsonb_build_object(
          'dispute_resolution', p_decision,
          'approved_refund_amount', v_refund_amt,
          'moderator_note', TRIM(p_moderator_note),
          'resolved_at', NOW(),
          'payment_status', CASE
            WHEN p_decision = 'refund_full' THEN 'refunded'
            WHEN p_decision = 'refund_partial' THEN 'partial_refund'
            ELSE COALESCE(booking_metadata->>'payment_status', 'paid')
          END
        )
    WHERE id = v_dispute.booking_id;
  END IF;

  UPDATE public.disputes
  SET status = v_new_status,
      resolution_type = p_decision,
      approved_refund_amount = v_refund_amt,
      merchant_release_amount = v_release_amt,
      moderator_id = v_admin_id,
      moderator_note = TRIM(p_moderator_note),
      resolved_at = NOW()
  WHERE id = p_dispute_id
  RETURNING * INTO v_dispute;

  INSERT INTO public.dispute_messages (
    dispute_id, sender_id, sender_role, sender_name, message
  ) VALUES (
    p_dispute_id,
    NULL,
    'system',
    'Ngam Dispute Center',
    v_verdict_text || E'\nAlasan Admin: ' || TRIM(p_moderator_note)
  );

  RETURN v_dispute;
END;
$$;

REVOKE ALL ON FUNCTION public.open_dispute_case(TEXT, UUID, UUID, TEXT, UUID, TEXT, TEXT, NUMERIC, JSONB, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.open_dispute_case(TEXT, UUID, UUID, TEXT, UUID, TEXT, TEXT, NUMERIC, JSONB, TEXT) TO authenticated;

REVOKE ALL ON FUNCTION public.respond_dispute_case(UUID, TEXT, TEXT, JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.respond_dispute_case(UUID, TEXT, TEXT, JSONB) TO authenticated;

REVOKE ALL ON FUNCTION public.escalate_dispute_case(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.escalate_dispute_case(UUID, TEXT) TO authenticated;

REVOKE ALL ON FUNCTION public.withdraw_dispute_case(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.withdraw_dispute_case(UUID) TO authenticated;

REVOKE ALL ON FUNCTION public.resolve_dispute_case(UUID, TEXT, NUMERIC, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_dispute_case(UUID, TEXT, NUMERIC, TEXT) TO authenticated;

-- 9. Enable Realtime for live 3-way mediation chat & case updates
DO $$ BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'disputes'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.disputes;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'dispute_messages'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.dispute_messages;
  END IF;
EXCEPTION WHEN OTHERS THEN NULL; END $$;
-- [bootstrap] stripped top-level COMMIT;
-- <<< END: Ngam/supabase/migrations/20261118_dispute_mediation_system.sql >>>



-- >>> START: Ngam/supabase/migrations/20261118_help_center_support_tickets.sql <<<
-- =============================================================================
-- Help Center, Bug Reports & Feedback Tickets (Ngam, Ngam Business & Ngam Admin)
-- Idempotent migration: safe to run multiple times in Supabase SQL Editor.
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.support_tickets (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  ticket_code     TEXT UNIQUE NOT NULL,
  user_id         UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  business_id     UUID NULL REFERENCES public.businesses(id) ON DELETE SET NULL,
  source_app      TEXT NOT NULL DEFAULT 'ngam'
                    CHECK (source_app IN ('ngam', 'ngam_business', 'ngam_admin')),
  reporter_name   TEXT NOT NULL DEFAULT '',
  reporter_email  TEXT NOT NULL DEFAULT '',
  reporter_phone  TEXT NULL,
  category        TEXT NOT NULL DEFAULT 'bug'
                    CHECK (category IN ('bug', 'feature', 'order_issue', 'payment', 'account', 'hardware', 'other')),
  priority        TEXT NOT NULL DEFAULT 'normal'
                    CHECK (priority IN ('low', 'normal', 'high', 'urgent')),
  subject         TEXT NOT NULL,
  description     TEXT NOT NULL,
  attachment_urls JSONB NOT NULL DEFAULT '[]'::jsonb,
  app_version     TEXT NULL,
  platform        TEXT NULL,
  device_info     TEXT NULL,
  status          TEXT NOT NULL DEFAULT 'open'
                    CHECK (status IN ('open', 'in_progress', 'resolved', 'closed')),
  admin_reply     TEXT NULL,
  replied_by      UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  replied_at      TIMESTAMPTZ NULL,
  resolved_at     TIMESTAMPTZ NULL,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  updated_at      TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_support_tickets_user_created
  ON public.support_tickets (user_id, created_at DESC)
  WHERE user_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_support_tickets_business_created
  ON public.support_tickets (business_id, created_at DESC)
  WHERE business_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_support_tickets_status_created
  ON public.support_tickets (status, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_support_tickets_source_app
  ON public.support_tickets (source_app, created_at DESC);

-- Auto-update updated_at timestamp trigger
CREATE OR REPLACE FUNCTION public.fn_touch_support_tickets_updated_at()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at := timezone('utc'::text, now());
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_support_tickets_updated_at ON public.support_tickets;
CREATE TRIGGER trg_support_tickets_updated_at
  BEFORE UPDATE ON public.support_tickets
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_touch_support_tickets_updated_at();

-- Enable Row-Level Security
ALTER TABLE public.support_tickets ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Users can view own support tickets" ON public.support_tickets;
  DROP POLICY IF EXISTS "Authenticated users can submit support tickets" ON public.support_tickets;
  DROP POLICY IF EXISTS "Guests can submit anonymous support tickets" ON public.support_tickets;
  DROP POLICY IF EXISTS "Super admins manage all support tickets" ON public.support_tickets;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

-- 1. Reporter, active staff of the business, and super_admins can SELECT
DROP POLICY IF EXISTS "Users can view own support tickets" ON public.support_tickets;
CREATE POLICY "Users can view own support tickets"
  ON public.support_tickets FOR SELECT TO authenticated
  USING (
    auth.uid() = user_id
    OR (
      business_id IS NOT NULL AND (
        EXISTS (
          SELECT 1 FROM public.businesses b
          WHERE b.id = support_tickets.business_id
            AND b.owner_user_id = auth.uid()
        )
        OR EXISTS (
          SELECT 1 FROM public.team_members tm
          WHERE tm.business_id = support_tickets.business_id
            AND tm.user_id = auth.uid()
            AND tm.status = 'active'
        )
      )
    )
    OR EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  );

-- 2. Authenticated users can INSERT their own tickets
DROP POLICY IF EXISTS "Authenticated users can submit support tickets" ON public.support_tickets;
CREATE POLICY "Authenticated users can submit support tickets"
  ON public.support_tickets FOR INSERT TO authenticated
  WITH CHECK (
    user_id IS NULL OR auth.uid() = user_id
  );

-- 3. Guests (pre-login / unsigned) can INSERT anonymous tickets with contact info
DROP POLICY IF EXISTS "Guests can submit anonymous support tickets" ON public.support_tickets;
CREATE POLICY "Guests can submit anonymous support tickets"
  ON public.support_tickets FOR INSERT TO anon
  WITH CHECK (
    user_id IS NULL
  );

-- 4. Super Admins have full control (SELECT, INSERT, UPDATE, DELETE)
DROP POLICY IF EXISTS "Super admins manage all support tickets" ON public.support_tickets;
CREATE POLICY "Super admins manage all support tickets"
  ON public.support_tickets FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  );

GRANT SELECT, INSERT ON public.support_tickets TO authenticated;
GRANT UPDATE, DELETE ON public.support_tickets TO authenticated;
GRANT INSERT ON public.support_tickets TO anon;

-- Enable Supabase Realtime so Admin & Users see ticket updates immediately
DO $$ BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'support_tickets'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.support_tickets;
  END IF;
EXCEPTION WHEN OTHERS THEN NULL; END $$;
-- <<< END: Ngam/supabase/migrations/20261118_help_center_support_tickets.sql >>>



-- >>> START: Ngam/supabase/migrations/20261120_product_gallery_and_video.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM: MULTI-IMAGE GALLERY & PRODUCT VIDEO SUPPORT (SHOPEE-STYLE)
-- Date: 2026-11-20
-- Systems: Ngam Business (Merchant Upload) | Ngam (Customer Product Detail Carousel & Video)
-- Idempotent migration: safe to run multiple times in Supabase SQL Editor.
-- =========================================================================================
-- [bootstrap] stripped top-level BEGIN;
ALTER TABLE public.business_products
  ADD COLUMN IF NOT EXISTS image_urls JSONB NOT NULL DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS video_url TEXT;

-- Backfill existing products that only have single `image_url`
UPDATE public.business_products
SET image_urls = jsonb_build_array(image_url)
WHERE image_url IS NOT NULL
  AND TRIM(image_url) <> ''
  AND (
    image_urls IS NULL
    OR jsonb_typeof(image_urls) <> 'array'
    OR jsonb_array_length(image_urls) = 0
  );
-- [bootstrap] stripped top-level COMMIT;
-- <<< END: Ngam/supabase/migrations/20261120_product_gallery_and_video.sql >>>



-- >>> START: Ngam/supabase/migrations/20261123_audit_logs_and_triggers.sql <<<
-- =============================================================================
-- NGAM ECOSYSTEM — TAMPER-RESISTANT AUDIT TRAILS & AUTO-TRIGGERS
-- File: supabase/migrations/20261123_audit_logs_and_triggers.sql
--
-- Menyediakan:
--  1. Jadual `public.audit_logs` (append-only, kalis ubah suai)
--  2. Indeks pantas mengikut `business_id`, `severity`, `action`, `created_at`
--  3. Polisi RLS ketat (Pemilik, Staf Aktif & Super Admin sahaja; TIADA UPDATE/DELETE)
--  4. Auto-Trigger pangkalan data untuk perubahan kritikal pada `orders`,
--     `business_products`, dan `bookings` (dengan anti-duplikasi 5 saat)
--  5. Rekod pengaktifan permulaan bagi perniagaan sedia ada
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.audit_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  actor_user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  actor_name TEXT NOT NULL DEFAULT 'System',
  actor_email TEXT,
  actor_role TEXT NOT NULL DEFAULT 'staff',
  action TEXT NOT NULL,
  severity TEXT NOT NULL DEFAULT 'info' CHECK (severity IN ('info', 'warning', 'critical')),
  target_type TEXT,
  target_id TEXT,
  description TEXT NOT NULL,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_audit_logs_biz_created
  ON public.audit_logs (business_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_audit_logs_biz_severity
  ON public.audit_logs (business_id, severity, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_audit_logs_biz_action
  ON public.audit_logs (business_id, action);

-- ── 2. Tamper-Resistant Row Level Security (Append-Only) ─────────────────────

ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;

-- Sekat sebarang cubaan UPDATE atau DELETE oleh klien biasa/staf
REVOKE UPDATE, DELETE ON public.audit_logs FROM anon, authenticated;
GRANT SELECT, INSERT ON public.audit_logs TO authenticated;

DROP POLICY IF EXISTS "Business owner and staff can view own audit logs" ON public.audit_logs;
CREATE POLICY "Business owner and staff can view own audit logs"
  ON public.audit_logs
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = audit_logs.business_id
        AND b.owner_user_id = auth.uid()
    )
    OR EXISTS (
      SELECT 1 FROM public.team_members tm
      WHERE tm.business_id = audit_logs.business_id
        AND tm.user_id = auth.uid()
        AND COALESCE(LOWER(tm.status), 'active') <> 'inactive'
    )
    OR EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.id = auth.uid()
        AND LOWER(COALESCE(u.role, '')) IN ('super_admin', 'admin')
    )
  );

DROP POLICY IF EXISTS "Business owner and staff can insert own audit logs" ON public.audit_logs;
CREATE POLICY "Business owner and staff can insert own audit logs"
  ON public.audit_logs
  FOR INSERT
  TO authenticated
  WITH CHECK (
    (actor_user_id IS NULL OR actor_user_id = auth.uid())
    AND (
      EXISTS (
        SELECT 1 FROM public.businesses b
        WHERE b.id = audit_logs.business_id
          AND b.owner_user_id = auth.uid()
      )
      OR EXISTS (
        SELECT 1 FROM public.team_members tm
        WHERE tm.business_id = audit_logs.business_id
          AND tm.user_id = auth.uid()
          AND COALESCE(LOWER(tm.status), 'active') <> 'inactive'
      )
      OR EXISTS (
        SELECT 1 FROM public.users u
        WHERE u.id = auth.uid()
          AND LOWER(COALESCE(u.role, '')) IN ('super_admin', 'admin')
      )
    )
  );

-- ── 3. Helper Function: Insert Audit Entry Safely (Anti-Duplicate 5s) ────────

CREATE OR REPLACE FUNCTION public._record_system_audit_log(
  p_business_id UUID,
  p_action TEXT,
  p_severity TEXT,
  p_target_type TEXT,
  p_target_id TEXT,
  p_description TEXT,
  p_metadata JSONB DEFAULT '{}'::jsonb
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_actor_name TEXT := 'System';
  v_actor_email TEXT := NULL;
  v_actor_role TEXT := 'system';
  v_is_owner BOOLEAN := FALSE;
BEGIN
  IF p_business_id IS NULL THEN
    RETURN;
  END IF;

  -- Elak log berganda jika aplikasi sudah pun merekodkan tindakan yang sama dalam 5 saat terakhir
  IF p_target_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.audit_logs al
    WHERE al.business_id = p_business_id
      AND al.target_id = p_target_id
      AND al.action = p_action
      AND al.created_at > NOW() - INTERVAL '5 seconds'
  ) THEN
    RETURN;
  END IF;

  IF v_uid IS NOT NULL THEN
    SELECT
      COALESCE(NULLIF(TRIM(u.user_name), ''), SPLIT_PART(COALESCE(u.user_email, ''), '@', 1), 'Staff'),
      u.user_email
    INTO v_actor_name, v_actor_email
    FROM public.users u
    WHERE u.id = v_uid
    LIMIT 1;

    SELECT EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = p_business_id AND b.owner_user_id = v_uid
    ) INTO v_is_owner;

    IF v_is_owner THEN
      v_actor_role := 'tenant_admin';
    ELSE
      SELECT COALESCE(NULLIF(TRIM(tm.role), ''), 'staff')
      INTO v_actor_role
      FROM public.team_members tm
      WHERE tm.business_id = p_business_id AND tm.user_id = v_uid
      LIMIT 1;
      IF v_actor_role IS NULL THEN
        v_actor_role := 'staff';
      END IF;
    END IF;
  END IF;

  INSERT INTO public.audit_logs (
    business_id,
    actor_user_id,
    actor_name,
    actor_email,
    actor_role,
    action,
    severity,
    target_type,
    target_id,
    description,
    metadata
  ) VALUES (
    p_business_id,
    v_uid,
    COALESCE(NULLIF(TRIM(v_actor_name), ''), 'System'),
    v_actor_email,
    COALESCE(NULLIF(TRIM(v_actor_role), ''), 'system'),
    p_action,
    CASE WHEN p_severity IN ('info', 'warning', 'critical') THEN p_severity ELSE 'info' END,
    p_target_type,
    p_target_id,
    p_description,
    COALESCE(p_metadata, '{}'::jsonb)
  );
EXCEPTION WHEN OTHERS THEN
  -- Jangan sesekali menyekat transaksi utama sekiranya log audit gagal
  NULL;
END;
$$;

-- ── 4. Automatic Critical Triggers (Orders, Products, Bookings) ──────────────

CREATE OR REPLACE FUNCTION public.trg_audit_orders_critical_fn()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_old_st TEXT := LOWER(COALESCE(OLD.status, ''));
  v_new_st TEXT := LOWER(COALESCE(NEW.status, ''));
  v_old_pay TEXT := LOWER(COALESCE(OLD.payment_status, ''));
  v_new_pay TEXT := LOWER(COALESCE(NEW.payment_status, ''));
  v_short TEXT := UPPER(LEFT(NEW.id::TEXT, 8));
  v_changes JSONB := '[]'::jsonb;
BEGIN
  IF v_new_st = 'cancelled' AND v_old_st <> 'cancelled' THEN
    v_changes := v_changes || jsonb_build_object(
      'field', 'status',
      'label', 'Status',
      'from', UPPER(REPLACE(COALESCE(NULLIF(v_old_st, ''), 'pending'), '_', ' ')),
      'to', 'CANCELLED'
    );
    IF v_new_pay IS DISTINCT FROM v_old_pay AND v_new_pay <> '' THEN
      v_changes := v_changes || jsonb_build_object(
        'field', 'payment_status',
        'label', 'Status Bayaran',
        'from', UPPER(REPLACE(COALESCE(NULLIF(v_old_pay, ''), 'unpaid'), '_', ' ')),
        'to', UPPER(REPLACE(v_new_pay, '_', ' '))
      );
    END IF;
    PERFORM public._record_system_audit_log(
      NEW.business_id,
      'ORDER_CANCELLED',
      CASE WHEN v_new_pay IN ('refunded', 'refund_pending') THEN 'critical' ELSE 'warning' END,
      'order',
      NEW.id::TEXT,
      format('Pesanan #%s dibatalkan (RM %s).', v_short, TO_CHAR(COALESCE(NEW.total, 0), 'FM999999990.00')),
      jsonb_build_object(
        'target_label', v_short,
        'order_ref', v_short,
        'changes', v_changes,
        'details', jsonb_build_object('total', COALESCE(NEW.total, 0))
      )
    );
  ELSIF v_new_pay IN ('refunded', 'refund_pending') AND v_old_pay NOT IN ('refunded', 'refund_pending') THEN
    v_changes := jsonb_build_array(
      jsonb_build_object(
        'field', 'payment_status',
        'label', 'Status Bayaran',
        'from', UPPER(REPLACE(COALESCE(NULLIF(v_old_pay, ''), 'paid'), '_', ' ')),
        'to', UPPER(REPLACE(v_new_pay, '_', ' '))
      )
    );
    PERFORM public._record_system_audit_log(
      NEW.business_id,
      'ORDER_REFUNDED',
      'critical',
      'order',
      NEW.id::TEXT,
      format('Status bayaran pesanan #%s ditukar kepada %s (RM %s).', v_short, UPPER(REPLACE(v_new_pay, '_', ' ')), TO_CHAR(COALESCE(NEW.total, 0), 'FM999999990.00')),
      jsonb_build_object(
        'target_label', v_short,
        'order_ref', v_short,
        'changes', v_changes,
        'details', jsonb_build_object('total', COALESCE(NEW.total, 0))
      )
    );
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_audit_orders_critical ON public.orders;
CREATE TRIGGER trg_audit_orders_critical
  AFTER UPDATE ON public.orders
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_audit_orders_critical_fn();

CREATE OR REPLACE FUNCTION public.trg_audit_products_critical_fn()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_old_price TEXT;
  v_new_price TEXT;
BEGIN
  IF TG_OP = 'DELETE' THEN
    PERFORM public._record_system_audit_log(
      OLD.business_id,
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
    RETURN OLD;
  ELSIF TG_OP = 'UPDATE' THEN
    IF OLD.price IS DISTINCT FROM NEW.price THEN
      v_old_price := 'RM ' || TO_CHAR(COALESCE(OLD.price, 0), 'FM999999990.00');
      v_new_price := 'RM ' || TO_CHAR(COALESCE(NEW.price, 0), 'FM999999990.00');
      PERFORM public._record_system_audit_log(
        NEW.business_id,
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

CREATE OR REPLACE FUNCTION public.trg_audit_bookings_critical_fn()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_old_st TEXT := LOWER(COALESCE(OLD.status, ''));
  v_new_st TEXT := LOWER(COALESCE(NEW.status, ''));
  v_ref TEXT := COALESCE(
    NULLIF(TRIM(NEW.booking_metadata->>'booking_id'), ''),
    NULLIF(TRIM(NEW.booking_metadata->>'short_ref'), ''),
    UPPER(LEFT(NEW.id::TEXT, 8))
  );
BEGIN
  IF v_new_st IN ('cancelled', 'disputed') AND v_old_st <> v_new_st THEN
    PERFORM public._record_system_audit_log(
      NEW.business_id,
      CASE WHEN v_new_st = 'disputed' THEN 'BOOKING_DISPUTED' ELSE 'BOOKING_CANCELLED' END,
      CASE WHEN v_new_st = 'disputed' THEN 'critical' ELSE 'warning' END,
      'booking',
      NEW.id::TEXT,
      format('Tempahan #%s: Status (%s → %s).', v_ref, UPPER(REPLACE(COALESCE(NULLIF(v_old_st, ''), 'pending'), '_', ' ')), UPPER(REPLACE(v_new_st, '_', ' '))),
      jsonb_build_object(
        'target_label', v_ref,
        'booking_ref', v_ref,
        'changes', jsonb_build_array(
          jsonb_build_object(
            'field', 'status',
            'label', 'Status',
            'from', UPPER(REPLACE(COALESCE(NULLIF(v_old_st, ''), 'pending'), '_', ' ')),
            'to', UPPER(REPLACE(v_new_st, '_', ' '))
          )
        )
      )
    );
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_audit_bookings_critical ON public.bookings;
CREATE TRIGGER trg_audit_bookings_critical
  AFTER UPDATE ON public.bookings
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_audit_bookings_critical_fn();

-- ── 5. Seed Initial Audit Activation Record for Existing Businesses ──────────

INSERT INTO public.audit_logs (
  business_id,
  actor_user_id,
  actor_name,
  actor_role,
  action,
  severity,
  target_type,
  description,
  metadata
)
SELECT
  b.id,
  b.owner_user_id,
  'Ngam Security',
  'system',
  'SECURITY_AUDIT_INIT',
  'info',
  'system',
  'Sistem Jejak Audit & Keselamatan kalis ubah suai telah diaktifkan.',
  jsonb_build_object('source', 'migration_20261123')
FROM public.businesses b
WHERE NOT EXISTS (
  SELECT 1 FROM public.audit_logs al WHERE al.business_id = b.id
);
-- <<< END: Ngam/supabase/migrations/20261123_audit_logs_and_triggers.sql >>>



-- >>> START: Ngam/supabase/migrations/20261123_business_3layer_taxonomy.sql <<<
-- ==============================================================================
-- BUSINESS: 3-LAYER TAXONOMY CATEGORY GROUP & BOOKING MODE
-- Tarikh : 2026-11-23
-- Fail   : 20261123_business_3layer_taxonomy.sql
-- Description: Implements the clean 3-Layer Business Taxonomy on public.businesses:
--   1. category_group : Top-level discovery pillar (fnb, retail, beauty, stay,
--                       automotive, home_services, health, sports, pets,
--                       education, professional)
--   2. business_type  : Specific sub-type (restaurant, cafe_bakery, food_stall,
--                       kedai_makan, hotel, homestay, chalet, roomstay, resort,
--                       glamping, pet_hotel, barbershop, etc.)
--   3. booking_mode   : Operational booking engine ('none' | 'time_slot' | 'overnight')
-- Also backfills existing rows safely and relaxes business_industry check.
-- ==============================================================================

-- 1. Add the 3 structured columns (idempotent)
ALTER TABLE public.businesses
  ADD COLUMN IF NOT EXISTS category_group TEXT,
  ADD COLUMN IF NOT EXISTS business_type  TEXT,
  ADD COLUMN IF NOT EXISTS booking_mode   TEXT DEFAULT 'none';

-- 2. Add CHECK constraint for booking_mode
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'businesses_booking_mode_check'
  ) THEN
    ALTER TABLE public.businesses DROP CONSTRAINT businesses_booking_mode_check;
  END IF;

  ALTER TABLE public.businesses
    ADD CONSTRAINT businesses_booking_mode_check
    CHECK (booking_mode IS NULL OR booking_mode IN ('none', 'time_slot', 'overnight'));
END $$;

-- 3. Relax business_industry CHECK constraint to support all top-level groups + legacy values
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'businesses_business_industry_check'
  ) THEN
    ALTER TABLE public.businesses DROP CONSTRAINT businesses_business_industry_check;
  END IF;

  ALTER TABLE public.businesses
    ADD CONSTRAINT businesses_business_industry_check
    CHECK (
      business_industry IS NULL OR business_industry IN (
        -- Legacy core 4 pillars
        'fnb', 'barber', 'retail', 'services',
        -- Extended category groups
        'stay', 'hospitality', 'beauty', 'pets', 'automotive',
        'home_services', 'sports', 'health', 'education', 'professional',
        -- Legacy granular values
        'restaurant', 'cafe', 'barbershop', 'salon', 'minimarket', 'hotel', 'homestay'
      )
    );
END $$;

-- 4. Backfill business_type from business_settings.operating_hours->>'business_type' if present
UPDATE public.businesses b
SET business_type = LOWER(TRIM(bs.operating_hours->>'business_type'))
FROM public.business_settings bs
WHERE bs.business_id = b.id
  AND (b.business_type IS NULL OR TRIM(b.business_type) = '')
  AND bs.operating_hours ? 'business_type'
  AND NULLIF(TRIM(bs.operating_hours->>'business_type'), '') IS NOT NULL;

-- 5. Fallback backfill business_type from business_industry / business_name
UPDATE public.businesses
SET business_type = CASE
  WHEN LOWER(COALESCE(business_name, '')) ~ '(hotel kucing|cat hotel|pet hotel|asrama kucing|cattery)' THEN 'pet_hotel'
  WHEN LOWER(COALESCE(business_name, '')) ~ '(grooming|dandanan haiwan|spa kucing)' THEN 'pet_grooming'
  WHEN LOWER(COALESCE(business_name, '')) ~ '(homestay)' THEN 'homestay'
  WHEN LOWER(COALESCE(business_name, '')) ~ '(chalet)' THEN 'chalet'
  WHEN LOWER(COALESCE(business_name, '')) ~ '(roomstay)' THEN 'roomstay'
  WHEN LOWER(COALESCE(business_name, '')) ~ '(resort)' THEN 'resort'
  WHEN LOWER(COALESCE(business_name, '')) ~ '(glamping)' THEN 'glamping'
  WHEN LOWER(COALESCE(business_name, '')) ~ '(hotel|motel|lodge|villa)' THEN 'hotel'
  WHEN LOWER(COALESCE(business_industry, '')) IN ('fnb', 'restaurant') THEN 'restaurant'
  WHEN LOWER(COALESCE(business_industry, '')) IN ('cafe', 'bakery') THEN 'cafe_bakery'
  WHEN LOWER(COALESCE(business_industry, '')) IN ('barber', 'barbershop') THEN 'barbershop'
  WHEN LOWER(COALESCE(business_industry, '')) IN ('salon', 'beauty') THEN 'muslimah_salon'
  WHEN LOWER(COALESCE(business_industry, '')) IN ('retail', 'minimarket') THEN 'minimarket'
  WHEN LOWER(COALESCE(business_industry, '')) = 'pets' THEN 'pet_hotel'
  WHEN LOWER(COALESCE(business_industry, '')) IN ('stay', 'hospitality') THEN 'hotel'
  ELSE 'home_cleaning'
END
WHERE business_type IS NULL OR TRIM(business_type) = '';

-- 6. Backfill category_group from business_type
UPDATE public.businesses
SET category_group = CASE
  WHEN business_type IN ('restaurant', 'cafe_bakery', 'food_stall', 'kedai_makan', 'food_truck', 'catering', 'dessert_drinks') THEN 'fnb'
  WHEN business_type IN ('hotel', 'homestay', 'chalet', 'roomstay', 'resort', 'glamping') THEN 'stay'
  WHEN business_type IN ('minimarket', 'fresh_market', 'florist', 'boutique_fashion', 'jewelry_gold') THEN 'retail'
  WHEN business_type IN ('barbershop', 'muslimah_salon', 'spa_massage', 'nail_lash', 'aesthetic_clinic') THEN 'beauty'
  WHEN business_type IN ('carwash', 'detailing', 'workshop', 'tyre_battery', 'tint_accessories', 'motorcycle_shop') THEN 'automotive'
  WHEN business_type IN ('aircond_service', 'home_cleaning', 'plumbing_electric', 'laundry_dobi', 'renovation_contractor', 'pest_control') THEN 'home_services'
  WHEN business_type IN ('medical_clinic', 'dental_clinic', 'physiotherapy', 'optical_shop', 'pharmacy', 'acupuncture_hijama') THEN 'health'
  WHEN business_type IN ('badminton_court', 'pickleball_court', 'fitness_gym', 'yoga_pilates', 'swimming_academy') THEN 'sports'
  WHEN business_type IN ('pet_hotel', 'pet_grooming', 'pet_clinic', 'pet_shop', 'pet_cafe') THEN 'pets'
  WHEN business_type IN ('tuition_center', 'quran_class', 'kindergarten_daycare', 'music_art', 'driving_school') THEN 'education'
  WHEN business_type IN ('photography_studio', 'printing_banner', 'gadget_repair', 'coworking_space', 'event_hall') THEN 'professional'
  WHEN LOWER(COALESCE(business_industry, '')) = 'fnb' THEN 'fnb'
  WHEN LOWER(COALESCE(business_industry, '')) = 'barber' THEN 'beauty'
  WHEN LOWER(COALESCE(business_industry, '')) = 'retail' THEN 'retail'
  ELSE 'home_services'
END
WHERE category_group IS NULL OR TRIM(category_group) = '';

-- 7. Backfill booking_mode ('none' | 'time_slot' | 'overnight') from business_type
UPDATE public.businesses
SET booking_mode = CASE
  WHEN business_type IN ('hotel', 'homestay', 'chalet', 'roomstay', 'resort', 'glamping', 'pet_hotel') THEN 'overnight'
  WHEN business_type IN (
    'barbershop', 'muslimah_salon', 'spa_massage', 'nail_lash', 'aesthetic_clinic',
    'carwash', 'detailing', 'workshop', 'tyre_battery', 'tint_accessories', 'motorcycle_shop',
    'aircond_service', 'home_cleaning', 'plumbing_electric', 'renovation_contractor', 'pest_control',
    'medical_clinic', 'dental_clinic', 'physiotherapy', 'acupuncture_hijama',
    'badminton_court', 'pickleball_court', 'fitness_gym', 'yoga_pilates', 'swimming_academy',
    'pet_grooming', 'pet_clinic',
    'tuition_center', 'quran_class', 'kindergarten_daycare', 'music_art', 'driving_school',
    'photography_studio', 'gadget_repair', 'coworking_space', 'event_hall',
    'restaurant', 'catering', 'pet_cafe'
  ) THEN 'time_slot'
  ELSE 'none'
END
WHERE booking_mode IS NULL OR TRIM(booking_mode) = '' OR booking_mode = 'none';

-- 8. Performance indexes for customer discovery & filtering
CREATE INDEX IF NOT EXISTS idx_businesses_category_group ON public.businesses (category_group);
CREATE INDEX IF NOT EXISTS idx_businesses_business_type  ON public.businesses (business_type);
CREATE INDEX IF NOT EXISTS idx_businesses_booking_mode   ON public.businesses (booking_mode);
-- <<< END: Ngam/supabase/migrations/20261123_business_3layer_taxonomy.sql >>>



-- >>> START: Ngam/supabase/migrations/20261125_atomic_stock_deduction_and_restore.sql <<<
-- ==============================================================================
-- INVENTORY: ATOMIC STOCK DEDUCTION & AUTO RESTORE TRIGGER
-- Tarikh : 2026-11-25
-- Fail   : 20261125_atomic_stock_deduction_and_restore.sql
-- Purpose:
--   Fixes the critical inventory stock bug where customer purchases in Ngam
--   failed to deduct `business_products.stock` due to RLS ("Owners manage
--   products"), Web same-tab redirects bypassing client-side code, and lack of
--   idempotent tracking on cancellations/refunds.
--
-- Features:
--   1. Adds `stock_deducted` and `stock_restored` boolean flags to `public.orders`.
--   2. Atomic `SECURITY DEFINER` RPC `public.deduct_order_stock(p_order_id UUID)`
--      with row-level `FOR UPDATE` locking (prevents race conditions & double
--      deduction across client, POS, webhook, and DB triggers).
--   3. Atomic `SECURITY DEFINER` RPC `public.restore_order_stock(p_order_id UUID)`
--      that ONLY restores stock if `stock_deducted = TRUE AND stock_restored = FALSE`
--      (prevents stock inflation when cancelling unpaid/never-deducted orders).
--   4. Automatic `AFTER UPDATE` trigger on `public.orders` so:
--      - Marking an order `payment_status = 'paid'` ALWAYS deducts stock.
--      - Marking an order `status = 'cancelled'` ALWAYS restores deducted stock.
-- ==============================================================================

-- 1. Idempotency tracking columns on public.orders
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS stock_deducted BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS stock_restored BOOLEAN NOT NULL DEFAULT FALSE;

-- 2. Atomic SECURITY DEFINER stock deduction RPC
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
BEGIN
  IF p_order_id IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'null_order_id');
  END IF;

  -- Lock the order row so concurrent calls (client + webhook + trigger) serialize cleanly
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

  IF LOWER(COALESCE(v_order.status, '')) = 'cancelled' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'order_cancelled');
  END IF;

  -- Aggregate quantities per product_id in case same product appears on multiple order_items lines
  FOR v_item IN
    SELECT oi.product_id, SUM(GREATEST(0, COALESCE(oi.quantity, 0)))::INTEGER AS total_qty
    FROM public.order_items oi
    WHERE oi.order_id = p_order_id
      AND oi.product_id IS NOT NULL
    GROUP BY oi.product_id
    ORDER BY oi.product_id
  LOOP
    IF v_item.total_qty <= 0 THEN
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
      v_new_stock := GREATEST(0, COALESCE(v_cur_stock, 0) - v_item.total_qty);
      UPDATE public.business_products
      SET stock = v_new_stock
      WHERE id = v_item.product_id;
      v_deducted_items := v_deducted_items + 1;
    END IF;
  END LOOP;

  UPDATE public.orders
  SET stock_deducted = TRUE,
      stock_restored = FALSE
  WHERE id = p_order_id;

  RETURN jsonb_build_object(
    'ok', true,
    'deducted_products', v_deducted_items
  );
END;
$$;

-- 3. Atomic SECURITY DEFINER stock restoration RPC (on cancel / void / refund)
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

  -- Strictly restore ONLY if stock was actually deducted and not yet restored
  IF COALESCE(v_order.stock_deducted, FALSE) = FALSE THEN
    RETURN jsonb_build_object('ok', true, 'skipped', 'never_deducted');
  END IF;

  IF COALESCE(v_order.stock_restored, FALSE) = TRUE THEN
    RETURN jsonb_build_object('ok', true, 'already_restored', true);
  END IF;

  FOR v_item IN
    SELECT oi.product_id, SUM(GREATEST(0, COALESCE(oi.quantity, 0)))::INTEGER AS total_qty
    FROM public.order_items oi
    WHERE oi.order_id = p_order_id
      AND oi.product_id IS NOT NULL
    GROUP BY oi.product_id
    ORDER BY oi.product_id
  LOOP
    IF v_item.total_qty <= 0 THEN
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
      SET stock = GREATEST(0, COALESCE(v_cur_stock, 0) + v_item.total_qty)
      WHERE id = v_item.product_id;
      v_restored_items := v_restored_items + 1;
    END IF;
  END LOOP;

  UPDATE public.orders
  SET stock_restored = TRUE
  WHERE id = p_order_id;

  RETURN jsonb_build_object(
    'ok', true,
    'restored_products', v_restored_items
  );
END;
$$;

-- 4. Grant execution rights to authenticated users (customers & merchants) and service_role
REVOKE ALL ON FUNCTION public.deduct_order_stock(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.restore_order_stock(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.deduct_order_stock(UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.restore_order_stock(UUID) TO authenticated, service_role;

-- 5. Automatic server-side trigger on public.orders for paid & cancelled transitions
CREATE OR REPLACE FUNCTION public.fn_orders_auto_stock_sync()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Auto-deduct when order transitions to paid (covers CHIP webhook, Web redirect, Pay Later)
  IF LOWER(COALESCE(NEW.payment_status, '')) = 'paid'
     AND LOWER(COALESCE(NEW.status, '')) <> 'cancelled'
     AND COALESCE(NEW.stock_deducted, FALSE) = FALSE THEN
    PERFORM public.deduct_order_stock(NEW.id);
  END IF;

  -- Auto-restore when order transitions to cancelled (covers customer cancel, merchant cancel, void, expiry)
  IF LOWER(COALESCE(NEW.status, '')) = 'cancelled'
     AND LOWER(COALESCE(OLD.status, '')) <> 'cancelled'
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
-- <<< END: Ngam/supabase/migrations/20261125_atomic_stock_deduction_and_restore.sql >>>



-- >>> START: Ngam/supabase/migrations/20261126_easyparcel_integration.sql <<<
-- ==============================================================================
-- BUSINESS: EASYPARCEL LOGISTICS INTEGRATION & ORDER SHIPMENTS
-- Tarikh : 2026-11-26
-- Fail   : 20261126_easyparcel_integration.sql
-- ==============================================================================

-- 1. Jadual Konfigurasi Integrasi Perniagaan (Boleh diguna semula untuk EasyParcel, Lalamove, WhatsApp, Webhooks, dll.)
CREATE TABLE IF NOT EXISTS public.business_integrations (
  id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id    UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  provider       TEXT NOT NULL, -- cth: 'easyparcel', 'lalamove', 'whatsapp_api', 'webhooks'
  is_connected   BOOLEAN NOT NULL DEFAULT FALSE,
  environment    TEXT NOT NULL DEFAULT 'demo' CHECK (environment IN ('demo', 'live')),
  api_key        TEXT,
  config         JSONB NOT NULL DEFAULT '{}'::jsonb,
  last_synced_at TIMESTAMPTZ,
  created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT uq_business_integrations_provider UNIQUE (business_id, provider)
);

CREATE INDEX IF NOT EXISTS idx_business_integrations_biz
  ON public.business_integrations (business_id, provider);

ALTER TABLE public.business_integrations ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Business integrations owner and staff read" ON public.business_integrations;
DROP POLICY IF EXISTS "Business integrations owner and staff write" ON public.business_integrations;

CREATE POLICY "Business integrations owner and staff read"
  ON public.business_integrations FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = business_integrations.business_id
        AND b.owner_user_id = auth.uid()
    )
    OR public.is_active_staff_of(business_integrations.business_id, ARRAY['tenant_admin', 'manager', 'staff'])
    OR EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  );

DROP POLICY IF EXISTS "Business integrations owner and staff write" ON public.business_integrations;
CREATE POLICY "Business integrations owner and staff write"
  ON public.business_integrations FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = business_integrations.business_id
        AND b.owner_user_id = auth.uid()
    )
    OR public.is_active_staff_of(business_integrations.business_id, ARRAY['tenant_admin', 'manager'])
    OR EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = business_integrations.business_id
        AND b.owner_user_id = auth.uid()
    )
    OR public.is_active_staff_of(business_integrations.business_id, ARRAY['tenant_admin', 'manager'])
    OR EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  );

-- 2. Jadual Penghantaran Pesanan (Rekod AWB, Kurier & Tracking EasyParcel)
CREATE TABLE IF NOT EXISTS public.order_shipments (
  id                     UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id            UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  order_id               UUID NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  provider               TEXT NOT NULL DEFAULT 'easyparcel',
  environment            TEXT NOT NULL DEFAULT 'demo' CHECK (environment IN ('demo', 'live')),
  ep_order_no            TEXT,
  ep_parcel_no           TEXT,
  courier_id             TEXT,
  courier_name           TEXT,
  service_id             TEXT,
  service_name           TEXT,
  awb_number             TEXT,
  awb_pdf_url            TEXT,
  tracking_url           TEXT,
  shipping_cost          NUMERIC(10, 2) NOT NULL DEFAULT 0,
  weight_kg              NUMERIC(8, 2) NOT NULL DEFAULT 1.00,
  pickup_date            DATE,
  status                 TEXT NOT NULL DEFAULT 'created', -- created, paid, in_transit, delivered, failed, cancelled
  latest_tracking_status TEXT,
  tracking_events        JSONB NOT NULL DEFAULT '[]'::jsonb,
  sender_info            JSONB NOT NULL DEFAULT '{}'::jsonb,
  receiver_info          JSONB NOT NULL DEFAULT '{}'::jsonb,
  raw_response           JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at             TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at             TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_order_shipments_order_id
  ON public.order_shipments (order_id);
CREATE INDEX IF NOT EXISTS idx_order_shipments_business_id
  ON public.order_shipments (business_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_order_shipments_awb
  ON public.order_shipments (awb_number) WHERE awb_number IS NOT NULL;

ALTER TABLE public.order_shipments ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Order shipments read policy" ON public.order_shipments;
DROP POLICY IF EXISTS "Order shipments write policy" ON public.order_shipments;

CREATE POLICY "Order shipments read policy"
  ON public.order_shipments FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = order_shipments.business_id
        AND b.owner_user_id = auth.uid()
    )
    OR public.is_active_staff_of(order_shipments.business_id, ARRAY['tenant_admin', 'manager', 'staff'])
    OR EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id = order_shipments.order_id
        AND (o.customer_id = auth.uid() OR o.owner_user_id = auth.uid())
    )
    OR EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  );

DROP POLICY IF EXISTS "Order shipments write policy" ON public.order_shipments;
CREATE POLICY "Order shipments write policy"
  ON public.order_shipments FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = order_shipments.business_id
        AND b.owner_user_id = auth.uid()
    )
    OR public.is_active_staff_of(order_shipments.business_id, ARRAY['tenant_admin', 'manager', 'staff'])
    OR EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = order_shipments.business_id
        AND b.owner_user_id = auth.uid()
    )
    OR public.is_active_staff_of(order_shipments.business_id, ARRAY['tenant_admin', 'manager', 'staff'])
    OR EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  );

-- 3. Tambah lajur ringkas tracking pada jadual `orders` untuk paparan segera di aplikasi peniaga & pelanggan
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS courier_name TEXT,
  ADD COLUMN IF NOT EXISTS tracking_number TEXT,
  ADD COLUMN IF NOT EXISTS tracking_url TEXT,
  ADD COLUMN IF NOT EXISTS awb_pdf_url TEXT;

-- 4. Berikan kebenaran jadual kepada role `authenticated` & `service_role` (RLS kekal aktif melindungi setiap baris)
GRANT SELECT, INSERT, UPDATE, DELETE ON public.business_integrations TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.order_shipments TO authenticated;
GRANT ALL ON public.business_integrations TO service_role;
GRANT ALL ON public.order_shipments TO service_role;

-- <<< END: Ngam/supabase/migrations/20261126_easyparcel_integration.sql >>>



-- >>> START: Ngam/supabase/migrations/20261126_order_shipping_columns.sql <<<
-- ==============================================================================
-- ORDER: ADD SHIPPING_FEE AND SHIPPING_SERVICE_ID TO ORDERS
-- Tarikh : 2026-11-26
-- Fail   : 20261126_order_shipping_columns.sql
-- ==============================================================================
-- Asingkan kos penghantaran kurier daripada hasil jualan produk supaya laporan
-- jualan & payout peniaga lebih tepat, serta simpan service_id & courier_id untuk
-- fungsi 1-klik "Atur Penghantaran & Cetak AWB".

ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS shipping_fee NUMERIC(10, 2) NOT NULL DEFAULT 0.00,
  ADD COLUMN IF NOT EXISTS shipping_service_id TEXT,
  ADD COLUMN IF NOT EXISTS shipping_courier_id TEXT;

COMMENT ON COLUMN public.orders.shipping_fee IS 'Courier postage paid by customer (RM), separated from merchant product sales for payout calculation';
COMMENT ON COLUMN public.orders.shipping_service_id IS 'EasyParcel service_id chosen at customer checkout for 1-click AWB arrangement';
COMMENT ON COLUMN public.orders.shipping_courier_id IS 'EasyParcel courier_id chosen at customer checkout';

-- Reload PostgREST schema cache
NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261126_order_shipping_columns.sql >>>



-- >>> START: Ngam/supabase/migrations/20261126_platform_integrations_oauth.sql <<<
-- ==============================================================================
-- BUSINESS: PLATFORM INTEGRATIONS OAUTH TOKEN STORE
-- Tarikh : 2026-11-26
-- Fail   : 20261126_platform_integrations_oauth.sql
-- ==============================================================================

-- Jadual selamat peringkat platform untuk menyimpan token OAuth 2.0
-- (cth: EasyParcel NextGen, Lalamove, dll.) — hanya boleh diakses oleh Service Role & Super Admin.
CREATE TABLE IF NOT EXISTS public.platform_integrations (
  provider           TEXT PRIMARY KEY, -- cth: 'easyparcel_nextgen'
  access_token       TEXT,
  refresh_token      TEXT,
  expires_at         TIMESTAMPTZ,
  refresh_expires_at TIMESTAMPTZ,
  redirect_uri       TEXT,
  metadata           JSONB NOT NULL DEFAULT '{}'::jsonb,
  updated_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_at         TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.platform_integrations ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Platform integrations super admin only" ON public.platform_integrations;

CREATE POLICY "Platform integrations super admin only"
  ON public.platform_integrations FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  );
-- <<< END: Ngam/supabase/migrations/20261126_platform_integrations_oauth.sql >>>



-- >>> START: Ngam/supabase/migrations/20261126_product_weight_for_shipping.sql <<<
-- ==============================================================================
-- INVENTORY: ADD PRODUCT WEIGHT_KG FOR SHIPPING & EASYPARCEL
-- Tarikh : 2026-11-26
-- Fail   : 20261126_product_weight_for_shipping.sql
-- ==============================================================================

-- Tambah lajur berat penghantaran (kg) pada jadual produk supaya kadar pos EasyParcel
-- dikira secara tepat mengikut berat sebenar item dalam troli pelanggan & pesanan peniaga.
ALTER TABLE public.business_products
  ADD COLUMN IF NOT EXISTS weight_kg NUMERIC(8, 2) NOT NULL DEFAULT 0.50 CHECK (weight_kg >= 0);
-- <<< END: Ngam/supabase/migrations/20261126_product_weight_for_shipping.sql >>>

