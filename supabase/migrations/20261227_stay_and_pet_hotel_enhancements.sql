-- ==============================================================================
-- BOOKING: STAY & PET HOTEL STRUCTURED METADATA, VALIDATION & INDEXES
-- Tarikh : 2026-12-27
-- Fail   : 20261227_stay_and_pet_hotel_enhancements.sql
-- ==============================================================================
-- Tujuan:
--   1. Tambah indeks ekspresi JSONB pada `public.bookings` untuk penapisan pantas
--      tempahan penginapan (`stay_kind`, `pet_profiles`) di Ngam & Ngam Business.
--   2. Tambah trigger pengesahan ringan `trg_validate_pet_hotel_booking_metadata`
--      bagi memastikan tempahan `pet_hotel` daripada pelanggan yang sudah
--      disahkan/aktif mengandungi struktur `pet_profiles` yang sah (jika diisi)
--      tanpa memecahkan tempahan walk-in atau rekod legasi.
--   3. Kemas kini RPC tiket awam `get_public_booking_ticket` (jika wujud) atau
--      sediakan fungsi pembantu `get_safe_pet_profiles_summary(jsonb)` yang
--      menapis nombor telefon kecemasan & URL kad vaksin daripada paparan awam.
--   Selamat dijalankan berulang kali (100% idempotent) pada Staging & Production.
-- ==============================================================================

BEGIN;

-- ==============================================================================
-- 1. INDEKS PANTAS STAY & PET HOTEL PADA `public.bookings`
-- ==============================================================================
CREATE INDEX IF NOT EXISTS idx_bookings_stay_kind
  ON public.bookings ((booking_metadata->>'stay_kind'))
  WHERE (booking_metadata->>'stay_kind') IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_bookings_pet_profiles_gin
  ON public.bookings USING gin ((booking_metadata->'pet_profiles'))
  WHERE jsonb_typeof(booking_metadata->'pet_profiles') = 'array';

-- ==============================================================================
-- 2. FUNGSI PENAPIS RINGKASAN HAIWAN SELAMAT (TIADA PII UNTUK TIKET AWAM)
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.get_safe_pet_profiles_summary(p_meta JSONB)
RETURNS JSONB
LANGUAGE sql
IMMUTABLE
SET search_path = public
AS $$
  SELECT COALESCE(
    (
      SELECT jsonb_agg(
        jsonb_build_object(
          'name', COALESCE(elem->>'name', ''),
          'species', COALESCE(elem->>'species', 'cat'),
          'breed', COALESCE(elem->>'breed', ''),
          'gender', COALESCE(elem->>'gender', ''),
          'neutered', elem->'neutered',
          'age', COALESCE(elem->>'age', ''),
          'vaccinated', COALESCE(elem->>'vaccinated', '')
        )
      )
      FROM jsonb_array_elements(
        CASE
          WHEN p_meta IS NOT NULL AND jsonb_typeof(p_meta->'pet_profiles') = 'array'
          THEN p_meta->'pet_profiles'
          ELSE '[]'::jsonb
        END
      ) AS elem
    ),
    '[]'::jsonb
  );
$$;

REVOKE ALL ON FUNCTION public.get_safe_pet_profiles_summary(JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_safe_pet_profiles_summary(JSONB) TO anon, authenticated, service_role;

-- ==============================================================================
-- 3. PENGAWAL INTEGRITI METADATA HOTEL HAIWAN (TIDAK SEKTAT REKOD LEGASI/WALK-IN)
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.validate_pet_hotel_booking_metadata()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_stay_kind TEXT := lower(COALESCE(NEW.booking_metadata->>'stay_kind', ''));
  v_booking_type TEXT := lower(COALESCE(NEW.booking_metadata->>'booking_type', ''));
  v_profiles JSONB := NEW.booking_metadata->'pet_profiles';
  v_item JSONB;
BEGIN
  IF (v_stay_kind IN ('pet_hotel', 'cat_hotel') OR v_booking_type = 'pethotel')
     AND v_profiles IS NOT NULL
     AND jsonb_typeof(v_profiles) = 'array'
     AND jsonb_array_length(v_profiles) > 0 THEN

    IF jsonb_array_length(v_profiles) > 25 THEN
      RAISE EXCEPTION 'Bilangan profil haiwan melebihi had maksimum (25).';
    END IF;

    FOR v_item IN SELECT * FROM jsonb_array_elements(v_profiles) LOOP
      IF COALESCE(trim(v_item->>'name'), '') = '' THEN
        RAISE EXCEPTION 'Nama haiwan wajib diisi dalam profil penginapan haiwan.';
      END IF;
      IF COALESCE(trim(v_item->>'breed'), '') = '' THEN
        RAISE EXCEPTION 'Baka haiwan wajib diisi dalam profil penginapan haiwan.';
      END IF;
      IF COALESCE(trim(v_item->>'gender'), '') NOT IN ('male', 'female') THEN
        RAISE EXCEPTION 'Jantina haiwan (male/female) wajib dipilih.';
      END IF;
    END LOOP;
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.validate_pet_hotel_booking_metadata() FROM PUBLIC;

DROP TRIGGER IF EXISTS trg_validate_pet_hotel_booking_metadata ON public.bookings;
CREATE TRIGGER trg_validate_pet_hotel_booking_metadata
  BEFORE INSERT OR UPDATE OF booking_metadata ON public.bookings
  FOR EACH ROW
  EXECUTE FUNCTION public.validate_pet_hotel_booking_metadata();

COMMIT;
