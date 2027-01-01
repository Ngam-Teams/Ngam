-- ==============================================================================
-- WALLET & POINTS: MERCHANT LOYALTY POINTS AND UNIVERSAL QR RPCS
-- Tarikh : 2027-01-01
-- Fail   : 20270101_merchant_loyalty_points_and_qr_rpcs.sql
-- ==============================================================================

-- 1. Clean up literal placeholder phone strings ('N/A', 'NA', 'null', '-')
UPDATE public.customer_loyalty_cards
SET customer_phone = ''
WHERE LOWER(TRIM(COALESCE(customer_phone, ''))) IN ('n/a', 'na', 'null', 'none', '-', 'undefined');

-- 2. Helpful index for merchant lookup by business + member_code / phone / user_id
CREATE INDEX IF NOT EXISTS idx_customer_loyalty_cards_biz_user
  ON public.customer_loyalty_cards (business_id, user_id);

CREATE INDEX IF NOT EXISTS idx_customer_loyalty_cards_biz_code
  ON public.customer_loyalty_cards (business_id, member_code);

CREATE INDEX IF NOT EXISTS idx_customer_loyalty_cards_biz_phone
  ON public.customer_loyalty_cards (business_id, customer_phone);

-- 3. Internal helper to authorize merchant owner, team member, or super_admin
CREATE OR REPLACE FUNCTION public._assert_business_loyalty_access(p_business_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_allowed BOOLEAN := FALSE;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = p_business_id AND b.owner_user_id = v_uid
  ) OR EXISTS (
    SELECT 1 FROM public.team_members tm
    WHERE tm.business_id = p_business_id AND tm.user_id = v_uid
  ) OR EXISTS (
    SELECT 1 FROM public.user_roles ur
    WHERE ur.user_id = v_uid AND ur.role = 'super_admin'
  ) INTO v_allowed;

  IF NOT v_allowed THEN
    RAISE EXCEPTION 'Not authorized to manage loyalty for this business';
  END IF;
END;
$$;

-- 4. Resolve an existing store member OR auto-enroll from Universal Ngam QR / Phone / Member Code
CREATE OR REPLACE FUNCTION public.merchant_resolve_or_enroll_member(
  p_business_id UUID,
  p_identifier TEXT,
  p_customer_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_raw TEXT := TRIM(COALESCE(p_identifier, ''));
  v_upper TEXT;
  v_digits TEXT;
  v_norm_phone TEXT;
  v_alt_phone TEXT;
  v_parsed_uuid UUID;
  v_card public.customer_loyalty_cards%ROWTYPE;
  v_user_id UUID;
  v_user_name TEXT;
  v_user_phone TEXT;
  v_program_id UUID;
  v_stamps_req INT := 5;
  v_new_id UUID;
  v_code TEXT;
BEGIN
  PERFORM public._assert_business_loyalty_access(p_business_id);

  IF v_raw = '' THEN
    RAISE EXCEPTION 'Customer identifier is required';
  END IF;

  v_upper := UPPER(v_raw);

  -- Strip known Universal Ngam QR prefixes
  IF v_upper LIKE 'NGAM-USER:%' THEN
    v_raw := TRIM(SUBSTRING(v_raw FROM 11));
  ELSIF v_upper LIKE 'NGAM:USER:%' THEN
    v_raw := TRIM(SUBSTRING(v_raw FROM 11));
  ELSIF v_upper LIKE 'NGAM-MEM:%' THEN
    v_raw := TRIM(SUBSTRING(v_raw FROM 10));
  END IF;
  v_upper := UPPER(v_raw);

  -- Try parsing as UUID
  IF v_raw ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    v_parsed_uuid := v_raw::UUID;
  END IF;

  -- Normalize phone (Malaysian 60 -> 0)
  v_digits := REGEXP_REPLACE(v_raw, '\D', '', 'g');
  IF LEFT(v_digits, 2) = '60' AND LENGTH(v_digits) >= 10 THEN
    v_norm_phone := '0' || SUBSTRING(v_digits FROM 3);
    v_alt_phone := v_digits;
  ELSIF LEFT(v_digits, 1) = '0' AND LENGTH(v_digits) >= 9 THEN
    v_norm_phone := v_digits;
    v_alt_phone := '60' || SUBSTRING(v_digits FROM 2);
  ELSE
    v_norm_phone := '';
    v_alt_phone := '';
  END IF;

  -- A. Try finding existing card in this business
  IF v_parsed_uuid IS NOT NULL THEN
    SELECT * INTO v_card
    FROM public.customer_loyalty_cards
    WHERE business_id = p_business_id
      AND (user_id = v_parsed_uuid OR id = v_parsed_uuid)
    ORDER BY created_at ASC
    LIMIT 1;
  END IF;

  IF v_card.id IS NULL AND v_upper LIKE 'NGM-%' THEN
    -- Match by card member_code OR by universal NGM-<first 8 chars of user_id>
    SELECT * INTO v_card
    FROM public.customer_loyalty_cards
    WHERE business_id = p_business_id
      AND (
        UPPER(COALESCE(member_code, '')) = v_upper
        OR (user_id IS NOT NULL AND 'NGM-' || UPPER(LEFT(REPLACE(user_id::text, '-', ''), 8)) = v_upper)
      )
    ORDER BY created_at ASC
    LIMIT 1;
  END IF;

  IF v_card.id IS NULL AND v_norm_phone <> '' THEN
    SELECT * INTO v_card
    FROM public.customer_loyalty_cards
    WHERE business_id = p_business_id
      AND REGEXP_REPLACE(COALESCE(customer_phone, ''), '\D', '', 'g') IN (v_norm_phone, v_alt_phone)
    ORDER BY created_at ASC
    LIMIT 1;
  END IF;

  IF v_card.id IS NOT NULL THEN
    RETURN to_jsonb(v_card);
  END IF;

  -- B. Not yet a member of this business -> resolve from public.users if possible
  IF v_parsed_uuid IS NOT NULL THEN
    SELECT id,
           NULLIF(TRIM(user_name), ''),
           CASE
             WHEN LOWER(TRIM(COALESCE(user_phone, ''))) IN ('', 'n/a', 'na', 'null', 'none', '-', 'undefined')
             THEN ''
             ELSE TRIM(user_phone)
           END
    INTO v_user_id, v_user_name, v_user_phone
    FROM public.users
    WHERE id = v_parsed_uuid
    LIMIT 1;
  ELSIF v_upper LIKE 'NGM-%' AND LENGTH(v_upper) >= 10 THEN
    SELECT id,
           NULLIF(TRIM(user_name), ''),
           CASE
             WHEN LOWER(TRIM(COALESCE(user_phone, ''))) IN ('', 'n/a', 'na', 'null', 'none', '-', 'undefined')
             THEN ''
             ELSE TRIM(user_phone)
           END
    INTO v_user_id, v_user_name, v_user_phone
    FROM public.users
    WHERE 'NGM-' || UPPER(LEFT(REPLACE(id::text, '-', ''), 8)) = v_upper
       OR 'NGM-' || UPPER(LEFT(REPLACE(id::text, '-', ''), 6)) = v_upper
    LIMIT 1;
  ELSIF v_norm_phone <> '' THEN
    SELECT id,
           NULLIF(TRIM(user_name), ''),
           CASE
             WHEN LOWER(TRIM(COALESCE(user_phone, ''))) IN ('', 'n/a', 'na', 'null', 'none', '-', 'undefined')
             THEN ''
             ELSE TRIM(user_phone)
           END
    INTO v_user_id, v_user_name, v_user_phone
    FROM public.users
    WHERE REGEXP_REPLACE(COALESCE(user_phone, ''), '\D', '', 'g') IN (v_norm_phone, v_alt_phone)
    LIMIT 1;
  END IF;

  -- Guard against unresolvable non-phone garbage code
  IF v_user_id IS NULL AND v_norm_phone = '' THEN
    RAISE EXCEPTION 'Member not found for identifier: %', v_raw;
  END IF;

  -- Check once more by resolved v_user_id in case card existed under user_id without phone
  IF v_user_id IS NOT NULL THEN
    SELECT * INTO v_card
    FROM public.customer_loyalty_cards
    WHERE business_id = p_business_id AND user_id = v_user_id
    LIMIT 1;
    IF v_card.id IS NOT NULL THEN
      RETURN to_jsonb(v_card);
    END IF;
  END IF;

  SELECT id, COALESCE(stamps_required, total_stamps, 5)
  INTO v_program_id, v_stamps_req
  FROM public.loyalty_programs
  WHERE business_id = p_business_id
  ORDER BY created_at ASC
  LIMIT 1;

  v_new_id := gen_random_uuid();
  v_code := CASE
    WHEN v_user_id IS NOT NULL THEN 'NGM-' || UPPER(LEFT(REPLACE(v_user_id::text, '-', ''), 8))
    ELSE 'NGM-' || UPPER(LEFT(REPLACE(v_new_id::text, '-', ''), 6))
  END;

  INSERT INTO public.customer_loyalty_cards (
    id, program_id, business_id, user_id, customer_name, customer_phone,
    current_stamps, total_stamps_required, points_balance, lifetime_points,
    tier, total_visits, total_spent, member_code, last_stamped_at
  ) VALUES (
    v_new_id,
    v_program_id,
    p_business_id,
    v_user_id,
    COALESCE(NULLIF(TRIM(COALESCE(p_customer_name, '')), ''), v_user_name, 'Pelanggan Ngam'),
    COALESCE(NULLIF(v_user_phone, ''), v_norm_phone, ''),
    0,
    COALESCE(v_stamps_req, 5),
    0,
    0,
    'Member',
    0,
    0.00,
    v_code,
    NOW()
  )
  RETURNING * INTO v_card;

  RETURN to_jsonb(v_card);
END;
$$;

-- 5. Award store points (by RM spend or direct points)
CREATE OR REPLACE FUNCTION public.merchant_award_loyalty_points(
  p_business_id UUID,
  p_identifier TEXT,
  p_points INT DEFAULT NULL,
  p_spend_rm NUMERIC DEFAULT 0,
  p_customer_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_card_json JSONB;
  v_card_id UUID;
  v_oh JSONB := '{}'::jsonb;
  v_ppr INT := 1;
  v_award INT := 0;
  v_spend NUMERIC(10,2) := GREATEST(COALESCE(p_spend_rm, 0), 0);
  v_updated public.customer_loyalty_cards%ROWTYPE;
BEGIN
  PERFORM public._assert_business_loyalty_access(p_business_id);

  v_card_json := public.merchant_resolve_or_enroll_member(p_business_id, p_identifier, p_customer_name);
  v_card_id := (v_card_json->>'id')::UUID;

  SELECT COALESCE(operating_hours, '{}'::jsonb)
  INTO v_oh
  FROM public.business_settings
  WHERE business_id = p_business_id
  LIMIT 1;

  v_ppr := GREATEST(COALESCE((v_oh->>'points_per_rm')::INT, 1), 1);

  IF p_points IS NOT NULL AND p_points > 0 THEN
    v_award := p_points;
  ELSIF v_spend > 0 THEN
    v_award := FLOOR(v_spend * v_ppr)::INT;
  END IF;

  IF v_award <= 0 THEN
    RAISE EXCEPTION 'Points to award must be greater than 0';
  END IF;

  UPDATE public.customer_loyalty_cards
  SET
    points_balance = COALESCE(points_balance, 0) + v_award,
    lifetime_points = COALESCE(lifetime_points, 0) + v_award,
    total_visits = COALESCE(total_visits, 0) + 1,
    total_spent = COALESCE(total_spent, 0) + v_spend,
    tier = CASE
      WHEN tier = 'Gold VIP' OR (COALESCE(total_spent, 0) + v_spend) >= 500 OR (COALESCE(total_visits, 0) + 1) >= 15 THEN 'Gold VIP'
      WHEN tier = 'Silver VIP' OR (COALESCE(total_spent, 0) + v_spend) >= 200 OR (COALESCE(total_visits, 0) + 1) >= 7 THEN 'Silver VIP'
      ELSE COALESCE(NULLIF(tier, ''), 'Member')
    END,
    last_stamped_at = NOW()
  WHERE id = v_card_id AND business_id = p_business_id
  RETURNING * INTO v_updated;

  RETURN jsonb_build_object(
    'card', to_jsonb(v_updated),
    'points_awarded', v_award
  );
END;
$$;

-- 6. Redeem store points atomically
CREATE OR REPLACE FUNCTION public.merchant_redeem_loyalty_points(
  p_business_id UUID,
  p_card_id UUID,
  p_points INT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_updated public.customer_loyalty_cards%ROWTYPE;
BEGIN
  PERFORM public._assert_business_loyalty_access(p_business_id);

  IF p_points IS NULL OR p_points <= 0 THEN
    RAISE EXCEPTION 'Redemption points must be greater than 0';
  END IF;

  UPDATE public.customer_loyalty_cards
  SET
    points_balance = points_balance - p_points,
    total_rewards_redeemed = COALESCE(total_rewards_redeemed, 0) + 1,
    last_stamped_at = NOW()
  WHERE id = p_card_id
    AND business_id = p_business_id
    AND COALESCE(points_balance, 0) >= p_points
  RETURNING * INTO v_updated;

  IF v_updated.id IS NULL THEN
    RAISE EXCEPTION 'Insufficient points balance for redemption';
  END IF;

  RETURN to_jsonb(v_updated);
END;
$$;

-- 7. Mode-aware visit & spend recorder (used by POS checkout & Member Club Quick Check-In)
CREATE OR REPLACE FUNCTION public.merchant_record_member_visit(
  p_business_id UUID,
  p_identifier TEXT,
  p_spend_rm NUMERIC DEFAULT 0,
  p_customer_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_oh JSONB := '{}'::jsonb;
  v_enabled BOOLEAN := FALSE;
  v_mode TEXT := 'stamps';
  v_ppr INT := 1;
  v_min_spend NUMERIC(10,2) := 0;
  v_card_json JSONB;
  v_card_id UUID;
  v_spend NUMERIC(10,2) := GREATEST(COALESCE(p_spend_rm, 0), 0);
  v_points_awarded INT := 0;
  v_stamp_awarded INT := 0;
  v_updated public.customer_loyalty_cards%ROWTYPE;
BEGIN
  PERFORM public._assert_business_loyalty_access(p_business_id);

  SELECT COALESCE(operating_hours, '{}'::jsonb)
  INTO v_oh
  FROM public.business_settings
  WHERE business_id = p_business_id
  LIMIT 1;

  v_enabled := COALESCE((v_oh->>'enable_membership')::BOOLEAN, FALSE);
  v_mode := COALESCE(NULLIF(TRIM(v_oh->>'membership_mode'), ''), 'stamps');
  v_ppr := GREATEST(COALESCE((v_oh->>'points_per_rm')::INT, 1), 1);

  IF NOT v_enabled THEN
    RETURN jsonb_build_object('skipped', TRUE, 'reason', 'membership_disabled');
  END IF;

  v_card_json := public.merchant_resolve_or_enroll_member(p_business_id, p_identifier, p_customer_name);
  v_card_id := (v_card_json->>'id')::UUID;

  IF v_mode = 'stamps' THEN
    SELECT COALESCE(min_spend_per_stamp, 0)
    INTO v_min_spend
    FROM public.loyalty_programs
    WHERE business_id = p_business_id
    ORDER BY created_at ASC
    LIMIT 1;

    IF v_spend <= 0 OR v_spend >= COALESCE(v_min_spend, 0) THEN
      v_stamp_awarded := 1;
    END IF;
  ELSIF v_mode = 'points' AND v_spend > 0 THEN
    v_points_awarded := FLOOR(v_spend * v_ppr)::INT;
  END IF;

  UPDATE public.customer_loyalty_cards
  SET
    current_stamps = COALESCE(current_stamps, 0) + v_stamp_awarded,
    points_balance = COALESCE(points_balance, 0) + v_points_awarded,
    lifetime_points = COALESCE(lifetime_points, 0) + v_points_awarded,
    total_visits = COALESCE(total_visits, 0) + 1,
    total_spent = COALESCE(total_spent, 0) + v_spend,
    tier = CASE
      WHEN tier = 'Gold VIP' OR (COALESCE(total_spent, 0) + v_spend) >= 500 OR (COALESCE(total_visits, 0) + 1) >= 15 THEN 'Gold VIP'
      WHEN tier = 'Silver VIP' OR (COALESCE(total_spent, 0) + v_spend) >= 200 OR (COALESCE(total_visits, 0) + 1) >= 7 THEN 'Silver VIP'
      ELSE COALESCE(NULLIF(tier, ''), 'Member')
    END,
    last_stamped_at = NOW()
  WHERE id = v_card_id AND business_id = p_business_id
  RETURNING * INTO v_updated;

  RETURN jsonb_build_object(
    'skipped', FALSE,
    'mode', v_mode,
    'stamp_awarded', v_stamp_awarded,
    'points_awarded', v_points_awarded,
    'card', to_jsonb(v_updated)
  );
END;
$$;

-- 8. Update member tier manually (Member Club VIP management)
CREATE OR REPLACE FUNCTION public.merchant_update_member_tier(
  p_business_id UUID,
  p_card_id UUID,
  p_tier TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_clean_tier TEXT := TRIM(COALESCE(p_tier, 'Member'));
  v_updated public.customer_loyalty_cards%ROWTYPE;
BEGIN
  PERFORM public._assert_business_loyalty_access(p_business_id);

  IF v_clean_tier NOT IN ('Member', 'Silver VIP', 'Gold VIP') THEN
    RAISE EXCEPTION 'Invalid member tier: %', v_clean_tier;
  END IF;

  UPDATE public.customer_loyalty_cards
  SET tier = v_clean_tier
  WHERE id = p_card_id AND business_id = p_business_id
  RETURNING * INTO v_updated;

  IF v_updated.id IS NULL THEN
    RAISE EXCEPTION 'Member card not found';
  END IF;

  RETURN to_jsonb(v_updated);
END;
$$;

-- 9. Grant execute permissions to authenticated users (internal auth check enforces merchant access)
GRANT EXECUTE ON FUNCTION public.merchant_resolve_or_enroll_member(UUID, TEXT, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.merchant_award_loyalty_points(UUID, TEXT, INT, NUMERIC, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.merchant_redeem_loyalty_points(UUID, UUID, INT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.merchant_record_member_visit(UUID, TEXT, NUMERIC, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.merchant_update_member_tier(UUID, UUID, TEXT) TO authenticated;
