-- ==============================================================================
-- HOTFIX: STAGING BOOTSTRAP PART 2/6
-- Tarikh : 2026-12-21
-- Fail   : STAGING_PART_2_OF_6.sql
-- ==============================================================================
SET search_path = public, extensions;

-- >>> START: Ngam_Business/create_feed_posts.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM - FEED POSTS TABLE & RLS POLICIES (FASA 1: BASE ENGINE)
-- Digunakan oleh:
-- 1. Ngam Business (Pusat Cipta, Sunting, Pin & Analitik Post Peniaga)
-- 2. Ngam Consumer App (CustomerFeedScreen - Live TikTok / Reels feed pengguna)
-- =========================================================================================

-- 1. Cipta Jadual feed_posts jika belum wujud
CREATE TABLE IF NOT EXISTS public.feed_posts (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id     UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  title           TEXT NOT NULL,
  caption         TEXT,
  media_url       TEXT NOT NULL,
  media_type      TEXT NOT NULL DEFAULT 'image' CHECK (media_type IN ('image', 'video')),
  category        TEXT, -- cth: 'barber', 'carwash', 'cafe', 'workshop', 'retail', 'services'
  service_tag     TEXT, -- cth: '✂️ Potong + Cuci • RM35 · Buka Hingga 10:00 PM'
  cta_type        TEXT NOT NULL DEFAULT 'queue' CHECK (cta_type IN ('queue', 'booking', 'menu', 'whatsapp', 'general')),
  cta_text        TEXT NOT NULL DEFAULT '⚡ AMBIL GILIRAN',
  status          TEXT NOT NULL DEFAULT 'published' CHECK (status IN ('published', 'draft', 'archived')),
  is_pinned       BOOLEAN NOT NULL DEFAULT false,
  likes_count     INTEGER NOT NULL DEFAULT 0,
  comments_count  INTEGER NOT NULL DEFAULT 0,
  shares_count    INTEGER NOT NULL DEFAULT 0,
  views_count     INTEGER NOT NULL DEFAULT 0,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 2. Index untuk carian pantas & penapisan prestasi tinggi
CREATE INDEX IF NOT EXISTS idx_feed_posts_business_id ON public.feed_posts(business_id);
CREATE INDEX IF NOT EXISTS idx_feed_posts_status ON public.feed_posts(status);
CREATE INDEX IF NOT EXISTS idx_feed_posts_created_at ON public.feed_posts(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_feed_posts_category ON public.feed_posts(category);
CREATE INDEX IF NOT EXISTS idx_feed_posts_pinned ON public.feed_posts(is_pinned);

-- 3. Aktifkan Row Level Security (RLS)
ALTER TABLE public.feed_posts ENABLE ROW LEVEL SECURITY;

-- 4. Polisi RLS (Row Level Security)
-- A. Polisi BACA (SELECT):
-- Awam & Pelanggan (anon & authenticated) boleh membaca pos bertaraf 'published'
DROP POLICY IF EXISTS "Feed posts select policy" ON public.feed_posts;
DROP POLICY IF EXISTS "Feed posts public read published" ON public.feed_posts;
DROP POLICY IF EXISTS "Feed posts owner read own" ON public.feed_posts;

-- Polisi 1: Awam (Anon & Customer) boleh baca pos bertaraf 'published' terus tanpa sekatan
CREATE POLICY "Feed posts public read published"
  ON public.feed_posts FOR SELECT
  USING (status = 'published');

-- Polisi 2: Peniaga & staf kedai boleh baca semua pos kedai sendiri (termasuk draft & unlisted)
DROP POLICY IF EXISTS "Feed posts owner read own" ON public.feed_posts;
CREATE POLICY "Feed posts owner read own"
  ON public.feed_posts FOR SELECT TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = feed_posts.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = feed_posts.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- B. Polisi CIPTA (INSERT):
-- Hanya pemilik kedai atau staf aktif
DROP POLICY IF EXISTS "Feed posts insert policy" ON public.feed_posts;
CREATE POLICY "Feed posts insert policy"
  ON public.feed_posts FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = feed_posts.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = feed_posts.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- C. Polisi KEMASKINI (UPDATE):
DROP POLICY IF EXISTS "Feed posts update policy" ON public.feed_posts;
CREATE POLICY "Feed posts update policy"
  ON public.feed_posts FOR UPDATE TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = feed_posts.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = feed_posts.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  )
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = feed_posts.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = feed_posts.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- D. Polisi PADAM (DELETE):
DROP POLICY IF EXISTS "Feed posts delete policy" ON public.feed_posts;
CREATE POLICY "Feed posts delete policy"
  ON public.feed_posts FOR DELETE TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = feed_posts.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = feed_posts.business_id AND tm.user_id = auth.uid() AND tm.role IN ('tenant_admin', 'manager') AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 5. Pastikan Kolum Sokongan Wujud pada Jadual businesses jika belum ada
ALTER TABLE public.businesses ADD COLUMN IF NOT EXISTS business_handle TEXT;
ALTER TABLE public.businesses ADD COLUMN IF NOT EXISTS business_logo_url TEXT;

-- Kemaskini business_handle automatik untuk kedai sedia ada jika masih kosong
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'businesses' AND column_name = 'business_handle') THEN
    UPDATE public.businesses
    SET business_handle = LOWER(REGEXP_REPLACE(business_name, '[^a-zA-Z0-9]+', '', 'g'))
    WHERE business_handle IS NULL OR business_handle = '';
  END IF;
END $$;

-- 6. Kebenaran Akses SQL (Permissions)
GRANT SELECT ON public.feed_posts TO anon, authenticated;
GRANT ALL ON public.feed_posts TO authenticated;
GRANT ALL ON public.feed_posts TO service_role;

-- Beri kebenaran SELECT pada jadual businesses untuk pelawat awam & pelanggan suapan
GRANT SELECT ON public.businesses TO anon, authenticated;
GRANT SELECT ON public.team_members TO authenticated;

-- 7. Fungsi RPC Selamat untuk Kiraan Tontonan & Sukaan (Views & Likes Increment)
CREATE OR REPLACE FUNCTION public.increment_feed_post_views(p_post_id UUID)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
  UPDATE public.feed_posts
  SET views_count = views_count + 1
  WHERE id = p_post_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.increment_feed_post_views(UUID) TO anon, authenticated;

DROP FUNCTION IF EXISTS public.toggle_feed_post_like(UUID, BOOLEAN);
CREATE OR REPLACE FUNCTION public.toggle_feed_post_like(p_post_id UUID, p_increment BOOLEAN)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
  IF p_increment THEN
    UPDATE public.feed_posts
    SET likes_count = likes_count + 1
    WHERE id = p_post_id;
  ELSE
    UPDATE public.feed_posts
    SET likes_count = GREATEST(0, likes_count - 1)
    WHERE id = p_post_id;
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.toggle_feed_post_like(UUID, BOOLEAN) TO anon, authenticated;

-- 8. Masukkan Sampel Pos Permulaan secara Automatik jika ada kedai
DO $$
DECLARE
  v_biz_id UUID;
BEGIN
  SELECT id INTO v_biz_id FROM public.businesses LIMIT 1;
  
  IF v_biz_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.feed_posts WHERE business_id = v_biz_id) THEN
    INSERT INTO public.feed_posts (
      business_id, title, caption, media_url, media_type, category, service_tag, cta_type, cta_text, status, is_pinned, likes_count, comments_count, views_count
    ) VALUES 
    (
      v_biz_id,
      'Low Taper Fade + Beard Sculpting 🔥',
      'Hasil sentuhan kemas petang ini. Slot walk-in & nombor giliran dibuka sekarang! #barber #ngam #taperfade',
      'https://images.unsplash.com/photo-1503951914875-452162b0f3f1?q=80&w=800',
      'image',
      'barber',
      '✂️ Potong + Cuci • RM35 · Buka Hingga 10:00 PM',
      'queue',
      '⚡ AMBIL GILIRAN (1 MENUNGGU)',
      'published',
      true,
      142,
      19,
      1280
    ),
    (
      v_biz_id,
      'Cermin Kereta Bersinar Bak Kristal ✨',
      'Pakej Nano Wax Coating + Interior Steam Wash promosi khas pertengahan bulan. Hilangkan watermark! #detailing #carwash',
      'https://images.unsplash.com/photo-1520340356584-f9917d1eea6f?q=80&w=800',
      'image',
      'carwash',
      '🚗 Nano Coating • RM45 · 3 Bay Aktif',
      'queue',
      '🚗 MASUK TERUS (0 MENUNGGU)',
      'published',
      false,
      89,
      8,
      940
    ),
    (
      v_biz_id,
      'Iced Salted Caramel Butter Pecan Latte ☕',
      'Port santai lepak sambil nikmati hidangan panas. Ada plug & WiFi laju! #ngamcafe #kopiroti',
      'https://images.unsplash.com/photo-1501339847302-ac426a4a7cbb?q=80&w=800',
      'image',
      'cafe',
      '☕ Menu Baru Musim Ini • RM14 · Meja Santai',
      'menu',
      '☕ PESAN QR / TEMPAH MEJA',
      'published',
      false,
      234,
      42,
      2100
    );
  END IF;
END $$;
-- <<< END: Ngam_Business/create_feed_posts.sql >>>



-- >>> START: Ngam_Business/create_feed_comments.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM - FEED COMMENTS TABLE & RLS POLICIES
-- Digunakan oleh:
-- 1. Ngam (CustomerFeedScreen - Komen Live gaya TikTok)
-- 2. Ngam Business (FeedManagementPage - Paparan dan balasan komen pelanggan)
-- =========================================================================================

-- 1. Cipta Jadual feed_comments jika belum wujud
CREATE TABLE IF NOT EXISTS public.feed_comments (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id         UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  user_id         UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  user_name       TEXT NOT NULL DEFAULT 'Pelanggan Ngam',
  user_avatar     TEXT,
  comment_text    TEXT NOT NULL,
  likes_count     INTEGER NOT NULL DEFAULT 0,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 2. Index untuk carian pantas mengikut pos dan masa
CREATE INDEX IF NOT EXISTS idx_feed_comments_post_id ON public.feed_comments(post_id);
CREATE INDEX IF NOT EXISTS idx_feed_comments_created_at ON public.feed_comments(created_at DESC);

-- 3. Aktifkan RLS
ALTER TABLE public.feed_comments ENABLE ROW LEVEL SECURITY;

-- 4. Polisi RLS (Row Level Security)
-- A. Polisi BACA (SELECT): Semua pengguna boleh baca komen pada pos
DROP POLICY IF EXISTS "Feed comments select policy" ON public.feed_comments;
CREATE POLICY "Feed comments select policy"
  ON public.feed_comments FOR SELECT
  USING (true);

-- B. Polisi CIPTA (INSERT): Sesiapa sahaja (anon & authenticated) boleh komen
DROP POLICY IF EXISTS "Feed comments insert policy" ON public.feed_comments;
CREATE POLICY "Feed comments insert policy"
  ON public.feed_comments FOR INSERT
  WITH CHECK (true);

-- C. Polisi PADAM (DELETE): Pemilik komen atau peniaga pemilik pos boleh padam
DROP POLICY IF EXISTS "Feed comments delete policy" ON public.feed_comments;
CREATE POLICY "Feed comments delete policy"
  ON public.feed_comments FOR DELETE
  USING (
    (auth.uid() IS NOT NULL AND user_id = auth.uid()) OR
    EXISTS (
      SELECT 1 FROM public.feed_posts fp
      JOIN public.businesses b ON b.id = fp.business_id
      WHERE fp.id = feed_comments.post_id AND (
        b.owner_user_id = auth.uid() OR
        EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = b.id AND tm.user_id = auth.uid() AND tm.status = 'active')
      )
    )
  );

-- 5. Kebenaran Akses SQL (Permissions)
GRANT SELECT, INSERT ON public.feed_comments TO anon, authenticated;
GRANT ALL ON public.feed_comments TO authenticated;
GRANT ALL ON public.feed_comments TO service_role;

-- 6. Trigger automatik untuk kemas kini comments_count pada feed_posts
CREATE OR REPLACE FUNCTION public.handle_feed_comment_counter()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    UPDATE public.feed_posts
    SET comments_count = comments_count + 1
    WHERE id = NEW.post_id;
    RETURN NEW;
  ELSIF TG_OP = 'DELETE' THEN
    UPDATE public.feed_posts
    SET comments_count = GREATEST(0, comments_count - 1)
    WHERE id = OLD.post_id;
    RETURN OLD;
  END IF;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_feed_comment_counter ON public.feed_comments;
CREATE TRIGGER trg_feed_comment_counter
  AFTER INSERT OR DELETE ON public.feed_comments
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_feed_comment_counter();
-- <<< END: Ngam_Business/create_feed_comments.sql >>>



-- >>> START: Ngam_Business/create_lookup_account_by_phone.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM - ACCOUNT LOOKUP & RECOVERY BY PHONE NUMBER
-- Fungsi: Membolehkan pengguna & peniaga yang terlupa emel mencari akaun menggunakan
--         nombor telefon dan menerima pautan reset kata laluan secara percuma ke emel berdaftar.
-- Digunakan oleh:
-- 1. Ngam Business (Merchant App)
-- 2. Ngam (Consumer / Customer App)
-- =========================================================================================

CREATE OR REPLACE FUNCTION public.lookup_account_by_phone(phone_input TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  clean_phone TEXT;
  found_user RECORD;
  found_business RECORD;
  target_email TEXT;
  masked_email TEXT;
  user_name_val TEXT;
  user_part TEXT;
  domain_part TEXT;
  masked_user TEXT;
BEGIN
  IF phone_input IS NULL OR trim(phone_input) = '' THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Sila masukkan nombor telefon yang sah.'
    );
  END IF;

  -- 1. Bersihkan nombor telefon (hanya simpan digit)
  clean_phone := regexp_replace(phone_input, '[^0-9]', '', 'g');

  -- Buang awalan negara 60 atau 0 untuk standardisasi padanan tempatan
  IF clean_phone LIKE '60%' THEN
    clean_phone := substring(clean_phone from 3);
  END IF;
  IF clean_phone LIKE '0%' THEN
    clean_phone := substring(clean_phone from 2);
  END IF;

  IF length(clean_phone) < 7 THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Nombor telefon terlalu pendek.'
    );
  END IF;

  -- 2. Cari dalam public.users (Pelanggan & Staf/Peniaga)
  SELECT u.id, u.user_email, u.user_name, u.role
  INTO found_user
  FROM public.users u
  WHERE u.user_email IS NOT NULL 
    AND u.user_email <> ''
    AND (
      regexp_replace(COALESCE(u.user_phone, ''), '[^0-9]', '', 'g') LIKE '%' || clean_phone
      OR regexp_replace(COALESCE(u.user_phone, ''), '[^0-9]', '', 'g') = clean_phone
    )
  LIMIT 1;

  IF found_user.user_email IS NOT NULL AND found_user.user_email <> '' THEN
    target_email := found_user.user_email;
    user_name_val := found_user.user_name;
  ELSE
    -- 3. Cari dalam public.businesses (Peniaga / Kedai)
    SELECT b.business_email, b.business_name, au.email as owner_auth_email
    INTO found_business
    FROM public.businesses b
    LEFT JOIN auth.users au ON au.id = b.owner_user_id
    WHERE regexp_replace(COALESCE(b.business_phone, ''), '[^0-9]', '', 'g') LIKE '%' || clean_phone
       OR regexp_replace(COALESCE(b.business_phone, ''), '[^0-9]', '', 'g') = clean_phone
    LIMIT 1;

    IF found_business.owner_auth_email IS NOT NULL AND found_business.owner_auth_email <> '' THEN
      target_email := found_business.owner_auth_email;
      user_name_val := found_business.business_name;
    ELSIF found_business.business_email IS NOT NULL AND found_business.business_email <> '' THEN
      target_email := found_business.business_email;
      user_name_val := found_business.business_name;
    END IF;
  END IF;

  -- 4. Semak auth.users secara terus jika masih belum ditemui
  IF target_email IS NULL THEN
    SELECT au.email
    INTO target_email
    FROM auth.users au
    WHERE regexp_replace(COALESCE(au.phone, ''), '[^0-9]', '', 'g') LIKE '%' || clean_phone
    LIMIT 1;
  END IF;

  -- Jika tiada rekod dijumpai
  IF target_email IS NULL OR target_email = '' THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Tiada akaun dijumpai untuk nombor telefon tersebut.'
    );
  END IF;

  -- 5. Topengkan alamat emel (Masking) untuk keselamatan privasi pengguna
  -- Contoh: ausirfan06@gmail.com -> au*****06@gmail.com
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
    'masked_email', masked_email,
    'name', COALESCE(user_name_val, 'Pengguna Ngam')
  );
END;
$$;

-- Berikan kebenaran laksana kepada pengguna awam (anon) & berdaftar (authenticated)
GRANT EXECUTE ON FUNCTION public.lookup_account_by_phone(TEXT) TO anon, authenticated;
-- <<< END: Ngam_Business/create_lookup_account_by_phone.sql >>>



-- >>> START: Ngam_Business/create_vouchers_table.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM - E-COMMERCE VOUCHER & PROMOTIONS SYSTEM
-- Modul: Sistem Baucar Promosi Standard E-Commerce (Shopee/Lazada/Shopify Grade)
-- Ciri-ciri:
-- 1. Diskaun Peratus (%) atau Nilai Tetap (RM)
-- 2. Had Maksimum Diskaun (Max Discount Capping cth: 10% capped at RM15)
-- 3. Syarat Belanja Minimum (Min Spend)
-- 4. Had Kuota Keseluruhan (Total Usage Limit)
-- 5. Had Penebusan Setiap Pelanggan (Usage Limit Per User)
-- 6. Tempoh Sah Lengkap (Tarikh & Masa Mula serta Tarikh Luput)
-- 7. Kelayakan Sasaran Pelanggan (Semua, Pelanggan Baru, Ahli VIP)
-- 8. Pengesanan Penggunaan & Rekod Audit (Voucher Usages Trail)
-- =========================================================================================

-- 1. Jadual Utama Baucar (vouchers)
CREATE TABLE IF NOT EXISTS public.vouchers (
  id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id           UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  code                  TEXT NOT NULL,
  title                 TEXT NOT NULL,
  description           TEXT,
  discount_type         TEXT NOT NULL CHECK (discount_type IN ('percentage', 'fixed_amount')),
  discount_value        NUMERIC(10, 2) NOT NULL CHECK (discount_value > 0),
  max_discount_amount   NUMERIC(10, 2), -- Had siling diskaun untuk jenis peratus
  min_spend             NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (min_spend >= 0),
  total_usage_limit     INTEGER, -- NULL = kuota tanpa had
  usage_limit_per_user  INTEGER NOT NULL DEFAULT 1 CHECK (usage_limit_per_user >= 1),
  times_used            INTEGER NOT NULL DEFAULT 0 CHECK (times_used >= 0),
  start_date            TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  end_date              TIMESTAMPTZ, -- NULL = tiada tarikh luput
  applicable_scope      TEXT NOT NULL DEFAULT 'all' CHECK (applicable_scope IN ('all', 'category', 'specific_products')),
  applicable_ids        JSONB DEFAULT '[]'::jsonb,
  customer_eligibility  TEXT NOT NULL DEFAULT 'all' CHECK (customer_eligibility IN ('all', 'new_customers', 'members_only')),
  is_active             BOOLEAN NOT NULL DEFAULT true,
  created_at            TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at            TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT uq_business_voucher_code UNIQUE (business_id, code)
);

-- 2. Jadual Rekod Penggunaan Baucar (voucher_usages)
CREATE TABLE IF NOT EXISTS public.voucher_usages (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  voucher_id      UUID NOT NULL REFERENCES public.vouchers(id) ON DELETE CASCADE,
  business_id     UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  user_id         UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  order_id        UUID REFERENCES public.orders(id) ON DELETE SET NULL,
  discount_amount NUMERIC(10, 2) NOT NULL CHECK (discount_amount >= 0),
  order_subtotal  NUMERIC(10, 2) NOT NULL CHECK (order_subtotal >= 0),
  customer_phone  TEXT,
  used_at         TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Index untuk carian pantas & prestasi tinggi
CREATE INDEX IF NOT EXISTS idx_vouchers_business_id ON public.vouchers(business_id);
CREATE INDEX IF NOT EXISTS idx_vouchers_code ON public.vouchers(code);
CREATE INDEX IF NOT EXISTS idx_vouchers_is_active ON public.vouchers(is_active);
CREATE INDEX IF NOT EXISTS idx_vouchers_dates ON public.vouchers(start_date, end_date);
CREATE INDEX IF NOT EXISTS idx_voucher_usages_voucher_id ON public.voucher_usages(voucher_id);
CREATE INDEX IF NOT EXISTS idx_voucher_usages_user_id ON public.voucher_usages(user_id);
CREATE INDEX IF NOT EXISTS idx_voucher_usages_business_id ON public.voucher_usages(business_id);

-- 3. Row Level Security (RLS)
ALTER TABLE public.vouchers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.voucher_usages ENABLE ROW LEVEL SECURITY;

-- Polisi SELECT Vouchers:
DROP POLICY IF EXISTS "Vouchers select policy" ON public.vouchers;
CREATE POLICY "Vouchers select policy"
  ON public.vouchers FOR SELECT
  USING (
    (is_active = true AND NOW() >= start_date AND (end_date IS NULL OR NOW() <= end_date))
    OR (
      auth.uid() IS NOT NULL AND (
        EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = vouchers.business_id AND b.owner_user_id = auth.uid()) OR
        EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = vouchers.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
        EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
      )
    )
  );

-- Polisi INSERT Vouchers:
DROP POLICY IF EXISTS "Vouchers insert policy" ON public.vouchers;
CREATE POLICY "Vouchers insert policy"
  ON public.vouchers FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = vouchers.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = vouchers.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- Polisi UPDATE Vouchers:
DROP POLICY IF EXISTS "Vouchers update policy" ON public.vouchers;
CREATE POLICY "Vouchers update policy"
  ON public.vouchers FOR UPDATE TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = vouchers.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = vouchers.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  )
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = vouchers.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = vouchers.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- Polisi DELETE Vouchers:
DROP POLICY IF EXISTS "Vouchers delete policy" ON public.vouchers;
CREATE POLICY "Vouchers delete policy"
  ON public.vouchers FOR DELETE TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = vouchers.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = vouchers.business_id AND tm.user_id = auth.uid() AND tm.role IN ('tenant_admin', 'manager') AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- Polisi Voucher Usages:
DROP POLICY IF EXISTS "Voucher usages select policy" ON public.voucher_usages;
CREATE POLICY "Voucher usages select policy"
  ON public.voucher_usages FOR SELECT
  USING (
    auth.uid() = user_id OR
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = voucher_usages.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = voucher_usages.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

DROP POLICY IF EXISTS "Voucher usages insert policy" ON public.voucher_usages;
CREATE POLICY "Voucher usages insert policy"
  ON public.voucher_usages FOR INSERT
  WITH CHECK (true);

-- 4. Hak Akses (Table Grants) - WAJIB untuk PostgREST Supabase
-- Menghalang ralat PostgrestException 42501 (permission denied for table vouchers)
GRANT SELECT, INSERT, UPDATE, DELETE ON public.vouchers TO authenticated;
GRANT SELECT ON public.vouchers TO anon;
GRANT ALL ON public.vouchers TO service_role;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.voucher_usages TO authenticated;
GRANT SELECT, INSERT ON public.voucher_usages TO anon;
GRANT ALL ON public.voucher_usages TO service_role;

GRANT SELECT ON public.businesses TO anon, authenticated;
GRANT SELECT ON public.team_members TO authenticated;
GRANT SELECT ON public.user_roles TO authenticated;

-- 5. Fungsi Validasi & Pengiraan Baucar Standard E-Commerce (RPC)
CREATE OR REPLACE FUNCTION public.validate_voucher_discount(
  p_business_id   UUID,
  p_code          TEXT,
  p_subtotal      NUMERIC,
  p_user_id       UUID DEFAULT NULL,
  p_customer_phone TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_voucher RECORD;
  v_user_uses INTEGER := 0;
  v_discount NUMERIC := 0;
  v_raw_discount NUMERIC := 0;
BEGIN
  -- Cari baucar berdasarkan business_id dan kod (case-insensitive)
  SELECT *
  INTO v_voucher
  FROM public.vouchers
  WHERE business_id = p_business_id
    AND UPPER(code) = UPPER(trim(p_code))
  LIMIT 1;

  IF v_voucher.id IS NULL THEN
    RETURN jsonb_build_object(
      'valid', false,
      'message', 'Kod baucar tidak sah atau tidak wujud.'
    );
  END IF;

  -- 1. Semakan Status Aktif
  IF NOT v_voucher.is_active THEN
    RETURN jsonb_build_object(
      'valid', false,
      'message', 'Baucar ini telah dinyahaktifkan.'
    );
  END IF;

  -- 2. Semakan Tarikh Mula
  IF NOW() < v_voucher.start_date THEN
    RETURN jsonb_build_object(
      'valid', false,
      'message', 'Baucar ini belum bermula lagi.'
    );
  END IF;

  -- 3. Semakan Tarikh Luput
  IF v_voucher.end_date IS NOT NULL AND NOW() > v_voucher.end_date THEN
    RETURN jsonb_build_object(
      'valid', false,
      'message', 'Baucar ini telah tamat tempoh.'
    );
  END IF;

  -- 4. Semakan Kuota Keseluruhan
  IF v_voucher.total_usage_limit IS NOT NULL AND v_voucher.times_used >= v_voucher.total_usage_limit THEN
    RETURN jsonb_build_object(
      'valid', false,
      'message', 'Semua kuota baucar ini telah habis ditebus.'
    );
  END IF;

  -- 5. Semakan Belanja Minimum
  IF p_subtotal < v_voucher.min_spend THEN
    RETURN jsonb_build_object(
      'valid', false,
      'message', format('Belanja minimum RM %s diperlukan untuk menebus baucar ini.', to_char(v_voucher.min_spend, 'FM999,990.00'))
    );
  END IF;

  -- 6. Semakan Had Guna Setiap Pelanggan
  IF p_user_id IS NOT NULL OR p_customer_phone IS NOT NULL THEN
    SELECT COUNT(*)
    INTO v_user_uses
    FROM public.voucher_usages
    WHERE voucher_id = v_voucher.id
      AND (
        (p_user_id IS NOT NULL AND user_id = p_user_id) OR
        (p_customer_phone IS NOT NULL AND customer_phone = p_customer_phone)
      );

    IF v_user_uses >= v_voucher.usage_limit_per_user THEN
      RETURN jsonb_build_object(
        'valid', false,
        'message', format('Anda telah mencapai had penebusan (%s kali) untuk baucar ini.', v_voucher.usage_limit_per_user)
      );
    END IF;
  END IF;

  -- 7. Pengiraan Diskaun E-Commerce
  IF v_voucher.discount_type = 'percentage' THEN
    v_raw_discount := (p_subtotal * (v_voucher.discount_value / 100.0));
    IF v_voucher.max_discount_amount IS NOT NULL AND v_voucher.max_discount_amount > 0 THEN
      v_discount := LEAST(v_raw_discount, v_voucher.max_discount_amount);
    ELSE
      v_discount := v_raw_discount;
    END IF;
  ELSIF v_voucher.discount_type = 'fixed_amount' THEN
    v_discount := LEAST(v_voucher.discount_value, p_subtotal);
  END IF;

  -- Pastikan diskaun tidak melebihi subtotal
  v_discount := LEAST(v_discount, p_subtotal);

  RETURN jsonb_build_object(
    'valid', true,
    'voucher_id', v_voucher.id,
    'code', v_voucher.code,
    'title', v_voucher.title,
    'discount_type', v_voucher.discount_type,
    'discount_value', v_voucher.discount_value,
    'max_discount_amount', v_voucher.max_discount_amount,
    'discount_amount', ROUND(v_discount, 2),
    'final_total', ROUND(p_subtotal - v_discount, 2),
    'message', format('Baucar %s berjaya ditebus! Jimat RM %s', v_voucher.code, to_char(v_discount, 'FM999,990.00'))
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.validate_voucher_discount(UUID, TEXT, NUMERIC, UUID, TEXT) TO anon, authenticated;
-- <<< END: Ngam_Business/create_vouchers_table.sql >>>



-- >>> START: Ngam_Business/update_vouchers_support_rewards.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM - EXTEND VOUCHERS TABLE FOR REWARDS & ADVANCED PROMOTIONS
-- =========================================================================================

-- 1. Buka kekangan CHECK discount_type untuk menyokong ganjaran percuma & promosi lanjutan
ALTER TABLE public.vouchers DROP CONSTRAINT IF EXISTS vouchers_discount_type_check;
ALTER TABLE public.vouchers ADD CONSTRAINT vouchers_discount_type_check 
  CHECK (discount_type IN ('percentage', 'fixed_amount', 'free_item', 'buy_x_get_y', 'points_multiplier', 'free_shipping'));

-- 2. Tambah lajur pilihan untuk nama item/servis ganjaran
ALTER TABLE public.vouchers ADD COLUMN IF NOT EXISTS reward_item_name TEXT;
ALTER TABLE public.vouchers ADD COLUMN IF NOT EXISTS reward_item_id UUID;
ALTER TABLE public.vouchers ADD COLUMN IF NOT EXISTS points_multiplier NUMERIC(5, 2) DEFAULT 1.0;

-- 3. Pastikan kebenaran PostgREST RLS sentiasa aktif
GRANT SELECT, INSERT, UPDATE, DELETE ON public.vouchers TO authenticated;
GRANT SELECT ON public.vouchers TO anon;
GRANT ALL ON public.vouchers TO service_role;

-- Makluman:
-- Sistem aplikasi Ngam Business telah dilengkapi mekanisma sandaran automatik (embedded tags [Reward: xxx] dalam description)
-- jadi baucar ganjaran tetap berfungsi 100% walaupun sebelum skrip SQL ini dijalankan di Supabase.
-- <<< END: Ngam_Business/update_vouchers_support_rewards.sql >>>



-- >>> START: Ngam_Business/fix_vouchers_permissions.sql <<<
-- =========================================================================================
-- FIX PERMISSION DENIED (42501) FOR VOUCHERS TABLE
-- Sila 'Run' skrip ini dalam Supabase Dashboard -> SQL Editor
-- =========================================================================================

-- 1. Berikan kebenaran CRUD pada jadual vouchers & voucher_usages
GRANT SELECT, INSERT, UPDATE, DELETE ON public.vouchers TO authenticated;
GRANT SELECT ON public.vouchers TO anon;
GRANT ALL ON public.vouchers TO service_role;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.voucher_usages TO authenticated;
GRANT SELECT, INSERT ON public.voucher_usages TO anon;
GRANT ALL ON public.voucher_usages TO service_role;

-- 2. Pastikan subquery RLS untuk perniagaan & staf dapat dibaca
GRANT SELECT ON public.businesses TO anon, authenticated;
GRANT SELECT ON public.team_members TO authenticated;
GRANT SELECT ON public.user_roles TO authenticated;

-- 3. Kebenaran pelaksanaan fungsi RPC validate_voucher_discount
GRANT EXECUTE ON FUNCTION public.validate_voucher_discount(UUID, TEXT, NUMERIC, UUID, TEXT) TO anon, authenticated;
-- <<< END: Ngam_Business/fix_vouchers_permissions.sql >>>



-- >>> START: Ngam_Business/fix_orders_kds_status.sql <<<
-- =============================================================================
-- FIX: Kemas kini check constraint pada orders.status untuk menyokong KDS
-- Supabase Dashboard -> SQL Editor -> Run
-- =============================================================================

-- 1. Gugurkan kekangan semakan status lama jika ada
ALTER TABLE public.orders 
  DROP CONSTRAINT IF EXISTS orders_status_check;

-- 2. Tambah kekangan baharu yang merangkumi status KDS & Pesanan Lengkap
ALTER TABLE public.orders 
  ADD CONSTRAINT orders_status_check 
  CHECK (status IN ('pending', 'preparing', 'cooking', 'ready', 'completed', 'cancelled'));

-- 3. Cipta indeks carian laju untuk status pesanan
CREATE INDEX IF NOT EXISTS idx_orders_status ON public.orders(status);
CREATE INDEX IF NOT EXISTS idx_orders_business_status ON public.orders(business_id, status);
-- <<< END: Ngam_Business/fix_orders_kds_status.sql >>>



-- >>> START: Ngam/fix_rls_policies.sql <<<
-- =========================================================================================
-- FAIL INI TELAH DIKEMASKINI DENGAN TAHAP KESELAMATAN KUKUH (HARDENED RLS)
-- Sila rujuk skrip penuh sistem di: C:\Project\supabase_rls_hardening.sql
-- =========================================================================================

-- Buang polisi lama yang tidak selamat (WITH CHECK true / USING true)
DO $$ BEGIN
  DROP POLICY IF EXISTS "Business owners can insert their products" ON public.business_products;
  DROP POLICY IF EXISTS "Business owners can update their products" ON public.business_products;
  DROP POLICY IF EXISTS "Business owners can delete their products" ON public.business_products;
  DROP POLICY IF EXISTS "Public can view active products" ON public.business_products;
  DROP POLICY IF EXISTS "Owners manage products" ON public.business_products;
  DROP POLICY IF EXISTS "Products select policy" ON public.business_products;
  DROP POLICY IF EXISTS "Products insert policy" ON public.business_products;
  DROP POLICY IF EXISTS "Products update policy" ON public.business_products;
  DROP POLICY IF EXISTS "Products delete policy" ON public.business_products;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

-- 1. Pelanggan boleh lihat produk aktif; Pemilik/staf boleh lihat semua produk kedai mereka
DROP POLICY IF EXISTS "Products select policy" ON public.business_products;
CREATE POLICY "Products select policy"
  ON public.business_products FOR SELECT
  USING (
    is_active = true OR 
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_products.shop_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = business_products.shop_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 2. HANYA Pemilik Kedai atau Pengurus/Super Admin boleh cipta produk
DROP POLICY IF EXISTS "Products insert policy" ON public.business_products;
CREATE POLICY "Products insert policy"
  ON public.business_products FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_products.shop_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = business_products.shop_id AND tm.user_id = auth.uid() AND tm.role IN ('tenant_admin', 'manager') AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 3. HANYA Pemilik Kedai atau Pengurus/Super Admin boleh kemaskini produk kedai mereka sendiri
DROP POLICY IF EXISTS "Products update policy" ON public.business_products;
CREATE POLICY "Products update policy"
  ON public.business_products FOR UPDATE TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_products.shop_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = business_products.shop_id AND tm.user_id = auth.uid() AND tm.role IN ('tenant_admin', 'manager') AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  )
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_products.shop_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = business_products.shop_id AND tm.user_id = auth.uid() AND tm.role IN ('tenant_admin', 'manager') AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 4. HANYA Pemilik Kedai atau Pengurus/Super Admin boleh padam produk kedai mereka sendiri
DROP POLICY IF EXISTS "Products delete policy" ON public.business_products;
CREATE POLICY "Products delete policy"
  ON public.business_products FOR DELETE TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_products.shop_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = business_products.shop_id AND tm.user_id = auth.uid() AND tm.role IN ('tenant_admin', 'manager') AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );
-- <<< END: Ngam/fix_rls_policies.sql >>>



-- >>> START: Ngam/supabase/migrations/20261030_customer_booking_hardening.sql <<<
-- =============================================================================
-- Ngam — Customer booking hardening (soft launch)           2026-10-30
-- Run in: Supabase Dashboard → SQL Editor.
--
-- ORDER OF OPERATIONS
--   STEP 1  (safe — run NOW, before/with the new app release)
--   STEP 2  (run AFTER the new customer app/PWA is live — it removes the public
--            read access to the bookings table, so old app versions would stop
--            seeing booked slots)
--   STEP 3  (optional — hard guarantee against double-booking at DB level)
-- =============================================================================


-- ───────────────────────── STEP 1 ─────────────────────────

-- 1a. A customer must be able to promote their own slot hold → 'pending'.
--     (The old WITH CHECK allowed ONLY status='cancelled', so confirming a
--      booking was silently rejected and rows stayed in 'holding'.)
DROP POLICY IF EXISTS "Users can update own booking" ON public.bookings;
CREATE POLICY "Users can update own booking"
  ON public.bookings FOR UPDATE TO authenticated
  USING (
    (customer_id = auth.uid() OR (booking_metadata->>'customer_auth_id') = auth.uid()::text)
    AND status IN ('holding', 'pending')
  )
  WITH CHECK (
    (customer_id = auth.uid() OR (booking_metadata->>'customer_auth_id') = auth.uid()::text)
    AND status IN ('holding', 'pending', 'cancelled')
  );

-- 1b. A customer may delete their own *unconfirmed hold* (releases the slot).
DROP POLICY IF EXISTS "Users can delete own holds" ON public.bookings;
CREATE POLICY "Users can delete own holds"
  ON public.bookings FOR DELETE TO authenticated
  USING (
    status = 'holding'
    AND (customer_id = auth.uid() OR (booking_metadata->>'customer_auth_id') = auth.uid()::text)
  );

-- 1c. Privacy-safe slot availability (NO names / phones / notes are exposed).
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
      'provider_name', b.booking_metadata->>'provider_name',
      'staff_id',      b.booking_metadata->>'staff_id'
    )
  FROM public.bookings b
  WHERE b.business_id = p_business_id
    AND b.booking_date >= CURRENT_DATE
    AND b.status NOT IN ('cancelled', 'rejected', 'declined', 'no_show')
    AND NOT (b.status = 'holding' AND b.created_at < now() - interval '10 minutes');
$$;

REVOKE ALL ON FUNCTION public.get_booked_slots(uuid) FROM public;
GRANT EXECUTE ON FUNCTION public.get_booked_slots(uuid) TO anon, authenticated;

-- 1d. Housekeeping: abandoned holds older than 1 day (run occasionally / via cron).
-- DELETE FROM public.bookings WHERE status = 'holding' AND created_at < now() - interval '1 day';


-- ───────────────────────── STEP 2 ─────────────────────────
-- Run only after the new customer app is deployed.
-- Today ANY visitor (even logged-out) can read EVERY booking incl. customer
-- names + phone numbers (booking_metadata). This closes that PDPA exposure.
--
-- (Merchant app is unaffected: it uses the "Business manage bookings" policy.)
-- If you have a separate admin app that reads bookings with a normal login
-- (not service-role), add a super-admin SELECT policy for it before running.

-- DROP POLICY IF EXISTS "Public can view bookings for slot check" ON public.bookings;
-- DROP POLICY IF EXISTS "Customers read own bookings" ON public.bookings;
-- CREATE POLICY "Customers read own bookings"
--   ON public.bookings FOR SELECT TO authenticated
--   USING (
--     customer_id = auth.uid()
--     OR (booking_metadata->>'customer_auth_id') = auth.uid()::text
--   );


-- ───────────────────────── STEP 3 (optional) ─────────────────────────
-- Hard double-booking guard: one active booking per business + date + time +
-- staff (NULL staff = "any staff"). First check for existing duplicates:
--
--   SELECT business_id, booking_date, booking_time, staff_id, count(*)
--   FROM public.bookings
--   WHERE status NOT IN ('cancelled','rejected','declined','no_show','completed')
--   GROUP BY 1,2,3,4 HAVING count(*) > 1;
--
-- If that returns no rows:
--
-- CREATE UNIQUE INDEX IF NOT EXISTS uq_bookings_active_slot
--   ON public.bookings (
--     business_id, booking_date, booking_time,
--     COALESCE(staff_id, '00000000-0000-0000-0000-000000000000'::uuid)
--   )
--   WHERE status IN ('holding', 'pending', 'confirmed', 'in_progress', 'preparing', 'ready');
--
-- NOTE: this also blocks a merchant from manually adding two walk-ins in the same
-- slot for the same staff. Skip this step if your businesses allow parallel
-- bookings (e.g. restaurants with many tables).
-- <<< END: Ngam/supabase/migrations/20261030_customer_booking_hardening.sql >>>



-- >>> START: Ngam/supabase/migrations/20261102_financial_security_and_payment_guard.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM: FINANCIAL SECURITY, RLS HARDENING & ATOMIC VOUCHER/STOCK RPC (2026-11-02)
-- Run in: Supabase Dashboard -> SQL Editor
-- =========================================================================================

-- 1. Pastikan jadual orders mempunyai semua kolum kewangan & audit yang diperlukan
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS payment_status TEXT DEFAULT 'unpaid',
  ADD COLUMN IF NOT EXISTS payment_method TEXT DEFAULT 'cash',
  ADD COLUMN IF NOT EXISTS payment_splits JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS payment_ref TEXT,
  ADD COLUMN IF NOT EXISTS paid_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT now();

-- 2. Pastikan jadual bookings mempunyai kolum total_price untuk kiraan hasil tepat
ALTER TABLE public.bookings
  ADD COLUMN IF NOT EXISTS total_price NUMERIC(12, 2) DEFAULT 0.00;

-- 3. Kekangan (Constraint) keselamatan nilai kewangan supaya tiada pesanan/baucar bernilai negatif
DO $$
BEGIN
  ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS orders_total_non_negative;
  ALTER TABLE public.orders
    ADD CONSTRAINT orders_total_non_negative CHECK (total >= 0);
EXCEPTION WHEN OTHERS THEN NULL;
END $$;

DO $$
BEGIN
  ALTER TABLE public.vouchers DROP CONSTRAINT IF EXISTS vouchers_discount_non_negative;
  ALTER TABLE public.vouchers
    ADD CONSTRAINT vouchers_discount_non_negative CHECK (discount_value >= 0 AND min_spend >= 0);
EXCEPTION WHEN OTHERS THEN NULL;
END $$;

-- =========================================================================================
-- 4. ATOMIC SERVER-SIDE VOUCHER VALIDATION RPC (validate_voucher_discount)
--    Menyemak kesahan baucar, tarikh mula/luput, belanja minimum, kuota keseluruhan,
--    dan had penebusan setiap pengguna secara atomik di peringkat pangkalan data.
-- =========================================================================================
CREATE OR REPLACE FUNCTION public.validate_voucher_discount(
  p_business_id UUID,
  p_code TEXT,
  p_subtotal NUMERIC,
  p_user_id UUID DEFAULT NULL,
  p_customer_phone TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row RECORD;
  v_user_uses INT := 0;
  v_discount NUMERIC := 0;
  v_final NUMERIC := 0;
BEGIN
  IF p_subtotal IS NULL OR p_subtotal <= 0 THEN
    RETURN jsonb_build_object('valid', false, 'message', 'Jumlah pesanan tidak sah.');
  END IF;

  SELECT *
  INTO v_row
  FROM public.vouchers
  WHERE UPPER(TRIM(code)) = UPPER(TRIM(p_code))
    AND (business_id = p_business_id OR business_id IS NULL)
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('valid', false, 'message', 'Kod baucar tidak wujud atau tidak sah untuk kedai ini.');
  END IF;

  IF v_row.is_active IS DISTINCT FROM true THEN
    RETURN jsonb_build_object('valid', false, 'message', 'Baucar ini telah dinyahaktifkan.');
  END IF;

  IF v_row.start_date IS NOT NULL AND v_row.start_date > now() THEN
    RETURN jsonb_build_object('valid', false, 'message', 'Tempoh promosi baucar ini belum bermula.');
  END IF;

  IF v_row.end_date IS NOT NULL AND v_row.end_date < now() THEN
    RETURN jsonb_build_object('valid', false, 'message', 'Baucar ini telah tamat tempoh.');
  END IF;

  IF v_row.total_usage_limit IS NOT NULL AND v_row.total_usage_limit > 0
     AND COALESCE(v_row.times_used, 0) >= v_row.total_usage_limit THEN
    RETURN jsonb_build_object('valid', false, 'message', 'Kuota penebusan baucar ini telah habis.');
  END IF;

  IF p_subtotal < COALESCE(v_row.min_spend, 0) THEN
    RETURN jsonb_build_object(
      'valid', false,
      'message', 'Belanja minimum RM ' || TO_CHAR(v_row.min_spend, 'FM999990.00') || ' diperlukan.'
    );
  END IF;

  -- Semak had penebusan per pelanggan (berdasarkan user_id atau customer_phone)
  IF COALESCE(v_row.usage_limit_per_user, 0) > 0 AND (p_user_id IS NOT NULL OR (p_customer_phone IS NOT NULL AND LENGTH(TRIM(p_customer_phone)) > 0)) THEN
    SELECT COUNT(*)
    INTO v_user_uses
    FROM public.voucher_usages vu
    WHERE vu.voucher_id = v_row.id
      AND (
        (p_user_id IS NOT NULL AND vu.user_id = p_user_id)
        OR (p_customer_phone IS NOT NULL AND LENGTH(TRIM(p_customer_phone)) > 0 AND vu.customer_phone = TRIM(p_customer_phone))
      );

    IF v_user_uses >= v_row.usage_limit_per_user THEN
      RETURN jsonb_build_object('valid', false, 'message', 'Anda telah mencapai had penebusan untuk baucar ini.');
    END IF;
  END IF;

  -- Kira nilai diskaun
  IF LOWER(COALESCE(v_row.discount_type, 'fixed')) = 'percentage' THEN
    v_discount := ROUND((p_subtotal * COALESCE(v_row.discount_value, 0) / 100.0)::numeric, 2);
    IF v_row.max_discount_amount IS NOT NULL AND v_row.max_discount_amount > 0 AND v_discount > v_row.max_discount_amount THEN
      v_discount := v_row.max_discount_amount;
    END IF;
  ELSIF LOWER(COALESCE(v_row.discount_type, '')) = 'free_item' THEN
    v_discount := 0;
  ELSE
    v_discount := COALESCE(v_row.discount_value, 0);
  END IF;

  IF v_discount > p_subtotal THEN
    v_discount := p_subtotal;
  END IF;

  v_final := GREATEST(0, p_subtotal - v_discount);

  RETURN jsonb_build_object(
    'valid', true,
    'voucher_id', v_row.id,
    'code', v_row.code,
    'title', v_row.title,
    'discount_type', v_row.discount_type,
    'discount_amount', v_discount,
    'final_total', v_final,
    'is_free_item', LOWER(COALESCE(v_row.discount_type, '')) = 'free_item',
    'message', 'Baucar ' || v_row.code || ' sah digunakan!'
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.validate_voucher_discount(UUID, TEXT, NUMERIC, UUID, TEXT) TO anon, authenticated;

-- =========================================================================================
-- 5. TRIGGER PERLINDUNGAN INTEGRITI KEWANGAN ORDERS (prevent_illegal_order_mutation)
--    Menghalang pelanggan biasa (bukan pemilik perniagaan & bukan service_role) daripada:
--      a) Mengubah jumlah `total` atau `business_id` selepas pesanan dibuat
--      b) Membatalkan pesanan yang sudah berstatus 'preparing', 'ready', atau 'completed'
-- =========================================================================================
CREATE OR REPLACE FUNCTION public.guard_order_financial_integrity()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_is_merchant BOOLEAN := false;
BEGIN
  -- Benarkan service_role (Edge Functions / Webhook Bank) melakukan sebarang kemas kini sah
  IF current_setting('request.jwt.claim.role', true) = 'service_role' THEN
    RETURN NEW;
  END IF;

  -- Semak sama ada pengguna semasa ialah pemilik perniagaan bagi pesanan ini
  SELECT EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = OLD.business_id
      AND (b.owner_id = auth.uid() OR b.id = auth.uid())
  ) INTO v_is_merchant;

  -- Jika BUKAN peniaga (iaitu pelanggan biasa):
  IF NOT v_is_merchant THEN
    -- 1. Pelanggan tidak boleh mengubah nilai total atau business_id pesanan
    IF NEW.total IS DISTINCT FROM OLD.total OR NEW.business_id IS DISTINCT FROM OLD.business_id THEN
      RAISE EXCEPTION 'Tidak dibenarkan mengubah jumlah harga pesanan selepas dihantar.';
    END IF;

    -- 2. Pelanggan hanya boleh membatalkan pesanan ketika status masih 'pending'
    IF NEW.status = 'cancelled' AND OLD.status NOT IN ('pending', 'holding') THEN
      RAISE EXCEPTION 'Pesanan sedang disediakan oleh kedai dan tidak boleh dibatalkan sendiri.';
    END IF;
  END IF;

  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_order_financial_integrity ON public.orders;
CREATE TRIGGER trg_guard_order_financial_integrity
  BEFORE UPDATE ON public.orders
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_order_financial_integrity();

-- =========================================================================================
-- 6. SECURE WALLET TOP-UP & WITHDRAWAL HARDENING
--    Menghalang pengguna daripada memanggil top_up_wallet atau withdraw_wallet untuk
--    user_id orang lain atau memasukkan nilai negatif.
-- =========================================================================================
CREATE OR REPLACE FUNCTION public.top_up_wallet(
  p_user_id UUID,
  p_amount DECIMAL
) RETURNS json AS $$
DECLARE
  new_balance DECIMAL;
BEGIN
  IF p_amount IS NULL OR p_amount <= 0 THEN
    RAISE EXCEPTION 'Amaun tambah nilai mestilah lebih besar daripada RM 0.00';
  END IF;

  IF current_setting('request.jwt.claim.role', true) <> 'service_role' AND auth.uid() IS DISTINCT FROM p_user_id THEN
    RAISE EXCEPTION 'Akses ditolak: Tidak dibenarkan mengubah dompet pengguna lain.';
  END IF;

  UPDATE public.users
  SET user_balance = COALESCE(user_balance, 0) + p_amount
  WHERE id = p_user_id
  RETURNING user_balance INTO new_balance;

  INSERT INTO public.transactions (user_id, type, amount)
  VALUES (p_user_id, 'topup', p_amount);

  RETURN json_build_object('success', true, 'new_balance', new_balance);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

CREATE OR REPLACE FUNCTION public.withdraw_wallet(
  p_user_id UUID,
  p_amount DECIMAL
) RETURNS json AS $$
DECLARE
  current_balance DECIMAL;
  new_balance DECIMAL;
BEGIN
  IF p_amount IS NULL OR p_amount <= 0 THEN
    RAISE EXCEPTION 'Amaun pengeluaran mestilah lebih besar daripada RM 0.00';
  END IF;

  IF current_setting('request.jwt.claim.role', true) <> 'service_role' AND auth.uid() IS DISTINCT FROM p_user_id THEN
    RAISE EXCEPTION 'Akses ditolak: Tidak dibenarkan mengeluarkan dana daripada dompet pengguna lain.';
  END IF;

  SELECT COALESCE(user_balance, 0) INTO current_balance FROM public.users WHERE id = p_user_id FOR UPDATE;

  IF current_balance < p_amount THEN
    RAISE EXCEPTION 'Baki tidak mencukupi. Baki semasa: RM%, diperlukan: RM%.', current_balance, p_amount;
  END IF;

  UPDATE public.users
  SET user_balance = current_balance - p_amount
  WHERE id = p_user_id
  RETURNING user_balance INTO new_balance;

  INSERT INTO public.transactions (user_id, type, amount)
  VALUES (p_user_id, 'withdrawal', -p_amount);

  RETURN json_build_object('success', true, 'new_balance', new_balance);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261102_financial_security_and_payment_guard.sql >>>

