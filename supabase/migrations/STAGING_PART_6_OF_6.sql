-- ==============================================================================
-- HOTFIX: STAGING BOOTSTRAP PART 6/6
-- Tarikh : 2026-12-21
-- Fail   : STAGING_PART_6_OF_6.sql
-- ==============================================================================
SET search_path = public, extensions;

-- >>> START: Ngam/supabase/migrations/20261203_feed_interactions_reconcile_and_dedup.sql <<<
-- ==============================================================================
-- HOTFIX: RECONCILE FEED LIKES SAVES SHARES & DEDUPLICATE COMMENT LIKES
-- Tarikh : 2026-12-03
-- Fail   : 20261203_feed_interactions_reconcile_and_dedup.sql
-- ==============================================================================
-- Membaiki pepijat kiraan Like / Simpan / Komen / Kongsi yang melompat
-- (cth: mula 2 -> tekan naik 3 -> jatuh 1 -> buang terus 0):
--  1. Punca: lajur `likes_count` / `saves_count` lama menyimpan angka legasi
--     sebelum jadual `feed_post_likes` & `feed_post_saves` wujud, jadi bila
--     RPC kira `COUNT(*)` baris sebenar, angka melompat turun.
--  2. Tambah jadual per-user `feed_post_shares` & `feed_comment_likes` supaya
--     1 akaun = maksimum 1 like/simpan/kongsi/like-komen merentas telefon & laptop.
--  3. Pasang trigger automatik + selaraskan semula SEMUA kiraan sedia ada pada
--     `feed_posts` & `feed_comments` supaya 100% tepat dengan baris sebenar.
-- ==============================================================================

-- 1. Pastikan lajur kiraan wujud pada feed_posts & feed_comments
ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS likes_count    INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS saves_count    INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS shares_count   INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS comments_count INTEGER NOT NULL DEFAULT 0;

ALTER TABLE public.feed_comments
  ADD COLUMN IF NOT EXISTS likes_count    INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS liked_by_owner BOOLEAN NOT NULL DEFAULT FALSE;

-- 2. Pastikan jadual per-user likes, saves, shares & comment likes wujud
CREATE TABLE IF NOT EXISTS public.feed_post_likes (
  post_id    UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  PRIMARY KEY (post_id, user_id)
);

CREATE TABLE IF NOT EXISTS public.feed_post_saves (
  post_id    UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  PRIMARY KEY (post_id, user_id)
);

CREATE TABLE IF NOT EXISTS public.feed_post_shares (
  post_id    UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  PRIMARY KEY (post_id, user_id)
);

CREATE TABLE IF NOT EXISTS public.feed_comment_likes (
  comment_id UUID NOT NULL REFERENCES public.feed_comments(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  PRIMARY KEY (comment_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_feed_post_likes_user ON public.feed_post_likes (user_id);
CREATE INDEX IF NOT EXISTS idx_feed_post_saves_user ON public.feed_post_saves (user_id);
CREATE INDEX IF NOT EXISTS idx_feed_post_shares_user ON public.feed_post_shares (user_id);
CREATE INDEX IF NOT EXISTS idx_feed_comment_likes_user ON public.feed_comment_likes (user_id);

-- 3. RLS & GRANT untuk jadual baharu
ALTER TABLE public.feed_post_likes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.feed_post_saves ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.feed_post_shares ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.feed_comment_likes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users manage own feed post likes" ON public.feed_post_likes;
CREATE POLICY "Users manage own feed post likes"
  ON public.feed_post_likes FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users manage own feed post saves" ON public.feed_post_saves;
CREATE POLICY "Users manage own feed post saves"
  ON public.feed_post_saves FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users manage own feed post shares" ON public.feed_post_shares;
CREATE POLICY "Users manage own feed post shares"
  ON public.feed_post_shares FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users manage own feed comment likes" ON public.feed_comment_likes;
CREATE POLICY "Users manage own feed comment likes"
  ON public.feed_comment_likes FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

GRANT SELECT, INSERT, DELETE ON public.feed_post_likes TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.feed_post_saves TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.feed_post_shares TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.feed_comment_likes TO authenticated;

-- 4. RPC: Deduplicated per-user Share increment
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
  v_uid   UUID := auth.uid();
  v_count INTEGER;
BEGIN
  IF v_uid IS NOT NULL THEN
    INSERT INTO public.feed_post_shares (post_id, user_id)
    VALUES (p_post_id, v_uid)
    ON CONFLICT (post_id, user_id) DO NOTHING;

    SELECT COUNT(*)::int INTO v_count
    FROM public.feed_post_shares
    WHERE post_id = p_post_id;

    UPDATE public.feed_posts
    SET shares_count = v_count
    WHERE id = p_post_id;

    RETURN COALESCE(v_count, 0);
  ELSE
    UPDATE public.feed_posts
    SET shares_count = COALESCE(shares_count, 0) + 1
    WHERE id = p_post_id
    RETURNING shares_count INTO v_count;

    RETURN COALESCE(v_count, 0);
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.increment_feed_post_shares(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.increment_feed_post_shares(uuid) TO anon, authenticated;

-- 5. RPC: Deduplicated per-user Comment Like toggle (kekalkan signature asal)
CREATE OR REPLACE FUNCTION public.toggle_feed_comment_like(
  p_comment_id UUID,
  p_delta      INTEGER,
  p_is_owner   BOOLEAN DEFAULT FALSE
)
RETURNS TABLE(likes_count INTEGER, liked_by_owner BOOLEAN)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid            UUID := auth.uid();
  v_should_like    BOOLEAN := (p_delta >= 0);
  v_actual_owner   BOOLEAN := FALSE;
  v_new_likes      INTEGER := 0;
  v_new_owner_like BOOLEAN := FALSE;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  IF v_should_like THEN
    INSERT INTO public.feed_comment_likes (comment_id, user_id)
    VALUES (p_comment_id, v_uid)
    ON CONFLICT (comment_id, user_id) DO NOTHING;
  ELSE
    DELETE FROM public.feed_comment_likes
    WHERE comment_id = p_comment_id AND user_id = v_uid;
  END IF;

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

  SELECT COUNT(*)::int INTO v_new_likes
  FROM public.feed_comment_likes
  WHERE comment_id = p_comment_id;

  UPDATE public.feed_comments fc
  SET
    likes_count = v_new_likes,
    liked_by_owner = CASE
      WHEN v_actual_owner THEN v_should_like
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

-- 6. Trigger automatik untuk pastikan semua kiraan sentiasa selaras 100%
CREATE OR REPLACE FUNCTION public.sync_feed_post_likes_count()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_post_id UUID := COALESCE(NEW.post_id, OLD.post_id);
BEGIN
  IF v_post_id IS NOT NULL THEN
    UPDATE public.feed_posts
    SET likes_count = (
      SELECT COUNT(*)::int FROM public.feed_post_likes WHERE post_id = v_post_id
    )
    WHERE id = v_post_id;
  END IF;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_feed_post_likes_count ON public.feed_post_likes;
CREATE TRIGGER trg_sync_feed_post_likes_count
  AFTER INSERT OR DELETE ON public.feed_post_likes
  FOR EACH ROW
  EXECUTE FUNCTION public.sync_feed_post_likes_count();

CREATE OR REPLACE FUNCTION public.sync_feed_post_saves_count()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_post_id UUID := COALESCE(NEW.post_id, OLD.post_id);
BEGIN
  IF v_post_id IS NOT NULL THEN
    UPDATE public.feed_posts
    SET saves_count = (
      SELECT COUNT(*)::int FROM public.feed_post_saves WHERE post_id = v_post_id
    )
    WHERE id = v_post_id;
  END IF;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_feed_post_saves_count ON public.feed_post_saves;
CREATE TRIGGER trg_sync_feed_post_saves_count
  AFTER INSERT OR DELETE ON public.feed_post_saves
  FOR EACH ROW
  EXECUTE FUNCTION public.sync_feed_post_saves_count();

CREATE OR REPLACE FUNCTION public.sync_feed_post_shares_count()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_post_id UUID := COALESCE(NEW.post_id, OLD.post_id);
BEGIN
  IF v_post_id IS NOT NULL THEN
    UPDATE public.feed_posts
    SET shares_count = (
      SELECT COUNT(*)::int FROM public.feed_post_shares WHERE post_id = v_post_id
    )
    WHERE id = v_post_id;
  END IF;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_feed_post_shares_count ON public.feed_post_shares;
CREATE TRIGGER trg_sync_feed_post_shares_count
  AFTER INSERT OR DELETE ON public.feed_post_shares
  FOR EACH ROW
  EXECUTE FUNCTION public.sync_feed_post_shares_count();

CREATE OR REPLACE FUNCTION public.sync_feed_comment_likes_count()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_comment_id UUID := COALESCE(NEW.comment_id, OLD.comment_id);
BEGIN
  IF v_comment_id IS NOT NULL THEN
    UPDATE public.feed_comments
    SET likes_count = (
      SELECT COUNT(*)::int FROM public.feed_comment_likes WHERE comment_id = v_comment_id
    )
    WHERE id = v_comment_id;
  END IF;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_feed_comment_likes_count ON public.feed_comment_likes;
CREATE TRIGGER trg_sync_feed_comment_likes_count
  AFTER INSERT OR DELETE ON public.feed_comment_likes
  FOR EACH ROW
  EXECUTE FUNCTION public.sync_feed_comment_likes_count();

-- 7. SELARASKAN SEMULA SEMUA KIRAAN LEGASI SEDIA ADA (Hapuskan angka hantu 2 -> 3 -> 1 -> 0!)
UPDATE public.feed_posts fp
SET
  likes_count = COALESCE((
    SELECT COUNT(*)::int FROM public.feed_post_likes l WHERE l.post_id = fp.id
  ), 0),
  saves_count = COALESCE((
    SELECT COUNT(*)::int FROM public.feed_post_saves s WHERE s.post_id = fp.id
  ), 0),
  shares_count = COALESCE((
    SELECT COUNT(*)::int FROM public.feed_post_shares sh WHERE sh.post_id = fp.id
  ), 0),
  comments_count = COALESCE((
    SELECT COUNT(*)::int FROM public.feed_comments c WHERE c.post_id = fp.id
  ), 0);

UPDATE public.feed_comments fc
SET likes_count = COALESCE((
  SELECT COUNT(*)::int FROM public.feed_comment_likes cl WHERE cl.comment_id = fc.id
), 0);

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261203_feed_interactions_reconcile_and_dedup.sql >>>



-- >>> START: Ngam_Business/supabase/migrations/20261209_cash_drawer_shifts_history.sql <<<
-- ==============================================================================
-- ORDER: CASH DRAWER SHIFTS & Z-REPORT HISTORY
-- Tarikh : 2026-12-09
-- Fail   : 20261209_cash_drawer_shifts_history.sql
-- ==============================================================================

CREATE TABLE IF NOT EXISTS public.cash_drawer_shifts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  shift_ref TEXT NOT NULL,
  shift_name TEXT NOT NULL DEFAULT 'Syif Harian',
  daily_sequence INTEGER NOT NULL DEFAULT 1,
  shift_date DATE NOT NULL DEFAULT CURRENT_DATE,
  cashier_name TEXT NOT NULL DEFAULT 'Juruwang',
  cashier_user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,

  opened_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  closed_at TIMESTAMPTZ,
  status TEXT NOT NULL DEFAULT 'closed' CHECK (status IN ('open', 'closed')),

  opening_float NUMERIC(12, 2) NOT NULL DEFAULT 0,
  cash_sales NUMERIC(12, 2) NOT NULL DEFAULT 0,
  qr_sales NUMERIC(12, 2) NOT NULL DEFAULT 0,
  card_sales NUMERIC(12, 2) NOT NULL DEFAULT 0,
  total_revenue NUMERIC(12, 2) NOT NULL DEFAULT 0,

  petty_cash_in NUMERIC(12, 2) NOT NULL DEFAULT 0,
  petty_cash_out NUMERIC(12, 2) NOT NULL DEFAULT 0,
  expected_cash NUMERIC(12, 2) NOT NULL DEFAULT 0,
  counted_cash NUMERIC(12, 2) NOT NULL DEFAULT 0,
  discrepancy NUMERIC(12, 2) NOT NULL DEFAULT 0,

  petty_cash_entries JSONB NOT NULL DEFAULT '[]'::jsonb,
  notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

  UNIQUE (business_id, shift_ref)
);

CREATE INDEX IF NOT EXISTS idx_cash_drawer_shifts_biz_date
  ON public.cash_drawer_shifts (business_id, shift_date DESC, opened_at DESC);

ALTER TABLE public.cash_drawer_shifts ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "cash_drawer_shifts_biz_access" ON public.cash_drawer_shifts;
CREATE POLICY "cash_drawer_shifts_biz_access"
  ON public.cash_drawer_shifts
  FOR ALL
  USING (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = cash_drawer_shifts.business_id
        AND b.owner_user_id = auth.uid()
    )
    OR EXISTS (
      SELECT 1 FROM public.team_members tm
      WHERE tm.business_id = cash_drawer_shifts.business_id
        AND tm.user_id = auth.uid()
        AND COALESCE(tm.status, 'active') <> 'inactive'
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = cash_drawer_shifts.business_id
        AND b.owner_user_id = auth.uid()
    )
    OR EXISTS (
      SELECT 1 FROM public.team_members tm
      WHERE tm.business_id = cash_drawer_shifts.business_id
        AND tm.user_id = auth.uid()
        AND COALESCE(tm.status, 'active') <> 'inactive'
    )
  );
-- <<< END: Ngam_Business/supabase/migrations/20261209_cash_drawer_shifts_history.sql >>>



-- >>> START: Ngam_Business/supabase/migrations/20261209_complete_malaysia_payroll_teams_sync.sql <<<
-- ==============================================================================
-- SECURITY PATCH: COMPLETE MALAYSIA PAYROLL, STAFF PAYSLIPS & NGAM TEAMS SYNC
-- Tarikh : 2026-12-09
-- Fail   : 20261209_complete_malaysia_payroll_teams_sync.sql
-- ==============================================================================

-- 1. Upgrade staff_payroll_settings with full Malaysia statutory & bank fields
CREATE TABLE IF NOT EXISTS public.staff_payroll_settings (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  staff_id UUID NOT NULL REFERENCES public.team_members(id) ON DELETE CASCADE,
  base_salary NUMERIC(12, 2) NOT NULL DEFAULT 0,
  service_commission_rate NUMERIC(6, 2) NOT NULL DEFAULT 0,
  product_commission_rate NUMERIC(6, 2) NOT NULL DEFAULT 0,
  epf_enabled BOOLEAN NOT NULL DEFAULT false,
  socso_enabled BOOLEAN NOT NULL DEFAULT false,
  eis_enabled BOOLEAN NOT NULL DEFAULT false,
  bank_name TEXT,
  bank_account_number TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (business_id, staff_id)
);

ALTER TABLE public.staff_payroll_settings
  ADD COLUMN IF NOT EXISTS employment_type TEXT NOT NULL DEFAULT 'full_time',
  ADD COLUMN IF NOT EXISTS citizenship TEXT NOT NULL DEFAULT 'malaysian',
  ADD COLUMN IF NOT EXISTS age_group TEXT NOT NULL DEFAULT 'under_60',
  ADD COLUMN IF NOT EXISTS fixed_allowance NUMERIC(12, 2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS hourly_ot_rate NUMERIC(10, 2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS epf_employee_rate NUMERIC(5, 2) NOT NULL DEFAULT 11.0,
  ADD COLUMN IF NOT EXISTS pcb_enabled BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS pcb_monthly_override NUMERIC(10, 2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS hrdf_enabled BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS marital_status TEXT NOT NULL DEFAULT 'single',
  ADD COLUMN IF NOT EXISTS children_count INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS epf_number TEXT,
  ADD COLUMN IF NOT EXISTS socso_number TEXT,
  ADD COLUMN IF NOT EXISTS tax_number TEXT,
  ADD COLUMN IF NOT EXISTS bank_account_holder TEXT,
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();

-- 2. Upgrade monthly_payrolls with employer totals, audit timestamps & period uniqueness
CREATE TABLE IF NOT EXISTS public.monthly_payrolls (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  month INTEGER NOT NULL CHECK (month BETWEEN 1 AND 12),
  year INTEGER NOT NULL CHECK (year BETWEEN 2020 AND 2100),
  total_amount NUMERIC(12, 2) NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'draft',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.monthly_payrolls
  ADD COLUMN IF NOT EXISTS total_gross NUMERIC(12, 2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS total_deductions NUMERIC(12, 2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS total_net NUMERIC(12, 2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS total_employer_statutory NUMERIC(12, 2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS staff_count INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS approved_by UUID,
  ADD COLUMN IF NOT EXISTS approved_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS paid_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS payment_reference TEXT,
  ADD COLUMN IF NOT EXISTS notes TEXT,
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();

CREATE UNIQUE INDEX IF NOT EXISTS idx_monthly_payrolls_biz_period
  ON public.monthly_payrolls (business_id, year, month);

-- 3. Create per-staff immutable payslips table (bridges Ngam Business -> Ngam Teams safely)
CREATE TABLE IF NOT EXISTS public.staff_payslips (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  payslip_ref TEXT NOT NULL,
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  payroll_id UUID REFERENCES public.monthly_payrolls(id) ON DELETE SET NULL,
  staff_id UUID NOT NULL REFERENCES public.team_members(id) ON DELETE CASCADE,
  user_id UUID,
  staff_name TEXT NOT NULL DEFAULT 'Staff',
  staff_code TEXT NOT NULL DEFAULT 'STF-001',
  designation TEXT NOT NULL DEFAULT 'Staff',
  year INTEGER NOT NULL CHECK (year BETWEEN 2020 AND 2100),
  month INTEGER NOT NULL CHECK (month BETWEEN 1 AND 12),

  -- Earnings
  base_salary NUMERIC(12, 2) NOT NULL DEFAULT 0,
  fixed_allowance NUMERIC(12, 2) NOT NULL DEFAULT 0,
  service_commission NUMERIC(12, 2) NOT NULL DEFAULT 0,
  product_commission NUMERIC(12, 2) NOT NULL DEFAULT 0,
  overtime_hours NUMERIC(8, 2) NOT NULL DEFAULT 0,
  overtime_pay NUMERIC(12, 2) NOT NULL DEFAULT 0,
  claims_reimbursement NUMERIC(12, 2) NOT NULL DEFAULT 0,
  tips_share NUMERIC(12, 2) NOT NULL DEFAULT 0,
  bonus_or_allowance NUMERIC(12, 2) NOT NULL DEFAULT 0,
  gross_pay NUMERIC(12, 2) NOT NULL DEFAULT 0,

  -- Attendance & Leave
  working_days_present INTEGER NOT NULL DEFAULT 0,
  unpaid_leave_days NUMERIC(6, 2) NOT NULL DEFAULT 0,
  unpaid_leave_deduction NUMERIC(12, 2) NOT NULL DEFAULT 0,

  -- Employee Deductions (Malaysia Statutory + Others)
  epf_employee NUMERIC(12, 2) NOT NULL DEFAULT 0,
  socso_employee NUMERIC(12, 2) NOT NULL DEFAULT 0,
  eis_employee NUMERIC(12, 2) NOT NULL DEFAULT 0,
  pcb_tax NUMERIC(12, 2) NOT NULL DEFAULT 0,
  penalty_or_deduction NUMERIC(12, 2) NOT NULL DEFAULT 0,
  total_deductions NUMERIC(12, 2) NOT NULL DEFAULT 0,

  -- Employer Statutory Contributions
  epf_employer NUMERIC(12, 2) NOT NULL DEFAULT 0,
  socso_employer NUMERIC(12, 2) NOT NULL DEFAULT 0,
  eis_employer NUMERIC(12, 2) NOT NULL DEFAULT 0,
  hrdf_employer NUMERIC(12, 2) NOT NULL DEFAULT 0,
  employer_total_cost NUMERIC(12, 2) NOT NULL DEFAULT 0,

  -- Final Payout & Bank Snapshot
  net_pay NUMERIC(12, 2) NOT NULL DEFAULT 0,
  bank_name TEXT,
  bank_account_masked TEXT,
  epf_number TEXT,
  socso_number TEXT,
  tax_number TEXT,

  -- Lifecycle & Staff Acknowledgment
  status TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'approved', 'paid')),
  payment_reference TEXT,
  approved_at TIMESTAMPTZ,
  paid_at TIMESTAMPTZ,
  acknowledged_at TIMESTAMPTZ,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

  UNIQUE (business_id, staff_id, year, month)
);

CREATE INDEX IF NOT EXISTS idx_staff_payslips_biz_period
  ON public.staff_payslips (business_id, year DESC, month DESC);

CREATE INDEX IF NOT EXISTS idx_staff_payslips_user_status
  ON public.staff_payslips (user_id, status, year DESC, month DESC);

CREATE INDEX IF NOT EXISTS idx_staff_payslips_staff_id
  ON public.staff_payslips (staff_id, year DESC, month DESC);

-- 4. Helper function: checks if current user is business owner or active admin/manager
CREATE OR REPLACE FUNCTION public.is_business_payroll_manager(p_business_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = p_business_id AND b.owner_user_id = auth.uid()
  )
  OR EXISTS (
    SELECT 1 FROM public.team_members tm
    WHERE tm.business_id = p_business_id
      AND tm.user_id = auth.uid()
      AND tm.status = 'active'
      AND lower(COALESCE(tm.role, '')) IN ('owner', 'admin', 'manager', 'hr')
  );
$$;

-- 5. Enable strict Row Level Security (RLS) on all payroll tables
ALTER TABLE public.staff_payroll_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.monthly_payrolls ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.staff_payslips ENABLE ROW LEVEL SECURITY;

-- 5a. staff_payroll_settings policies
DROP POLICY IF EXISTS "payroll_settings_manager_all" ON public.staff_payroll_settings;
CREATE POLICY "payroll_settings_manager_all"
  ON public.staff_payroll_settings
  FOR ALL
  TO authenticated
  USING (public.is_business_payroll_manager(business_id))
  WITH CHECK (public.is_business_payroll_manager(business_id));

DROP POLICY IF EXISTS "payroll_settings_staff_select_own" ON public.staff_payroll_settings;
CREATE POLICY "payroll_settings_staff_select_own"
  ON public.staff_payroll_settings
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.team_members tm
      WHERE tm.id = staff_payroll_settings.staff_id
        AND tm.user_id = auth.uid()
        AND tm.status != 'inactive'
    )
  );

-- 5b. monthly_payrolls policies (MANAGERS ONLY — staff never see company-wide totals!)
DROP POLICY IF EXISTS "monthly_payrolls_manager_all" ON public.monthly_payrolls;
CREATE POLICY "monthly_payrolls_manager_all"
  ON public.monthly_payrolls
  FOR ALL
  TO authenticated
  USING (public.is_business_payroll_manager(business_id))
  WITH CHECK (public.is_business_payroll_manager(business_id));

-- 5c. staff_payslips policies
DROP POLICY IF EXISTS "staff_payslips_manager_all" ON public.staff_payslips;
CREATE POLICY "staff_payslips_manager_all"
  ON public.staff_payslips
  FOR ALL
  TO authenticated
  USING (public.is_business_payroll_manager(business_id))
  WITH CHECK (public.is_business_payroll_manager(business_id));

DROP POLICY IF EXISTS "staff_payslips_staff_select_own_published" ON public.staff_payslips;
CREATE POLICY "staff_payslips_staff_select_own_published"
  ON public.staff_payslips
  FOR SELECT
  TO authenticated
  USING (
    status IN ('approved', 'paid')
    AND (
      user_id = auth.uid()
      OR EXISTS (
        SELECT 1 FROM public.team_members tm
        WHERE tm.id = staff_payslips.staff_id
          AND tm.user_id = auth.uid()
          AND tm.status != 'inactive'
      )
    )
  );

-- 6. Secure RPC: Staff acknowledges receipt of their own published payslip in Ngam Teams
CREATE OR REPLACE FUNCTION public.acknowledge_my_payslip(p_payslip_id UUID)
RETURNS TIMESTAMPTZ
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_now TIMESTAMPTZ := now();
  v_updated UUID;
BEGIN
  UPDATE public.staff_payslips sp
  SET acknowledged_at = COALESCE(sp.acknowledged_at, v_now),
      updated_at = v_now
  WHERE sp.id = p_payslip_id
    AND sp.status IN ('approved', 'paid')
    AND (
      sp.user_id = auth.uid()
      OR EXISTS (
        SELECT 1 FROM public.team_members tm
        WHERE tm.id = sp.staff_id
          AND tm.user_id = auth.uid()
          AND tm.status != 'inactive'
      )
    )
  RETURNING sp.id INTO v_updated;

  IF v_updated IS NULL THEN
    RAISE EXCEPTION 'Payslip not found or access denied';
  END IF;

  RETURN v_now;
END;
$$;

GRANT EXECUTE ON FUNCTION public.acknowledge_my_payslip(UUID) TO authenticated;
-- <<< END: Ngam_Business/supabase/migrations/20261209_complete_malaysia_payroll_teams_sync.sql >>>



-- >>> START: Ngam_Business/supabase/migrations/20261211_business_kyc_verification.sql <<<
-- ==============================================================================
-- SECURITY PATCH: BUSINESS KYC VERIFICATION (SSM / IC) WITH PRIVATE DOCUMENT STORAGE
-- Tarikh : 2026-12-11
-- Fail   : 20261211_business_kyc_verification.sql
-- ==============================================================================
-- Ciri keselamatan:
--  * Dokumen disimpan dalam bucket PERIBADI `kyc-documents` (public = false).
--  * Pemilik hanya boleh muat naik / lihat fail dalam folder `<auth.uid()>/...`.
--  * Super admin boleh lihat SEMUA fail (melalui signed URL jangka pendek).
--  * Pemilik TIDAK boleh ubah status / semakan sendiri (dikuatkuasakan trigger).
--  * Pelanggan hanya nampak `businesses.kyc_status` (lencana), tiada data peribadi.
-- ==============================================================================

-- 1. HELPER: IS SUPER ADMIN -----------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_super_admin()
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles ur
    WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
  );
$$;

-- 2. TABLE ----------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.business_kyc (
  business_id       UUID PRIMARY KEY REFERENCES public.businesses(id) ON DELETE CASCADE,
  owner_user_id     UUID NOT NULL,
  entity_type       TEXT NOT NULL CHECK (entity_type IN ('individual', 'ssm')),
  owner_full_name   TEXT NOT NULL,
  ic_number         TEXT NOT NULL,
  ssm_number        TEXT,
  ic_front_path     TEXT,
  ic_back_path      TEXT,
  selfie_path       TEXT,
  ssm_cert_path     TEXT,
  status            TEXT NOT NULL DEFAULT 'pending'
                    CHECK (status IN ('pending', 'verified', 'rejected')),
  reject_reason     TEXT,
  reviewed_by       UUID,
  reviewed_at       TIMESTAMPTZ,
  submitted_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT kyc_ssm_requires_number CHECK (entity_type <> 'ssm' OR COALESCE(ssm_number, '') <> '')
);

CREATE INDEX IF NOT EXISTS idx_business_kyc_status ON public.business_kyc(status);

ALTER TABLE public.businesses
  ADD COLUMN IF NOT EXISTS kyc_status TEXT NOT NULL DEFAULT 'unverified'
  CHECK (kyc_status IN ('unverified', 'pending', 'verified', 'rejected'));

-- 3. RLS ------------------------------------------------------------------------
ALTER TABLE public.business_kyc ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "kyc owner select" ON public.business_kyc;
DROP POLICY IF EXISTS "kyc owner insert" ON public.business_kyc;
DROP POLICY IF EXISTS "kyc owner update" ON public.business_kyc;
DROP POLICY IF EXISTS "kyc super admin all" ON public.business_kyc;

DROP POLICY IF EXISTS "kyc owner select" ON public.business_kyc;
CREATE POLICY "kyc owner select" ON public.business_kyc FOR SELECT TO authenticated
  USING (owner_user_id = auth.uid());

DROP POLICY IF EXISTS "kyc owner insert" ON public.business_kyc;
CREATE POLICY "kyc owner insert" ON public.business_kyc FOR INSERT TO authenticated
  WITH CHECK (
    owner_user_id = auth.uid()
    AND EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_id AND b.owner_user_id = auth.uid())
  );

-- Pemilik hanya boleh kemaskini selagi belum disahkan (pending / rejected)
DROP POLICY IF EXISTS "kyc owner update" ON public.business_kyc;
CREATE POLICY "kyc owner update" ON public.business_kyc FOR UPDATE TO authenticated
  USING (owner_user_id = auth.uid() AND status IN ('pending', 'rejected'))
  WITH CHECK (owner_user_id = auth.uid());

DROP POLICY IF EXISTS "kyc super admin all" ON public.business_kyc;
CREATE POLICY "kyc super admin all" ON public.business_kyc FOR ALL TO authenticated
  USING (public.is_super_admin()) WITH CHECK (public.is_super_admin());

-- 4. TRIGGER: PEMILIK TIDAK BOLEH SELF-APPROVE -----------------------------------
CREATE OR REPLACE FUNCTION public.business_kyc_guard()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF NOT public.is_super_admin() THEN
    NEW.owner_user_id := COALESCE(OLD.owner_user_id, auth.uid());
    NEW.status        := 'pending';
    NEW.reject_reason := NULL;
    NEW.reviewed_by   := NULL;
    NEW.reviewed_at   := NULL;
  ELSE
    IF NEW.status IN ('verified', 'rejected') THEN
      NEW.reviewed_by := auth.uid();
      NEW.reviewed_at := now();
    END IF;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_business_kyc_guard ON public.business_kyc;
CREATE TRIGGER trg_business_kyc_guard
  BEFORE INSERT OR UPDATE ON public.business_kyc
  FOR EACH ROW EXECUTE FUNCTION public.business_kyc_guard();

-- 5. TRIGGER: SYNC LENCANA KE businesses.kyc_status ------------------------------
CREATE OR REPLACE FUNCTION public.business_kyc_sync_status()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  UPDATE public.businesses SET kyc_status = NEW.status WHERE id = NEW.business_id;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_business_kyc_sync ON public.business_kyc;
CREATE TRIGGER trg_business_kyc_sync
  AFTER INSERT OR UPDATE OF status ON public.business_kyc
  FOR EACH ROW EXECUTE FUNCTION public.business_kyc_sync_status();

-- Halang pemilik ubah kyc_status terus pada jadual businesses
CREATE OR REPLACE FUNCTION public.businesses_protect_kyc_status()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF NEW.kyc_status IS DISTINCT FROM OLD.kyc_status
     AND NOT public.is_super_admin()
     AND pg_trigger_depth() <= 1 THEN
    NEW.kyc_status := OLD.kyc_status;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_businesses_protect_kyc ON public.businesses;
CREATE TRIGGER trg_businesses_protect_kyc
  BEFORE UPDATE ON public.businesses
  FOR EACH ROW EXECUTE FUNCTION public.businesses_protect_kyc_status();

-- 6. PRIVATE STORAGE BUCKET -----------------------------------------------------
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('kyc-documents', 'kyc-documents', false, 8388608,
        ARRAY['image/jpeg', 'image/png', 'image/webp', 'application/pdf'])
ON CONFLICT (id) DO UPDATE
  SET public = false,
      file_size_limit = 8388608,
      allowed_mime_types = ARRAY['image/jpeg', 'image/png', 'image/webp', 'application/pdf'];

DROP POLICY IF EXISTS "kyc docs owner insert" ON storage.objects;
DROP POLICY IF EXISTS "kyc docs owner select" ON storage.objects;
DROP POLICY IF EXISTS "kyc docs super admin all" ON storage.objects;

DROP POLICY IF EXISTS "kyc docs owner insert" ON storage.objects;
CREATE POLICY "kyc docs owner insert" ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'kyc-documents' AND (storage.foldername(name))[1] = auth.uid()::text);

DROP POLICY IF EXISTS "kyc docs owner select" ON storage.objects;
CREATE POLICY "kyc docs owner select" ON storage.objects FOR SELECT TO authenticated
  USING (bucket_id = 'kyc-documents' AND (storage.foldername(name))[1] = auth.uid()::text);

DROP POLICY IF EXISTS "kyc docs super admin all" ON storage.objects;
CREATE POLICY "kyc docs super admin all" ON storage.objects FOR ALL TO authenticated
  USING (bucket_id = 'kyc-documents' AND public.is_super_admin())
  WITH CHECK (bucket_id = 'kyc-documents' AND public.is_super_admin());
-- Tiada polisi UPDATE/DELETE untuk pemilik: fail tidak boleh diganti senyap selepas dihantar.
-- Muat naik semula menggunakan nama fail baharu (timestamp).
-- <<< END: Ngam_Business/supabase/migrations/20261211_business_kyc_verification.sql >>>



-- >>> START: Ngam_Business/supabase/migrations/20261211_kyc_consent_licence_admin_access.sql <<<
-- ==============================================================================
-- SECURITY PATCH: KYC CONSENT (PDPA), INDUSTRY LICENCE & SUPER ADMIN ACCESS TO COMPLIANCE
-- Tarikh : 2026-12-11
-- Fail   : 20261211_kyc_consent_licence_admin_access.sql
-- ==============================================================================

-- 1. PERSETUJUAN PDPA & LESEN INDUSTRI
ALTER TABLE public.business_kyc ADD COLUMN IF NOT EXISTS consent_at TIMESTAMPTZ;
ALTER TABLE public.business_kyc ADD COLUMN IF NOT EXISTS licence_no TEXT;

-- 2. SUPER ADMIN BOLEH BACA business_compliance (untuk semakan nama akaun bank)
DROP POLICY IF EXISTS "super admin read compliance" ON public.business_compliance;
CREATE POLICY "super admin read compliance" ON public.business_compliance
  FOR SELECT TO authenticated USING (public.is_super_admin());

-- 3. HELPER PELAYAN: LAYAK PAYOUT HANYA JIKA KYC DISAHKAN
--    Gunakan fungsi ini dalam mana-mana RPC / policy / edge function payout.
CREATE OR REPLACE FUNCTION public.can_request_payout(p_business_id UUID)
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = p_business_id
      AND b.kyc_status = 'verified'
      AND (b.owner_user_id = auth.uid() OR public.is_super_admin())
  );
$$;
-- <<< END: Ngam_Business/supabase/migrations/20261211_kyc_consent_licence_admin_access.sql >>>



-- >>> START: Ngam_Business/supabase/migrations/20261213_stay_room_secrets_rls_rpc.sql <<<
-- ==============================================================================
-- SECURITY PATCH: ISOLATE STAY ROOM CHECKIN SECRETS WITH RLS & RPC
-- Tarikh : 2026-12-13
-- Fail   : 20261213_stay_room_secrets_rls_rpc.sql
-- ==============================================================================
-- Tujuan:
--  * Asingkan PIN pintu, kod lockbox & kata laluan Wi-Fi daripada
--    `business_settings.operating_hours` (yang boleh dibaca awam oleh PWA).
--  * Simpan dalam jadual `stay_room_secrets` dengan RLS ketat (pemilik &
--    super_admin sahaja).
--  * Pelanggan hanya boleh dapat PIN melalui RPC `get_booking_checkin_secrets`
--    selepas tempahan disahkan & masuk tetingkap masa daftar masuk.
-- ==============================================================================

-- 1. JADUAL RAHSIA BILIK / CHECK-IN --------------------------------------------
CREATE TABLE IF NOT EXISTS public.stay_room_secrets (
  business_id     UUID PRIMARY KEY REFERENCES public.businesses(id) ON DELETE CASCADE,
  checkin_secrets JSONB NOT NULL DEFAULT '{}'::jsonb,
  room_secrets    JSONB NOT NULL DEFAULT '{}'::jsonb,
  updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.stay_room_secrets ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "stay secrets owner all" ON public.stay_room_secrets;
DROP POLICY IF EXISTS "stay secrets super admin all" ON public.stay_room_secrets;

CREATE POLICY "stay secrets owner all"
  ON public.stay_room_secrets
  FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = stay_room_secrets.business_id
        AND b.owner_user_id = auth.uid()
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = stay_room_secrets.business_id
        AND b.owner_user_id = auth.uid()
    )
  );

DROP POLICY IF EXISTS "stay secrets super admin all" ON public.stay_room_secrets;
CREATE POLICY "stay secrets super admin all"
  ON public.stay_room_secrets
  FOR ALL TO authenticated
  USING (public.is_super_admin())
  WITH CHECK (public.is_super_admin());

-- 2. MIGRASI DATA SEDIA ADA & BERSIHKAN business_settings ----------------------
DO $$
DECLARE
  rec RECORD;
  cc JSONB;
  rooms JSONB;
  r JSONB;
  u JSONB;
  cleaned_rooms JSONB;
  cleaned_units JSONB;
  r_secrets JSONB;
  u_secrets JSONB;
  c_secrets JSONB;
  rid TEXT;
  uno TEXT;
BEGIN
  FOR rec IN
    SELECT business_id, operating_hours
    FROM public.business_settings
    WHERE operating_hours IS NOT NULL
      AND (operating_hours ? 'checkin_config' OR operating_hours ? 'rooms')
  LOOP
    cc := COALESCE(rec.operating_hours->'checkin_config', '{}'::jsonb);
    c_secrets := jsonb_strip_nulls(jsonb_build_object(
      'access_code', cc->>'access_code',
      'lockbox_code', cc->>'lockbox_code',
      'lockbox_location', cc->>'lockbox_location',
      'wifi_password', cc->>'wifi_password',
      'unlock_before_minutes', COALESCE((cc->>'unlock_before_minutes')::int, 120)
    ));

    r_secrets := '{}'::jsonb;
    cleaned_rooms := '[]'::jsonb;
    rooms := COALESCE(rec.operating_hours->'rooms', '[]'::jsonb);

    IF jsonb_typeof(rooms) = 'array' THEN
      FOR r IN SELECT * FROM jsonb_array_elements(rooms)
      LOOP
        rid := COALESCE(NULLIF(r->>'id', ''), r->>'name');
        u_secrets := '{}'::jsonb;
        cleaned_units := '[]'::jsonb;

        IF jsonb_typeof(r->'unit_list') = 'array' THEN
          FOR u IN SELECT * FROM jsonb_array_elements(r->'unit_list')
          LOOP
            uno := COALESCE(u->>'unit_no', '');
            IF uno <> '' AND (u ? 'pin' OR u ? 'lockbox_code' OR u ? 'lockbox_location') THEN
              u_secrets := u_secrets || jsonb_build_object(
                uno,
                jsonb_strip_nulls(jsonb_build_object(
                  'pin', u->>'pin',
                  'lockbox_code', u->>'lockbox_code',
                  'lockbox_location', u->>'lockbox_location'
                ))
              );
            END IF;
            cleaned_units := cleaned_units || jsonb_build_array(
              u - 'pin' - 'lockbox_code' - 'lockbox_location'
            );
          END LOOP;
        END IF;

        IF rid IS NOT NULL AND rid <> '' AND (
          r ? 'pin' OR r ? 'lockbox_code' OR r ? 'lockbox_location' OR u_secrets <> '{}'::jsonb
        ) THEN
          r_secrets := r_secrets || jsonb_build_object(
            rid,
            jsonb_strip_nulls(jsonb_build_object(
              'pin', r->>'pin',
              'lockbox_code', r->>'lockbox_code',
              'lockbox_location', r->>'lockbox_location',
              'units', CASE WHEN u_secrets <> '{}'::jsonb THEN u_secrets ELSE NULL END
            ))
          );
        END IF;

        cleaned_rooms := cleaned_rooms || jsonb_build_array(
          (r - 'pin' - 'lockbox_code' - 'lockbox_location')
          || CASE WHEN jsonb_typeof(r->'unit_list') = 'array'
                  THEN jsonb_build_object('unit_list', cleaned_units)
                  ELSE '{}'::jsonb END
        );
      END LOOP;
    END IF;

    IF c_secrets <> '{}'::jsonb OR r_secrets <> '{}'::jsonb THEN
      INSERT INTO public.stay_room_secrets (business_id, checkin_secrets, room_secrets, updated_at)
      VALUES (rec.business_id, c_secrets, r_secrets, now())
      ON CONFLICT (business_id) DO UPDATE
        SET checkin_secrets = stay_room_secrets.checkin_secrets || EXCLUDED.checkin_secrets,
            room_secrets = stay_room_secrets.room_secrets || EXCLUDED.room_secrets,
            updated_at = now();
    END IF;

    UPDATE public.business_settings
    SET operating_hours = operating_hours
      || CASE WHEN operating_hours ? 'checkin_config'
              THEN jsonb_build_object('checkin_config', cc - 'access_code' - 'lockbox_code' - 'lockbox_location' - 'wifi_password')
              ELSE '{}'::jsonb END
      || CASE WHEN jsonb_typeof(rooms) = 'array'
              THEN jsonb_build_object('rooms', cleaned_rooms)
              ELSE '{}'::jsonb END
    WHERE business_id = rec.business_id;
  END LOOP;
END $$;

-- 3. RPC SELAMAT: PELANGGAN DAPAT PIN HANYA BILA SAH & MASUK MASA --------------
CREATE OR REPLACE FUNCTION public.get_booking_checkin_secrets(p_booking_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_booking RECORD;
  v_secrets RECORD;
  v_is_owner BOOLEAN := false;
  v_unlock_mins INT := 120;
  v_checkin_ts TIMESTAMP;
  v_now_my TIMESTAMP := (now() AT TIME ZONE 'Asia/Kuala_Lumpur');
  v_room_id TEXT;
  v_room_sec JSONB;
  v_meta JSONB;
  v_paid BOOLEAN;
BEGIN
  SELECT b.*, biz.owner_user_id
  INTO v_booking
  FROM public.bookings b
  JOIN public.businesses biz ON biz.id = b.business_id
  WHERE b.id = p_booking_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('unlocked', false, 'reason', 'not_found');
  END IF;

  v_is_owner := (v_booking.owner_user_id = auth.uid()) OR public.is_super_admin();

  IF NOT v_is_owner AND v_booking.customer_id IS DISTINCT FROM auth.uid() THEN
    RETURN jsonb_build_object('unlocked', false, 'reason', 'forbidden');
  END IF;

  v_meta := COALESCE(v_booking.booking_metadata, '{}'::jsonb);
  v_paid := lower(COALESCE(v_meta->>'payment_status', '')) = 'paid';

  IF NOT v_is_owner AND v_booking.status NOT IN ('confirmed', 'completed') AND NOT v_paid THEN
    RETURN jsonb_build_object('unlocked', false, 'reason', 'not_confirmed');
  END IF;

  SELECT * INTO v_secrets
  FROM public.stay_room_secrets
  WHERE business_id = v_booking.business_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('unlocked', false, 'reason', 'no_secrets');
  END IF;

  v_unlock_mins := COALESCE((v_secrets.checkin_secrets->>'unlock_before_minutes')::int, 120);

  -- Kira masa daftar masuk (waktu Malaysia)
  BEGIN
    v_checkin_ts := (v_booking.booking_date::text || ' ' || COALESCE(NULLIF(substring(v_booking.booking_time from '^\d{1,2}:\d{2}'), ''), '15:00'))::timestamp;
  EXCEPTION WHEN OTHERS THEN
    v_checkin_ts := (v_booking.booking_date::text || ' 15:00')::timestamp;
  END;

  IF NOT v_is_owner AND v_now_my < (v_checkin_ts - make_interval(mins => v_unlock_mins)) THEN
    RETURN jsonb_build_object(
      'unlocked', false,
      'reason', 'too_early',
      'unlock_at', (v_checkin_ts - make_interval(mins => v_unlock_mins))
    );
  END IF;

  v_room_id := COALESCE(NULLIF(v_meta->>'room_id', ''), NULLIF(v_booking.staff_id::text, ''), '');
  v_room_sec := COALESCE(v_secrets.room_secrets->v_room_id, '{}'::jsonb);

  RETURN jsonb_build_object(
    'unlocked', true,
    'access_code', COALESCE(NULLIF(v_meta->>'checkin_access_code', ''), v_room_sec->>'pin', v_secrets.checkin_secrets->>'access_code'),
    'lockbox_code', COALESCE(v_room_sec->>'lockbox_code', v_secrets.checkin_secrets->>'lockbox_code'),
    'lockbox_location', COALESCE(v_room_sec->>'lockbox_location', v_secrets.checkin_secrets->>'lockbox_location'),
    'wifi_password', v_secrets.checkin_secrets->>'wifi_password',
    'unit_secrets', COALESCE(v_room_sec->'units', '{}'::jsonb)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_booking_checkin_secrets(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_booking_checkin_secrets(UUID) TO authenticated;
-- <<< END: Ngam_Business/supabase/migrations/20261213_stay_room_secrets_rls_rpc.sql >>>



-- >>> START: Ngam/supabase/migrations/20261215_security_hardening_users_bookings.sql <<<
-- ==============================================================================
-- SECURITY PATCH: HARDEN USERS & BOOKINGS (ANTI ACCOUNT TAKEOVER & PAYMENT FORGERY)
-- Tarikh : 2026-12-15
-- Fail   : 20261215_security_hardening_users_bookings.sql
-- ==============================================================================
-- Nota: "current_user" ialah 'authenticated'/'anon' bila diubah terus oleh client
-- (PostgREST). Fungsi SECURITY DEFINER, webhook (service_role) & SQL Editor
-- berjalan sebagai role lain, jadi aliran sah tidak terjejas.

-- ------------------------------------------------------------------------------
-- 1. USERS: client TIDAK boleh ubah role / user_balance / user_email sendiri
--    (sebelum ini policy UPDATE hanya semak id, jadi sesiapa boleh set
--     role='admin' atau user_balance=99999 pada akaun sendiri).
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_users_privileged_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF current_user IN ('authenticated', 'anon') THEN
    IF NEW.role IS DISTINCT FROM OLD.role THEN
      NEW.role := OLD.role;
    END IF;
    IF NEW.user_balance IS DISTINCT FROM OLD.user_balance THEN
      NEW.user_balance := OLD.user_balance;
    END IF;
    IF NEW.id IS DISTINCT FROM OLD.id THEN
      NEW.id := OLD.id;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_users_privileged_columns ON public.users;
CREATE TRIGGER trg_guard_users_privileged_columns
  BEFORE UPDATE ON public.users
  FOR EACH ROW EXECUTE FUNCTION public.guard_users_privileged_columns();

-- Insert profil sendiri: paksa role biasa & baki 0 (elak daftar terus sebagai admin / baki palsu)
CREATE OR REPLACE FUNCTION public.guard_users_insert_defaults()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF current_user IN ('authenticated', 'anon') THEN
    IF NEW.role IS NULL OR NEW.role NOT IN ('customer', 'business') THEN
      NEW.role := 'customer';
    END IF;
    NEW.user_balance := 0;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_users_insert_defaults ON public.users;
CREATE TRIGGER trg_guard_users_insert_defaults
  BEFORE INSERT ON public.users
  FOR EACH ROW EXECUTE FUNCTION public.guard_users_insert_defaults();

-- Pengguna tanpa log masuk (anon) hanya boleh nampak nama & avatar (bukan telefon,
-- email, alamat, tarikh lahir, baki, token FCM).
REVOKE SELECT ON public.users FROM anon;
GRANT SELECT (id, user_name, user_avatar_url) ON public.users TO anon;

-- ------------------------------------------------------------------------------
-- 2. BOOKINGS: tutup bacaan awam (nama/telefon pelanggan terdedah)
--    Ketersediaan slot kekal berfungsi melalui RPC get_booked_slots().
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "Public can view bookings for slot check" ON public.bookings;
DROP POLICY IF EXISTS "Customers read own bookings" ON public.bookings;
CREATE POLICY "Customers read own bookings"
  ON public.bookings FOR SELECT TO authenticated
  USING (
    customer_id = auth.uid()
    OR (booking_metadata->>'customer_auth_id') = auth.uid()::text
  );
-- (Peniaga, staf & super_admin masih dilindungi policy
--  "Business owners can view and manage their bookings".)

-- INSERT: pelanggan hanya boleh cipta tempahan atas nama sendiri, status holding/pending
DROP POLICY IF EXISTS "Users can insert booking hold" ON public.bookings;
CREATE POLICY "Users can insert booking hold"
  ON public.bookings FOR INSERT TO authenticated
  WITH CHECK (
    customer_id = auth.uid()
    AND status IN ('holding', 'pending')
  );

-- ------------------------------------------------------------------------------
-- 3. BOOKINGS: client pelanggan TIDAK boleh palsukan bayaran
--    payment_status/paid_at/chip_purchase_id hanya boleh diubah oleh webhook
--    (service_role / SECURITY DEFINER) atau peniaga/staf/admin kedai tersebut.
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_booking_payment_fields()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_is_merchant BOOLEAN := FALSE;
  v_old_meta JSONB;
  v_new_meta JSONB;
  k TEXT;
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN NEW; -- webhook / fungsi server / SQL Editor
  END IF;

  v_is_merchant :=
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = NEW.business_id AND b.owner_user_id = auth.uid())
    OR public.is_active_staff_of(NEW.business_id)
    OR EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin');

  IF v_is_merchant THEN
    RETURN NEW;
  END IF;

  v_new_meta := COALESCE(NEW.booking_metadata, '{}'::jsonb);

  IF TG_OP = 'INSERT' THEN
    -- Tempahan baharu oleh pelanggan: buang medan bayaran yang dipalsukan
    FOREACH k IN ARRAY ARRAY['paid_at', 'chip_purchase_id'] LOOP
      v_new_meta := v_new_meta - k;
    END LOOP;
    IF LOWER(COALESCE(v_new_meta->>'payment_status', '')) = 'paid' THEN
      v_new_meta := jsonb_set(v_new_meta, '{payment_status}', '"pending"'::jsonb, true);
    END IF;
    NEW.booking_metadata := v_new_meta;
    RETURN NEW;
  END IF;

  -- UPDATE oleh pelanggan: kekalkan nilai bayaran asal (hanya webhook boleh ubah)
  v_old_meta := COALESCE(OLD.booking_metadata, '{}'::jsonb);
  FOREACH k IN ARRAY ARRAY['payment_status', 'paid_at', 'chip_purchase_id'] LOOP
    IF v_old_meta ? k THEN
      v_new_meta := jsonb_set(v_new_meta, ARRAY[k], v_old_meta->k, true);
    ELSE
      v_new_meta := v_new_meta - k;
    END IF;
  END LOOP;
  NEW.booking_metadata := v_new_meta;

  -- Pelanggan tidak boleh tukar pemilik / kedai tempahan
  NEW.business_id := OLD.business_id;
  NEW.customer_id := OLD.customer_id;

  -- Pelanggan tidak boleh terus set confirmed/in_progress/completed
  IF NEW.status IS DISTINCT FROM OLD.status
     AND NEW.status NOT IN ('holding', 'pending', 'cancelled') THEN
    NEW.status := OLD.status;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_00_guard_booking_payment_fields ON public.bookings;
CREATE TRIGGER trg_00_guard_booking_payment_fields
  BEFORE INSERT OR UPDATE ON public.bookings
  FOR EACH ROW EXECUTE FUNCTION public.guard_booking_payment_fields();

-- ------------------------------------------------------------------------------
-- 4. Auto-promote (holding -> pending) kini hanya oleh webhook / server,
--    bukan oleh client yang memalsukan payment_status.
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.auto_promote_paid_holding_booking()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF current_user NOT IN ('authenticated', 'anon')
     AND LOWER(COALESCE(NEW.status, '')) = 'holding'
     AND LOWER(COALESCE(NEW.booking_metadata->>'payment_status', '')) = 'paid' THEN
    NEW.status := 'pending';
  END IF;
  RETURN NEW;
END;
$$;

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261215_security_hardening_users_bookings.sql >>>



-- >>> START: Ngam/supabase/migrations/20261215_security_lock_financial_tables.sql <<<
-- ==============================================================================
-- SECURITY PATCH: LOCK FINANCIAL LEDGER TABLES FROM CLIENT WRITES
-- Tarikh : 2026-12-15
-- Fail   : 20261215_security_lock_financial_tables.sql
-- ==============================================================================
-- Masalah: policy "Users insert own wallet transactions" membenarkan mana-mana
-- pengguna memasukkan rekod 'topup' / 'refund' / 'earning' dengan jumlah sendiri
-- ke dalam sejarah dompet mereka (rekod kewangan palsu).
-- Tiada kod app menulis ke jadual-jadual ini (hanya baca). Semua penulisan sah
-- dibuat oleh webhook (service_role) atau fungsi SECURITY DEFINER.
-- Idempotent: selamat dijalankan berulang kali.

DROP POLICY IF EXISTS "Users insert own wallet transactions" ON public.wallet_transactions;

DO $$
DECLARE
  t TEXT;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'wallet_transactions',
    'merchant_balances',
    'merchant_ledger_entries',
    'payout_requests',
    'processed_payment_webhooks',
    'business_platform_transactions'
  ] LOOP
    IF to_regclass('public.' || t) IS NOT NULL THEN
      EXECUTE format('REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.%I FROM anon, authenticated', t);
    END IF;
  END LOOP;
END $$;

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261215_security_lock_financial_tables.sql >>>



-- >>> START: Ngam/supabase/migrations/20261215_security_lock_risky_rpcs.sql <<<
-- ==============================================================================
-- SECURITY PATCH: LOCK RISKY RPCS (STOCK MANIPULATION, INVOICES, USER BOOTSTRAP)
-- Tarikh : 2026-12-15
-- Fail   : 20261215_security_lock_risky_rpcs.sql
-- ==============================================================================
-- Masalah: deduct_order_stock / restore_order_stock adalah SECURITY DEFINER dan
-- boleh dipanggil oleh sesiapa yang log masuk dengan UUID pesanan MANA-MANA kedai
-- (boleh kosongkan / tambah stok kedai orang lain). generate_monthly_invoices dan
-- ensure_user_in_public_users pula boleh dipanggil melalui API awam.
-- Penyelesaian: bungkus (wrapper) dengan semakan pemilik, kekalkan nama & tandatangan
-- fungsi supaya app, trigger dan webhook sedia ada tidak terjejas.
-- Idempotent: selamat dijalankan berulang kali.

-- 1. Pembantu: adakah pemanggil dibenarkan mengurus stok pesanan ini?
CREATE OR REPLACE FUNCTION public._can_manage_order_stock(p_order_id UUID, p_allow_customer BOOLEAN)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
BEGIN
  -- Konteks server (webhook service_role, pg_cron, SQL Editor, trigger dalaman): dibenarkan
  IF COALESCE(auth.role(), '') NOT IN ('authenticated', 'anon') THEN
    RETURN TRUE;
  END IF;
  IF v_uid IS NULL THEN
    RETURN FALSE;
  END IF;

  RETURN EXISTS (
    SELECT 1
    FROM public.orders o
    WHERE o.id = p_order_id
      AND (
        o.owner_user_id = v_uid
        OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = o.business_id AND b.owner_user_id = v_uid)
        OR public.is_active_staff_of(o.business_id)
        OR EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = v_uid AND ur.role = 'super_admin')
        OR (p_allow_customer AND o.customer_id = v_uid)
      )
  );
END;
$$;
REVOKE ALL ON FUNCTION public._can_manage_order_stock(UUID, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public._can_manage_order_stock(UUID, BOOLEAN) TO authenticated, service_role;

-- 2. Pindahkan fungsi asal kepada *_impl (sekali sahaja) & pasang wrapper berpengawal
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                 WHERE n.nspname = 'public' AND p.proname = '_deduct_order_stock_impl') THEN
    ALTER FUNCTION public.deduct_order_stock(UUID) RENAME TO _deduct_order_stock_impl;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                 WHERE n.nspname = 'public' AND p.proname = '_restore_order_stock_impl') THEN
    ALTER FUNCTION public.restore_order_stock(UUID) RENAME TO _restore_order_stock_impl;
  END IF;
END $$;

REVOKE ALL ON FUNCTION public._deduct_order_stock_impl(UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._restore_order_stock_impl(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public._deduct_order_stock_impl(UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public._restore_order_stock_impl(UUID) TO service_role;

CREATE OR REPLACE FUNCTION public.deduct_order_stock(p_order_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT public._can_manage_order_stock(p_order_id, FALSE) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'forbidden');
  END IF;
  RETURN public._deduct_order_stock_impl(p_order_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.restore_order_stock(p_order_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Pelanggan dibenarkan kerana pembatalan pesanan sendiri mencetuskan trigger auto-restore
  IF NOT public._can_manage_order_stock(p_order_id, TRUE) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'forbidden');
  END IF;
  RETURN public._restore_order_stock_impl(p_order_id);
END;
$$;

REVOKE ALL ON FUNCTION public.deduct_order_stock(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.restore_order_stock(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.deduct_order_stock(UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.restore_order_stock(UUID) TO authenticated, service_role;

-- 3. Fungsi dalaman: bukan untuk dipanggil melalui API client
DO $$
BEGIN
  EXECUTE 'REVOKE ALL ON FUNCTION public.generate_monthly_invoices(DATE) FROM PUBLIC, anon, authenticated';
  EXECUTE 'GRANT EXECUTE ON FUNCTION public.generate_monthly_invoices(DATE) TO service_role';
EXCEPTION WHEN undefined_function THEN NULL;
END $$;

DO $$
BEGIN
  EXECUTE 'REVOKE ALL ON FUNCTION public.ensure_user_in_public_users(UUID) FROM PUBLIC, anon, authenticated';
  EXECUTE 'GRANT EXECUTE ON FUNCTION public.ensure_user_in_public_users(UUID) TO service_role';
EXCEPTION WHEN undefined_function THEN NULL;
END $$;

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261215_security_lock_risky_rpcs.sql >>>



-- >>> START: Ngam/supabase/migrations/20261216_homestay_multinight_booked_slots_fix.sql <<<
-- ==============================================================================
-- BOOKING: FIX MULTI-NIGHT HOMESTAY OVERLAP & ROOM_ID IN GET_BOOKED_SLOTS
-- Tarikh : 2026-12-16
-- Fail   : 20261216_homestay_multinight_booked_slots_fix.sql
-- ==============================================================================
-- Tujuan:
-- 1. Pulangkan `room_id` & `room_name` dalam RPC `get_booked_slots` supaya homestay
--    berbilang unit/bilik dapat menyekat unit yang tepat secara berasingan.
-- 2. Sertakan penginapan bermalam yang sedang berlangsung (check-in semalam atau
--    sebelumnya tetapi `check_out_date > CURRENT_DATE`) supaya malam yang masih
--    dihuni TIDAK terbuka untuk tempahan berganda (double-booking).
-- Idempotent: selamat dijalankan berulang kali.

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
      'room_id',                  b.booking_metadata->>'room_id',
      'room_name',                b.booking_metadata->>'room_name',
      'staff_id',                 b.booking_metadata->>'staff_id',
      'estimated_duration_mins',  b.booking_metadata->'estimated_duration_mins',
      'duration_hours',           b.booking_metadata->'duration_hours',
      'nights_count',             b.booking_metadata->'nights_count',
      'check_in_date',            b.booking_metadata->>'check_in_date',
      'check_out_date',           b.booking_metadata->>'check_out_date'
    )
  FROM public.bookings b
  WHERE b.business_id = p_business_id
    AND (
      b.booking_date >= CURRENT_DATE
      OR (
        NULLIF(TRIM(COALESCE(b.booking_metadata->>'check_out_date', '')), '') IS NOT NULL
        AND (b.booking_metadata->>'check_out_date') ~ '^\d{4}-\d{2}-\d{2}$'
        AND (b.booking_metadata->>'check_out_date')::date > CURRENT_DATE
      )
    )
    AND b.status NOT IN ('cancelled', 'rejected', 'declined', 'no_show')
    AND NOT (b.status = 'holding' AND b.created_at < now() - interval '10 minutes');
$$;

REVOKE ALL ON FUNCTION public.get_booked_slots(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_booked_slots(uuid) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261216_homestay_multinight_booked_slots_fix.sql >>>



-- >>> START: Ngam/supabase/migrations/20261216_security_booking_price_integrity_guard.sql <<<
-- ==============================================================================
-- SECURITY PATCH: BOOKING PRICE INTEGRITY GUARD (ANTI TAMPERING & NEGATIVE PRICE)
-- Tarikh : 2026-12-16
-- Fail   : 20261216_security_booking_price_integrity_guard.sql
-- ==============================================================================
-- Tujuan:
-- 1. Pastikan kolum `public.bookings.total_price` tidak boleh bernilai negatif (`>= 0`).
-- 2. Kemas kini trigger `guard_booking_payment_fields()` supaya pelanggan TIDAK boleh
--    mengubah `total_price` selepas sesi bayaran CHIP dimulakan (`chip_purchase_id` /
--    `expected_amount_cents` wujud) atau selepas `payment_status = 'paid'`.
-- Idempotent: selamat dijalankan berulang kali.

-- 1. Kekangan harga tidak negatif pada jadual bookings
DO $$
BEGIN
  ALTER TABLE public.bookings DROP CONSTRAINT IF EXISTS bookings_total_price_non_negative;
  ALTER TABLE public.bookings
    ADD CONSTRAINT bookings_total_price_non_negative CHECK (COALESCE(total_price, 0) >= 0);
EXCEPTION WHEN OTHERS THEN NULL;
END $$;

-- 2. Kemas kini trigger keselamatan tempahan untuk lindungi `total_price` daripada diubah pelanggan
CREATE OR REPLACE FUNCTION public.guard_booking_payment_fields()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_is_merchant BOOLEAN := FALSE;
  v_old_meta JSONB;
  v_new_meta JSONB;
  k TEXT;
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN NEW; -- webhook / fungsi server / SQL Editor
  END IF;

  v_is_merchant :=
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = NEW.business_id AND b.owner_user_id = auth.uid())
    OR public.is_active_staff_of(NEW.business_id)
    OR EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin');

  IF v_is_merchant THEN
    RETURN NEW;
  END IF;

  IF COALESCE(NEW.total_price, 0) < 0 THEN
    RAISE EXCEPTION 'Pelanggaran Integriti Kewangan: Jumlah harga tempahan tidak boleh negatif.';
  END IF;

  v_new_meta := COALESCE(NEW.booking_metadata, '{}'::jsonb);

  IF TG_OP = 'INSERT' THEN
    FOREACH k IN ARRAY ARRAY['paid_at', 'chip_purchase_id', 'expected_amount_cents'] LOOP
      v_new_meta := v_new_meta - k;
    END LOOP;
    IF LOWER(COALESCE(v_new_meta->>'payment_status', '')) = 'paid' THEN
      v_new_meta := jsonb_set(v_new_meta, '{payment_status}', '"pending"'::jsonb, true);
    END IF;
    NEW.booking_metadata := v_new_meta;
    RETURN NEW;
  END IF;

  v_old_meta := COALESCE(OLD.booking_metadata, '{}'::jsonb);

  -- Sekat perubahan `total_price` sebaik sahaja pembayaran dimulakan atau telah dibayar
  IF (
    v_old_meta ? 'chip_purchase_id'
    OR v_old_meta ? 'expected_amount_cents'
    OR LOWER(COALESCE(v_old_meta->>'payment_status', '')) = 'paid'
  ) AND NEW.total_price IS DISTINCT FROM OLD.total_price THEN
    NEW.total_price := OLD.total_price;
  END IF;

  FOREACH k IN ARRAY ARRAY['payment_status', 'paid_at', 'chip_purchase_id', 'expected_amount_cents'] LOOP
    IF v_old_meta ? k THEN
      v_new_meta := jsonb_set(v_new_meta, ARRAY[k], v_old_meta->k, true);
    ELSE
      v_new_meta := v_new_meta - k;
    END IF;
  END LOOP;
  NEW.booking_metadata := v_new_meta;

  NEW.business_id := OLD.business_id;
  NEW.customer_id := OLD.customer_id;

  IF NEW.status IS DISTINCT FROM OLD.status
     AND NEW.status NOT IN ('holding', 'pending', 'cancelled') THEN
    NEW.status := OLD.status;
  END IF;

  RETURN NEW;
END;
$$;

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261216_security_booking_price_integrity_guard.sql >>>



-- >>> START: Ngam/supabase/migrations/20261216_security_pdpa_privacy_lockdown.sql <<<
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
DROP POLICY IF EXISTS "Queue tickets authenticated insert" ON public.queue_tickets;
CREATE POLICY "Queue tickets authenticated insert"
  ON public.queue_tickets FOR INSERT TO authenticated
  WITH CHECK (
    status IN ('waiting', 'pending')
  );

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261216_security_pdpa_privacy_lockdown.sql >>>



-- >>> START: Ngam/supabase/migrations/20261217_booking_public_share_ticket.sql <<<
-- ==============================================================================
-- BOOKING: PUBLIC SHAREABLE TICKET LINK (TOKEN-BASED, PRIVACY-SAFE)
-- Tarikh : 2026-12-17
-- Fail   : 20261217_booking_public_share_ticket.sql
-- ==============================================================================
-- Tujuan:
-- 1. Menjana `booking_metadata->>'share_token'` rawak 24-aksara (96-bit entropy)
--    secara automatik bagi setiap tempahan baharu + backfill tempahan sedia ada.
-- 2. Menyediakan RPC SECURITY DEFINER `get_booking_ticket_by_token(p_token)` yang
--    boleh dibuka oleh sesiapa yang menerima link `https://ngam.dev/t/<token>`
--    TANPA perlu log masuk (sesuai untuk dikongsi ke ahli keluarga / tetamu),
--    tetapi HANYA memulangkan maklumat selamat (TIDAK mendedahkan telefon/emel
--    pelanggan, PIN lockbox, kata laluan Wi-Fi, atau butiran pembayaran sensitif).
-- ==============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

-- 1. Trigger function: auto-assign unguessable share_token on INSERT
CREATE OR REPLACE FUNCTION public.trg_fn_bookings_assign_share_token()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_meta jsonb;
  v_token text;
BEGIN
  v_meta := COALESCE(NEW.booking_metadata, '{}'::jsonb);
  v_token := NULLIF(TRIM(COALESCE(v_meta->>'share_token', '')), '');

  IF v_token IS NULL THEN
    v_token := encode(gen_random_bytes(12), 'hex');
    NEW.booking_metadata := v_meta || jsonb_build_object('share_token', v_token);
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_bookings_assign_share_token ON public.bookings;
CREATE TRIGGER trg_bookings_assign_share_token
  BEFORE INSERT ON public.bookings
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_bookings_assign_share_token();

-- 2. Backfill existing bookings that do not yet have a share_token
UPDATE public.bookings
SET booking_metadata = COALESCE(booking_metadata, '{}'::jsonb)
  || jsonb_build_object('share_token', encode(gen_random_bytes(12), 'hex'))
WHERE COALESCE(TRIM(booking_metadata->>'share_token'), '') = '';

-- 3. Index for fast O(1) lookup by share_token
CREATE INDEX IF NOT EXISTS idx_bookings_share_token
  ON public.bookings ((booking_metadata->>'share_token'))
  WHERE COALESCE(booking_metadata->>'share_token', '') <> '';

-- 4. Privacy-safe public ticket RPC (callable by anon & authenticated)
CREATE OR REPLACE FUNCTION public.get_booking_ticket_by_token(p_token text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_clean_token text;
  v_row record;
  v_meta jsonb;
  v_first_name text;
  v_address text;
  v_short_ref text;
  v_is_owner boolean := false;
BEGIN
  v_clean_token := NULLIF(TRIM(COALESCE(p_token, '')), '');
  IF v_clean_token IS NULL OR length(v_clean_token) < 12 THEN
    RETURN NULL;
  END IF;

  SELECT
    b.id,
    b.business_id,
    b.customer_id,
    b.customer_name,
    b.service_name,
    b.booking_date,
    b.booking_time,
    b.status,
    b.total_price,
    b.pax,
    b.booking_metadata,
    b.created_at,
    biz.business_name,
    biz.business_industry,
    biz.business_logo_url,
    biz.address_line,
    biz.postcode,
    biz.business_city,
    biz.state,
    biz.business_phone,
    biz.latitude,
    biz.longitude
  INTO v_row
  FROM public.bookings b
  JOIN public.businesses biz ON biz.id = b.business_id
  WHERE b.booking_metadata->>'share_token' = v_clean_token
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  v_meta := COALESCE(v_row.booking_metadata, '{}'::jsonb);

  -- Privacy: hanya pulangkan nama pertama sahaja
  v_first_name := split_part(TRIM(COALESCE(v_row.customer_name, 'Tetamu')), ' ', 1);
  IF v_first_name = '' THEN
    v_first_name := 'Tetamu';
  END IF;

  -- Bina alamat penuh premis
  v_address := TRIM(BOTH ', ' FROM concat_ws(', ',
    NULLIF(TRIM(COALESCE(v_row.address_line, '')), ''),
    NULLIF(TRIM(COALESCE(v_row.postcode, '')), ''),
    NULLIF(TRIM(COALESCE(v_row.business_city, '')), ''),
    NULLIF(TRIM(COALESCE(v_row.state, '')), '')
  ));

  -- Rujukan pendek
  v_short_ref := COALESCE(
    NULLIF(TRIM(COALESCE(v_meta->>'short_ref', '')), ''),
    NULLIF(TRIM(COALESCE(v_meta->>'booking_id', '')), ''),
    'NB' || UPPER(LEFT(REPLACE(v_row.id::text, '-', ''), 8))
  );

  -- Semak sama ada pengguna yang sedang log masuk ialah pemilik tempahan ini
  IF auth.uid() IS NOT NULL THEN
    IF v_row.customer_id = auth.uid()
       OR NULLIF(TRIM(COALESCE(v_meta->>'customer_auth_id', '')), '') = auth.uid()::text THEN
      v_is_owner := true;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'booking_id', v_row.id,
    'short_ref', v_short_ref,
    'status', v_row.status,
    'payment_status', NULLIF(TRIM(COALESCE(v_meta->>'payment_status', '')), ''),
    'service_name', v_row.service_name,
    'room_name', NULLIF(TRIM(COALESCE(v_meta->>'room_name', '')), ''),
    'booking_date', v_row.booking_date,
    'booking_time', v_row.booking_time,
    'check_in_date', NULLIF(TRIM(COALESCE(v_meta->>'check_in_date', '')), ''),
    'check_out_date', NULLIF(TRIM(COALESCE(v_meta->>'check_out_date', '')), ''),
    'nights_count', CASE
      WHEN (v_meta->>'nights_count') ~ '^\d+$' THEN (v_meta->>'nights_count')::int
      ELSE NULL
    END,
    'pax', COALESCE(v_row.pax, 1),
    'total_price', COALESCE(v_row.total_price, 0),
    'guest_first_name', v_first_name,
    'business_id', v_row.business_id,
    'business_name', v_row.business_name,
    'business_industry', v_row.business_industry,
    'business_logo_url', v_row.business_logo_url,
    'business_address', v_address,
    'business_phone', v_row.business_phone,
    'business_latitude', v_row.latitude,
    'business_longitude', v_row.longitude,
    'is_owner', v_is_owner
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_booking_ticket_by_token(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_booking_ticket_by_token(text) TO anon, authenticated;
-- <<< END: Ngam/supabase/migrations/20261217_booking_public_share_ticket.sql >>>



-- >>> START: Ngam/supabase/migrations/20261217_security_atomic_voucher_redemption.sql <<<
-- ==============================================================================
-- SECURITY PATCH: ATOMIC VOUCHER QUOTA ENFORCEMENT & ANTI OVER-REDEMPTION
-- Tarikh : 2026-12-17
-- Fail   : 20261217_security_atomic_voucher_redemption.sql
-- ==============================================================================
-- Tujuan:
-- 1. Menguatkuasakan kuota baucar (`total_usage_limit` & `usage_limit_per_user`)
--    dan menaikkan `times_used` secara ATOMIK (`FOR UPDATE`) di peringkat pelayan
--    apabila rekod dimasukkan ke `public.voucher_usages`.
-- 2. Memastikan pelanggan biasa TIDAK boleh memalsukan / mengubah `public.vouchers`
--    atau memadam rekod `public.voucher_usages`.
-- Idempotent: selamat dijalankan berulang kali.

CREATE OR REPLACE FUNCTION public.enforce_voucher_quota_and_increment()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_voucher RECORD;
  v_user_uses INT := 0;
BEGIN
  IF NEW.voucher_id IS NULL THEN
    RETURN NEW;
  END IF;

  -- Kunci baris baucar secara atomik supaya tiada race-condition penebusan serentak
  SELECT *
  INTO v_voucher
  FROM public.vouchers
  WHERE id = NEW.voucher_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Baucar tidak wujud.';
  END IF;

  IF v_voucher.is_active IS DISTINCT FROM TRUE THEN
    RAISE EXCEPTION 'Baucar ini telah dinyahaktifkan.';
  END IF;

  IF v_voucher.start_date IS NOT NULL AND v_voucher.start_date > NOW() THEN
    RAISE EXCEPTION 'Tempoh promosi baucar ini belum bermula.';
  END IF;

  IF v_voucher.end_date IS NOT NULL AND v_voucher.end_date < NOW() THEN
    RAISE EXCEPTION 'Baucar ini telah tamat tempoh.';
  END IF;

  IF COALESCE(v_voucher.total_usage_limit, 0) > 0
     AND COALESCE(v_voucher.times_used, 0) >= v_voucher.total_usage_limit THEN
    RAISE EXCEPTION 'Kuota keseluruhan baucar ini telah habis.';
  END IF;

  IF COALESCE(v_voucher.usage_limit_per_user, 0) > 0
     AND (NEW.user_id IS NOT NULL OR NULLIF(TRIM(COALESCE(NEW.customer_phone, '')), '') IS NOT NULL) THEN
    SELECT COUNT(*)
    INTO v_user_uses
    FROM public.voucher_usages vu
    WHERE vu.voucher_id = NEW.voucher_id
      AND (
        (NEW.user_id IS NOT NULL AND vu.user_id = NEW.user_id)
        OR (
          NULLIF(TRIM(COALESCE(NEW.customer_phone, '')), '') IS NOT NULL
          AND vu.customer_phone = TRIM(NEW.customer_phone)
        )
      );

    IF v_user_uses >= v_voucher.usage_limit_per_user THEN
      RAISE EXCEPTION 'Anda telah mencapai had penebusan untuk baucar ini.';
    END IF;
  END IF;

  -- Naikkan times_used secara atomik di pelayan
  UPDATE public.vouchers
  SET times_used = COALESCE(times_used, 0) + 1
  WHERE id = NEW.voucher_id;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_voucher_quota_and_increment ON public.voucher_usages;
CREATE TRIGGER trg_enforce_voucher_quota_and_increment
  BEFORE INSERT ON public.voucher_usages
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_voucher_quota_and_increment();

-- Sekat pelanggan daripada memadam atau mengubah sejarah penebusan baucar
REVOKE UPDATE, DELETE, TRUNCATE ON public.voucher_usages FROM anon, authenticated;

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261217_security_atomic_voucher_redemption.sql >>>



-- ==============================================================================
-- GAP-FILL PATCH: MISSING TABLES, COLUMNS & RPCS VERIFIED FROM FLUTTER CODEBASE
-- ==============================================================================

-- 1. Missing columns on existing tables (queried by Ngam / Ngam_Business / Ngam_Admin)
ALTER TABLE public.businesses
  ADD COLUMN IF NOT EXISTS trading_name TEXT,
  ADD COLUMN IF NOT EXISTS address TEXT,
  ADD COLUMN IF NOT EXISTS is_open BOOLEAN NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS rating NUMERIC(3, 2) NOT NULL DEFAULT 0.00,
  ADD COLUMN IF NOT EXISTS total_reviews INT NOT NULL DEFAULT 0;

ALTER TABLE public.billing_invoices
  ADD COLUMN IF NOT EXISTS transaction_volume INT DEFAULT 0,
  ADD COLUMN IF NOT EXISTS gateway_id TEXT;

DO $$ BEGIN
  ALTER TABLE public.billing_invoices
    DROP CONSTRAINT IF EXISTS billing_invoices_business_month_key;
  ALTER TABLE public.billing_invoices
    ADD CONSTRAINT billing_invoices_business_month_key UNIQUE (business_id, billing_month);
EXCEPTION WHEN OTHERS THEN NULL; END $$;

ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS fulfillment_type TEXT;

ALTER TABLE public.users
  ADD COLUMN IF NOT EXISTS fcm_token TEXT;

ALTER TABLE public.loyalty_programs
  ADD COLUMN IF NOT EXISTS stamps_required INT NOT NULL DEFAULT 5,
  ADD COLUMN IF NOT EXISTS reward_description TEXT;

DO $$ BEGIN
  ALTER TABLE public.customer_loyalty_cards
    ALTER COLUMN program_id DROP NOT NULL;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

-- 2. Reviews table (used by Stay Discovery, Store Reviews, Product Detail & Order Tracker)
CREATE TABLE IF NOT EXISTS public.reviews (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id     UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  user_id         UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  rating          INT NOT NULL CHECK (rating >= 1 AND rating <= 5),
  comment         TEXT DEFAULT '',
  images          JSONB DEFAULT '[]'::jsonb,
  image_urls      JSONB DEFAULT '[]'::jsonb,
  service_name    TEXT DEFAULT '',
  variant_name    TEXT DEFAULT '',
  reviewer_name   TEXT DEFAULT '',
  reviewer_avatar TEXT DEFAULT '',
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_reviews_business_id ON public.reviews (business_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_reviews_user_id ON public.reviews (user_id);

ALTER TABLE public.reviews ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Public can read reviews" ON public.reviews;
CREATE POLICY "Public can read reviews"
  ON public.reviews FOR SELECT
  USING (true);

DROP POLICY IF EXISTS "Users can create own reviews" ON public.reviews;
CREATE POLICY "Users can create own reviews"
  ON public.reviews FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS "Users can update own reviews" ON public.reviews;
CREATE POLICY "Users can update own reviews"
  ON public.reviews FOR UPDATE TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS "Users can delete own reviews" ON public.reviews;
CREATE POLICY "Users can delete own reviews"
  ON public.reviews FOR DELETE TO authenticated
  USING (user_id = auth.uid());

-- 3. User Addresses table (used as fallback phone/address book in Bookings)
CREATE TABLE IF NOT EXISTS public.user_addresses (
  id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id        UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  label          TEXT DEFAULT 'Rumah',
  recipient_name TEXT DEFAULT '',
  phone          TEXT DEFAULT '',
  address_line   TEXT DEFAULT '',
  postcode       TEXT DEFAULT '',
  city           TEXT DEFAULT '',
  state          TEXT DEFAULT '',
  is_default     BOOLEAN NOT NULL DEFAULT false,
  created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_user_addresses_user_id ON public.user_addresses (user_id);

ALTER TABLE public.user_addresses ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users manage own addresses" ON public.user_addresses;
CREATE POLICY "Users manage own addresses"
  ON public.user_addresses FOR ALL TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

-- 4. RPC: get_ready_business_ids() — used on Ngam Home screen for fast catalog readiness
CREATE OR REPLACE FUNCTION public.get_ready_business_ids()
RETURNS TABLE (business_id UUID)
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
        WHERE bp.shop_id = b.id AND COALESCE(bp.is_active, true) = true
      )
      OR EXISTS (
        SELECT 1 FROM public.business_settings bs
        WHERE bs.business_id = b.id
          AND (
            jsonb_array_length(COALESCE(bs.operating_hours->'rooms', '[]'::jsonb)) > 0
            OR jsonb_array_length(COALESCE(bs.operating_hours->'courts', '[]'::jsonb)) > 0
            OR jsonb_array_length(COALESCE(bs.operating_hours->'services', '[]'::jsonb)) > 0
          )
      )
    );
$$;

REVOKE ALL ON FUNCTION public.get_ready_business_ids() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_ready_business_ids() TO anon, authenticated;

-- 5. RPC: join_store_membership(p_business_id) — safe 1-click membership join (PDPA-compliant)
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
  WHERE id = v_uid
  LIMIT 1;

  SELECT id, COALESCE(stamps_required, 5)
  INTO v_program_id, v_stamps_req
  FROM public.loyalty_programs
  WHERE business_id = p_business_id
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

REVOKE ALL ON FUNCTION public.join_store_membership(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.join_store_membership(UUID) TO authenticated;
