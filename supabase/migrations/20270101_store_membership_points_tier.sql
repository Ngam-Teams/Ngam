-- ==============================================================================
-- WALLET & POINTS: STORE MEMBERSHIP POINTS AND TIER COLUMNS
-- Tarikh : 2027-01-01
-- Fail   : 20270101_store_membership_points_tier.sql
-- ==============================================================================

-- 1. Allow program_id to be NULL so member_only & points stores can enroll
--    members without requiring a stamp-specific row in loyalty_programs.
ALTER TABLE public.customer_loyalty_cards
  ALTER COLUMN program_id DROP NOT NULL;

-- 2. Add store points, tier, visit count, total spend, and readable member code
ALTER TABLE public.customer_loyalty_cards
  ADD COLUMN IF NOT EXISTS points_balance INT NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS lifetime_points INT NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS tier TEXT NOT NULL DEFAULT 'Member',
  ADD COLUMN IF NOT EXISTS total_visits INT NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS total_spent NUMERIC(10,2) NOT NULL DEFAULT 0.00,
  ADD COLUMN IF NOT EXISTS member_code TEXT NULL;

-- 3. Backfill readable member_code for existing rows where missing
UPDATE public.customer_loyalty_cards
SET member_code = 'NGM-' || UPPER(SUBSTRING(REPLACE(id::text, '-', '') FROM 1 FOR 6))
WHERE member_code IS NULL OR TRIM(member_code) = '';

-- 4. Performance index for customer Memberships Hub lookup
CREATE INDEX IF NOT EXISTS idx_customer_loyalty_cards_user_created
  ON public.customer_loyalty_cards (user_id, created_at DESC);

-- 5. Keep join_store_membership RPC aligned with member_code & nullable program_id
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
  v_code TEXT;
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

  SELECT id, COALESCE(stamps_required, total_stamps, 5)
  INTO v_program_id, v_stamps_req
  FROM public.loyalty_programs
  WHERE business_id = p_business_id
  ORDER BY created_at ASC
  LIMIT 1;

  v_new_id := gen_random_uuid();
  v_code := 'NGM-' || UPPER(SUBSTRING(REPLACE(v_new_id::text, '-', '') FROM 1 FOR 6));

  INSERT INTO public.customer_loyalty_cards (
    id, program_id, business_id, user_id, customer_name, customer_phone,
    current_stamps, total_stamps_required, points_balance, lifetime_points,
    tier, total_visits, total_spent, member_code
  ) VALUES (
    v_new_id, v_program_id, p_business_id, v_uid,
    COALESCE(v_name, 'Pelanggan Ngam'), COALESCE(v_phone, ''),
    0, COALESCE(v_stamps_req, 5), 0, 0,
    'Member', 0, 0.00, v_code
  );

  RETURN v_new_id;
END;
$$;
