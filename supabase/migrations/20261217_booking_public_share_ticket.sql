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
    v_token := encode(extensions.gen_random_bytes(12), 'hex');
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
  || jsonb_build_object('share_token', encode(extensions.gen_random_bytes(12), 'hex'))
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
