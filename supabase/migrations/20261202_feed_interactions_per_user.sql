-- ==============================================================================
-- FEED & MUSIC: PER-USER DEDUPLICATED LIKES, SAVES & SHARES FOR FEED POSTS
-- Tarikh : 2026-12-02
-- Fail   : 20261202_feed_interactions_per_user.sql
-- ==============================================================================
-- Membaiki pepijat kiraan Like, Simpan & Kongsi yang berganda apabila akaun sama
-- dibuka di peranti berbeza (telefon + laptop):
--  1. Tambah lajur `saves_count` pada `public.feed_posts`.
--  2. Bina jadual `feed_post_likes` & `feed_post_saves` dengan kekangan
--     PRIMARY KEY (post_id, user_id) supaya 1 akaun = maksimum 1 like & 1 simpan
--     merentas semua peranti.
--  3. Kemas kini RPC `toggle_feed_post_like`, tambah `toggle_feed_post_save` dan
--     `increment_feed_post_shares` untuk simpan & segerak kiraan tepat di server.
-- ==============================================================================

-- 1. Pastikan lajur saves_count & shares_count wujud pada feed_posts
ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS saves_count INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS shares_count INTEGER NOT NULL DEFAULT 0;

-- 2. Jadual per-user likes
CREATE TABLE IF NOT EXISTS public.feed_post_likes (
  post_id    UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  PRIMARY KEY (post_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_feed_post_likes_user ON public.feed_post_likes (user_id);

ALTER TABLE public.feed_post_likes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users manage own feed post likes" ON public.feed_post_likes;
CREATE POLICY "Users manage own feed post likes"
  ON public.feed_post_likes FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- 3. Jadual per-user saves
CREATE TABLE IF NOT EXISTS public.feed_post_saves (
  post_id    UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  PRIMARY KEY (post_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_feed_post_saves_user ON public.feed_post_saves (user_id);

ALTER TABLE public.feed_post_saves ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users manage own feed post saves" ON public.feed_post_saves;
CREATE POLICY "Users manage own feed post saves"
  ON public.feed_post_saves FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

GRANT SELECT, INSERT, DELETE ON public.feed_post_likes TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.feed_post_saves TO authenticated;

-- 4. RPC: Deduplicated per-user Like toggle
DROP FUNCTION IF EXISTS public.toggle_feed_post_like(uuid, boolean);
CREATE OR REPLACE FUNCTION public.toggle_feed_post_like(
  p_post_id   UUID,
  p_increment BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid   UUID := auth.uid();
  v_count INTEGER;
BEGIN
  IF v_uid IS NOT NULL THEN
    IF p_increment THEN
      INSERT INTO public.feed_post_likes (post_id, user_id)
      VALUES (p_post_id, v_uid)
      ON CONFLICT (post_id, user_id) DO NOTHING;
    ELSE
      DELETE FROM public.feed_post_likes
      WHERE post_id = p_post_id AND user_id = v_uid;
    END IF;

    SELECT COUNT(*)::int INTO v_count
    FROM public.feed_post_likes
    WHERE post_id = p_post_id;

    UPDATE public.feed_posts
    SET likes_count = v_count
    WHERE id = p_post_id;

    RETURN jsonb_build_object('liked', p_increment, 'likes_count', v_count);
  ELSE
    UPDATE public.feed_posts
    SET likes_count = GREATEST(0, COALESCE(likes_count, 0) + CASE WHEN p_increment THEN 1 ELSE -1 END)
    WHERE id = p_post_id
    RETURNING likes_count INTO v_count;

    RETURN jsonb_build_object('liked', p_increment, 'likes_count', COALESCE(v_count, 0));
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.toggle_feed_post_like(uuid, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.toggle_feed_post_like(uuid, boolean) TO anon, authenticated;

-- 5. RPC: Deduplicated per-user Save toggle
DROP FUNCTION IF EXISTS public.toggle_feed_post_save(uuid, boolean);
CREATE OR REPLACE FUNCTION public.toggle_feed_post_save(
  p_post_id UUID,
  p_save    BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid   UUID := auth.uid();
  v_count INTEGER;
BEGIN
  IF v_uid IS NOT NULL THEN
    IF p_save THEN
      INSERT INTO public.feed_post_saves (post_id, user_id)
      VALUES (p_post_id, v_uid)
      ON CONFLICT (post_id, user_id) DO NOTHING;
    ELSE
      DELETE FROM public.feed_post_saves
      WHERE post_id = p_post_id AND user_id = v_uid;
    END IF;

    SELECT COUNT(*)::int INTO v_count
    FROM public.feed_post_saves
    WHERE post_id = p_post_id;

    UPDATE public.feed_posts
    SET saves_count = v_count
    WHERE id = p_post_id;

    RETURN jsonb_build_object('saved', p_save, 'saves_count', v_count);
  ELSE
    UPDATE public.feed_posts
    SET saves_count = GREATEST(0, COALESCE(saves_count, 0) + CASE WHEN p_save THEN 1 ELSE -1 END)
    WHERE id = p_post_id
    RETURNING saves_count INTO v_count;

    RETURN jsonb_build_object('saved', p_save, 'saves_count', COALESCE(v_count, 0));
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.toggle_feed_post_save(uuid, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.toggle_feed_post_save(uuid, boolean) TO anon, authenticated;

-- 6. RPC: Persist Share count increment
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
  v_count INTEGER;
BEGIN
  UPDATE public.feed_posts
  SET shares_count = COALESCE(shares_count, 0) + 1
  WHERE id = p_post_id
  RETURNING shares_count INTO v_count;

  RETURN COALESCE(v_count, 0);
END;
$$;

REVOKE ALL ON FUNCTION public.increment_feed_post_shares(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.increment_feed_post_shares(uuid) TO anon, authenticated;
