-- ==============================================================================
-- USER & AUTH: USER PERSONALIZATION PROFILES TABLE & RLS SYNC
-- Tarikh : 2026-12-02
-- Fail   : 20261202_user_personalization_profiles.sql
-- ==============================================================================

-- 1. Jadual profil minat pengguna untuk sync susunan Home merentas peranti
CREATE TABLE IF NOT EXISTS public.user_personalization_profiles (
  user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  category_scores JSONB NOT NULL DEFAULT '{}'::jsonb,
  shop_scores JSONB NOT NULL DEFAULT '{}'::jsonb,
  item_type_scores JSONB NOT NULL DEFAULT '{}'::jsonb,
  recent_products JSONB NOT NULL DEFAULT '{}'::jsonb,
  last_decay_ms BIGINT NOT NULL DEFAULT 0,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 2. GRANT asas untuk role authenticated (elak ralat 42501 permission denied)
GRANT USAGE ON SCHEMA public TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.user_personalization_profiles TO authenticated;

-- 3. Aktifkan RLS & polisi ketat (pengguna hanya boleh baca/ubah profil sendiri)
ALTER TABLE public.user_personalization_profiles ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "user_personalization_select_own" ON public.user_personalization_profiles;
DROP POLICY IF EXISTS "user_personalization_insert_own" ON public.user_personalization_profiles;
DROP POLICY IF EXISTS "user_personalization_update_own" ON public.user_personalization_profiles;
DROP POLICY IF EXISTS "user_personalization_delete_own" ON public.user_personalization_profiles;

CREATE POLICY "user_personalization_select_own"
  ON public.user_personalization_profiles
  FOR SELECT
  TO authenticated
  USING (auth.uid() = user_id);

CREATE POLICY "user_personalization_insert_own"
  ON public.user_personalization_profiles
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "user_personalization_update_own"
  ON public.user_personalization_profiles
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "user_personalization_delete_own"
  ON public.user_personalization_profiles
  FOR DELETE
  TO authenticated
  USING (auth.uid() = user_id);

-- 4. Trigger kemas kini updated_at automatik
CREATE OR REPLACE FUNCTION public.touch_user_personalization_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_touch_user_personalization_updated_at
  ON public.user_personalization_profiles;

CREATE TRIGGER trg_touch_user_personalization_updated_at
  BEFORE UPDATE ON public.user_personalization_profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.touch_user_personalization_updated_at();

NOTIFY pgrst, 'reload schema';
