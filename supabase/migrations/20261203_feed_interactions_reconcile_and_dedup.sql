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
