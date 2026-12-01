-- ==============================================================================
-- FEED & MUSIC: CREATE FEED MUSIC LIBRARY, SAVED SOUNDS & POST MUSIC COLUMNS
-- Tarikh : 2026-12-01
-- Fail   : 20261201_feed_music_library.sql
-- ==============================================================================
-- Membina jadual pustaka muzik bebas royalti untuk Ngam Feed:
--  1. `public.feed_music_tracks` — katalog lagu latar (MP3/M4A di Cloudflare R2)
--     yang diuruskan oleh admin dan boleh dipilih oleh peniaga/pengguna.
--  2. `public.saved_feed_music`  — senarai muzik/bunyi asal yang disimpan pengguna.
--  3. Lajur muzik pilihan pada `public.feed_posts` supaya setiap post boleh
--     memautkan lagu pustaka atau bunyi asal.
-- ==============================================================================

-- 1. Feed Music Tracks (Royalty-free / R2 catalog)
CREATE TABLE IF NOT EXISTS public.feed_music_tracks (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  title            TEXT NOT NULL,
  artist           TEXT NOT NULL DEFAULT 'Ngam Audio',
  audio_url        TEXT NOT NULL,
  cover_url        TEXT,
  duration_seconds INTEGER NOT NULL DEFAULT 30,
  mood             TEXT NOT NULL DEFAULT 'trending',
  is_active        BOOLEAN NOT NULL DEFAULT true,
  use_count        INTEGER NOT NULL DEFAULT 0,
  created_by       UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_feed_music_tracks_active_uses
  ON public.feed_music_tracks (is_active, use_count DESC, created_at DESC);

ALTER TABLE public.feed_music_tracks ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Public can view active feed music tracks" ON public.feed_music_tracks;
CREATE POLICY "Public can view active feed music tracks"
  ON public.feed_music_tracks FOR SELECT
  USING (is_active = true OR auth.role() = 'authenticated');

DROP POLICY IF EXISTS "Admins can manage feed music tracks" ON public.feed_music_tracks;
CREATE POLICY "Admins can manage feed music tracks"
  ON public.feed_music_tracks FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.id = auth.uid()
        AND LOWER(COALESCE(u.role, '')) IN ('admin', 'super_admin', 'superadmin')
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.id = auth.uid()
        AND LOWER(COALESCE(u.role, '')) IN ('admin', 'super_admin', 'superadmin')
    )
  );

-- 2. Saved Feed Music (per-user bookmarks for library tracks & original sounds)
CREATE TABLE IF NOT EXISTS public.saved_feed_music (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  track_id    TEXT NOT NULL,
  track_title TEXT NOT NULL,
  track_artist TEXT NOT NULL DEFAULT 'Ngam Audio',
  audio_url   TEXT,
  cover_url   TEXT,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  UNIQUE (user_id, track_id)
);

CREATE INDEX IF NOT EXISTS idx_saved_feed_music_user
  ON public.saved_feed_music (user_id, created_at DESC);

ALTER TABLE public.saved_feed_music ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users manage own saved feed music" ON public.saved_feed_music;
CREATE POLICY "Users manage own saved feed music"
  ON public.saved_feed_music FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- 3. Optional music metadata columns on feed_posts
ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS music_track_id UUID REFERENCES public.feed_music_tracks(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS music_title    TEXT,
  ADD COLUMN IF NOT EXISTS music_artist   TEXT,
  ADD COLUMN IF NOT EXISTS music_audio_url TEXT;

CREATE INDEX IF NOT EXISTS idx_feed_posts_music_track_id
  ON public.feed_posts (music_track_id)
  WHERE music_track_id IS NOT NULL;

-- 4. Table privileges for anon & authenticated (RLS enforces row-level access)
GRANT SELECT ON public.feed_music_tracks TO anon, authenticated;
GRANT INSERT, UPDATE, DELETE ON public.feed_music_tracks TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.saved_feed_music TO authenticated;
