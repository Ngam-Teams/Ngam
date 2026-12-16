-- ==============================================================================
-- SECURITY PATCH: PDPA PRIVACY LOCKDOWN (USERS, LOYALTY CARDS, QUEUE TICKETS)
-- Tarikh : 2026-12-16
-- Fail   : 20261216_security_pdpa_privacy_lockdown.sql
-- ==============================================================================
-- Tujuan:
-- 1. public.users: Tutup bacaan terbuka (`USING (true)`) supaya pengguna biasa
--    TIDAK boleh tarik email, telefon, alamat, tarikh lahir, baki, atau token FCM
--    pengguna lain. Peniaga/staf hanya boleh baca pelanggan yang pernah berurusan
--    (order / booking / chat) dengan kedai mereka.
-- 2. RPC selamat `get_public_user_profiles(UUID[])` (hanya pulangkan id, nama, avatar)
--    dan `lookup_user_id_by_email(TEXT)` (hanya untuk pemilik kedai / super_admin
--    tambah staf, pulangkan UUID sahaja tanpa PII).
-- 3. public.customer_loyalty_cards: Tutup bacaan awam (`USING (true)`). Pelanggan
--    hanya boleh baca kad kesetiaan sendiri; peniaga/staf/admin kekal boleh urus
--    kad kedai mereka.
-- 4. public.queue_tickets: Halang `anon` daripada membaca `customer_name` /
--    `customer_phone` dan halang `anon` daripada spam INSERT tiket giliran.
-- Idempotent: selamat dijalankan berulang kali.

-- ------------------------------------------------------------------------------
-- 1. PUBLIC.USERS — Tutup bacaan terbuka (PDPA)
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "Users can be viewed by anyone" ON public.users;
DROP POLICY IF EXISTS "Users read own or business customers" ON public.users;

CREATE POLICY "Users read own or business customers"
  ON public.users FOR SELECT TO authenticated
  USING (
    id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
    OR EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.customer_id = users.id
        AND (
          o.owner_user_id = auth.uid()
          OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = o.business_id AND b.owner_user_id = auth.uid())
          OR public.is_active_staff_of(o.business_id)
        )
    )
    OR EXISTS (
      SELECT 1 FROM public.bookings bk
      WHERE bk.customer_id = users.id
        AND (
          EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = bk.business_id AND b.owner_user_id = auth.uid())
          OR public.is_active_staff_of(bk.business_id)
        )
    )
    OR EXISTS (
      SELECT 1 FROM public.conversations c
      WHERE (c.user1_id = users.id AND c.user2_id = auth.uid())
         OR (c.user2_id = users.id AND c.user1_id = auth.uid())
         OR (
           c.business_id IS NOT NULL
           AND (c.user1_id = users.id OR c.user2_id = users.id)
           AND (
             EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = c.business_id AND b.owner_user_id = auth.uid())
             OR public.is_active_staff_of(c.business_id)
           )
         )
    )
  );

-- RPC selamat untuk komen feed & paparan profil awam (TIADA email/telefon/alamat/baki)
CREATE OR REPLACE FUNCTION public.get_public_user_profiles(p_user_ids UUID[])
RETURNS TABLE (
  id UUID,
  user_name VARCHAR,
  user_avatar_url VARCHAR
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT u.id, u.user_name, u.user_avatar_url
  FROM public.users u
  WHERE u.id = ANY(COALESCE(p_user_ids, ARRAY[]::UUID[]));
$$;

REVOKE ALL ON FUNCTION public.get_public_user_profiles(UUID[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_user_profiles(UUID[]) TO anon, authenticated;

-- RPC selamat untuk pemilik kedai / super_admin cari UUID staf melalui email
-- (pulangkan UUID sahaja, tiada nama/telefon/alamat didedahkan)
CREATE OR REPLACE FUNCTION public.lookup_user_id_by_email(p_email TEXT)
RETURNS UUID
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_target UUID;
BEGIN
  IF v_uid IS NULL OR NULLIF(TRIM(COALESCE(p_email, '')), '') IS NULL THEN
    RETURN NULL;
  END IF;

  IF NOT (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.owner_user_id = v_uid)
    OR EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = v_uid AND ur.role = 'super_admin')
  ) THEN
    RETURN NULL;
  END IF;

  SELECT u.id INTO v_target
  FROM public.users u
  WHERE LOWER(u.user_email) = LOWER(TRIM(p_email))
  LIMIT 1;

  RETURN v_target;
END;
$$;

REVOKE ALL ON FUNCTION public.lookup_user_id_by_email(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.lookup_user_id_by_email(TEXT) TO authenticated;

-- ------------------------------------------------------------------------------
-- 2. PUBLIC.CUSTOMER_LOYALTY_CARDS — Tutup bacaan awam (nama & telefon pelanggan)
-- ------------------------------------------------------------------------------
ALTER TABLE public.customer_loyalty_cards
  ADD COLUMN IF NOT EXISTS user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL;

DROP POLICY IF EXISTS "Customer loyalty cards public read" ON public.customer_loyalty_cards;
DROP POLICY IF EXISTS "Customers read own loyalty cards" ON public.customer_loyalty_cards;
CREATE POLICY "Customers read own loyalty cards"
  ON public.customer_loyalty_cards FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
  );

DROP POLICY IF EXISTS "Customers join loyalty program" ON public.customer_loyalty_cards;
CREATE POLICY "Customers join loyalty program"
  ON public.customer_loyalty_cards FOR INSERT TO authenticated
  WITH CHECK (
    (user_id = auth.uid() OR user_id IS NULL)
    AND COALESCE(current_stamps, 0) = 0
    AND COALESCE(total_rewards_redeemed, 0) = 0
  );

REVOKE SELECT ON public.customer_loyalty_cards FROM anon;

-- ------------------------------------------------------------------------------
-- 3. PUBLIC.QUEUE_TICKETS — Lindungi nama/telefon daripada anon & sekat spam INSERT
-- ------------------------------------------------------------------------------
REVOKE SELECT ON public.queue_tickets FROM anon;
GRANT SELECT (id, business_id, ticket_number, status, created_at) ON public.queue_tickets TO anon;

DROP POLICY IF EXISTS "Queue tickets public insert" ON public.queue_tickets;
CREATE POLICY "Queue tickets authenticated insert"
  ON public.queue_tickets FOR INSERT TO authenticated
  WITH CHECK (
    status IN ('waiting', 'pending')
  );

NOTIFY pgrst, 'reload schema';
