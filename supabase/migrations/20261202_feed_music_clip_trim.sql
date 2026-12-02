-- ==============================================================================
-- FEED & MUSIC: ADD CLIP START & DURATION TRIM COLUMNS FOR FEED MUSIC
-- Tarikh : 2026-12-02
-- Fail   : 20261202_feed_music_clip_trim.sql
-- ==============================================================================
-- Membolehkan admin & peniaga memilih bahagian lagu (start second + duration)
-- supaya lagu sama boleh digunakan pada bahagian & tempoh berbeza seperti TikTok.
-- ==============================================================================

ALTER TABLE public.feed_music_tracks
  ADD COLUMN IF NOT EXISTS clip_start_seconds INTEGER NOT NULL DEFAULT 0;

ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS music_start_seconds    INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS music_duration_seconds INTEGER;
