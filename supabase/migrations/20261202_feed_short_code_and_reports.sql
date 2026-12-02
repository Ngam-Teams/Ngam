-- ==============================================================================
-- FEED & MUSIC: TIKTOK-STYLE SHORT VIDEO LINKS, MUSIC TRIM & POST REPORTS
-- Tarikh : 2026-12-02
-- Fail   : 20261202_feed_short_code_and_reports.sql
-- ==============================================================================
-- 1. Menambah kod pendek unik (`short_code`, cth: 7kP9mX2a) pada `feed_posts`
--    supaya pautan kongsi menjadi pendek & kemas seperti TikTok:
--    https://ngam.dev/v/7kP9mX2a (bukan UUID 36 aksara).
-- 2. Menjana automatik `short_code` untuk semua siaran baharu & sedia ada.
-- 3. Menambah lajur sokongan trim muzik & bisu audio asal video.
-- 4. Membina jadual `feed_post_reports` supaya butang Laporkan berfungsi penuh.
-- ==============================================================================

-- 1. Short code + music clip columns on feed_posts
ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS short_code             TEXT,
  ADD COLUMN IF NOT EXISTS music_start_seconds    INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS music_duration_seconds INTEGER,
  ADD COLUMN IF NOT EXISTS music_mute_original    BOOLEAN NOT NULL DEFAULT false;

ALTER TABLE public.feed_music_tracks
  ADD COLUMN IF NOT EXISTS clip_start_seconds INTEGER NOT NULL DEFAULT 0;

-- 2. Helper function to generate clean 8-char alphanumeric TikTok-like short codes
--    (omits confusing characters: 0, O, I, l)
CREATE OR REPLACE FUNCTION public.generate_feed_short_code(p_len INTEGER DEFAULT 8)
RETURNS TEXT
LANGUAGE plpgsql
VOLATILE
AS $$
DECLARE
  v_chars CONSTANT TEXT := '23456789abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ';
  v_code  TEXT := '';
  v_idx   INTEGER;
  v_tries INTEGER := 0;
BEGIN
  LOOP
    v_code := '';
    FOR i IN 1..p_len LOOP
      v_idx := 1 + floor(random() * length(v_chars))::int;
      v_code := v_code || substr(v_chars, v_idx, 1);
    END LOOP;

    IF NOT EXISTS (SELECT 1 FROM public.feed_posts WHERE short_code = v_code) THEN
      RETURN v_code;
    END IF;

    v_tries := v_tries + 1;
    IF v_tries > 20 THEN
      p_len := p_len + 1;
    END IF;
  END LOOP;
END;
$$;

-- Trigger to auto-assign short_code on INSERT if empty
CREATE OR REPLACE FUNCTION public.set_feed_post_short_code()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.short_code IS NULL OR btrim(NEW.short_code) = '' THEN
    NEW.short_code := public.generate_feed_short_code(8);
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_feed_posts_short_code ON public.feed_posts;
CREATE TRIGGER trg_feed_posts_short_code
  BEFORE INSERT ON public.feed_posts
  FOR EACH ROW
  EXECUTE FUNCTION public.set_feed_post_short_code();

-- Backfill short_code for all existing feed_posts
UPDATE public.feed_posts
SET short_code = public.generate_feed_short_code(8)
WHERE short_code IS NULL OR btrim(short_code) = '';

CREATE UNIQUE INDEX IF NOT EXISTS uq_feed_posts_short_code
  ON public.feed_posts (short_code)
  WHERE short_code IS NOT NULL;

-- 3. Feed Post Reports table (real persistence for Share Sheet -> Report)
CREATE TABLE IF NOT EXISTS public.feed_post_reports (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id     UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  reporter_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  reason      TEXT NOT NULL,
  details     TEXT,
  status      TEXT NOT NULL DEFAULT 'open',
  created_at  TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_feed_post_reports_post ON public.feed_post_reports (post_id, created_at DESC);

ALTER TABLE public.feed_post_reports ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Anyone authenticated or anon can submit feed report" ON public.feed_post_reports;
CREATE POLICY "Anyone authenticated or anon can submit feed report"
  ON public.feed_post_reports FOR INSERT TO anon, authenticated
  WITH CHECK (true);

DROP POLICY IF EXISTS "Admins can view and manage feed reports" ON public.feed_post_reports;
CREATE POLICY "Admins can view and manage feed reports"
  ON public.feed_post_reports FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.id = auth.uid()
        AND LOWER(COALESCE(u.role, '')) IN ('admin', 'super_admin', 'superadmin')
    )
  );

GRANT INSERT ON public.feed_post_reports TO anon, authenticated;
GRANT SELECT, UPDATE, DELETE ON public.feed_post_reports TO authenticated;
