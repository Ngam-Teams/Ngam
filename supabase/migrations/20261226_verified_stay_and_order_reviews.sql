-- ==============================================================================
-- SECURITY PATCH: VERIFIED STAY & ORDER REVIEWS SYSTEM
-- Tarikh : 2026-12-26
-- Fail   : 20261226_verified_stay_and_order_reviews.sql
-- ==============================================================================
-- Sistem ulasan tetamu & pelanggan bertaraf aplikasi tempahan besar (Booking.com / Airbnb):
--   1. HANYA pengguna yang mempunyai tempahan/pesanan berstatus `completed`
--      (betul-betul selesai / daftar keluar) boleh menulis ulasan — dikuatkuasakan
--      secara ketat di PostgreSQL (tiada jalan pintas REST insert).
--   2. Had 1 ulasan bagi setiap tempahan (`booking_id`) atau pesanan (`order_id`)
--      + sekatan pemilik kedai daripada mengulas kedai sendiri (anti-spam/palsu).
--   3. Menyokong sub-penilaian Penginapan (Kebersihan, Lokasi, Ketepatan, Nilai,
--      Layanan), foto ulasan (R2), serta balasan rasmi peniaga (`merchant_reply`).
--   4. Trigger automatik menyegerakkan `rating`, `rating_average`, `review_count`,
--      dan `total_reviews` pada jadual `public.businesses` supaya kad hadapan
--      sentiasa tepat secara masa nyata.
-- ==============================================================================

-- ==============================================================================
-- 1. NAIK TARAF JADUAL `public.reviews` & `public.businesses`
-- ==============================================================================

CREATE TABLE IF NOT EXISTS public.reviews (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id     UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  user_id         UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  rating          INTEGER NOT NULL CHECK (rating >= 1 AND rating <= 5),
  comment         TEXT DEFAULT '',
  images          JSONB DEFAULT '[]'::jsonb,
  image_urls      JSONB DEFAULT '[]'::jsonb,
  service_name    TEXT DEFAULT '',
  variant_name    TEXT DEFAULT '',
  reviewer_name   TEXT DEFAULT '',
  reviewer_avatar TEXT DEFAULT '',
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.reviews
  ADD COLUMN IF NOT EXISTS booking_id         UUID REFERENCES public.bookings(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS order_id           UUID REFERENCES public.orders(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS review_type        TEXT NOT NULL DEFAULT 'general',
  ADD COLUMN IF NOT EXISTS room_id            TEXT DEFAULT '',
  ADD COLUMN IF NOT EXISTS room_name          TEXT DEFAULT '',
  ADD COLUMN IF NOT EXISTS stay_check_in      DATE,
  ADD COLUMN IF NOT EXISTS stay_nights        INTEGER,
  ADD COLUMN IF NOT EXISTS rating_cleanliness SMALLINT,
  ADD COLUMN IF NOT EXISTS rating_location    SMALLINT,
  ADD COLUMN IF NOT EXISTS rating_accuracy    SMALLINT,
  ADD COLUMN IF NOT EXISTS rating_value       SMALLINT,
  ADD COLUMN IF NOT EXISTS rating_service     SMALLINT,
  ADD COLUMN IF NOT EXISTS merchant_reply     TEXT,
  ADD COLUMN IF NOT EXISTS merchant_reply_at  TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS merchant_reply_by  UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS is_verified        BOOLEAN NOT NULL DEFAULT TRUE,
  ADD COLUMN IF NOT EXISTS helpful_count      INTEGER NOT NULL DEFAULT 0;

-- Kekangan nilai sub-penilaian & jenis ulasan secara idempoten
DO $$ BEGIN
  ALTER TABLE public.reviews DROP CONSTRAINT IF EXISTS reviews_review_type_check;
  ALTER TABLE public.reviews ADD CONSTRAINT reviews_review_type_check
    CHECK (review_type IN ('stay', 'booking', 'order', 'general'));

  ALTER TABLE public.reviews DROP CONSTRAINT IF EXISTS reviews_rating_cleanliness_check;
  ALTER TABLE public.reviews ADD CONSTRAINT reviews_rating_cleanliness_check
    CHECK (rating_cleanliness IS NULL OR (rating_cleanliness >= 1 AND rating_cleanliness <= 5));

  ALTER TABLE public.reviews DROP CONSTRAINT IF EXISTS reviews_rating_location_check;
  ALTER TABLE public.reviews ADD CONSTRAINT reviews_rating_location_check
    CHECK (rating_location IS NULL OR (rating_location >= 1 AND rating_location <= 5));

  ALTER TABLE public.reviews DROP CONSTRAINT IF EXISTS reviews_rating_accuracy_check;
  ALTER TABLE public.reviews ADD CONSTRAINT reviews_rating_accuracy_check
    CHECK (rating_accuracy IS NULL OR (rating_accuracy >= 1 AND rating_accuracy <= 5));

  ALTER TABLE public.reviews DROP CONSTRAINT IF EXISTS reviews_rating_value_check;
  ALTER TABLE public.reviews ADD CONSTRAINT reviews_rating_value_check
    CHECK (rating_value IS NULL OR (rating_value >= 1 AND rating_value <= 5));

  ALTER TABLE public.reviews DROP CONSTRAINT IF EXISTS reviews_rating_service_check;
  ALTER TABLE public.reviews ADD CONSTRAINT reviews_rating_service_check
    CHECK (rating_service IS NULL OR (rating_service >= 1 AND rating_service <= 5));
EXCEPTION WHEN OTHERS THEN NULL; END $$;

-- Indeks unik separa: 1 ulasan SAHAJA bagi setiap tempahan atau pesanan selesai
CREATE UNIQUE INDEX IF NOT EXISTS uq_reviews_booking_id
  ON public.reviews(booking_id)
  WHERE booking_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS uq_reviews_order_id
  ON public.reviews(order_id)
  WHERE order_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_reviews_business_created
  ON public.reviews(business_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_reviews_business_room_created
  ON public.reviews(business_id, room_id, created_at DESC)
  WHERE room_id IS NOT NULL AND room_id <> '';

CREATE INDEX IF NOT EXISTS idx_reviews_user_created
  ON public.reviews(user_id, created_at DESC);

-- Pastikan lajur agregat penilaian pada `public.businesses` wujud & selari
ALTER TABLE public.businesses
  ADD COLUMN IF NOT EXISTS rating         NUMERIC(3, 2) NOT NULL DEFAULT 0.00,
  ADD COLUMN IF NOT EXISTS rating_average NUMERIC(3, 2) NOT NULL DEFAULT 0.00,
  ADD COLUMN IF NOT EXISTS review_count   INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS total_reviews  INTEGER NOT NULL DEFAULT 0;


-- ==============================================================================
-- 2. TRIGGER AUTOMATIK SEGERAK RATING & BILANGAN ULASAN PADA `public.businesses`
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.recompute_business_review_stats(p_business_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_avg   NUMERIC(3, 2) := 0.00;
  v_count INTEGER := 0;
BEGIN
  IF p_business_id IS NULL THEN
    RETURN;
  END IF;

  SELECT
    COALESCE(ROUND(AVG(rating)::numeric, 2), 0.00),
    COUNT(*)::INTEGER
  INTO v_avg, v_count
  FROM public.reviews
  WHERE business_id = p_business_id;

  UPDATE public.businesses
  SET rating         = v_avg,
      rating_average = v_avg,
      review_count   = v_count,
      total_reviews  = v_count
  WHERE id = p_business_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.trg_fn_sync_business_review_stats()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    PERFORM public.recompute_business_review_stats(OLD.business_id);
    RETURN OLD;
  ELSIF TG_OP = 'UPDATE' THEN
    IF OLD.business_id IS DISTINCT FROM NEW.business_id THEN
      PERFORM public.recompute_business_review_stats(OLD.business_id);
    END IF;
    PERFORM public.recompute_business_review_stats(NEW.business_id);
    RETURN NEW;
  ELSE
    PERFORM public.recompute_business_review_stats(NEW.business_id);
    RETURN NEW;
  END IF;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_business_review_stats ON public.reviews;
CREATE TRIGGER trg_sync_business_review_stats
  AFTER INSERT OR UPDATE OR DELETE ON public.reviews
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_sync_business_review_stats();

-- Segerakkan semula semua kedai sedia ada sekali gus
UPDATE public.businesses b
SET rating         = COALESCE(s.avg_rating, 0.00),
    rating_average = COALESCE(s.avg_rating, 0.00),
    review_count   = COALESCE(s.cnt, 0),
    total_reviews  = COALESCE(s.cnt, 0)
FROM (
  SELECT
    b2.id,
    ROUND(AVG(r.rating)::numeric, 2) AS avg_rating,
    COUNT(r.id)::INTEGER AS cnt
  FROM public.businesses b2
  LEFT JOIN public.reviews r ON r.business_id = b2.id
  GROUP BY b2.id
) s
WHERE b.id = s.id;


-- ==============================================================================
-- 3. RLS KETAT PADA `public.reviews` (TIADA LOMPONG INSERT / UPDATE TERUS)
-- ==============================================================================

ALTER TABLE public.reviews ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Public can read reviews" ON public.reviews;
  DROP POLICY IF EXISTS "Anyone can read reviews" ON public.reviews;
  DROP POLICY IF EXISTS "Users can create own reviews" ON public.reviews;
  DROP POLICY IF EXISTS "Users can insert own reviews" ON public.reviews;
  DROP POLICY IF EXISTS "Authenticated users can insert reviews" ON public.reviews;
  DROP POLICY IF EXISTS "Users can update own reviews" ON public.reviews;
  DROP POLICY IF EXISTS "Users can delete own reviews" ON public.reviews;
  DROP POLICY IF EXISTS "Merchants can reply to business reviews" ON public.reviews;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

-- Bacaan awam dibenarkan untuk paparan ulasan di kad hadapan & halaman penginapan
CREATE POLICY "Public can read reviews"
  ON public.reviews FOR SELECT
  USING (true);

-- Pengguna hanya boleh padam ulasan sendiri (atau Super Admin)
-- Tiada polisi INSERT/UPDATE terus: wajib melalui RPC `submit_verified_review` & `reply_to_business_review`
CREATE POLICY "Users can delete own reviews"
  ON public.reviews FOR DELETE TO authenticated
  USING (
    user_id = auth.uid()
    OR EXISTS (SELECT 1 FROM public.users u WHERE u.id = auth.uid() AND u.role = 'admin')
  );


-- ==============================================================================
-- 4. RPC 1: RINGKASAN ULASAN & SUB-PENILAIAN PENGINAPAN (BOOKING.COM STYLE)
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.get_business_review_summary(p_business_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_result JSONB;
BEGIN
  IF p_business_id IS NULL THEN
    RETURN jsonb_build_object(
      'average_rating', 0,
      'total_reviews', 0
    );
  END IF;

  SELECT jsonb_build_object(
    'average_rating', COALESCE(ROUND(AVG(rating)::numeric, 2), 0),
    'total_reviews', COUNT(*)::INTEGER,
    'star_5', COUNT(*) FILTER (WHERE rating = 5)::INTEGER,
    'star_4', COUNT(*) FILTER (WHERE rating = 4)::INTEGER,
    'star_3', COUNT(*) FILTER (WHERE rating = 3)::INTEGER,
    'star_2', COUNT(*) FILTER (WHERE rating = 2)::INTEGER,
    'star_1', COUNT(*) FILTER (WHERE rating = 1)::INTEGER,
    'avg_cleanliness', ROUND(AVG(rating_cleanliness)::numeric, 2),
    'avg_location', ROUND(AVG(rating_location)::numeric, 2),
    'avg_accuracy', ROUND(AVG(rating_accuracy)::numeric, 2),
    'avg_value', ROUND(AVG(rating_value)::numeric, 2),
    'avg_service', ROUND(AVG(rating_service)::numeric, 2),
    'sub_rating_count', COUNT(*) FILTER (
      WHERE rating_cleanliness IS NOT NULL
         OR rating_location IS NOT NULL
         OR rating_accuracy IS NOT NULL
         OR rating_value IS NOT NULL
         OR rating_service IS NOT NULL
    )::INTEGER
  )
  INTO v_result
  FROM public.reviews
  WHERE business_id = p_business_id;

  RETURN COALESCE(v_result, jsonb_build_object('average_rating', 0, 'total_reviews', 0));
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_business_review_summary(UUID) TO anon, authenticated, service_role;


-- ==============================================================================
-- 5. RPC 2: SEMAK TRANSAKSI SELESAI YANG LAYAK DIULAS UNTUK SESUATU KEDAI
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.get_reviewable_transactions_for_business(p_business_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_owner_id UUID;
  v_has_reviewed BOOLEAN := FALSE;
  v_items JSONB := '[]'::jsonb;
  v_booking_items JSONB := '[]'::jsonb;
  v_order_items JSONB := '[]'::jsonb;
BEGIN
  IF v_uid IS NULL OR p_business_id IS NULL THEN
    RETURN jsonb_build_object(
      'can_review', FALSE,
      'is_owner', FALSE,
      'has_reviewed_before', FALSE,
      'items', '[]'::jsonb
    );
  END IF;

  SELECT owner_user_id INTO v_owner_id
  FROM public.businesses
  WHERE id = p_business_id;

  IF v_owner_id = v_uid THEN
    RETURN jsonb_build_object(
      'can_review', FALSE,
      'is_owner', TRUE,
      'has_reviewed_before', FALSE,
      'items', '[]'::jsonb
    );
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.reviews
    WHERE business_id = p_business_id AND user_id = v_uid
  ) INTO v_has_reviewed;

  -- Tempahan Penginapan / Servis yang BENAR-BENAR SELESAI (`status = 'completed'`) & belum diulas
  IF to_regclass('public.bookings') IS NOT NULL THEN
    SELECT COALESCE(jsonb_agg(item ORDER BY sort_date DESC), '[]'::jsonb)
    INTO v_booking_items
    FROM (
      SELECT
        jsonb_build_object(
          'kind', CASE
            WHEN LOWER(COALESCE(b.booking_metadata->>'booking_type', '')) = 'stay'
              OR COALESCE(b.booking_metadata->>'room_id', '') <> ''
              OR COALESCE(b.booking_metadata->>'check_out_date', '') <> ''
            THEN 'stay'
            ELSE 'booking'
          END,
          'booking_id', b.id,
          'order_id', NULL,
          'title', COALESCE(
            NULLIF(TRIM(b.booking_metadata->>'room_name'), ''),
            NULLIF(TRIM(b.service_name), ''),
            'Tempahan'
          ),
          'room_id', COALESCE(b.booking_metadata->>'room_id', ''),
          'room_name', COALESCE(b.booking_metadata->>'room_name', b.service_name, ''),
          'date', b.booking_date,
          'nights', COALESCE((b.booking_metadata->>'nights_count')::INTEGER, 1),
          'short_ref', COALESCE(b.booking_metadata->>'short_ref', LEFT(b.id::TEXT, 8))
        ) AS item,
        b.created_at AS sort_date
      FROM public.bookings b
      WHERE b.business_id = p_business_id
        AND (
          b.customer_id = v_uid
          OR COALESCE(b.booking_metadata->>'customer_auth_id', '') = v_uid::TEXT
        )
        AND LOWER(COALESCE(b.status, '')) = 'completed'
        AND NOT EXISTS (
          SELECT 1 FROM public.reviews r WHERE r.booking_id = b.id
        )
      LIMIT 20
    ) bk_sub;
  END IF;

  -- Pesanan kedai yang BENAR-BENAR SELESAI (`status = 'completed'`) & belum diulas
  IF to_regclass('public.orders') IS NOT NULL THEN
    SELECT COALESCE(jsonb_agg(item ORDER BY sort_date DESC), '[]'::jsonb)
    INTO v_order_items
    FROM (
      SELECT
        jsonb_build_object(
          'kind', 'order',
          'booking_id', NULL,
          'order_id', o.id,
          'title', 'Pesanan #' || UPPER(LEFT(o.id::TEXT, 6)),
          'room_id', '',
          'room_name', '',
          'date', (o.created_at AT TIME ZONE 'Asia/Kuala_Lumpur')::DATE,
          'nights', NULL,
          'short_ref', UPPER(LEFT(o.id::TEXT, 6))
        ) AS item,
        o.created_at AS sort_date
      FROM public.orders o
      WHERE o.business_id = p_business_id
        AND o.customer_id = v_uid
        AND LOWER(COALESCE(o.status, '')) = 'completed'
        AND NOT EXISTS (
          SELECT 1 FROM public.reviews r WHERE r.order_id = o.id
        )
      LIMIT 20
    ) ord_sub;
  END IF;

  v_items := v_booking_items || v_order_items;

  RETURN jsonb_build_object(
    'can_review', jsonb_array_length(v_items) > 0,
    'is_owner', FALSE,
    'has_reviewed_before', v_has_reviewed,
    'items', v_items
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_reviewable_transactions_for_business(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_reviewable_transactions_for_business(UUID) TO authenticated, service_role;


-- ==============================================================================
-- 6. RPC 3: SENARAI ID TEMPAHAN / PESANAN YANG SUDAH DIULAS OLEH PENGGUNA
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.get_my_reviewed_ids()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_booking_ids JSONB := '[]'::jsonb;
  v_order_ids JSONB := '[]'::jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('booking_ids', '[]'::jsonb, 'order_ids', '[]'::jsonb);
  END IF;

  SELECT COALESCE(jsonb_agg(booking_id::TEXT), '[]'::jsonb)
  INTO v_booking_ids
  FROM public.reviews
  WHERE user_id = v_uid AND booking_id IS NOT NULL;

  SELECT COALESCE(jsonb_agg(order_id::TEXT), '[]'::jsonb)
  INTO v_order_ids
  FROM public.reviews
  WHERE user_id = v_uid AND order_id IS NOT NULL;

  RETURN jsonb_build_object(
    'booking_ids', v_booking_ids,
    'order_ids', v_order_ids
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_reviewed_ids() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_my_reviewed_ids() TO authenticated, service_role;


-- ==============================================================================
-- 7. RPC 4: HANTAR ULASAN DISAHKAN (`submit_verified_review`) — SIFAR LOMPONG
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.submit_verified_review(
  p_business_id        UUID,
  p_rating             INTEGER,
  p_comment            TEXT DEFAULT '',
  p_booking_id         UUID DEFAULT NULL,
  p_order_id           UUID DEFAULT NULL,
  p_images             JSONB DEFAULT '[]'::jsonb,
  p_rating_cleanliness INTEGER DEFAULT NULL,
  p_rating_location    INTEGER DEFAULT NULL,
  p_rating_accuracy    INTEGER DEFAULT NULL,
  p_rating_value       INTEGER DEFAULT NULL,
  p_rating_service     INTEGER DEFAULT NULL,
  p_variant_name       TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid             UUID := auth.uid();
  v_owner_id        UUID;
  v_biz_id          UUID := p_business_id;
  v_review_type     TEXT := 'general';
  v_room_id         TEXT := '';
  v_room_name       TEXT := '';
  v_service_name    TEXT := '';
  v_stay_check_in   DATE := NULL;
  v_stay_nights     INTEGER := NULL;
  v_reviewer_name   TEXT := 'Tetamu Ngam';
  v_reviewer_avatar TEXT := '';
  v_clean_comment   TEXT := LEFT(TRIM(COALESCE(p_comment, '')), 2000);
  v_clean_images    JSONB := '[]'::jsonb;
  v_review_id       UUID;
  v_avg             NUMERIC(3, 2) := 0.00;
  v_count           INTEGER := 0;
  v_bk              RECORD;
  v_ord             RECORD;
  v_meta            JSONB;
BEGIN
  -- 1. Mesti log masuk
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('ok', FALSE, 'code', 'unauthorized', 'message', 'Sila log masuk untuk menulis ulasan.');
  END IF;

  -- 2. Mesti bagi tepat SATU rujukan transaksi (booking_id ATAU order_id)
  IF (p_booking_id IS NULL AND p_order_id IS NULL) OR (p_booking_id IS NOT NULL AND p_order_id IS NOT NULL) THEN
    RETURN jsonb_build_object('ok', FALSE, 'code', 'missing_transaction', 'message', 'Ulasan hanya boleh dihantar untuk tempahan atau pesanan yang disahkan.');
  END IF;

  -- 3. Semak julat rating 1..5
  IF p_rating IS NULL OR p_rating < 1 OR p_rating > 5 THEN
    RETURN jsonb_build_object('ok', FALSE, 'code', 'invalid_rating', 'message', 'Penilaian bintang mesti antara 1 hingga 5.');
  END IF;

  -- Semak julat sub-penilaian jika dibekalkan
  IF (p_rating_cleanliness IS NOT NULL AND (p_rating_cleanliness < 1 OR p_rating_cleanliness > 5))
     OR (p_rating_location IS NOT NULL AND (p_rating_location < 1 OR p_rating_location > 5))
     OR (p_rating_accuracy IS NOT NULL AND (p_rating_accuracy < 1 OR p_rating_accuracy > 5))
     OR (p_rating_value IS NOT NULL AND (p_rating_value < 1 OR p_rating_value > 5))
     OR (p_rating_service IS NOT NULL AND (p_rating_service < 1 OR p_rating_service > 5)) THEN
    RETURN jsonb_build_object('ok', FALSE, 'code', 'invalid_sub_rating', 'message', 'Sub-penilaian mesti antara 1 hingga 5.');
  END IF;

  -- 4. Sahkan pemilikan & status SELESAI (`completed`) pada pelayan
  IF p_booking_id IS NOT NULL THEN
    SELECT id, business_id, customer_id, service_name, booking_date, status, booking_metadata
    INTO v_bk
    FROM public.bookings
    WHERE id = p_booking_id;

    IF NOT FOUND THEN
      RETURN jsonb_build_object('ok', FALSE, 'code', 'not_found', 'message', 'Rekod tempahan tidak ditemui.');
    END IF;

    v_meta := COALESCE(v_bk.booking_metadata, '{}'::jsonb);
    IF v_bk.customer_id IS DISTINCT FROM v_uid
       AND COALESCE(v_meta->>'customer_auth_id', '') <> v_uid::TEXT THEN
      RETURN jsonb_build_object('ok', FALSE, 'code', 'not_owner', 'message', 'Anda hanya boleh mengulas tempahan milik anda sendiri.');
    END IF;

    IF LOWER(COALESCE(v_bk.status, '')) <> 'completed' THEN
      RETURN jsonb_build_object('ok', FALSE, 'code', 'not_completed', 'message', 'Ulasan hanya dibuka selepas tempahan/penginapan anda benar-benar selesai.');
    END IF;

    IF EXISTS (SELECT 1 FROM public.reviews WHERE booking_id = p_booking_id) THEN
      RETURN jsonb_build_object('ok', FALSE, 'code', 'already_reviewed', 'message', 'Anda sudah pun menghantar ulasan untuk tempahan ini.');
    END IF;

    v_biz_id := v_bk.business_id;
    v_room_id := TRIM(COALESCE(v_meta->>'room_id', ''));
    v_room_name := COALESCE(NULLIF(TRIM(v_meta->>'room_name'), ''), NULLIF(TRIM(v_bk.service_name), ''), '');
    v_service_name := COALESCE(NULLIF(TRIM(v_bk.service_name), ''), v_room_name, 'Tempahan');
    v_stay_check_in := v_bk.booking_date;

    IF LOWER(COALESCE(v_meta->>'booking_type', '')) = 'stay'
       OR v_room_id <> ''
       OR COALESCE(v_meta->>'check_out_date', '') <> '' THEN
      v_review_type := 'stay';
      v_stay_nights := GREATEST(1, COALESCE((v_meta->>'nights_count')::INTEGER, 1));
    ELSE
      v_review_type := 'booking';
    END IF;

  ELSE
    SELECT id, business_id, customer_id, owner_user_id, status
    INTO v_ord
    FROM public.orders
    WHERE id = p_order_id;

    IF NOT FOUND THEN
      RETURN jsonb_build_object('ok', FALSE, 'code', 'not_found', 'message', 'Rekod pesanan tidak ditemui.');
    END IF;

    IF v_ord.customer_id IS DISTINCT FROM v_uid THEN
      RETURN jsonb_build_object('ok', FALSE, 'code', 'not_owner', 'message', 'Anda hanya boleh mengulas pesanan milik anda sendiri.');
    END IF;

    IF LOWER(COALESCE(v_ord.status, '')) <> 'completed' THEN
      RETURN jsonb_build_object('ok', FALSE, 'code', 'not_completed', 'message', 'Ulasan hanya dibuka selepas pesanan anda selesai sepenuhnya.');
    END IF;

    IF EXISTS (SELECT 1 FROM public.reviews WHERE order_id = p_order_id) THEN
      RETURN jsonb_build_object('ok', FALSE, 'code', 'already_reviewed', 'message', 'Anda sudah pun menghantar ulasan untuk pesanan ini.');
    END IF;

    v_biz_id := v_ord.business_id;
    v_review_type := 'order';

    -- Ambil nama produk pertama jika ada
    SELECT COALESCE(string_agg(product_name, ', '), 'Pesanan Disahkan')
    INTO v_service_name
    FROM (
      SELECT product_name FROM public.order_items WHERE order_id = p_order_id LIMIT 2
    ) oi;
  END IF;

  -- 5. Anti-ulasan sendiri (pemilik kedai/penginapan dilarang mengulas kedai sendiri)
  SELECT owner_user_id INTO v_owner_id FROM public.businesses WHERE id = v_biz_id;
  IF v_owner_id = v_uid THEN
    RETURN jsonb_build_object('ok', FALSE, 'code', 'self_review_forbidden', 'message', 'Pemilik tidak dibenarkan menulis ulasan pada kedai atau penginapan sendiri.');
  END IF;

  -- 6. Ambil nama & avatar sebenar pengguna daripada `public.users`
  SELECT
    COALESCE(NULLIF(TRIM(user_name), ''), 'Tetamu Ngam'),
    COALESCE(TRIM(user_avatar_url), '')
  INTO v_reviewer_name, v_reviewer_avatar
  FROM public.users
  WHERE id = v_uid;

  -- 7. Tapis URL gambar sah sahaja (maksimum 6 foto)
  IF p_images IS NOT NULL AND jsonb_typeof(p_images) = 'array' THEN
    SELECT COALESCE(jsonb_agg(val), '[]'::jsonb)
    INTO v_clean_images
    FROM (
      SELECT value AS val
      FROM jsonb_array_elements_text(p_images) AS value
      WHERE value ~ '^https?://'
      LIMIT 6
    ) imgs;
  END IF;

  -- 8. Masukkan rekod ulasan sah (Trigger akan terus mengemas kini `public.businesses`)
  INSERT INTO public.reviews (
    business_id,
    user_id,
    booking_id,
    order_id,
    review_type,
    rating,
    comment,
    images,
    image_urls,
    service_name,
    variant_name,
    room_id,
    room_name,
    stay_check_in,
    stay_nights,
    rating_cleanliness,
    rating_location,
    rating_accuracy,
    rating_value,
    rating_service,
    reviewer_name,
    reviewer_avatar,
    is_verified
  ) VALUES (
    v_biz_id,
    v_uid,
    p_booking_id,
    p_order_id,
    v_review_type,
    p_rating,
    v_clean_comment,
    v_clean_images,
    v_clean_images,
    LEFT(COALESCE(v_service_name, ''), 200),
    LEFT(COALESCE(p_variant_name, ''), 120),
    LEFT(COALESCE(v_room_id, ''), 120),
    LEFT(COALESCE(v_room_name, ''), 200),
    v_stay_check_in,
    v_stay_nights,
    p_rating_cleanliness::SMALLINT,
    p_rating_location::SMALLINT,
    p_rating_accuracy::SMALLINT,
    p_rating_value::SMALLINT,
    p_rating_service::SMALLINT,
    v_reviewer_name,
    v_reviewer_avatar,
    TRUE
  )
  RETURNING id INTO v_review_id;

  SELECT rating_average, total_reviews
  INTO v_avg, v_count
  FROM public.businesses
  WHERE id = v_biz_id;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'review_id', v_review_id,
    'business_id', v_biz_id,
    'average_rating', COALESCE(v_avg, 0),
    'total_reviews', COALESCE(v_count, 0)
  );
EXCEPTION
  WHEN unique_violation THEN
    RETURN jsonb_build_object(
      'ok', FALSE,
      'code', 'already_reviewed',
      'message', 'Anda sudah pun menghantar ulasan untuk tempahan/pesanan ini.'
    );
END;
$$;

REVOKE ALL ON FUNCTION public.submit_verified_review(UUID, INTEGER, TEXT, UUID, UUID, JSONB, INTEGER, INTEGER, INTEGER, INTEGER, INTEGER, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.submit_verified_review(UUID, INTEGER, TEXT, UUID, UUID, JSONB, INTEGER, INTEGER, INTEGER, INTEGER, INTEGER, TEXT) TO authenticated, service_role;


-- ==============================================================================
-- 8. RPC 5: BALASAN RASMI PENIAGA / TUAN RUMAH (`reply_to_business_review`)
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.reply_to_business_review(
  p_review_id UUID,
  p_reply     TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid         UUID := auth.uid();
  v_business_id UUID;
  v_owner_id    UUID;
  v_is_staff    BOOLEAN := FALSE;
  v_clean_reply TEXT := LEFT(TRIM(COALESCE(p_reply, '')), 1500);
  v_replied_at  TIMESTAMPTZ;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('ok', FALSE, 'code', 'unauthorized', 'message', 'Sila log masuk terlebih dahulu.');
  END IF;

  IF v_clean_reply = '' THEN
    RETURN jsonb_build_object('ok', FALSE, 'code', 'empty_reply', 'message', 'Sila masukkan teks balasan anda.');
  END IF;

  SELECT r.business_id, b.owner_user_id
  INTO v_business_id, v_owner_id
  FROM public.reviews r
  JOIN public.businesses b ON b.id = r.business_id
  WHERE r.id = p_review_id;

  IF v_business_id IS NULL THEN
    RETURN jsonb_build_object('ok', FALSE, 'code', 'not_found', 'message', 'Ulasan tidak ditemui.');
  END IF;

  IF v_owner_id IS DISTINCT FROM v_uid THEN
    IF to_regclass('public.team_members') IS NOT NULL THEN
      SELECT EXISTS (
        SELECT 1
        FROM public.team_members tm
        WHERE tm.business_id = v_business_id
          AND tm.user_id = v_uid
          AND LOWER(COALESCE(tm.status, 'active')) = 'active'
      ) INTO v_is_staff;
    END IF;

    IF NOT v_is_staff THEN
      RETURN jsonb_build_object('ok', FALSE, 'code', 'forbidden', 'message', 'Hanya pemilik atau staf aktif boleh membalas ulasan ini.');
    END IF;
  END IF;

  UPDATE public.reviews
  SET merchant_reply    = v_clean_reply,
      merchant_reply_at = NOW(),
      merchant_reply_by = v_uid
  WHERE id = p_review_id
  RETURNING merchant_reply_at INTO v_replied_at;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'review_id', p_review_id,
    'merchant_reply', v_clean_reply,
    'merchant_reply_at', v_replied_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.reply_to_business_review(UUID, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.reply_to_business_review(UUID, TEXT) TO authenticated, service_role;


-- ==============================================================================
-- 9. PENGHADANG LOMPONG STATUS TEMPAHAN (ELAK PELANGGAN TANDA `completed` SENDIRI)
-- ==============================================================================
-- Hanya pemilik kedai, staf aktif, admin, atau service_role boleh menukar status
-- tempahan kepada `confirmed`, `in_progress`, atau `completed`.

CREATE OR REPLACE FUNCTION public.trg_fn_guard_booking_status_escalation()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid      UUID := auth.uid();
  v_is_merch BOOLEAN := FALSE;
BEGIN
  -- Abaikan jika dipanggil dari service_role / webhook / cron (auth.uid() IS NULL)
  IF v_uid IS NULL OR NEW.status IS NOT DISTINCT FROM OLD.status THEN
    RETURN NEW;
  END IF;

  -- Hanya kawal peralihan kepada status kawalan peniaga
  IF LOWER(COALESCE(NEW.status, '')) IN ('confirmed', 'in_progress', 'completed') THEN
    SELECT EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = NEW.business_id AND b.owner_user_id = v_uid
    ) INTO v_is_merch;

    IF NOT v_is_merch AND to_regclass('public.team_members') IS NOT NULL THEN
      SELECT EXISTS (
        SELECT 1 FROM public.team_members tm
        WHERE tm.business_id = NEW.business_id
          AND tm.user_id = v_uid
          AND LOWER(COALESCE(tm.status, 'active')) = 'active'
      ) INTO v_is_merch;
    END IF;

    IF NOT v_is_merch THEN
      SELECT EXISTS (
        SELECT 1 FROM public.users u
        WHERE u.id = v_uid AND u.role = 'admin'
      ) INTO v_is_merch;
    END IF;

    IF NOT v_is_merch THEN
      RAISE EXCEPTION 'Hanya pemilik atau staf penginapan dibenarkan mengesahkan atau menyelesaikan tempahan.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_booking_status_escalation ON public.bookings;
CREATE TRIGGER trg_guard_booking_status_escalation
  BEFORE UPDATE ON public.bookings
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_guard_booking_status_escalation();

