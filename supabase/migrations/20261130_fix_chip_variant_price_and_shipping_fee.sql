-- ==============================================================================
-- PAYMENT: FIX VARIANT PRICE & SHIPPING FEE IN CHIP SERVER CALCULATION
-- Tarikh : 2026-11-30
-- Fail   : 20261130_fix_chip_variant_price_and_shipping_fee.sql
-- ==============================================================================
-- Membaiki dua pepijat kritikal dalam `calculate_and_lock_order_for_chip`:
--  1. Sebelum ini fungsi hanya menggunakan `COALESCE(bp.price, oi.unit_price)` yang
--     menimpa harga varian/saiz produk (cth. 2kg = RM72.00) dengan harga asas
--     `business_products.price` (cth. RM22.50).
--     Kini fungsi menyemak array JSONB `business_products.variants` secara selamat
--     (padanan nama varian & harga) dan hanya mengenakan lantai harga minimum
--     supaya harga varian & add-on/modifier sentiasa tepat dan tidak boleh dimanipulasi.
--  2. Sebelum ini `orders.shipping_fee` (kos pos kurier EasyParcel) tidak ditambah
--     ke dalam `total_cents` & `orders.total`, lalu hilang semasa pembayaran CHIP.
--     Kini `shipping_fee` ditambah ke jumlah pelanggan (`total_cents`), manakala
--     komisen platform kekal dikira atas jualan produk sahaja (bukan kos pos).
-- ==============================================================================

BEGIN;

-- Pastikan lajur shipping_fee wujud pada jadual orders
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS shipping_fee NUMERIC(10, 2) NOT NULL DEFAULT 0.00;

DROP FUNCTION IF EXISTS public.calculate_and_lock_order_for_chip(TEXT, TEXT);

CREATE OR REPLACE FUNCTION public.calculate_and_lock_order_for_chip(
  p_order_id TEXT,
  p_payment_channel TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order public.orders%ROWTYPE;
  v_booking public.bookings%ROWTYPE;
  v_business RECORD;
  v_is_uuid BOOLEAN := false;
  v_is_order BOOLEAN := false;
  v_is_booking BOOLEAN := false;
  v_order_uuid UUID;
  v_calc_subtotal_cents BIGINT := 0;
  v_discount_cents BIGINT := 0;
  v_discounted_subtotal_cents BIGINT := 0;
  v_shipping_fee_cents BIGINT := 0;
  v_notes_pos_match TEXT[];
  v_gateway_fee_cents BIGINT := 0;
  v_commission_rate NUMERIC(5, 2) := 5.00;
  v_commission_cents BIGINT := 0;
  v_customer_total_cents BIGINT := 0;
  v_merchant_net_cents BIGINT := 0;

  -- Pemboleh ubah gelung pengiraan item & varian
  v_item RECORD;
  v_item_qty BIGINT;
  v_item_unit_price NUMERIC;
  v_bp_price NUMERIC;
  v_variants JSONB;
  v_var JSONB;
  v_var_name TEXT;
  v_var_opt1 TEXT;
  v_var_opt2 TEXT;
  v_var_price NUMERIC;
  v_item_name_lower TEXT;
  v_matched_var_price NUMERIC;
  v_matched_var_len INTEGER;
  v_floor_price NUMERIC;
  v_auth_unit_price NUMERIC;
BEGIN
  IF p_order_id IS NULL OR TRIM(p_order_id) = '' THEN
    RAISE EXCEPTION 'Order/Booking reference is required.';
  END IF;

  -- Semak sama ada p_order_id ialah UUID yang sah
  BEGIN
    v_order_uuid := TRIM(p_order_id)::uuid;
    v_is_uuid := true;
  EXCEPTION WHEN OTHERS THEN
    v_is_uuid := false;
  END;

  -- KES A: Rujukan tempahan ('RZRV-' / 'NB...') atau sepadan dalam jadual `bookings`
  IF p_order_id LIKE 'RZRV-%' OR p_order_id ~ '^NB[0-9]{6}[A-Z0-9]{6}$' THEN
    SELECT * INTO v_booking
    FROM public.bookings
    WHERE booking_metadata->>'booking_id' = p_order_id
       OR booking_metadata->>'short_ref' = p_order_id
    FOR UPDATE;
    IF FOUND THEN
      v_is_booking := true;
    END IF;
  ELSIF v_is_uuid THEN
    -- Kunci rekod dalam `orders` dahulu
    SELECT * INTO v_order
    FROM public.orders
    WHERE id = v_order_uuid
    FOR UPDATE;
    IF FOUND THEN
      v_is_order := true;
    ELSE
      -- Jika tiada dalam `orders`, semak dalam `bookings` mengikut UUID
      SELECT * INTO v_booking
      FROM public.bookings
      WHERE id = v_order_uuid
      FOR UPDATE;
      IF FOUND THEN
        v_is_booking := true;
      END IF;
    END IF;
  END IF;

  -- ===========================================================================
  -- CABANG 1: TEMPAHAN (BOOKING)
  -- ===========================================================================
  IF v_is_booking THEN
    IF COALESCE(v_booking.booking_metadata->>'payment_status', '') = 'paid' THEN
      RAISE EXCEPTION 'Tempahan ini telah pun dibayar.';
    END IF;

    SELECT id, business_name, COALESCE(platform_fee_percent, 5.0) AS fee_pct
    INTO v_business
    FROM public.businesses
    WHERE id = v_booking.business_id;

    v_calc_subtotal_cents := ROUND(COALESCE(v_booking.total_price, 0) * 100)::bigint;
    v_discounted_subtotal_cents := GREATEST(0, v_calc_subtotal_cents);

    IF v_discounted_subtotal_cents < 1000 THEN
      v_commission_cents := 0;
    ELSE
      v_commission_rate := COALESCE(v_business.fee_pct, 5.00);
      v_commission_cents := ROUND((v_discounted_subtotal_cents * v_commission_rate) / 100.0)::bigint;
    END IF;

    IF LOWER(p_payment_channel) = 'fpx' THEN
      v_gateway_fee_cents := GREATEST(100, ROUND(v_discounted_subtotal_cents * 0.015)::bigint);
    ELSIF LOWER(p_payment_channel) = 'card' THEN
      v_gateway_fee_cents := ROUND(v_discounted_subtotal_cents * 0.024)::bigint;
    ELSE
      v_gateway_fee_cents := GREATEST(20, ROUND(v_discounted_subtotal_cents * 0.010)::bigint);
    END IF;

    v_customer_total_cents := v_discounted_subtotal_cents;
    v_merchant_net_cents := GREATEST(0, v_customer_total_cents - v_commission_cents - v_gateway_fee_cents);

    RETURN jsonb_build_object(
      'target_type', 'booking',
      'order_id', p_order_id,
      'booking_uuid', v_booking.id,
      'business_id', v_booking.business_id,
      'business_name', v_business.business_name,
      'subtotal_cents', v_calc_subtotal_cents,
      'discount_cents', 0,
      'shipping_fee_cents', 0,
      'gateway_fee_cents', v_gateway_fee_cents,
      'platform_commission_cents', v_commission_cents,
      'merchant_net_cents', v_merchant_net_cents,
      'total_cents', v_customer_total_cents,
      'total_rm', ROUND((v_customer_total_cents / 100.0)::numeric, 2)
    );

  -- ===========================================================================
  -- CABANG 2: PESANAN PRODUK / F&B (ORDER)
  -- ===========================================================================
  ELSIF v_is_order THEN
    IF v_order.payment_status = 'paid' THEN
      RAISE EXCEPTION 'Pesanan ini telah pun dibayar.';
    END IF;

    SELECT id, business_name, COALESCE(platform_fee_percent, 5.0) AS fee_pct
    INTO v_business
    FROM public.businesses
    WHERE id = v_order.business_id;

    -- 1. Kira semula subjumlah item secara tepat termasuk harga VARIAN & MODIFIER
    v_calc_subtotal_cents := 0;

    FOR v_item IN
      SELECT
        oi.product_id,
        oi.product_name,
        oi.quantity,
        oi.unit_price,
        oi.subtotal,
        bp.id AS bp_id,
        bp.price AS bp_price,
        CASE
          WHEN bp.id IS NOT NULL THEN to_jsonb(bp)->'variants'
          ELSE NULL
        END AS bp_variants
      FROM public.order_items oi
      LEFT JOIN public.business_products bp ON bp.id = oi.product_id
      WHERE oi.order_id = v_order.id
    LOOP
      v_item_qty := GREATEST(COALESCE(v_item.quantity, 1), 1);
      v_item_unit_price := COALESCE(v_item.unit_price, 0);
      IF v_item_unit_price <= 0 AND COALESCE(v_item.subtotal, 0) > 0 THEN
        v_item_unit_price := v_item.subtotal / v_item_qty;
      END IF;

      IF v_item.bp_id IS NOT NULL THEN
        v_bp_price := GREATEST(COALESCE(v_item.bp_price, 0), 0);
        v_variants := v_item.bp_variants;
        v_matched_var_price := 0;
        v_matched_var_len := 0;
        v_item_name_lower := LOWER(COALESCE(v_item.product_name, ''));

        IF v_variants IS NOT NULL
           AND jsonb_typeof(v_variants) = 'array'
           AND jsonb_array_length(v_variants) > 0 THEN

          -- A. Cuba padankan nama varian dalam `oi.product_name` (cth. "Royal Canin INDOOR 27 (2kg)")
          FOR v_var IN SELECT value FROM jsonb_array_elements(v_variants)
          LOOP
            v_var_name := LOWER(TRIM(COALESCE(v_var->>'name', '')));
            v_var_opt1 := LOWER(TRIM(COALESCE(v_var->>'option1', '')));
            v_var_opt2 := LOWER(TRIM(COALESCE(v_var->>'option2', '')));
            BEGIN
              v_var_price := NULLIF(TRIM(COALESCE(v_var->>'price', '')), '')::numeric;
            EXCEPTION WHEN OTHERS THEN
              v_var_price := NULL;
            END;

            IF v_var_price IS NOT NULL AND v_var_price > 0 THEN
              IF v_var_name <> '' AND (
                   POSITION('(' || v_var_name || ')' IN v_item_name_lower) > 0
                OR POSITION('(' || v_var_name || ' •' IN v_item_name_lower) > 0
                OR POSITION('• ' || v_var_name || ')' IN v_item_name_lower) > 0
                OR POSITION('(' || v_var_name || ',' IN v_item_name_lower) > 0
                OR POSITION(v_var_name IN v_item_name_lower) > 0
              ) THEN
                IF LENGTH(v_var_name) >= v_matched_var_len THEN
                  v_matched_var_price := v_var_price;
                  v_matched_var_len := LENGTH(v_var_name);
                END IF;
              ELSIF v_var_opt1 <> '' AND v_var_opt2 <> ''
                AND POSITION(v_var_opt1 IN v_item_name_lower) > 0
                AND POSITION(v_var_opt2 IN v_item_name_lower) > 0 THEN
                IF (LENGTH(v_var_opt1) + LENGTH(v_var_opt2)) >= v_matched_var_len THEN
                  v_matched_var_price := v_var_price;
                  v_matched_var_len := LENGTH(v_var_opt1) + LENGTH(v_var_opt2);
                END IF;
              END IF;
            END IF;
          END LOOP;

          -- B. Jika tiada padanan nama, cuba padanan harga tepat dengan mana-mana varian sah
          IF v_matched_var_price <= 0 AND v_item_unit_price > 0 THEN
            FOR v_var IN SELECT value FROM jsonb_array_elements(v_variants)
            LOOP
              BEGIN
                v_var_price := NULLIF(TRIM(COALESCE(v_var->>'price', '')), '')::numeric;
              EXCEPTION WHEN OTHERS THEN
                v_var_price := NULL;
              END;
              IF v_var_price IS NOT NULL
                 AND v_var_price > 0
                 AND ABS(v_var_price - v_item_unit_price) < 0.02 THEN
                v_matched_var_price := v_var_price;
                EXIT;
              END IF;
            END LOOP;
          END IF;
        END IF;

        -- Lantai harga sah: harga varian dipadankan (jika ada), selain itu harga asas produk.
        -- GREATEST membenarkan harga add-on/modifier sah tetapi menyekat cubaan menurunkan harga.
        v_floor_price := CASE
          WHEN v_matched_var_price > 0 THEN v_matched_var_price
          ELSE v_bp_price
        END;
        v_auth_unit_price := GREATEST(v_floor_price, v_item_unit_price);
      ELSE
        -- Item tersuai tanpa product_id
        v_auth_unit_price := GREATEST(0, v_item_unit_price);
      END IF;

      v_calc_subtotal_cents := v_calc_subtotal_cents
        + (ROUND(v_auth_unit_price * 100)::bigint * v_item_qty);
    END LOOP;

    -- Sandaran jika tiada baris `order_items`
    IF v_calc_subtotal_cents <= 0 THEN
      v_calc_subtotal_cents := ROUND(COALESCE(v_order.total, 0) * 100)::bigint;
    END IF;

    -- 2. Kos penghantaran kurier (`orders.shipping_fee`, atau sandaran dari tag nota `[Kurier: ... | Pos: RMx.xx]`)
    v_shipping_fee_cents := GREATEST(0, ROUND(COALESCE(v_order.shipping_fee, 0) * 100)::bigint);
    IF v_shipping_fee_cents <= 0 AND COALESCE(v_order.notes, '') <> '' THEN
      v_notes_pos_match := regexp_match(v_order.notes, 'Pos:\s*RM\s*([0-9]+(?:\.[0-9]{1,2})?)', 'i');
      IF v_notes_pos_match IS NOT NULL AND v_notes_pos_match[1] IS NOT NULL THEN
        BEGIN
          v_shipping_fee_cents := GREATEST(0, ROUND((v_notes_pos_match[1]::numeric) * 100)::bigint);
        EXCEPTION WHEN OTHERS THEN
          v_shipping_fee_cents := 0;
        END;
      END IF;
    END IF;

    -- 3. Diskaun baucar (terhad kepada subjumlah produk, bukan kos pos)
    v_discount_cents := LEAST(GREATEST(COALESCE(v_order.discount_cents, 0), 0), v_calc_subtotal_cents);
    v_discounted_subtotal_cents := GREATEST(0, v_calc_subtotal_cents - v_discount_cents);

    -- 4. Jumlah sebenar pelanggan = (Subjumlah Produk - Diskaun) + Kos Penghantaran
    v_customer_total_cents := v_discounted_subtotal_cents + v_shipping_fee_cents;

    -- 5. Komisen Platform dikira atas jualan produk bersih (bawah RM 10.00 = 0%)
    IF v_discounted_subtotal_cents < 1000 THEN
      v_commission_cents := 0;
    ELSE
      v_commission_rate := COALESCE(v_business.fee_pct, 5.00);
      v_commission_cents := ROUND((v_discounted_subtotal_cents * v_commission_rate) / 100.0)::bigint;
    END IF;

    -- 6. Caj Gerbang Pembayaran dikira atas jumlah sebenar yang dibayar melalui CHIP
    IF LOWER(p_payment_channel) = 'fpx' THEN
      v_gateway_fee_cents := GREATEST(100, ROUND(v_customer_total_cents * 0.015)::bigint);
    ELSIF LOWER(p_payment_channel) = 'card' THEN
      v_gateway_fee_cents := ROUND(v_customer_total_cents * 0.024)::bigint;
    ELSE
      v_gateway_fee_cents := GREATEST(20, ROUND(v_customer_total_cents * 0.010)::bigint);
    END IF;

    v_merchant_net_cents := GREATEST(0, v_customer_total_cents - v_commission_cents - v_gateway_fee_cents);

    -- 7. Simpan nilai berwibawa kembali ke `public.orders`
    UPDATE public.orders
    SET subtotal_cents = v_calc_subtotal_cents,
        discount_cents = v_discount_cents,
        shipping_fee = ROUND((v_shipping_fee_cents / 100.0)::numeric, 2),
        gateway_fee_cents = v_gateway_fee_cents,
        platform_commission_cents = v_commission_cents,
        merchant_net_cents = v_merchant_net_cents,
        total_cents = v_customer_total_cents,
        total = ROUND((v_customer_total_cents / 100.0)::numeric, 2),
        updated_at = NOW()
    WHERE id = v_order.id;

    RETURN jsonb_build_object(
      'target_type', 'order',
      'order_id', v_order.id,
      'business_id', v_order.business_id,
      'business_name', v_business.business_name,
      'subtotal_cents', v_calc_subtotal_cents,
      'discount_cents', v_discount_cents,
      'shipping_fee_cents', v_shipping_fee_cents,
      'gateway_fee_cents', v_gateway_fee_cents,
      'platform_commission_cents', v_commission_cents,
      'merchant_net_cents', v_merchant_net_cents,
      'total_cents', v_customer_total_cents,
      'total_rm', ROUND((v_customer_total_cents / 100.0)::numeric, 2)
    );
  ELSE
    RAISE EXCEPTION 'Pesanan atau tempahan tidak ditemui untuk rujukan: %', p_order_id;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.calculate_and_lock_order_for_chip(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.calculate_and_lock_order_for_chip(TEXT, TEXT) TO service_role;

COMMIT;

NOTIFY pgrst, 'reload schema';
