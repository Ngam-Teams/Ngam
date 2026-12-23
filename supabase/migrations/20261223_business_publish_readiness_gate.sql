-- ==============================================================================
-- BUSINESS: ADD STORE PUBLISH & READINESS GATE (IS_PUBLISHED)
-- Tarikh : 2026-12-23
-- Fail   : 20261223_business_publish_readiness_gate.sql
-- ==============================================================================
-- Tujuan:
--   1. Tambah lajur `is_published` (DEFAULT false) dan `published_at` pada
--      `public.businesses` supaya kedai baru yang belum siap kekal DRAF dan
--      tidak terlepas ke aplikasi pelanggan Ngam.
--   2. Kuatkuasakan pintu kesediaan 6/6 di peringkat pelayan (trigger) supaya
--      `is_published = true` ditolak jika identiti, logo/cover, alamat & pin
--      peta, no. telefon, atau pengesahan KYC (`kyc_status = 'verified'`) belum
--      lengkap.
--   3. Tambah indeks separa untuk mempercepat carian kedai aktif & live.
-- ==============================================================================

ALTER TABLE public.businesses
  ADD COLUMN IF NOT EXISTS is_published BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS published_at TIMESTAMPTZ;

-- Pastikan kedai lama yang belum lengkap atau belum disahkan KYC kekal DRAF
UPDATE public.businesses
SET is_published = false
WHERE is_published = true
  AND (
    COALESCE(TRIM(business_name), '') = ''
    OR LOWER(TRIM(business_name)) = 'my business'
    OR latitude IS NULL
    OR longitude IS NULL
    OR (latitude = 0 AND longitude = 0)
    OR COALESCE(kyc_status, 'unverified') <> 'verified'
  );

-- Trigger keselamatan pelayan: halang publish jika syarat wajib belum lengkap
CREATE OR REPLACE FUNCTION public.enforce_business_publish_gate()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_jwt_role TEXT := COALESCE(current_setting('request.jwt.claim.role', true), '');
  v_is_admin BOOLEAN := FALSE;
BEGIN
  IF NEW.is_published IS TRUE THEN
    -- Benarkan service_role / super_admin melangkau jika perlu untuk operasi admin
    IF v_jwt_role <> 'service_role' THEN
      SELECT EXISTS (
        SELECT 1
        FROM public.user_roles
        WHERE user_id = auth.uid()
          AND role IN ('super_admin', 'admin')
      ) INTO v_is_admin;
    ELSE
      v_is_admin := TRUE;
    END IF;

    IF NOT v_is_admin THEN
      IF COALESCE(TRIM(NEW.business_name), '') = ''
         OR LOWER(TRIM(NEW.business_name)) = 'my business' THEN
        RAISE EXCEPTION 'STORE_NOT_READY: Business name is required before publishing.';
      END IF;

      IF COALESCE(TRIM(NEW.business_handle), '') = '' THEN
        RAISE EXCEPTION 'STORE_NOT_READY: Business handle is required before publishing.';
      END IF;

      IF COALESCE(TRIM(NEW.business_type), '') = '' THEN
        RAISE EXCEPTION 'STORE_NOT_READY: Business category/type is required before publishing.';
      END IF;

      IF COALESCE(TRIM(NEW.business_logo_url), '') = ''
         AND COALESCE(TRIM(NEW.business_cover_url), '') = '' THEN
        RAISE EXCEPTION 'STORE_NOT_READY: Upload a logo or cover photo before publishing.';
      END IF;

      IF NEW.latitude IS NULL OR NEW.longitude IS NULL
         OR (NEW.latitude = 0 AND NEW.longitude = 0) THEN
        RAISE EXCEPTION 'STORE_NOT_READY: Valid map pin coordinates are required before publishing.';
      END IF;

      IF COALESCE(TRIM(NEW.business_phone), '') = '' THEN
        RAISE EXCEPTION 'STORE_NOT_READY: Contact phone number is required before publishing.';
      END IF;

      IF COALESCE(NEW.kyc_status, 'unverified') <> 'verified' THEN
        RAISE EXCEPTION 'STORE_NOT_READY: Identity verification (KYC) must be approved before publishing.';
      END IF;
    END IF;

    IF NEW.published_at IS NULL THEN
      NEW.published_at := NOW();
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_business_publish_gate ON public.businesses;
CREATE TRIGGER trg_enforce_business_publish_gate
  BEFORE INSERT OR UPDATE OF is_published ON public.businesses
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_business_publish_gate();

CREATE INDEX IF NOT EXISTS idx_businesses_public_live
  ON public.businesses (status, is_published)
  WHERE status = 'active' AND is_published = true;
